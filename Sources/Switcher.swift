import AppKit

/// The ⌘Tab bar: all windows instead of just app icons, the last used one first.
@MainActor
final class Switcher {
    static let shared = Switcher()

    private let panel = SwitcherPanel()
    private var items: [SwitcherItem] = []
    private var selected = 0
    private var isOpen = false
    private var recent: [CGWindowID] = []           // last used first
    private var front: CGWindowID?                  // what was in front when the bar was opened
    private var images: [CGWindowID: CGImage] = [:]  // from last time, shown at once
    private var showWork: DispatchWorkItem?   // set until the bar shows
    private var filled = false                // the hidden bar already holds `items`
    private var leaving: NSRunningApplication?   // just quit or hidden with Q or H: letting go of ⌘ must not bring it back
    private var captureTask: Task<Void, Never>?
    private var watchdog: Timer?
    private var mouseStart = CGPoint.zero
    private var notePending = false
    var screen: () -> NSScreen? = { NSScreen.main }                                                       // tests: another screen
    var commandHeld = { CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) }          // tests: no keyboard

    init() {
        panel.onPoint = { [weak self] i in
            guard let self, isOpen, showWork == nil, i != selected, hypot(NSEvent.mouseLocation.x - mouseStart.x, NSEvent.mouseLocation.y - mouseStart.y) > 3 else { return }
            choose(i)
        }
        panel.onPick = { [weak self] i in
            guard let self, isOpen, showWork == nil else { return }   // until then the last bar may still be fading out under the mouse
            choose(i); CmdTab.close(); commit()
        }
    }

    // MARK: Order

    /// Remembers what is in front after the app, Space or window changed. Waits a moment until the window order has settled.
    func noteFrontSoon() {
        guard !notePending else { return }
        notePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { MainActor.assumeIsolated { self.notePending = false; self.noteFront() } }
    }
    @discardableResult
    private func noteFront() -> CGWindowID? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let w = listWindows(pid: pid, limit: 1).first, w.state == .visible else { return nil }
        touch(w.id)
        return w.id
    }
    private func touch(_ id: CGWindowID) {
        guard recent.first != id else { return }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        if recent.count > 200 { recent.removeLast() }
    }

    /// `noting`: also remembers the window in front, like noteFront(), but without asking for the window list twice.
    private func collect(noting: Bool = false) -> [SwitcherItem] {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        let byPID = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        let wins = listWindows(pids: Set(byPID.keys), limit: .max)
        if noting {
            let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            front = wins.first { $0.pid == pid && $0.state == .visible }?.id
            if let front { touch(front) }
        }
        let rank = Dictionary(uniqueKeysWithValues: recent.enumerated().map { ($1, $0) })
        let sorted = wins.enumerated().sorted { (rank[$0.element.id] ?? 1000 + $0.offset) < (rank[$1.element.id] ?? 1000 + $1.offset) }.map(\.element)
        let live = Set(wins.map(\.id)), busy = Set(wins.map(\.pid))
        images = images.filter { live.contains($0.key) }
        return sorted.compactMap { w in byPID[w.pid].map { SwitcherItem(app: $0, win: w) } }
            + apps.filter { !busy.contains($0.processIdentifier) }.map { SwitcherItem(app: $0, win: nil) }
    }

    /// Filled once, unseen, shortly after launch: glass and app icons would otherwise slow down the first ⌘Tab.
    func warm() {
        guard !isOpen, !panel.isVisible, let screen = screen() else { return }
        panel.fill(collect(), selected: -1, on: screen, images: [:])   // select nothing: VoiceOver would announce it
    }

    // MARK: Keys

    func handle(_ k: CmdTab.Key) {
        switch k {
        case .tab(let back, let repeated): if isOpen { step(back ? -1 : 1, wrap: !repeated) } else { open(back: back) }
        case .left: step(-1, wrap: true)
        case .right: step(1, wrap: true)
        case .cancel: close()
        case .close: closeSelected()
        case .quit: quitSelected()
        case .hide: hideSelected()
        case .release: commit()
        }
    }

    private func open(back: Bool) {
        let start = DispatchTime.now()
        items = collect(noting: true)
        guard !items.isEmpty, let screen = screen() else { CmdTab.close(); return }
        isOpen = true
        let next = items.count > 1 && front != nil && items[0].win?.id == front ? 1 : 0
        selected = back ? items.count - 1 : next
        mouseStart = NSEvent.mouseLocation
        capture(screen)
        // Built while waiting, so nothing is left to do when it shows. Not while the last bar is still fading out: that one would change.
        // Selects nothing yet: VoiceOver would announce it on a quick tap too.
        filled = !panel.isVisible
        if filled { panel.fill(items, selected: -1, on: screen, images: images) }
        // A quick tap only switches, without the bar flashing up (like Apple's, which waits 0.2 s). Shorter feels faster, but slower taps would flash.
        let work = DispatchWorkItem { MainActor.assumeIsolated {
            self.showWork = nil
            if !self.filled { self.panel.orderOut(nil); self.panel.fill(self.items, selected: -1, on: screen, images: self.images) }
            self.panel.select(self.selected, animated: false)
            self.panel.appear()
        } }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: start + 0.08, execute: work)
        // If the release of ⌘ gets lost, the bar would stay open and swallow every key.
        var missing = 0
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { _ in
            MainActor.assumeIsolated {
                missing = self.commandHeld() ? 0 : missing + 1
                if missing >= 2 { CmdTab.close(); self.commit() }
            }
        }
    }

    private func capture(_ screen: NSScreen) {
        // Exactly the pixels the bar shows: all pictures are equally high, and a very wide window fills its card's width.
        let cards = SwitcherLayout(ratios: items.map(\.ratio), screen: screen.frame.size).cards
        let h = (zip(items, cards).first { $0.0.win != nil }?.1.height ?? 0) * screen.backingScaleFactor
        var wins = items.compactMap(\.win)
        if let w = items[selected].win { wins.removeAll { $0.id == w.id }; wins.insert(w, at: 0) }
        let reqs = wins.map { w in
            let ratio = w.frame.width / max(1, w.frame.height), wide = h * min(ratio, 1.8)
            return ThumbRequest(id: w.id, pixelWidth: max(1, Int(wide)), pixelHeight: max(1, Int(wide / ratio)))
        }
        captureTask = Task { [weak self] in
            await captureThumbs(reqs) { t in
                guard let self else { return }
                // Browsers drop the page content while their window can't be seen: keep the last good picture then.
                if let old = self.images[t.id], self.items.contains(where: { $0.win?.id == t.id && $0.win?.state != .visible }), looksEmpty(t.image), !looksEmpty(old) { return }
                self.images[t.id] = t.image
                self.panel.setImage(t.image, for: t.id)
            }
        }
    }

    private func step(_ d: Int, wrap: Bool) {
        guard isOpen, !items.isEmpty else { return }
        let i = selected + d
        guard wrap || items.indices.contains(i) else { return }   // a held key stops at the end
        choose((i + items.count) % items.count)
    }
    private func choose(_ i: Int) {
        selected = i; leaving = nil
        if showWork == nil { panel.select(i, animated: true) }
    }

    private func close() {
        guard isOpen else { return }
        isOpen = false; leaving = nil
        showWork?.cancel(); showWork = nil
        captureTask?.cancel(); captureTask = nil
        watchdog?.invalidate(); watchdog = nil
        if panel.isVisible { panel.vanish() }
    }

    private func commit() {
        guard isOpen else { return }
        let item = items.indices.contains(selected) ? items[selected] : nil, left = leaving
        close()
        guard let item, item.app != left else { return }
        let pid = item.app.processIdentifier
        if let w = item.win {
            touch(w.id)
            raiseWindow(id: w.id, pid: pid, dockItem: nil)
        } else {
            item.app.unhide()
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXFrontmost" as CFString, kCFBooleanTrue)
            item.app.activate()
        }
    }

    /// W: closes the window, the bar stays open. If the app asks (unsaved changes), the window comes to the front.
    private func closeSelected() {
        guard isOpen, items.indices.contains(selected), let w = items[selected].win else { return }
        let known = AXWindowCache.element(w.id).map { SendableElement(el: $0) }
        Task {
            let pressed = await pressClose(id: w.id, pid: w.pid, known: known)
            var gone = false
            for _ in 0..<12 where pressed && !gone {
                gone = !listWindows(pid: w.pid, limit: .max).contains { $0.id == w.id }
                if !gone { try? await Task.sleep(for: .milliseconds(80)) }
            }
            log("⌘Tab close id \(w.id): button \(pressed), gone \(gone)")
            guard isOpen, let at = items.firstIndex(where: { $0.win?.id == w.id }) else { return }
            guard gone else { selected = at; CmdTab.close(); commit(); return }
            refresh(at)
        }
    }

    /// Lists the windows again after some are gone. The selection stays on its window, else on `app`, else moves to what is now at `at`.
    private func refresh(_ at: Int, app: NSRunningApplication? = nil) {
        let current = items[selected].key
        items = collect()
        guard !items.isEmpty, let screen = screen() else { CmdTab.close(); close(); return }
        selected = items.firstIndex { $0.key == current } ?? items.firstIndex { $0.app == app } ?? min(at, items.count - 1)
        if showWork == nil { panel.fill(items, selected: selected, on: screen, images: images) } else { filled = false }
        captureTask?.cancel(); capture(screen)   // fewer windows, bigger pictures
    }

    /// Q, like Apple's bar. An app that asks about unsaved changes simply stays in the bar.
    private func quitSelected() {
        guard isOpen, items.indices.contains(selected), case let app = items[selected].app, app.bundleIdentifier != "com.apple.finder" else { return }
        app.terminate(); leaving = app
        refresh(app) { app.isTerminated }
    }
    /// H, like Apple's bar: hides the app, or brings a hidden one back.
    private func hideSelected() {
        guard isOpen, items.indices.contains(selected) else { return }
        let app = items[selected].app, hide = !app.isHidden
        _ = hide ? app.hide() : app.unhide()
        leaving = hide ? app : nil
        refresh(app) { app.isHidden == hide }
    }
    private func refresh(_ app: NSRunningApplication, when done: @escaping @MainActor () -> Bool) {
        Task {
            var waits = 0
            while isOpen, !done() {
                try? await Task.sleep(for: .milliseconds(80))
                waits += 1
                if waits == 12, leaving == app { leaving = nil }   // still there after a second: it asks about unsaved changes, so letting go shows it
            }
            guard isOpen else { return }
            refresh(items[..<selected].count { $0.app != app }, app: app)
        }
    }
}

/// Almost a single color. Small leftovers (a browser's status line, for example) don't count.
func looksEmpty(_ image: CGImage) -> Bool {
    let n = 24; var px = [UInt8](repeating: 0, count: n * n * 4)
    let ok = px.withUnsafeMutableBytes { b in
        guard let c = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        c.interpolationQuality = .medium
        c.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        return true
    }
    let mid = (n / 2 * n + n / 2) * 4
    let other = (0..<n * n).count { i in (0..<3).contains { abs(Int(px[i * 4 + $0]) - Int(px[mid + $0])) > 6 } }
    return ok && other < n * n / 20
}
