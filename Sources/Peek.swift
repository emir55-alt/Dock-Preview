import AppKit
import QuartzCore

/// The big preview: the window flies out of its small image to its real place, everything else dims.
/// Sits above all normal windows, below the Dock and the panel, and lets the mouse through.
final class PeekWindow: NSWindow {
    private let dim = CALayer()
    private var shot: CALayer?
    private var home = CATransform3DIdentity   // where the small image is, the way back leads there
    private var token = 0
    private(set) var isShowing = false

    init() {
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let v = NSView(); v.wantsLayer = true; contentView = v
        dim.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        dim.opacity = 0
        v.layer?.addSublayer(dim)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }

    /// `target` and `source` in Cocoa screen coordinates.
    func show(_ image: CGImage, at target: CGRect, from source: CGRect, on screen: NSScreen) {
        token += 1
        retreat(flyBack: true)
        if frame != screen.frame { setFrame(screen.frame, display: false) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        dim.frame = CGRect(origin: .zero, size: screen.frame.size)
        let l = CALayer()
        l.frame = target.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        l.contents = image
        l.contentsGravity = .resize
        l.shadowOpacity = 0.5; l.shadowRadius = 30; l.shadowOffset = CGSize(width: 0, height: -12)
        l.shadowPath = CGPath(roundedRect: l.bounds.insetBy(dx: 1, dy: 1), cornerWidth: 12, cornerHeight: 12, transform: nil)
        contentView?.layer?.addSublayer(l)
        CATransaction.commit()
        shot = l
        var m = CATransform3DMakeTranslation(source.midX - target.midX, source.midY - target.midY, 0)
        m = CATransform3DScale(m, source.width / target.width, source.height / target.height, 1)
        home = m
        orderFrontRegardless()
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            l.spring("transform", from: NSValue(caTransform3D: home), to: NSValue(caTransform3D: CATransform3DIdentity), damping: 32)   // no overshoot: it lands exactly in its place
        }
        l.fade(from: 0, to: 1, 0.12)
        dim.fade(to: 1, 0.22)
        isShowing = true
    }

    /// `flyBack`: back into the small image. Otherwise (the window was clicked) fade out in place.
    func end(flyBack: Bool) {
        guard isShowing else { return }
        isShowing = false
        token += 1
        let t = token
        retreat(flyBack: flyBack)
        dim.fade(to: 0, 0.24)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated { if let self, self.token == t { self.orderOut(nil) } }
        }
    }

    private func retreat(flyBack: Bool) {
        guard let l = shot else { return }
        shot = nil
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.24)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1))
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { l.removeFromSuperlayer() } }
        let now = l.presentation()?.transform ?? l.transform   // turn around in mid-flight without a jump
        if flyBack, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            l.removeAnimation(forKey: "transform")
            let a = CABasicAnimation(keyPath: "transform")
            a.fromValue = NSValue(caTransform3D: now); a.toValue = NSValue(caTransform3D: home)
            CATransaction.setDisableActions(true); l.transform = home; CATransaction.setDisableActions(false)
            l.add(a, forKey: "transform")
        }
        l.fade(to: 0, 0.24)
        CATransaction.commit()
    }
}

extension CALayer {
    /// Springs a value to its target, starting from wherever it is right now (interruptible).
    func spring(_ key: String, from: Any? = nil, to: Any, stiffness: CGFloat = 260, damping: CGFloat = 26) {
        let a = CASpringAnimation(keyPath: key)
        a.fromValue = from ?? (presentation() ?? self).value(forKeyPath: key)
        a.toValue = to
        a.stiffness = stiffness; a.damping = damping
        a.duration = a.settlingDuration
        CATransaction.begin(); CATransaction.setDisableActions(true)
        setValue(to, forKeyPath: key)
        CATransaction.commit()
        add(a, forKey: key)
    }
    func fade(from: Float? = nil, to: Float, _ duration: CFTimeInterval) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from ?? (presentation() ?? self).opacity
        a.toValue = to
        a.duration = duration
        CATransaction.begin(); CATransaction.setDisableActions(true)
        opacity = to
        CATransaction.commit()
        add(a, forKey: "opacity")
    }
}
