import AppKit
import ApplicationServices

// Small helpers for the Accessibility API (AX).

nonisolated func axAttr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
}
func axString(_ el: AXUIElement, _ name: String) -> String? { axAttr(el, name) as? String }

/// Frame of an AX element in Cocoa coordinates (origin bottom left, main screen).
func axFrame(_ el: AXUIElement) -> CGRect? {
    guard let pv = axAttr(el, "AXPosition"), let sv = axAttr(el, "AXSize"),
          CFGetTypeID(pv) == AXValueGetTypeID(), CFGetTypeID(sv) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero, s = CGSize.zero
    AXValueGetValue(pv as! AXValue, .cgPoint, &p)
    AXValueGetValue(sv as! AXValue, .cgSize, &s)
    guard let h = NSScreen.screens.first?.frame.height else { return nil }
    return CGRect(x: p.x, y: h - (p.y + s.height), width: s.width, height: s.height)
}

@_silgen_name("_AXUIElementGetWindow")
nonisolated func _AXUIElementGetWindow(_ el: AXUIElement, _ out: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Finds the AX window for a window ID (Accessibility only sees windows on the current Space).
nonisolated private func axWindow(id: CGWindowID, app: AXUIElement) -> AXUIElement? {
    guard let wins = axAttr(app, "AXWindows") as? [AXUIElement] else { return nil }
    for w in wins {
        var wid: CGWindowID = 0
        if _AXUIElementGetWindow(w, &wid) == .success, wid == id { return w }
    }
    return nil
}

@_silgen_name("_AXUIElementCreateWithRemoteToken")
nonisolated func _AXUIElementCreateWithRemoteToken(_ data: CFData) -> Unmanaged<AXUIElement>?

nonisolated struct SendableElement: @unchecked Sendable { let el: AXUIElement }

/// Finds the AX window on another Space too, where AXWindows leaves it out: walk through element IDs by remote token
/// until the window ID matches (same technique as AltTab; token = pid, 0, 'coco', 8-byte ID). Every ID costs IPC,
/// so only in the background and only on a click. Measured: ~30 ms, and the time is capped.
nonisolated func axWindowByToken(id: CGWindowID, pid: pid_t, budget: TimeInterval = 0.5) -> AXUIElement? {
    guard let tok = CFDataCreateMutable(kCFAllocatorDefault, 20) else { return nil }
    CFDataSetLength(tok, 20)
    guard let b = CFDataGetMutableBytePtr(tok) else { return nil }
    memset(b, 0, 20)
    var p = pid; memcpy(b, &p, 4)
    var magic = Int32(0x636f636f); memcpy(b + 8, &magic, 4)
    let t0 = Date()
    var n: UInt64 = 0
    while Date().timeIntervalSince(t0) < budget {
        var f = n; memcpy(b + 12, &f, 8)
        if let el = _AXUIElementCreateWithRemoteToken(tok)?.takeRetainedValue() {
            AXUIElementSetMessagingTimeout(el, 0.1)   // a hung app would blow the time budget otherwise
            var w: CGWindowID = 0
            if _AXUIElementGetWindow(el, &w) == .success, w == id,
               (axAttr(el, "AXRole") as? String) == "AXWindow" { return el }
        }
        n += 1
    }
    return nil
}

// MARK: Remembered window elements

/// Window elements that were visible on the current Space at some point (same technique as AltTab). Once a window moves to
/// another Space or goes fullscreen, AXWindows no longer returns it, and the token search often never finds it
/// (measured: a fullscreen terminal window, 280,000 IDs without a hit). A remembered element can still be raised,
/// and AXRaise on it switches the Space. Filled only on events (new window, Space change, app change, hover).
@MainActor
enum AXWindowCache {
    private static var els: [CGWindowID: AXUIElement] = [:]
    private static let queue = DispatchQueue(label: "ax-window-cache", qos: .utility)
    private static var pending = false

    private static var watched: [pid_t: AXObserver] = [:]

    /// Subscribes to new windows of the app, so one that moves to another Space right away is known as well.
    static func watch(_ pid: pid_t, attempt: Int = 0) {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { watched[pid] = nil; return }
        guard watched[pid] == nil, pid != getpid() else { return }
        var made: AXObserver?
        let el = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(el, 0.25)
        if app.activationPolicy == .regular,
           AXObserverCreate(pid, { _, el, _, _ in
               var pid: pid_t = 0
               guard AXUIElementGetPid(el, &pid) == .success else { return }
               MainActor.assumeIsolated { AXWindowCache.remember(pids: [pid]); Switcher.shared.noteFrontSoon() }
           }, &made) == .success, let made,
           AXObserverAddNotification(made, el, "AXWindowCreated" as CFString, nil) == .success {
            AXObserverAddNotification(made, el, "AXFocusedWindowChanged" as CFString, nil)   // for the order in the ⌘Tab bar
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
            watched[pid] = made
            remember(pids: [pid])
        } else if attempt < 5, app.activationPolicy != .prohibited {   // still launching
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { watch(pid, attempt: attempt + 1) } }
        }
    }

    /// Remembers the windows of every app that has windows on screen right now. Runs in the background.
    static func rememberVisible(delay: TimeInterval = 0.35) {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {   // let Space changes and fullscreen transitions settle first
            MainActor.assumeIsolated {
                pending = false
                let arr = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
                let me = getpid()
                let pids = Set(arr.compactMap { d -> pid_t? in
                    guard (d["kCGWindowLayer"] as? Int) == 0, let p = d["kCGWindowOwnerPID"] as? Int, pid_t(p) != me else { return nil }
                    return pid_t(p)
                })
                remember(pids: Array(pids))
            }
        }
    }

    static func remember(pids: [pid_t]) {
        guard !pids.isEmpty else { return }
        queue.async {
            var found: [(CGWindowID, SendableElement)] = []
            for pid in pids {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.25)   // a hung app only holds us up briefly
                for w in (axAttr(app, "AXWindows") as? [AXUIElement]) ?? [] {
                    var id: CGWindowID = 0
                    if _AXUIElementGetWindow(w, &id) == .success, id != 0 { found.append((id, SendableElement(el: w))) }
                }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    for (id, e) in found { els[id] = e.el }
                    if els.count > 400 { prune() }
                }
            }
        }
    }

    /// The remembered element, only if it still belongs to exactly this window.
    static func element(_ id: CGWindowID) -> AXUIElement? {
        guard let el = els[id] else { return nil }
        var w: CGWindowID = 0
        guard _AXUIElementGetWindow(el, &w) == .success, w == id else { els[id] = nil; return nil }
        return el
    }

    private static func prune() {
        let all = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]) ?? []
        let live = Set(all.compactMap { ($0["kCGWindowNumber"] as? Int).map { CGWindowID($0) } })
        els = els.filter { live.contains($0.key) }
    }
}

nonisolated func isOnScreen(_ id: CGWindowID) -> Bool {
    let arr = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
    return arr.contains { ($0["kCGWindowNumber"] as? Int) == Int(id) }
}

/// Does the app have a normal window on screen here?
nonisolated func appHasWindowOnScreen(_ pid: pid_t) -> Bool {
    let arr = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
    return arr.contains { ($0["kCGWindowOwnerPID"] as? Int) == Int(pid) && ($0["kCGWindowLayer"] as? Int) == 0 }
}

/// Focuses the window through SkyLight and waits until the app reports it as its main or focused window. That yields the
/// element for a window on another Space too (measured: after 12 to 20 ms, but not on every try).
nonisolated func axWindowByFocus(id: CGWindowID, pid: pid_t, budget: TimeInterval = 0.6) -> AXUIElement? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.25)
    let t0 = Date()
    while Date().timeIntervalSince(t0) < budget {
        for name in ["AXFocusedWindow", "AXMainWindow"] {
            guard let v = axAttr(app, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { continue }
            let w = v as! AXUIElement
            var wid: CGWindowID = 0
            if _AXUIElementGetWindow(w, &wid) == .success, wid == id { return w }
        }
        Thread.sleep(forTimeInterval: 0.02)
    }
    return nil
}

/// Entries with the window's title in the app's Window menu. It also lists windows of other Spaces that were never
/// seen here. Several windows can share a title.
nonisolated func windowMenuItems(id: CGWindowID, pid: pid_t) -> [AXUIElement] {
    let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first
    guard let title = info?["kCGWindowName"] as? String, !title.isEmpty else { return [] }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.25)
    guard let bar = axAttr(app, "AXMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
    func kids(_ e: AXUIElement) -> [AXUIElement] { (axAttr(e, "AXChildren") as? [AXUIElement]) ?? [] }
    return kids(bar as! AXUIElement).flatMap(kids).flatMap(kids).filter {
        (axAttr($0, "AXIdentifier") as? String) == "makeKeyAndOrderFront:" && (axAttr($0, "AXTitle") as? String) == title
    }
}

/// Presses the window's red close button without bringing it forward. false if it has none. In the background, because
/// an app that answers with a dialog keeps the call waiting until it times out.
@concurrent
func pressClose(id: CGWindowID, pid: pid_t, known: SendableElement?) async -> Bool {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.5)
    guard let w = axWindow(id: id, app: app) ?? known?.el ?? axWindowByToken(id: id, pid: pid),
          let b = axAttr(w, "AXCloseButton"), CFGetTypeID(b) == AXUIElementGetTypeID() else { return false }
    let button = b as! AXUIElement
    AXUIElementSetMessagingTimeout(button, 0.5)
    AXUIElementPerformAction(button, "AXPress" as CFString)
    return true
}

/// Brings the window back (minimized too) and to the front, along with its app. A chain that never ends in nothing:
/// 1. current Space: AXWindows.  2. remembered element.  3. token search.  4. SkyLight focus, then the app's focused window.
/// In 2 to 4, AXRaise switches the Space. 5. If the window is still not on screen: click the app's Dock icon
/// (the Dock activates the app, macOS switches to a Space with its windows).
@MainActor
func raiseWindow(id: CGWindowID, pid: pid_t, dockItem: AXUIElement?) {
    log("raiseWindow id \(id) pid \(pid)")
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1.0)   // a hung target app would block for up to 6 s otherwise
    func raise(_ w: AXUIElement) {
        if (axAttr(w, "AXMinimized") as? Bool) == true {
            AXUIElementSetAttributeValue(w, "AXMinimized" as CFString, kCFBooleanFalse)
        }
        AXUIElementPerformAction(w, "AXRaise" as CFString)
        AXUIElementSetAttributeValue(w, "AXMain" as CFString, kCFBooleanTrue)
    }
    if let w = axWindow(id: id, app: app) {
        raise(w)
        AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue)
        NSRunningApplication(processIdentifier: pid)?.activate()
        return
    }
    let item = dockItem.map { SendableElement(el: $0) }
    /// Windows on other Spaces: focus, raise, check for up to 1.2 s whether it shows up. If not, activate the app
    /// (macOS switches to a Space with its windows). Press the Dock icon only if the app is still not in front after that:
    /// a Dock click on an active app sends "reopen", and some apps answer that with a new window.
    let raiseOffSpace: @MainActor @Sendable (AXUIElement?, String) -> Void = { w, via in
        if let w {
            SkyLight.focus(id: id, pid: pid)
            raise(w)
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXFrontmost" as CFString, kCFBooleanTrue)
        }
        func check(_ n: Int) {
            if isOnScreen(id) { log("raise id \(id) via \(via): ok"); return }
            if n < 4 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated { check(n + 1) } }
                return
            }
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXFrontmost" as CFString, kCFBooleanTrue)
            NSRunningApplication(processIdentifier: pid)?.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                MainActor.assumeIsolated {
                    // What counts is a visible window, not "app is frontmost": the SkyLight focus makes it frontmost
                    // without switching the Space (measured).
                    if isOnScreen(id) {
                        log("raise id \(id) via \(via): ok after activating")
                    } else if !appHasWindowOnScreen(pid), let el = item?.el {
                        AXUIElementPerformAction(el, "AXPress" as CFString)   // like a click by hand; with no visible window there is no risk of a duplicate
                        log("raise id \(id) via \(via): no window visible, pressed the Dock icon")
                    } else {
                        log("raise id \(id) via \(via): app activated, window stays on the other Space")
                    }
                }
            }
        }
        check(0)
    }
    if let w = AXWindowCache.element(id) { raiseOffSpace(w, "remembered"); return }
    DispatchQueue.global(qos: .userInitiated).async {
        let t0 = Date()
        var found = axWindowByToken(id: id, pid: pid).map { SendableElement(el: $0) }
        var via = "token"
        if found == nil {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            for entry in windowMenuItems(id: id, pid: pid) where found == nil {   // switches to the Space, where AXWindows returns exactly this window
                AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(entry, "AXPress" as CFString)
                for _ in 0..<20 where found == nil {
                    Thread.sleep(forTimeInterval: 0.05)
                    if isOnScreen(id) { found = axWindow(id: id, app: app).map { SendableElement(el: $0) } }
                }
                via = "menu"
            }
        }
        if found == nil {
            DispatchQueue.main.sync { MainActor.assumeIsolated { _ = SkyLight.focus(id: id, pid: pid) } }
            found = axWindowByFocus(id: id, pid: pid).map { SendableElement(el: $0) }
            via = "focus"
        }
        log("search id \(id): \(found != nil ? "found" : "nothing") via \(via) after \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
        DispatchQueue.main.async {
            MainActor.assumeIsolated { raiseOffSpace(found?.el, via) }
        }
    }
}
