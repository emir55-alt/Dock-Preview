import AppKit
import SwiftUI
import QuartzCore

class FlippedView: NSView { override var isFlipped: Bool { true } }

/// One window in the preview: app icon and title on top, its state on the right (the close button on hover), the image below.
final class TileView: FlippedView {
    let info: WinInfo
    var onClick: (() -> Void)?
    var onClose: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    private let thumb = CALayer()
    private let card: CGSize    // image area at rest, fills the whole tile so the margins match everywhere
    private let image: CGSize   // the window image in it, smaller than the area for very small or flat windows
    private let placeholder = CALayer()   // app icon until the image is there
    private let title: NSTextField
    private let slot = NSImageView()
    private var hovered = false
    var isHovered: Bool { hovered }
    private(set) var closing = false
    private var overClose = false

    init(info: WinInfo, appName: String, appIcon: NSImage?, frame: CGRect, image: CGSize) {
        self.info = info; self.image = image
        card = CGSize(width: frame.width, height: frame.height - Layout.headerH)
        title = NSTextField(labelWithString: info.title.isEmpty ? appName : info.title)
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        let scale = NSScreen.main?.backingScaleFactor ?? 2

        let icon = NSImageView(frame: NSRect(x: 0, y: 4, width: 16, height: 16))
        icon.image = appIcon
        addSubview(icon)
        title.font = .systemFont(ofSize: 12, weight: .medium)
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail
        title.frame = NSRect(x: 21, y: 4, width: frame.width - 21 - 20, height: 16)
        addSubview(title)
        slot.frame = NSRect(x: frame.width - 17, y: 3, width: 18, height: 18)
        slot.imageScaling = .scaleNone
        slot.contentTintColor = .secondaryLabelColor
        addSubview(slot)
        updateSlot()

        thumb.frame = CGRect(x: 0, y: Layout.headerH, width: card.width, height: card.height)
        thumb.cornerRadius = Layout.radius - Layout.pad; thumb.cornerCurve = .continuous
        thumb.masksToBounds = true
        thumb.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
        thumb.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        thumb.borderWidth = 0.5
        let small = image.width < card.width - 1 || image.height < card.height - 1
        thumb.contentsGravity = small ? .resizeAspect : .resizeAspectFill
        thumb.contentsScale = scale
        layer?.addSublayer(thumb)
        let side = (min(image.width, image.height) * 0.5).rounded()
        placeholder.frame = CGRect(x: ((card.width - side) / 2).rounded(), y: ((card.height - side) / 2).rounded(), width: side, height: side)
        placeholder.contents = appIcon?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        placeholder.contentsGravity = .resizeAspect
        placeholder.contentsScale = scale
        placeholder.opacity = 0.5
        placeholder.autoresizingMask = [.layerMinXMargin, .layerMaxXMargin, .layerMinYMargin, .layerMaxYMargin]   // stays centered while growing
        thumb.addSublayer(placeholder)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title.stringValue)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }

    /// Where the image is on screen (start of the big preview).
    var thumbOnScreen: CGRect { window?.convertToScreen(convert(thumb.frame.insetBy(dx: (card.width - image.width) / 2, dy: (card.height - image.height) / 2), to: nil)) ?? .zero }

    var request: ThumbRequest {
        let sc = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        return ThumbRequest(id: info.id, pixelWidth: Int(image.width * sc), pixelHeight: Int(image.height * sc))
    }

    func setImage(_ img: CGImage, animated: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.18 : 0)
        if !animated { CATransaction.setDisableActions(true) }
        thumb.contents = img
        placeholder.isHidden = true
        CATransaction.commit()
    }

    /// Top right: at rest the state (minimized, fullscreen, other Space), on hover the close button.
    private func updateSlot() {
        let name: String? = if hovered { overClose ? "xmark.circle.fill" : "xmark" } else {
            switch info.state {
            case _ where info.fullscreen: "arrow.up.left.and.arrow.down.right"
            case .minimized: "minus"
            case .otherSpace: "arrow.right"
            case .visible: nil
            }
        }
        let cfg = NSImage.SymbolConfiguration(pointSize: overClose ? 15 : 10, weight: .semibold)
        slot.image = name.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) }
        slot.contentTintColor = overClose ? .labelColor : .secondaryLabelColor
        title.frame.size.width = bounds.width - 21 - (name == nil ? 0 : 20)   // without a symbol the title gets the room
    }

    func setHover(_ on: Bool) {
        guard on != hovered else { return }
        hovered = on
        if !on { overClose = false }
        updateSlot()
        if !closing { grow(on ? 3 : 0) }
        onHover?(on)
    }
    /// Grows the image by `d` pt on every side. Corner = panel corner minus gap, so both corners keep the same center.
    private func grow(_ d: CGFloat) {
        thumb.spring("bounds.size", to: NSValue(size: CGSize(width: card.width + 2 * d, height: card.height + 2 * d)), stiffness: 420, damping: 24)
        thumb.spring("cornerRadius", to: Layout.radius - (Layout.pad - d), stiffness: 420, damping: 24)
    }

    /// Immediate feedback while the app is still closing the window.
    func vanish() {
        closing = true
        thumb.spring("transform.scale", to: 0.7, stiffness: 420, damping: 24)
        thumb.fade(to: 0, 0.16)
    }

    // The first click counts right away and anywhere in the tile, on icon and title too.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { frame.contains(p) ? self : nil }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    private func onCloseButton(_ e: NSEvent) -> Bool {
        let p = convert(e.locationInWindow, from: nil)
        return CGRect(x: bounds.maxX - 24, y: -4, width: 28, height: 28).contains(p)
    }
    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let c = onCloseButton(event)
        if c != overClose { overClose = c; updateSlot() }
    }
    override func mouseDown(with event: NSEvent) { if !onCloseButton(event) { grow(-2) } }
    override func mouseUp(with event: NSEvent) {
        guard !closing else { return }
        grow(hovered ? 3 : 0)
        guard bounds.insetBy(dx: -4, dy: -4).contains(convert(event.locationInWindow, from: nil)) else { return }
        if onCloseButton(event) { onClose?() } else { onClick?() }
    }
    override func otherMouseUp(with event: NSEvent) { if event.buttonNumber == 2, bounds.contains(convert(event.locationInWindow, from: nil)) { onClose?() } }   // middle click, as on Windows
}

/// Root of the panel's view: tells the controller about the mouse in the panel.
final class PanelRoot: NSView {
    var onMouse: (() -> Void)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onMouse?() }
    override func mouseMoved(with event: NSEvent) { onMouse?() }
    override func mouseExited(with event: NSEvent) { onMouse?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class PreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    let root = PanelRoot()
    private let glass = NSHostingView(rootView: PanelGlass(shape: Bubble(edge: .minY, tip: 0)))
    private let content = FlippedView()
    private(set) var tiles: [TileView] = []
    private var edge: NSRectEdge = .minY   // side with the Dock
    private var icon: CGFloat = 0          // center of the Dock icon along that side, screen points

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
        glass.sizingOptions = []   // the window dictates the size
        glass.autoresizingMask = [.width, .height]
        glass.frame = root.bounds
        root.addSubview(glass)
        root.addSubview(content)
    }

    /// Tip of the arrow in the window, y up. Stops before the rounded corners.
    var tip: CGPoint {
        let end = Layout.radius + Bubble.half + 1
        func along(_ from: CGFloat, _ length: CGFloat) -> CGFloat {
            // The window sits on whole points: while the panel is centered, keep the arrow exactly in the middle, or it jitters and every frame redraws the glass.
            if abs(icon - from - length / 2) < 0.51 { return length / 2 }
            return min(max(icon - from, end), max(length - end, end))
        }
        return switch edge {
        case .minX: CGPoint(x: 0, y: along(frame.minY, frame.height))
        case .maxX: CGPoint(x: frame.width, y: along(frame.minY, frame.height))
        default: CGPoint(x: along(frame.minX, frame.width), y: 0)
        }
    }

    /// Points the arrow at the icon. Runs on every move of Dock or panel, redraws only on a visible change.
    func point(at icon: CGFloat) {
        self.icon = icon
        let new = Bubble(edge: edge, tip: edge == .minY ? tip.x : frame.height - tip.y), old = glass.rootView.shape
        guard new.edge != old.edge || abs(new.tip - old.tip) > 0.25 else { return }
        glass.rootView = PanelGlass(shape: new)
        invalidateShadow()
    }
    /// `dynamic` is mandatory: `animator()` returns a proxy, and a direct Swift call on it would read the wrong memory (crash).
    @objc dynamic override func setFrame(_ f: NSRect, display: Bool) {
        super.setFrame(f, display: display)
        let a = Layout.arrow, b = root.bounds   // tiles go beside the arrow
        content.frame = switch edge {
        case .minX: CGRect(x: a, y: 0, width: b.width - a, height: b.height)
        case .maxX: CGRect(x: 0, y: 0, width: b.width - a, height: b.height)
        default: CGRect(x: 0, y: a, width: b.width, height: b.height - a)
        }
        point(at: icon)
    }

    /// When the panel moves under the mouse, AppKit sometimes loses mouseExited: work out the tile under the mouse ourselves.
    func syncHover(_ mouse: CGPoint) {
        let p = convertPoint(fromScreen: mouse), under = tiles.first { $0.bounds.contains($0.convert(p, from: nil)) }
        for t in tiles where t !== under { t.setHover(false) }
        under?.setHover(true)
    }

    /// Sets new tiles and the panel frame (arrow on side `edge`, `icon` = center of the Dock icon). `animated`: panel and remaining tiles glide to their new places.
    func show(_ new: [TileView], frame f: CGRect, edge: NSRectEdge, icon: CGFloat, animated: Bool) {
        self.edge = edge; self.icon = icon
        let old = Dictionary(tiles.map { ($0.info.id, $0.frame.origin) }, uniquingKeysWith: { a, _ in a })
        tiles.forEach { $0.removeFromSuperview() }
        tiles = new
        new.forEach(content.addSubview)
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            setFrame(f, display: true)
            invalidateShadow()
            return
        }
        for t in new {
            guard let o = old[t.info.id] else { continue }
            let a = CABasicAnimation(keyPath: "position")
            a.isAdditive = true
            a.fromValue = NSValue(point: CGPoint(x: o.x - t.frame.minX, y: o.y - t.frame.minY))
            a.toValue = NSValue(point: .zero)
            a.duration = 0.28
            a.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
            t.layer?.add(a, forKey: "slide")
        }
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.28
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
            animator().setFrame(f, display: true)
        }, completionHandler: { MainActor.assumeIsolated { self.invalidateShadow() } })
    }
}
