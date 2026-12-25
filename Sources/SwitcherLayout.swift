import CoreGraphics

/// Sizes of the ⌘Tab bar, measured from Apple's own (macOS 27.2). A pure function, checked by test.sh.
nonisolated struct SwitcherLayout {
    static let pad: CGFloat = 36      // from the edge of the bar to the picture
    static let plate: CGFloat = 8     // how far the selection plate reaches past the picture
    static let gap: CGFloat = 26
    static let corner: CGFloat = 14   // picture; plate = corner + plate, bar = corner + pad (same center)
    static let label: CGFloat = 20
    static let below: CGFloat = 46    // below the last row: plate, title, air
    static let rowGap: CGFloat = 52

    let cards: [CGRect]    // inside the bar, y down
    let labelY: [CGFloat]  // top edge of the title for each card
    let size: CGSize

    /// `ratios`: width by height of each window, nil = app without a window (icon).
    init(ratios: [CGFloat?], screen: CGSize) {
        let maxW = screen.width * 0.9 - 2 * Self.pad, maxH = screen.height * 0.86
        func width(_ r: CGFloat?, _ h: CGFloat) -> CGFloat { r.map { (min(max($0, 0.6), 1.8) * h).rounded() } ?? min(h, 104) }
        func wrap(_ h: CGFloat) -> [Range<Int>] {
            var rows: [Range<Int>] = [], start = 0, x: CGFloat = 0
            for i in ratios.indices {
                let w = width(ratios[i], h)
                if i > start, x + w > maxW { rows.append(start..<i); start = i; x = 0 }
                x += w + Self.gap
            }
            return rows + [start..<ratios.count]
        }
        func height(_ rows: Int, _ h: CGFloat) -> CGFloat { Self.pad + CGFloat(rows) * h + CGFloat(rows - 1) * Self.rowGap + Self.below }
        // Shrink first, then wrap, go below 72 pt only at the very end. shortcut: from about 125 windows (1280x800) the bar outgrows the screen, add scrolling then.
        let top = min(max(screen.height * 0.17, 120), 200).rounded()
        var h = stride(from: CGFloat(72), through: 32, by: -4).first { height(wrap($0).count, $0) <= maxH } ?? 32
        search: for allowed in 1...8 {
            for k in stride(from: top, through: allowed == 1 ? 112 : 72, by: -4) where wrap(k).count <= allowed && height(allowed, k) <= maxH {
                h = k; break search
            }
        }
        let rows = wrap(h)
        func rowWidth(_ r: Range<Int>) -> CGFloat { r.reduce(-Self.gap) { $0 + width(ratios[$1], h) + Self.gap } }
        let inner = max(rows.map(rowWidth).max() ?? 0, 160)
        var cards: [CGRect] = [], labels: [CGFloat] = []
        for (n, r) in rows.enumerated() {
            var x = Self.pad + ((inner - rowWidth(r)) / 2).rounded()
            let y = Self.pad + CGFloat(n) * (h + Self.rowGap)
            for i in r {
                let w = width(ratios[i], h), tall = ratios[i] == nil ? w : h
                cards.append(CGRect(x: x, y: y + ((h - tall) / 2).rounded(), width: w, height: tall))
                labels.append(y + h + Self.plate + 3)
                x += w + Self.gap
            }
        }
        self.cards = cards; labelY = labels
        size = CGSize(width: inner + 2 * Self.pad, height: height(rows.count, h))
    }
}
