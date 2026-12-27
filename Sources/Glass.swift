import SwiftUI

/// Outline of the panel with its arrow to the Dock icon, one single piece of glass. `NSGlassEffectView` only does rectangles, SwiftUI any shape.
nonisolated struct Bubble: Shape {
    static let half: CGFloat = 17   // half the arrow's width, including where it flows into the edge
    var edge: NSRectEdge            // side with the arrow
    var tip: CGFloat                // center of the arrow along that side, y down

    func path(in r: CGRect) -> Path {
        let h = Layout.arrow, w = Self.half
        let (body, turn): (CGRect, CGAffineTransform) = switch edge {
        case .minX: (CGRect(x: h, y: 0, width: r.width - h, height: r.height), CGAffineTransform(translationX: h, y: tip).rotated(by: .pi / 2))
        case .maxX: (CGRect(x: 0, y: 0, width: r.width - h, height: r.height), CGAffineTransform(translationX: r.width - h, y: tip).rotated(by: -.pi / 2))
        default: (CGRect(x: 0, y: 0, width: r.width, height: r.height - h), CGAffineTransform(translationX: tip, y: r.height - h))
        }
        var a = Path()   // tip down, edge at y = 0; overlaps the panel by 1 pt
        a.move(to: CGPoint(x: -w, y: -1))
        a.addLine(to: CGPoint(x: -w, y: 0))
        a.addCurve(to: CGPoint(x: -4, y: h - 2), control1: CGPoint(x: -w * 0.55, y: 0), control2: CGPoint(x: -7, y: h - 4.6))
        a.addCurve(to: CGPoint(x: 4, y: h - 2), control1: CGPoint(x: -1.8, y: h + 0.6), control2: CGPoint(x: 1.8, y: h + 0.6))
        a.addCurve(to: CGPoint(x: w, y: 0), control1: CGPoint(x: 7, y: h - 4.6), control2: CGPoint(x: w * 0.55, y: 0))
        a.addLine(to: CGPoint(x: w, y: -1))
        a.closeSubpath()
        return Path(roundedRect: body, cornerRadius: Layout.radius, style: .continuous).union(a.applying(turn))
    }
}

struct PanelGlass: View {
    var shape: Bubble
    // macOS treats pure glass as transparent: clicks on the close button, title and margins went to the window behind. 1% black catches them.
    var body: some View { shape.fill(.black.opacity(0.01)).glassEffect(.regular, in: shape) }
}
