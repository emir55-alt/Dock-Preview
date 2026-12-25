#!/bin/zsh
# Checks Sources/Layout.swift and Sources/SwitcherLayout.swift without a screen: nothing overlaps, nothing sticks out, pictures keep their shape.
set -euo pipefail
cd "${0:A:h}"; tmp=$(mktemp -d); trap 'rm -r "$tmp"' EXIT
cat > "$tmp/main.swift" <<'S'
import CoreGraphics
let wide = CGSize(width: 1512, height: 949), tall = CGSize(width: 756, height: 900), strip = CGSize(width: 1500, height: 200), tiny = CGSize(width: 110, height: 70)
for screen in [CGSize(width: 1512, height: 982), CGSize(width: 1280, height: 800), CGSize(width: 3440, height: 1440)] {
    for kind in [[wide], [tall], [strip], [tiny], [wide, tall, strip, tiny]] {
        for n in 1...12 {
            let wins = (0..<n).map { kind[$0 % kind.count] }, l = Layout(windows: wins, screen: screen), all = CGRect(origin: .zero, size: l.size)
            precondition(l.tiles.count == n && l.size.width <= screen.width - 40 && l.size.height < screen.height * 0.6, "panel too big: \(n) \(l.size)")
            for i in 0..<n {
                precondition(all.contains(l.tiles[i]) && l.images[i].width <= l.tiles[i].width, "sticks out: \(n) \(i)")
                precondition(abs(l.images[i].width / l.images[i].height - wins[i].width / wins[i].height) < 0.2, "distorted \(n) \(i) \(l.images[i])")
                if kind.count == 1, wins[i].height > 200 { precondition(l.tiles[i].width - l.images[i].width <= 1, "empty edge: \(n) \(l.images[i]) \(l.tiles[i])") }
                for j in 0..<i { precondition(!l.tiles[i].intersects(l.tiles[j]), "overlaps: \(n) \(i) \(j)") }
            }
        }
    }
    print(screen, (1...12).map { n in let l = Layout(windows: Array(repeating: wide, count: n), screen: screen); return "\(n): picture \(Int(l.images[0].width))x\(Int(l.images[0].height)) panel \(Int(l.size.width))x\(Int(l.size.height))" }.joined(separator: "\n  "), separator: "\n  ")
}
// ⌘Tab bar
for screen in [CGSize(width: 1512, height: 982), CGSize(width: 1280, height: 800), CGSize(width: 3440, height: 1440)] {
    for kind: [CGFloat?] in [[1.6], [0.8], [7.5], [nil], [1.6, 0.8, nil, 7.5]] {
        for n in 1...80 {
            let l = SwitcherLayout(ratios: (0..<n).map { kind[$0 % kind.count] }, screen: screen), all = CGRect(origin: .zero, size: l.size)
            precondition(l.cards.count == n && l.size.width <= screen.width * 0.9 + 1 && l.size.height <= screen.height * 0.9, "bar too big: \(screen) \(n) \(l.size)")
            for i in 0..<n {
                precondition(all.contains(l.cards[i].insetBy(dx: -8, dy: -8)) && l.labelY[i] + SwitcherLayout.label < l.size.height, "sticks out: \(n) \(i)")
                for j in 0..<i { precondition(!l.cards[i].insetBy(dx: -8, dy: -8).intersects(l.cards[j]), "overlaps: \(n) \(i) \(j)") }
            }
        }
    }
    print("⌘Tab", screen, [1, 5, 12, 30, 80].map { n in let l = SwitcherLayout(ratios: Array(repeating: 1.6, count: n), screen: screen); return "\(n): picture \(Int(l.cards[0].width))x\(Int(l.cards[0].height)) bar \(Int(l.size.width))x\(Int(l.size.height))" }.joined(separator: "\n  "), separator: "\n  ")
}
print("ok")
S
swiftc Sources/Layout.swift Sources/SwitcherLayout.swift "$tmp/main.swift" -o "$tmp/t"; "$tmp/t"
