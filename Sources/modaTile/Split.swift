import Foundation
import ModaAppCore

struct Split: Equatable, Sendable {
    let tile: Tile
    let first: CGRect
    let second: CGRect

    // 保留两窗的外边缘，空间不足时才改变排列方向。
    static func plan(tile: Tile, area: CGRect, gap: CGFloat, first: CGSize, second: CGSize) -> Split? {
        guard tile.pair != nil else { return nil }
        if let split = fit(tile, in: area, gap: gap, first: first, second: second) { return split }
        let fallback: Tile = tile.stacked ? (tile == .top ? .left : .right) : (tile.rightAligned ? .bottom : .top)
        return fit(fallback, in: area, gap: gap, first: first, second: second)
    }

    private static func fit(_ tile: Tile, in area: CGRect, gap: CGFloat, first: CGSize, second: CGSize) -> Split? {
        guard let pair = tile.pair else { return nil }
        var a = tile.frame(in: area, gap: gap)
        var b = pair.frame(in: area, gap: gap)
        if tile.stacked {
            guard max(first.width, second.width) <= a.width,
                  first.height + second.height <= a.height + b.height else { return nil }
            let delta = max(first.height - a.height, min(0, b.height - second.height))
            a.size.height += delta
            b.size.height -= delta
            if tile.bottomAligned { a.origin.y -= delta } else { b.origin.y += delta }
        } else {
            guard max(first.height, second.height) <= a.height,
                  first.width + second.width <= a.width + b.width else { return nil }
            let delta = max(first.width - a.width, min(0, b.width - second.width))
            a.size.width += delta
            b.size.width -= delta
            if tile.rightAligned { a.origin.x -= delta } else { b.origin.x += delta }
        }
        guard a.width > 0, a.height > 0, b.width > 0, b.height > 0 else { return nil }
        return Split(tile: tile, first: a, second: b)
    }

    func accepts(_ a: CGRect, _ b: CGRect, in area: CGRect, gap: CGFloat) -> Bool {
        let safe = Tile.fill.frame(in: area, gap: gap)
        return safe.contains(a) && safe.contains(b) && tile.preservesGap(between: a, and: b, gap: gap)
    }
}

struct Adjustment: Error, Sendable {
    let first: Snapshot
    let second: Snapshot
    let display: Display
    let gap: CGFloat
    let split: Split

    var title: String {
        let change = first.frame.size
        if split.tile.stacked && change.width < split.first.width {
            return tr("左右空间不足，改为上下排列？", "Too narrow. Stack the windows instead?")
        }
        let delta = Int((split.tile.stacked ? change.height - split.first.height : change.width - split.first.width).rounded())
        if delta > 0 {
            return tr("让上一扇窗口腾出 \(delta) 点？", "Shrink the previous window by \(delta) pt?")
        }
        return tr("按预览调整两个窗口？", "Fit both windows as shown?")
    }
}
