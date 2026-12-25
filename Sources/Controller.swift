import AppKit
import ApplicationServices

/// Runs showing, switching and hiding the preview.
@MainActor
final class Controller {
    static let shared = Controller()

    let panel = PreviewPanel()
    private let peek = PeekWindow()
    private var peekTask: Task<Void, Never>?
    private var holdRect: CGRect = .null   // after closing a window the panel shrinks away from under the mouse: don't hide there
    private var showingPID: pid_t?
    private var iconEl: AXUIElement?
    private var iconRect: CGRect = .zero
    private var edge: NSRectEdge = .minY   // screen edge with the Dock: bottom, left (minX) or right (maxX)
    private var pendingShow: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var captureTask: Task<Void, Never>?
    private var monitors: [Any] = []
    private var cache: [CGWindowID: CGImage] = [:]
    private var cacheOrder: [CGWindowID] = []
    private var fadeToken = 0

    init() {
        panel.root.onMouse = { [weak self] in self?.evaluate() }
    }

    // MARK: Input from the Dock

    func dockSelectionChanged(_ el: AXUIElement?) {
        guard let el,
              let url = axAttr(el, "AXURL") as? URL,
              (axAttr(el, "AXIsApplicationRunning") as? Bool) == true,
              let app = runningApp(for: url) else {
            pendingShow?.cancel(); pendingShow = nil
            if showingPID != nil { evaluate() } else { removeMonitorsIfIdle() }   // decide by geometry, don't hide blindly
            return
        }
        retarget(pid: app.processIdentifier, el: el)
    }

    /// Dock icon URL to running app (also when paths go through symlinks or cryptexes).
    private func runningApp(for url: URL) -> NSRunningApplication? {
        let path = url.resolvingSymlinksInPath().path
        let apps = NSWorkspace.shared.runningApplications
        if let a = apps.first(where: { $0.bundleURL?.resolvingSymlinksInPath().path == path }) { return a }
        guard let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        return apps.first { $0.bundleIdentifier == id }
    }

    private func retarget(pid: pid_t, el: AXUIElement) {
        hideWork?.cancel(); hideWork = nil
        if showingPID == pid { iconEl = el; followDock(); return }   // tick() pulls the frame and the panel along
        pendingShow?.cancel(); pendingShow = nil
        if showingPID != nil {
            present(pid: pid, el: el)                       // moving between icons: at once
        } else {
            let w = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.pendingShow = nil; self?.present(pid: pid, el: el) }
            }
            pendingShow = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)   // wait for intent
            installMonitors()
        }
    }

    // MARK: Showing

    private func present(pid: pid_t, el: AXUIElement, afterClose: Bool = false) {
        let wins = listWindows(pid: pid)
        AXWindowCache.remember(pids: [pid])   // remember elements while the windows are visible here
        guard !wins.isEmpty, let rect = axFrame(el) else { hideNow(); return }
        let m = NSEvent.mouseLocation
        guard rect.insetBy(dx: -10, dy: -10).contains(m) || showingPID != nil else { removeMonitorsIfIdle(); return }

        let running = NSRunningApplication(processIdentifier: pid)
        let appName = running?.localizedName ?? ""
        let appIcon = running?.icon
        guard let screen = dockScreen(rect) else { return }
        edge = dockEdge(on: screen)
        var room = screen.frame.size
        if edge != .minY { room.width -= rect.width }   // less room beside the Dock
        let layout = Layout(windows: wins.map(\.frame.size), screen: room)
        let tiles: [TileView] = wins.indices.map { i in
            let w = wins[i]
            let t = TileView(info: w, appName: appName, appIcon: appIcon, frame: layout.tiles[i], image: layout.images[i])
            if let img = cache[w.id] { t.setImage(img, animated: false) }
            t.onHover = { [weak self, weak t] on in if let t { self?.hover(t, on) } }
            t.onClose = { [weak self, weak t] in if let t { self?.close(t, pid: pid, el: el) } }
            t.onClick = { [weak self] in
                raiseWindow(id: w.id, pid: pid, dockItem: el)
                self?.hideNow()
            }
            return t
        }
        var size = layout.size
        if edge == .minY { size.height += Layout.arrow } else { size.width += Layout.arrow }
        guard let frame = placement(for: rect, size: size) else { return }
        endPeek(flyBack: true)
        holdRect = afterClose ? panel.frame : .null
        let wasVisible = showingPID != nil
        showingPID = pid; iconEl = el; iconRect = rect
        fadeToken += 1
        panel.show(tiles, frame: frame, edge: edge, icon: edge == .minY ? rect.midX : rect.midY, animated: afterClose)
        if wasVisible { panel.alphaValue = 1 } else { enter() }
        installMonitors()
        followDock()
        if wasVisible { evaluate() }   // the mouse may have left the icon before the message arrived

        captureTask?.cancel()
        let reqs = tiles.map(\.request)
        captureTask = Task { [weak self] in
            await captureThumbs(reqs) { thumb in self?.deliver(thumb) }
        }
    }

    // MARK: Big preview and closing

    /// The mouse rests on a tile for a moment: show the window big in its place. If one is up already, switch at once.
    private func hover(_ t: TileView, _ on: Bool) {
        peekTask?.cancel()
        peekTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(on ? (self?.peek.isShowing == true ? 0 : 350) : 120))
            guard !Task.isCancelled, let self else { return }
            guard on else { self.peek.end(flyBack: true); return }
            guard let top = NSScreen.screens.first?.frame.height else { return }
            let f = t.info.frame
            let target = CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height)
            func overlap(_ s: NSScreen) -> CGFloat { let r = s.frame.intersection(target); return r.width * r.height }
            guard let screen = NSScreen.screens.max(by: { overlap($0) < overlap($1) }) else { return }
            let px = screen.backingScaleFactor
            let req = ThumbRequest(id: t.info.id, pixelWidth: Int(f.width * px), pixelHeight: Int(f.height * px))
            await captureThumbs([req]) { [weak self] shot in
                guard let self, !t.closing, self.panel.tiles.contains(t), t.isHovered else { return }
                self.peek.show(shot.image, at: target, from: t.thumbOnScreen, on: screen)
            }
        }
    }

    private func endPeek(flyBack: Bool) {
        peekTask?.cancel(); peekTask = nil
        peek.end(flyBack: flyBack)
    }

    /// Closes the window. If it stays open (asks about unsaved changes, for example), it comes to the front.
    private func close(_ t: TileView, pid: pid_t, el: AXUIElement) {
        guard !t.closing else { return }
        t.vanish()
        endPeek(flyBack: false)
        let id = t.info.id, known = AXWindowCache.element(id).map { SendableElement(el: $0) }
        Task {
            let pressed = await pressClose(id: id, pid: pid, known: known)
            var gone = false
            for _ in 0..<12 where pressed && !gone {
                gone = !listWindows(pid: pid, limit: .max).contains { $0.id == id }
                if !gone { try? await Task.sleep(for: .milliseconds(80)) }
            }
            log("close id \(id): button \(pressed), gone \(gone)")
            if !gone { raiseWindow(id: id, pid: pid, dockItem: el) }
            guard showingPID == pid else { return }
            if gone { present(pid: pid, el: el, afterClose: true) } else { hideNow() }
        }
    }

    private func dockEdge(on screen: NSScreen) -> NSRectEdge {
        guard let list = dockList, let r = axFrame(list), r.height > r.width else { return .minY }
        return r.midX < screen.frame.midX ? .minX : .maxX
    }

    /// The screen with the Dock. A Dock sliding out lies beside it: by horizontal position at the bottom, the nearest one at the sides.
    private func dockScreen(_ rect: CGRect) -> NSScreen? {
        NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) })
            ?? NSScreen.screens.first(where: { $0.frame.minX <= rect.midX && rect.midX < $0.frame.maxX })
            ?? NSScreen.screens.min { abs($0.frame.midX - rect.midX) - $0.frame.width / 2 < abs($1.frame.midX - rect.midX) - $1.frame.width / 2 }
    }

    /// Panel frame at the icon (above it, or beside it with the Dock at a side): centered, clamped to the screen edges.
    private func placement(for rect: CGRect, size: CGSize) -> CGRect? {
        guard let screen = dockScreen(rect) else { return nil }
        if edge != .minY {
            let y = min(max(rect.midY - size.height / 2, screen.frame.minY + 8), screen.visibleFrame.maxY - size.height - 8)
            let x = edge == .minX ? rect.maxX - 17 : rect.minX + 17 - size.width
            return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
        }
        var x = rect.midX - size.width / 2
        x = min(max(x, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
        // The AX frame rises ~19 pt above the visible icon: this way the arrow ends just above the icon and the panel covers the Dock label.
        return CGRect(x: x.rounded(), y: (rect.maxY - 17).rounded(), width: size.width, height: size.height)
    }

    // MARK: Following the Dock

    /// While the panel is up it follows the icon on every screen refresh: magnification (the icon grows and wanders),
    /// shrinking back on leaving, the Dock sliding in over fullscreen. Measured: the AX frames of the Dock icons
    /// update live during the animation. Runs only while something moves (mouse or icon), 0 % CPU otherwise.
    private var link: CADisplayLink?
    private var stillTicks = 0

    private func followDock() {
        stillTicks = 0
        guard link == nil, showingPID != nil else { return }
        let l = panel.root.displayLink(target: DisplayLinkTarget.shared, selector: #selector(DisplayLinkTarget.tick))
        DisplayLinkTarget.shared.onTick = { [weak self] in self?.tick() }
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)   // 2 AX queries per frame are fine at 60 Hz
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func stopFollowing() {
        link?.invalidate(); link = nil
    }

    private func tick() {
        guard showingPID != nil, let el = iconEl, let rect = axFrame(el) else { stopFollowing(); return }
        panel.syncHover(NSEvent.mouseLocation)
        let moved = [rect.minX - iconRect.minX, rect.maxX - iconRect.maxX, rect.minY - iconRect.minY, rect.maxY - iconRect.maxY].contains { abs($0) > 0.25 }
        if !moved {
            stillTicks += 1
            if stillTicks > 30 { stopFollowing() }   // sleep after ~0.25 s of rest; the next mouse move wakes it
            return
        }
        stillTicks = 0
        guard var f = placement(for: rect, size: panel.frame.size) else { return }
        // If the Dock is sliding out (fullscreen, the mouse has left the Dock), don't follow it to the edge: the panel would
        // run away from the pointer. Away from the edge (Dock slides in, icon grows) always.
        let old = panel.frame.origin
        switch edge {
        case .minX: if f.minX < old.x, !dockFullyShown() { f.origin.x = old.x }
        case .maxX: if f.minX > old.x, !dockFullyShown() { f.origin.x = old.x }
        default: if f.minY < old.y, !dockFullyShown() { f.origin.y = old.y }
        }
        iconRect = rect
        if f.origin != panel.frame.origin { panel.setFrameOrigin(f.origin) }
        panel.point(at: edge == .minY ? rect.midX : rect.midY)
    }

    /// Is the Dock bar fully on screen? (When hidden it lies beyond the edge.)
    private func dockFullyShown() -> Bool {
        guard let list = dockList, let r = axFrame(list) else { return true }
        guard let s = dockScreen(r)?.frame else { return true }
        return switch edge {
        case .minX: r.minX >= s.minX - 0.5
        case .maxX: r.maxX <= s.maxX + 0.5
        default: r.minY >= s.minY - 0.5
        }
    }

    private func deliver(_ t: Thumb) {
        if cache[t.id] == nil { cacheOrder.append(t.id) }
        cache[t.id] = t.image
        if cacheOrder.count > 40 { cache[cacheOrder.removeFirst()] = nil }
        panel.tiles.first { $0.info.id == t.id }?.setImage(t.image, animated: true)
    }

    // MARK: Motion

    private func enter() {
        if !panel.isVisible || panel.alphaValue < 0.01 { panel.alphaValue = 0 }   // if it is fading out right now, continue from there
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.16
            panel.animator().alphaValue = 1
        }
        guard let layer = panel.root.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // Scale around the tip of the arrow, wherever the layer's anchor is: the panel grows out of the icon.
        let hang = CGPoint(x: panel.tip.x / layer.bounds.width, y: panel.tip.y / layer.bounds.height)
        let push: CGVector = switch edge { case .minX: CGVector(dx: -16, dy: 0); case .maxX: CGVector(dx: 16, dy: 0); default: CGVector(dx: 0, dy: -16) }
        let bx = (hang.x - layer.anchorPoint.x) * layer.bounds.width
        let by = (hang.y - layer.anchorPoint.y) * layer.bounds.height
        var m = CATransform3DMakeTranslation(-bx, -by, 0)
        m = CATransform3DScale(m, 0.9, 0.9, 1)
        m = CATransform3DTranslate(m, bx, by, 0)
        let from = CATransform3DConcat(m, CATransform3DMakeTranslation(push.dx, push.dy, 0))
        let a = CASpringAnimation(keyPath: "transform")
        a.fromValue = NSValue(caTransform3D: from)
        a.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        a.mass = 1; a.stiffness = 300; a.damping = 24; a.initialVelocity = 0
        a.duration = a.settlingDuration
        layer.add(a, forKey: "enter")
    }

    func hideNow() {
        pendingShow?.cancel(); pendingShow = nil
        hideWork?.cancel(); hideWork = nil
        captureTask?.cancel(); captureTask = nil
        endPeek(flyBack: false)
        removeMonitors()
        stopFollowing()
        guard showingPID != nil else { return }
        showingPID = nil
        fadeToken += 1
        let token = fadeToken
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                if self.fadeToken == token { self.panel.orderOut(nil) }
            }
        })
    }

    private func scheduleHide(after d: TimeInterval) {
        guard hideWork == nil else { return }
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.hideWork = nil; self?.hideNow() }
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + d, execute: w)
    }

    // MARK: Mouse

    /// Mouse on the icon, in the panel or on the bridge between them: stay. Otherwise hide after 250 ms.
    private func evaluate() {
        guard showingPID != nil else { return }
        followDock()   // mouse movement can animate the Dock
        let m = NSEvent.mouseLocation
        let pf = panel.frame
        // From the icon to the panel and to the screen edge: in fullscreen the mouse is often right at the edge after the Dock slides in.
        let r = iconRect
        let icon = switch edge {
        case .minX: CGRect(x: r.minX - 14, y: r.minY - 16, width: max(r.maxX, pf.minX) - r.minX + 14, height: r.height + 32)
        case .maxX: CGRect(x: min(r.minX, pf.maxX), y: r.minY - 16, width: r.maxX + 14 - min(r.minX, pf.maxX), height: r.height + 32)
        default: CGRect(x: r.minX - 16, y: r.minY - 14, width: r.width + 32, height: max(r.maxY, pf.minY) - r.minY + 14)
        }
        if !holdRect.contains(m) { holdRect = .null }
        if pf.insetBy(dx: -6, dy: -6).contains(m) || holdRect.contains(m) || icon.contains(m) {
            hideWork?.cancel(); hideWork = nil
        } else {
            if hideWork == nil {   // once per hide: helps with cases that are hard to reproduce (fullscreen)
                log("hide: mouse \(Int(m.x)),\(Int(m.y)) panel \(Int(pf.minX)),\(Int(pf.minY)) \(Int(pf.width))x\(Int(pf.height)) icon \(Int(iconRect.minX)),\(Int(iconRect.minY)) \(Int(iconRect.width))x\(Int(iconRect.height))")
            }
            scheduleHide(after: 0.25)
        }
    }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() } }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.hideNow() } }) { monitors.append(m) }
    }
    private func removeMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }
    private func removeMonitorsIfIdle() { if showingPID == nil && pendingShow == nil { removeMonitors() } }
}

/// Target for the CADisplayLink (needs an NSObject with an @objc selector).
final class DisplayLinkTarget: NSObject {
    static let shared = DisplayLinkTarget()
    var onTick: (() -> Void)?
    @objc func tick() { onTick?() }
}
