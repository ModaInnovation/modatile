import AppKit
import ModaAppCore

enum LayoutPreset: String, CaseIterable, Codable, Sendable {
    case halves, wideLeft, wideRight, thirds, stack, quarters, fill

    var tiles: [Tile] {
        switch self {
        case .halves: [.left, .right]
        case .wideLeft: [.wideLeft, .narrowRight]
        case .wideRight: [.narrowLeft, .wideRight]
        case .thirds: [.firstThird, .centerThird, .lastThird]
        case .stack: [.top, .bottom]
        case .quarters: [.topLeft, .topRight, .bottomLeft, .bottomRight]
        case .fill: [.fill]
        }
    }

    var title: String { tiles[0].groupName }
}

enum Tile: Int, CaseIterable, Sendable {
    case left, right, wideLeft, narrowRight, narrowLeft, wideRight
    case firstThird, centerThird, lastThird
    case top, bottom, topLeft, topRight, bottomLeft, bottomRight, fill, center

    static let groups = LayoutPreset.allCases.map(\.tiles)
    var groupName: String {
        switch self {
        case .left, .right: tr("左右", "Halves")
        case .wideLeft, .narrowRight: tr("左宽", "Wide left")
        case .narrowLeft, .wideRight: tr("右宽", "Wide right")
        case .firstThird, .centerThird, .lastThird: tr("三栏", "Thirds")
        case .top, .bottom: tr("上下", "Stack")
        case .fill, .center: name
        default: tr("四角", "Quarters")
        }
    }

    var name: String {
        switch self {
        case .left: tr("左半屏", "Left half")
        case .right: tr("右半屏", "Right half")
        case .wideLeft: tr("左侧 ⅔", "Left ⅔")
        case .narrowRight: tr("右侧 ⅓", "Right ⅓")
        case .narrowLeft: tr("左侧 ⅓", "Left ⅓")
        case .wideRight: tr("右侧 ⅔", "Right ⅔")
        case .firstThird: tr("左栏 ⅓", "First third")
        case .centerThird: tr("中栏 ⅓", "Center third")
        case .lastThird: tr("右栏 ⅓", "Last third")
        case .top: tr("上半屏", "Top half")
        case .bottom: tr("下半屏", "Bottom half")
        case .topLeft: tr("左上角", "Top left")
        case .topRight: tr("右上角", "Top right")
        case .bottomLeft: tr("左下角", "Bottom left")
        case .bottomRight: tr("右下角", "Bottom right")
        case .fill: tr("填满", "Fill")
        case .center: tr("居中", "Center")
        }
    }

    private static let slugTable: [Tile: String] = [
        .left: "left", .right: "right", .wideLeft: "left-two-thirds", .narrowRight: "narrow-right",
        .narrowLeft: "narrow-left", .wideRight: "right-two-thirds", .firstThird: "first-third",
        .centerThird: "center-third", .lastThird: "last-third", .top: "top", .bottom: "bottom",
        .topLeft: "top-left", .topRight: "top-right", .bottomLeft: "bottom-left",
        .bottomRight: "bottom-right", .fill: "fill", .center: "center",
    ]
    private static let slugAliases: [String: Tile] = [
        "left-half": .left, "right-half": .right, "top-half": .top, "bottom-half": .bottom,
        "maximize": .fill, "wide-left": .wideLeft, "first-two-thirds": .wideLeft,
        "wide-right": .wideRight, "last-two-thirds": .wideRight,
        "left-third": .firstThird, "middle-third": .centerThird, "right-third": .lastThird,
    ]
    var slug: String { Self.slugTable[self] ?? "fill" }

    static func fromSlug(_ raw: String) -> Tile? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return slugTable.first(where: { $0.value == key })?.key ?? slugAliases[key]
    }

    var pair: Tile? {
        switch self {
        case .left: .right
        case .right: .left
        case .wideLeft: .narrowRight
        case .narrowRight: .wideLeft
        case .wideRight: .narrowLeft
        case .narrowLeft: .wideRight
        case .top: .bottom
        case .bottom: .top
        default: nil
        }
    }

    func fits(beside occupied: CGRect, in area: CGRect, gap: CGFloat) -> Bool {
        preservesGap(between: frame(in: area, gap: gap), and: occupied, gap: gap)
    }

    var stacked: Bool { self == .top || self == .bottom }

    func preservesGap(between own: CGRect, and other: CGRect, gap: CGFloat) -> Bool {
        if stacked {
            return bottomAligned ? own.minY >= other.maxY + gap : other.minY >= own.maxY + gap
        }
        return rightAligned ? own.minX >= other.maxX + gap : other.minX >= own.maxX + gap
    }

    var rightAligned: Bool {
        switch self {
        case .right, .wideRight, .narrowRight, .lastThird, .topRight, .bottomRight: true
        default: false
        }
    }
    var bottomAligned: Bool { self == .bottom || self == .bottomLeft || self == .bottomRight }

    // 窗口和缩略图共用同一分割点。这里采用左上角原点，间距包含四周留白。
    func frame(in bounds: CGRect, gap: CGFloat) -> CGRect {
        let padding = max(0, min(gap.rounded(), floor(min(bounds.width, bounds.height) / 6)))
        let area = bounds.insetBy(dx: padding, dy: padding)
        if self == .fill { return area }
        if self == .center {
            let width = (area.width * 0.70).rounded()
            let height = (area.height * 0.80).rounded()
            let x = (area.midX - width / 2).rounded()
            let y = (area.midY - height / 2).rounded()
            return CGRect(x: x, y: y, width: width, height: height)
        }
        if self == .firstThird || self == .centerThird || self == .lastThird {
            let available = max(0, area.width - padding * 2)
            let third = max(1, (available / 3).rounded())
            let centerX = area.minX + third + padding
            let lastX = area.maxX - third
            switch self {
            case .firstThird: return CGRect(x: area.minX, y: area.minY, width: third, height: area.height)
            case .centerThird: return CGRect(x: centerX, y: area.minY, width: max(1, lastX - padding - centerX), height: area.height)
            default: return CGRect(x: lastX, y: area.minY, width: third, height: area.height)
            }
        }
        let share: CGFloat
        switch self {
        case .wideLeft, .narrowRight: share = 2.0 / 3
        case .narrowLeft, .wideRight: share = 1.0 / 3
        default: share = 0.5
        }
        let divider = area.minX + ((area.width - padding) * share).rounded()
        let x = rightAligned ? divider + padding : area.minX
        let width = (rightAligned ? area.maxX : divider) - x
        if pair != nil && !stacked { return CGRect(x: x, y: area.minY, width: width, height: area.height) }
        let middle = area.minY + ((area.height - padding) / 2).rounded()
        let y = bottomAligned ? middle + padding : area.minY
        return CGRect(x: stacked ? area.minX : x, y: y, width: stacked ? area.width : width,
                      height: (bottomAligned ? area.maxY : middle) - y)
    }

    func neighbor(_ direction: Direction, portrait: Bool = false) -> Tile {
        switch direction {
        case .up, .down:
            switch self {
            case .top, .bottom: return direction == .up ? .top : .bottom
            case .topLeft, .bottomLeft: return direction == .up ? .topLeft : .bottomLeft
            case .topRight, .bottomRight: return direction == .up ? .topRight : .bottomRight
            case .firstThird, .centerThird, .lastThird: return self
            default: return pair ?? (direction == .up ? .topRight : .bottomRight)
            }
        case .left, .right:
            if self == .topRight && direction == .right { return .fill }
            if self == .bottomRight && direction == .right { return .fill }
            let order = PaletteGeometry(width: 0, portrait: portrait).groups.flatMap { $0 }
            let start: Tile = self == .bottomLeft && direction == .left ? .topLeft : self
            guard let index = order.firstIndex(of: start) else { return order.first ?? self }
            return order[(index + (direction == .right ? 1 : -1) + order.count) % order.count]
        }
    }
}

enum Direction { case left, right, up, down }

struct Display: Equatable {
    let id: CGDirectDisplayID
    let frame: CGRect
    let visible: CGRect
    let primaryTop: CGFloat
    var key = ""
    var model = ""
    var name = ""

    // AX 的原点是主屏左上角，AppKit 的原点是主屏左下角。
    func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
    }

    var workArea: CGRect { flipped(visible) }

    // 显示器重连后系统编号可能变化。两侧都有系统 UUID 时优先比较 UUID，取不到 UUID 时再比较本次会话编号。
    func hasSameIdentity(as other: Display) -> Bool {
        if !key.isEmpty && !other.key.isEmpty { return key == other.key }
        return id == other.id
    }

    func hasSameGeometry(as other: Display) -> Bool {
        frame.matches(other.frame, tolerance: 1) && visible.matches(other.visible, tolerance: 1) &&
            abs(primaryTop - other.primaryTop) <= 1
    }

    static func containing(_ axFrame: CGRect, in displays: [Display]) -> Display? {
        func overlap(_ display: Display) -> CGFloat {
            let intersection = display.flipped(display.frame).intersection(axFrame)
            return intersection.isNull ? 0 : intersection.width * intersection.height
        }
        return displays.filter { overlap($0) > 0 }.max { overlap($0) < overlap($1) }
    }

    // 指针贴住屏幕顶边时 y 恰好等于 maxY，CGRect.contains 不包含这一行。
    func holds(_ pointer: CGPoint) -> Bool { NSMouseInRect(pointer, frame, false) }

    // 原显示器断开后，保留尺寸并放回当前屏幕，避免把窗口恢复到看不见的位置。
    static func reachable(_ axFrame: CGRect, near current: CGRect, in displays: [Display], gap: CGFloat) -> CGRect {
        guard containing(axFrame, in: displays) == nil, let screen = containing(current, in: displays) else { return axFrame }
        return movedFrame(axFrame, from: screen, to: screen, gap: gap)
    }

    struct Metadata: Equatable {
        let key: String
        let model: String
    }

    struct ScreenSnapshot {
        let id: CGDirectDisplayID
        let frame: CGRect
        let visible: CGRect
        let name: String
    }

    @MainActor private static var metadataCache: [CGDirectDisplayID: Metadata] = [:]
    @MainActor private static var isObservingScreenParameters = false

    @MainActor static func invalidateMetadataCache() {
        metadataCache.removeAll()
    }

    @MainActor private static func ensureScreenParametersObserver() {
        guard !isObservingScreenParameters else { return }
        isObservingScreenParameters = true
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: nil
        ) { _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { Display.invalidateMetadataCache() }
            } else {
                Task { @MainActor in Display.invalidateMetadataCache() }
            }
        }
    }

    @MainActor private static func lookupMetadata(for id: CGDirectDisplayID) -> Metadata {
        var key = ""
        if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
            key = CFUUIDCreateString(nil, uuid) as String
        }
        let model = "\(CGDisplayIsBuiltin(id))-\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))"
        return Metadata(key: key, model: model)
    }

    @MainActor static func current(
        screens: [ScreenSnapshot],
        metadataProvider: @MainActor (CGDirectDisplayID) -> Metadata = Display.lookupMetadata
    ) -> [Display] {
        ensureScreenParametersObserver()
        guard let top = screens.first?.frame.maxY else { return [] }
        return screens.map { screen in
            let metadata: Metadata
            if let cached = metadataCache[screen.id] {
                metadata = cached
            } else {
                let resolved = metadataProvider(screen.id)
                metadataCache[screen.id] = resolved
                metadata = resolved
            }
            return Display(
                id: screen.id,
                frame: screen.frame,
                visible: screen.visible,
                primaryTop: top,
                key: metadata.key,
                model: metadata.model,
                name: screen.name
            )
        }
    }

    @MainActor static func current() -> [Display] {
        let snapshots: [ScreenSnapshot] = NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return nil }
            return ScreenSnapshot(
                id: number,
                frame: screen.frame,
                visible: screen.visibleFrame,
                name: screen.localizedName
            )
        }
        return current(screens: snapshots)
    }

    func panelFrame(near point: CGPoint, size: CGSize) -> CGRect {
        let area = visible.insetBy(dx: 6, dy: 6)
        let x = max(area.minX, min(point.x - size.width / 2, area.maxX - size.width))
        var y = point.y - 14 - size.height
        if y < area.minY { y = point.y + 14 }
        y = max(area.minY, min(y, area.maxY - size.height))
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    func dragPanelFrame(size: CGSize) -> CGRect {
        CGRect(x: (visible.midX - size.width / 2).rounded(), y: visible.maxY - size.height,
               width: size.width, height: size.height)
    }

    static func adjacent(to current: Display, in displays: [Display], direction: Int) -> Display? {
        let sorted = displays.sorted {
            if abs($0.frame.minX - $1.frame.minX) > 1 { return $0.frame.minX < $1.frame.minX }
            return $0.frame.minY < $1.frame.minY
        }
        guard sorted.count > 1,
              let index = sorted.firstIndex(where: { $0.hasSameIdentity(as: current) }) else { return nil }
        let next = (index + direction + sorted.count * 2) % sorted.count
        return sorted[next]
    }

    static func movedFrame(_ frame: CGRect, from source: Display, to target: Display, gap: CGFloat) -> CGRect {
        let src = source.workArea
        let dstWork = target.workArea
        let padding = max(0, min(gap.rounded(), floor(min(dstWork.width, dstWork.height) / 6)))
        let dst = dstWork.insetBy(dx: padding, dy: padding)
        guard src.width > 0, src.height > 0, dst.width > 0, dst.height > 0,
              frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.height.isFinite else {
            return dst.integral
        }
        let relX = (frame.minX - src.minX) / src.width
        let relY = (frame.minY - src.minY) / src.height
        let width = min(max(1, (max(0, frame.width) / src.width * dstWork.width).rounded()), dst.width)
        let height = min(max(1, (max(0, frame.height) / src.height * dstWork.height).rounded()), dst.height)
        let x = max(dst.minX, min((dstWork.minX + relX * dstWork.width).rounded(), dst.maxX - width))
        let y = max(dst.minY, min((dstWork.minY + relY * dstWork.height).rounded(), dst.maxY - height))
        return CGRect(x: x, y: y, width: width, height: height).integral
    }
}

extension Collection where Element == Display {
    func containsDisplay(_ display: Display, sameGeometry: Bool = false) -> Bool {
        contains {
            $0.hasSameIdentity(as: display) && (!sameGeometry || $0.hasSameGeometry(as: display))
        }
    }

    func display(matching display: Display, sameGeometry: Bool = false) -> Display? {
        first {
            $0.hasSameIdentity(as: display) && (!sameGeometry || $0.hasSameGeometry(as: display))
        }
    }
}

struct PaletteGeometry {
    enum Style { case keyboard, drag, demo }
    let width: CGFloat
    var portrait = false
    var style: Style = .keyboard
    var presets = LayoutPreset.allCases
    var boardCount = 0
    var groups: [[Tile]] {
        var groups = presets.map(\.tiles)
        if portrait, let index = groups.firstIndex(where: { $0.contains(.top) }) {
            groups.insert(groups.remove(at: index), at: 0)
        }
        return groups
    }
    var size: CGSize {
        let height: CGFloat = switch style {
        case .keyboard: 106
        case .drag: 96
        case .demo: 64
        }
        return CGSize(width: width, height: height + CGFloat(rows - 1) * metrics.pitch)
    }

    // spacing 是组与组的间隔，要明显大于组内小格的间隔，才看得出哪几格是一组。
    // pitch 是换行后的行距，minimum 是每组连同间隔的最小宽度，放不下就换行。
    private var metrics: (margin: CGFloat, spacing: CGFloat, height: CGFloat, pitch: CGFloat, minimum: CGFloat) {
        switch style {
        case .keyboard: (12, 12, 60, 0, 76)
        case .drag: (12, 16, 54, 80, 88)
        case .demo: (8, 12, 34, 60, 56)
        }
    }
    var spacing: CGFloat { metrics.spacing }

    static func idealWidth(style: Style, count: Int) -> CGFloat {
        style == .demo ? 16 + 65 * CGFloat(count) : 24 + 104 * CGFloat(count)
    }

    func templateFrame(_ index: Int) -> CGRect {
        if style != .keyboard { return group(presets.count + index) }
        return CGRect(x: 18, y: 105, width: 146, height: 68)
    }

    var itemCount: Int { presets.count + (style == .keyboard ? 0 : boardCount) }

    private var columns: Int {
        if style == .keyboard { return max(1, itemCount) }
        return max(1, min(itemCount, Int((width - metrics.margin * 2) / metrics.minimum)))
    }

    var rows: Int { max(1, (itemCount + columns - 1) / columns) }

    func group(_ index: Int) -> CGRect {
        let (margin, spacing, height, pitch, _) = metrics
        let step = (width - margin * 2) / CGFloat(columns)
        let row = index / columns
        let entries = min(columns, itemCount - row * columns)
        let start = (width - CGFloat(entries) * step) / 2
        let y = margin + CGFloat(row) * pitch
        return CGRect(x: start + CGFloat(index % columns) * step + spacing / 2, y: y,
                      width: step - spacing, height: height).integral
    }
    func hit(_ point: CGPoint) -> Tile? {
        for (index, tiles) in groups.enumerated() {
            let area = group(index)
            guard area.contains(point) else { continue }
            return tiles.first { $0.frame(in: area, gap: 3).insetBy(dx: -2, dy: -2).contains(point) }
        }
        return nil
    }
}

extension CGRect {
    func overlaps(_ other: CGRect) -> Bool {
        let shared = intersection(other)
        return !shared.isNull && shared.width > 0 && shared.height > 0
    }

    func matches(_ other: CGRect, tolerance: CGFloat = 1) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance &&
            abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}

extension CGSize {
    func matches(_ other: CGSize, tolerance: CGFloat = 1) -> Bool {
        abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }

    // 终端按字符取整会略小于目标。只有比目标更大才说明碰到了窗口的最小尺寸。
    func exceeds(_ target: CGSize) -> Bool { width > target.width + 3 || height > target.height + 3 }
}

extension CGPoint {
    func matches(_ other: CGPoint, tolerance: CGFloat = 1) -> Bool {
        abs(x - other.x) <= tolerance && abs(y - other.y) <= tolerance
    }
}

struct DragOrigin {
    let frame: CGRect
    let point: CGPoint

    var onTitleBar: Bool { frame.contains(point) && point.y - frame.minY < 90 }

    var inLeftSidebar: Bool {
        frame.contains(point) && point.x - frame.minX < min(140, frame.width * 0.2)
    }

    // 只在窗口随指针平移后触发，以排除文字选择、拉伸边缘和拖动标签页。
    func moved(to current: CGRect, pointer: CGPoint) -> Bool {
        let dx = current.minX - frame.minX, dy = current.minY - frame.minY
        guard onTitleBar, hypot(dx, dy) >= 2, abs(frame.width - current.width) <= 1,
              abs(frame.height - current.height) <= 1 else { return false }
        let travel = CGPoint(x: pointer.x - point.x, y: pointer.y - point.y)
        return hypot(travel.x, travel.y) >= 3 && dx * travel.x + dy * travel.y > 0
    }
}
