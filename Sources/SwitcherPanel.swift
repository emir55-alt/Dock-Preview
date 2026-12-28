import AppKit
import QuartzCore

struct SwitcherItem {
    let app: NSRunningApplication
    let win: WinInfo?   // nil = app without an open window
    var key: Int { win.map { Int($0.id) } ?? -Int(app.processIdentifier) }
    var title: String { win.flatMap { $0.title.isEmpty ? nil : $0.title } ?? app.localizedName ?? "" }
    var ratio: CGFloat? { win.map { $0.frame.width / max(1, $0.frame.height) } }
}

/// Clear glass like Apple's ⌘Tab bar: sharp in the middle, light bends only at the edge. The public styles (.clear, .regular)
/// are both milky on macOS 27, hence the private variant 20. If it is gone one day, .clear remains.
private final class SwitcherGlass: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.5).cgColor
        layer?.cornerRadius = SwitcherLayout.corner + SwitcherLayout.pad; layer?.cornerCurve = .continuous
        let g = NSGlassEffectView()
        g.style = .clear
        g.cornerRadius = SwitcherLayout.corner + SwitcherLayout.pad
        let set = NSSelectorFromString("set_variant:")
        if g.responds(to: set) { unsafeBitCast(g.method(for: set), to: (@convention(c) (AnyObject, Selector, Int) -> Void).self)(g, set, 20) }
        g.autoresizingMask = [.width, .height]
        addSubview(g)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Variant 20 draws jagged color fringes at the edge, Apple's bar doesn't. They sit in a layer of their own that only exists
    /// after the first draw. SwiftUI resets the filter's value on every resize, but hiding the layer sticks.
    func dropFringe() {
        func find(_ l: CALayer) -> CALayer? {
            if (l.filters ?? []).contains(where: { ($0 as? NSObject)?.value(forKey: "name") as? String == "glassForeground" }) { return l }
            return (l.sublayers ?? []).lazy.compactMap(find).first
        }
        guard let l = layer.flatMap(find), !l.isHidden else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true); l.isHidden = true; CATransaction.commit()
    }
}

/// The ⌘Tab bar: one piece of Liquid Glass, the window pictures on top, the gliding selection plate behind them.
final class SwitcherPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    var onPoint: ((Int) -> Void)?
    var onPick: ((Int) -> Void)?

    private let root = NSView()
    private let glass = SwitcherGlass()
    private let canvas = SwitcherCanvas()
    private let plate = CALayer()
    private let caption = NSTextField(labelWithString: "")
    private var cards: [Int: CALayer] = [:]
    private var items: [SwitcherItem] = []
    private var layout = SwitcherLayout(ratios: [], screen: .zero)
    private var token = 0
    private var calm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
        acceptsMouseMovedEvents = true
        root.wantsLayer = true
        contentView = root
        glass.autoresizingMask = [.width, .height]
        root.addSubview(glass)
        canvas.wantsLayer = true
        canvas.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]   // stays centered while shrinking
        canvas.panel = self
        root.addSubview(canvas)
        plate.backgroundColor = NSColor.white.withAlphaComponent(0.28).cgColor
        plate.cornerCurve = .continuous
        canvas.layer?.addSublayer(plate)
        caption.font = .systemFont(ofSize: 14, weight: .semibold)
        caption.textColor = .white
        caption.alignment = .center
        caption.lineBreakMode = .byTruncatingMiddle
        caption.wantsLayer = true
        let shade = NSShadow(); shade.shadowColor = .black.withAlphaComponent(0.8); shade.shadowBlurRadius = 5
        caption.shadow = shade   // readable over bright content too
        canvas.addSubview(caption)
    }

    /// Rebuilds the bar. If it was already visible (a window was closed), the remaining pictures glide into place.
    func fill(_ new: [SwitcherItem], selected: Int, on screen: NSScreen, images: [CGWindowID: CGImage]) {
        let before = isVisible ? Dictionary(uniqueKeysWithValues: zip(items.map(\.key), layout.cards)) : [:], oldSize = layout.size
        items = new
        layout = SwitcherLayout(ratios: new.map(\.ratio), screen: screen.frame.size)
        let f = CGRect(x: (screen.frame.midX - layout.size.width / 2).rounded(), y: (screen.frame.midY - layout.size.height / 2).rounded(),
                       width: layout.size.width, height: layout.size.height)
        let dx = (layout.size.width - oldSize.width) / 2, dy = (layout.size.height - oldSize.height) / 2   // both bars are centered: convert old positions to the new one
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let plateAt = plate.position
        caption.frame = caption.frame.offsetBy(dx: dx, dy: dy)
        cards.values.forEach { $0.removeFromSuperlayer() }
        cards = [:]
        for (item, r) in zip(new, layout.cards) {
            let l = card(item, r, screen.backingScaleFactor, image: item.win.flatMap { images[$0.id] })
            canvas.layer?.addSublayer(l)
            cards[item.key] = l
            if let o = before[item.key], !calm {
                l.spring("position", from: NSValue(point: CGPoint(x: o.midX + dx, y: o.midY + dy)), to: NSValue(point: CGPoint(x: r.midX, y: r.midY)))
            }
        }
        CATransaction.commit()
        let grow = !before.isEmpty && !calm
        if grow {
            NSAnimationContext.runAnimationGroup({ c in
                c.duration = 0.32
                c.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
                animator().setFrame(f, display: true)
            }, completionHandler: { MainActor.assumeIsolated { self.invalidateShadow() } })
        } else {
            setFrame(f, display: true)
            glass.frame = root.bounds
        }
        canvas.frame = CGRect(x: (root.bounds.width - f.width) / 2, y: (root.bounds.height - f.height) / 2, width: f.width, height: f.height)
        select(selected, animated: grow, from: CGPoint(x: plateAt.x + dx, y: plateAt.y + dy))
    }

    private func card(_ item: SwitcherItem, _ r: CGRect, _ scale: CGFloat, image: CGImage?) -> CALayer {
        let l = CALayer(), pic = CALayer(), icon = CALayer()
        l.frame = r
        // 128 pixels next to a picture, 256 where the icon fills the card
        icon.contents = item.app.icon?.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: NSAffineTransform(transform: AffineTransform(scale: item.win == nil ? 8 : 4))])
        icon.contentsGravity = .resizeAspect
        icon.contentsScale = scale
        guard item.win != nil else {
            icon.frame = l.bounds
            l.addSublayer(icon)
            return l
        }
        pic.name = "pic"
        pic.frame = l.bounds
        pic.contents = image
        pic.contentsGravity = .resizeAspect
        pic.contentsScale = scale
        pic.cornerRadius = SwitcherLayout.corner; pic.cornerCurve = .continuous
        pic.masksToBounds = true
        pic.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        pic.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        pic.borderWidth = 0.5
        let s = min(34, (r.height * 0.4).rounded()), m = min(7, (r.height * 0.08).rounded())
        icon.frame = CGRect(x: m, y: r.height - s - m, width: s, height: s)
        icon.shadowOpacity = 0.45; icon.shadowRadius = 4; icon.shadowOffset = CGSize(width: 0, height: 1)
        icon.shouldRasterize = true; icon.rasterizationScale = scale   // blur each shadow once, not on every frame of the opening
        l.addSublayer(pic)
        l.addSublayer(icon)
        return l
    }

    func setImage(_ img: CGImage, for id: CGWindowID) {
        guard let pic = cards[Int(id)]?.sublayers?.first(where: { $0.name == "pic" }) else { return }
        CATransaction.begin(); CATransaction.setAnimationDuration(isVisible ? 0.18 : 0)
        pic.contents = img
        CATransaction.commit()
    }

    func select(_ i: Int, animated: Bool, from: CGPoint? = nil) {
        guard items.indices.contains(i) else { return }
        let item = items[i], r = layout.cards[i], p = SwitcherLayout.plate
        let corner = (item.win == nil ? r.width * 0.225 : SwitcherLayout.corner) + p
        let size = NSValue(size: CGSize(width: r.width + 2 * p, height: r.height + 2 * p)), at = NSValue(point: CGPoint(x: r.midX, y: r.midY))
        let old = caption.frame
        caption.stringValue = item.title
        let w = min(ceil(caption.intrinsicContentSize.width) + 4, layout.size.width - 2 * SwitcherLayout.pad)
        let x = min(max(r.midX - w / 2, SwitcherLayout.pad), layout.size.width - SwitcherLayout.pad - w)
        caption.frame = CGRect(x: x.rounded(), y: layout.labelY[i], width: w, height: SwitcherLayout.label)
        let was = (at: from ?? plate.position, size: plate.bounds.size, corner: plate.cornerRadius)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        plate.setValue(size, forKeyPath: "bounds.size"); plate.setValue(at, forKeyPath: "position"); plate.cornerRadius = corner
        CATransaction.commit()
        if animated, !calm {
            plate.glide("position", from: NSValue(point: CGPoint(x: was.at.x - r.midX, y: was.at.y - r.midY)), to: NSValue(point: .zero))
            plate.glide("bounds.size", from: NSValue(size: CGSize(width: was.size.width - r.width - 2 * p, height: was.size.height - r.height - 2 * p)), to: NSValue(size: .zero))
            plate.glide("cornerRadius", from: was.corner - corner, to: CGFloat(0))
            caption.layer?.glide("position", from: NSValue(point: CGPoint(x: old.midX - caption.frame.midX, y: old.midY - caption.frame.midY)), to: NSValue(point: .zero))   // the title travels with the plate
        } else {
            plate.removeAllAnimations(); caption.layer?.removeAllAnimations()
        }
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: item.title, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func appear() {
        token += 1
        alphaValue = 1   // at full strength at once, like Apple's bar: a fade would only delay it
        root.layer?.removeAnimation(forKey: "opacity"); root.layer?.opacity = 1; hasShadow = true   // as vanish() left them
        orderFrontRegardless()
        displayIfNeeded()
        glass.dropFringe()
        invalidateShadow()
        guard let l = root.layer, !calm else { return }
        let dx = (0.5 - l.anchorPoint.x) * l.bounds.width, dy = (0.5 - l.anchorPoint.y) * l.bounds.height   // around the center, wherever the anchor is
        var m = CATransform3DMakeTranslation(dx, dy, 0)
        m = CATransform3DScale(m, 0.95, 0.95, 1)
        m = CATransform3DTranslate(m, -dx, -dy, 0)
        l.spring("transform", from: NSValue(caTransform3D: m), to: NSValue(caTransform3D: CATransform3DIdentity), stiffness: 440, damping: 42)   // no overshoot: the window has no margin for it
    }

    /// Fades the layer, not the window: a window fade waits for the main thread, and raising the chosen window keeps that busy
    /// for 20 ms, or a second if the app hangs. The window's shadow can't fade along, so it goes first.
    func vanish() {
        token += 1
        let t = token
        hasShadow = false
        root.layer?.fade(to: 0, 0.12)
        CATransaction.flush()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { MainActor.assumeIsolated { if self.token == t { self.orderOut(nil) } } }
    }

    fileprivate func index(at p: CGPoint) -> Int? { layout.cards.firstIndex { $0.insetBy(dx: -SwitcherLayout.gap / 2, dy: -SwitcherLayout.plate).contains(p) } }
}

private extension CALayer {
    /// Adds a spring on top of those still running, for a value that was already set. Quick steps flow into each other that way:
    /// replacing the spring would stop the motion at every step.
    func glide(_ key: String, from: Any, to zero: Any) {
        let a = CASpringAnimation(keyPath: key)
        a.isAdditive = true
        a.fromValue = from; a.toValue = zero
        a.stiffness = 380; a.damping = 30; a.duration = a.settlingDuration
        add(a, forKey: nil)
    }
}

private final class SwitcherCanvas: FlippedView {
    weak var panel: SwitcherPanel?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func hitTest(_ p: NSPoint) -> NSView? { frame.contains(p) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with e: NSEvent) { panel?.index(at: convert(e.locationInWindow, from: nil)).map { panel?.onPoint?($0) } }
    override func mouseUp(with e: NSEvent) { panel?.index(at: convert(e.locationInWindow, from: nil)).map { panel?.onPick?($0) } }
}
