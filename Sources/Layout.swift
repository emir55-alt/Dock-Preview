import CoreGraphics

/// Sizes of all tiles, in proportion to the screen and the number of windows. A pure function, checked by test.sh.
/// All images in one preview share a height, the width follows the window's aspect ratio (as on Windows).
nonisolated struct Layout {
    static let pad: CGFloat = 12        // margin of the panel and gap between the tiles
    static let headerH: CGFloat = 24    // icon, title, close
    static let radius: CGFloat = 22     // the panel; images get radius - pad (same center)
    static let arrow: CGFloat = 9       // arrow to the Dock icon, sticks out of the panel (not in `size`)
    static let minTileW: CGFloat = 124  // any narrower and nothing is left of the title

    let images: [CGSize]
    let tiles: [CGRect]   // in the panel, y down
    let size: CGSize

    init(windows: [CGSize], screen: CGSize) {
        let n = CGFloat(max(windows.count, 1)), limit = screen.width - 40, comfy = screen.width * 0.72
        func image(_ s: CGSize, _ h: CGFloat) -> CGSize {
            let k = min(h / s.height, h * 1.9 / s.width, 1)   // very wide windows get flatter, small ones are never blown up
            return CGSize(width: max(1, (s.width * k).rounded()), height: max(1, (s.height * k).rounded()))
        }
        func rowW(_ s: ArraySlice<CGSize>, _ h: CGFloat) -> CGFloat {
            s.reduce(Self.pad) { $0 + max(Self.minTileW, image($1, h).width) + Self.pad }
        }
        // One window: about a sixth of the screen height. A bit smaller with each further one, down to a floor.
        var h = min(max(screen.height * 0.165, 130), 230) * CGFloat(pow(Double(n), -0.15))
        let one = rowW(windows[...], h)
        if one > comfy { h = max(100, h * comfy / one) }
        // A portrait window would be narrower than its title needs: rather make everything a bit taller than leave empty margins.
        let slim = windows.map { image($0, h).width }.min() ?? Self.minTileW
        if slim < Self.minTileW {
            let taller = h * min(Self.minTileW / slim, 1.5)
            if rowW(windows[...], taller) <= max(comfy, rowW(windows[...], h)) { h = taller }
        }
        // If it still doesn't fit, wrap into equally full rows.
        var per = max(windows.count, 1)
        func rows() -> [ArraySlice<CGSize>] {
            stride(from: 0, to: windows.count, by: per).map { windows[$0..<min($0 + per, windows.count)] }
        }
        while per > 1, rows().contains(where: { rowW($0, h) > limit }) { per -= 1 }
        per = Int((Double(windows.count) / Double(max(rows().count, 1))).rounded(.up))

        images = windows.map { image($0, h) }
        let imageH = images.map(\.height).max() ?? 0
        let tileH = Self.headerH + imageH
        let lines = rows()
        let width = max(lines.map { rowW($0, h) }.max() ?? 0, Self.minTileW + 2 * Self.pad)
        var out: [CGRect] = []
        for (r, line) in lines.enumerated() {
            var x = ((width - rowW(line, h)) / 2).rounded() + Self.pad
            for s in line {
                let w = max(Self.minTileW, image(s, h).width)
                out.append(CGRect(x: x, y: Self.pad / 2 + CGFloat(r) * (tileH + Self.pad), width: w, height: tileH))
                x += w + Self.pad
            }
        }
        tiles = out
        size = CGSize(width: width, height: (out.last?.maxY ?? 0) + Self.pad)
    }
}
