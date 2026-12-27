import AppKit
import ApplicationServices
import ServiceManagement
import os

/// Goes to the unified log, nothing is written to disk. Watch it: log stream --level debug --predicate 'subsystem == "io.github.emir55-alt.DockPreview"'
nonisolated private let logger = Logger(subsystem: "io.github.emir55-alt.DockPreview", category: "app")
nonisolated func log(_ s: String) { logger.debug("\(s, privacy: .public)") }

nonisolated(unsafe) var dockList: AXUIElement?
nonisolated(unsafe) var observer: AXObserver?

let axCallback: AXObserverCallback = { _, _, _, _ in
    MainActor.assumeIsolated {
        guard let list = dockList else { return }
        let sel = (axAttr(list, "AXSelectedChildren") as? [AXUIElement]) ?? []
        Controller.shared.dockSelectionChanged(sel.first)
    }
}

nonisolated(unsafe) var dockExitSource: DispatchSourceProcess?

/// Registers the observer on the Dock. Returns false if the Dock is not ready yet.
@MainActor
@discardableResult
func registerDockObserver() -> Bool {
    if let old = observer {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(old), .commonModes)
        observer = nil
    }
    guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first(where: { !$0.isTerminated }) else {
        return false
    }
    let app = AXUIElementCreateApplication(dock.processIdentifier)
    guard let kids = axAttr(app, "AXChildren") as? [AXUIElement],
          let list = kids.first(where: { axString($0, "AXRole") == "AXList" }) else { return false }
    dockList = list
    var obs: AXObserver?
    guard AXObserverCreate(dock.processIdentifier, axCallback, &obs) == .success, let obs else { return false }
    let r = AXObserverAddNotification(obs, list, "AXSelectedChildrenChanged" as CFString, nil)
    if r != .success { log("AXObserverAddNotification failed \(r.rawValue)"); return false }
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
    observer = obs

    // The observer dies when the Dock restarts (killall Dock): wait for its exit, then register again.
    dockExitSource?.cancel()
    let src = DispatchSource.makeProcessSource(identifier: dock.processIdentifier, eventMask: .exit, queue: .main)
    src.setEventHandler {
        MainActor.assumeIsolated {
            log("Dock exited, re-registering")
            Controller.shared.hideNow()
            retryRegister(attempt: 0)
        }
    }
    src.resume()
    dockExitSource = src
    log("observing Dock pid \(dock.processIdentifier)")
    return true
}

@MainActor
func retryRegister(attempt: Int) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        MainActor.assumeIsolated {
            if registerDockObserver() { return }
            if attempt < 30 { retryRegister(attempt: attempt + 1) } else { log("gave up re-registering Dock observer") }
        }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    var timer: Timer?
    var started = false

    func applicationDidFinishLaunching(_ n: Notification) {
        let ax = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        let sc = CGPreflightScreenCaptureAccess()
        if !sc { _ = CGRequestScreenCaptureAccess() }
        log("=== start; AX=\(ax) screen=\(sc)")
        tick()
        if !(AXIsProcessTrusted() && CGPreflightScreenCaptureAccess()) {
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
                MainActor.assumeIsolated { self.tick() }
            }
        }
    }
    /// There is no menu bar icon: opening the app a second time shows this instead.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard app.modalWindow == nil else { app.activate(); return false }
        let ax = AXIsProcessTrusted(), sc = CGPreflightScreenCaptureAccess()
        let alert = NSAlert(), login = NSButton(checkboxWithTitle: "Open at login", target: nil, action: nil)
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        alert.messageText = ax && sc ? "Dock Preview is running" : "Dock Preview needs your permission"
        alert.informativeText = ax && sc ? "Point at an app in the Dock to see its windows, or hold ⌘ and press Tab to see them all."
            : "Turn on Dock Preview in System Settings > Privacy & Security under \([ax ? nil : "Accessibility", sc ? nil : "Screen & System Audio Recording"].compactMap(\.self).joined(separator: " and ")), then quit it and open it again."
        alert.accessoryView = login
        alert.addButton(withTitle: "Done"); alert.addButton(withTitle: "Quit Dock Preview")
        app.activate()
        let quit = alert.runModal() == .alertSecondButtonReturn, on = login.state == .on
        do {
            if on != (SMAppService.mainApp.status == .enabled) { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
        } catch { NSAlert(error: error).runModal() }
        if quit { app.terminate(nil) }
        return false
    }
    func tick() {
        if AXIsProcessTrusted() && !started {
            started = true
            if !registerDockObserver() { retryRegister(attempt: 0) }
            // Remember window elements while they are visible (for clicks on fullscreen windows and other Spaces).
            let nc = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
                nc.addObserver(forName: name, object: nil, queue: .main) { n in
                    guard let pid = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier else { return }
                    MainActor.assumeIsolated { AXWindowCache.watch(pid) }
                }
            }
            NSWorkspace.shared.runningApplications.forEach { AXWindowCache.watch($0.processIdentifier) }
            for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
                nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { AXWindowCache.rememberVisible(); Switcher.shared.noteFrontSoon() }
                }
            }
            AXWindowCache.rememberVisible(delay: 0)
            Switcher.shared.noteFrontSoon()
            if !CmdTab.start() { log("⌘Tab: event tap not allowed") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { Controller.shared.warm(); Switcher.shared.warm() } }
        }
        if AXIsProcessTrusted() && CGPreflightScreenCaptureAccess() { timer?.invalidate(); timer = nil }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Delegate()
app.delegate = delegate
app.run()
