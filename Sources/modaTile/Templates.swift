import AppKit
import ModaAppCore

enum PartitionAxis: String, Codable, Sendable {
    case columns, rows

    func length(_ rect: CGRect) -> CGFloat { self == .columns ? rect.width : rect.height }
    func start(_ rect: CGRect) -> CGFloat { self == .columns ? rect.minX : rect.minY }
    func coordinate(_ point: CGPoint) -> CGFloat { self == .columns ? point.x : point.y }
    var leading: String { self == .columns ? tr("左侧", "Left") : tr("上方", "Top") }
    var trailing: String { self == .columns ? tr("右侧", "Right") : tr("下方", "Bottom") }
}

struct Partition: Equatable, Codable, Sendable {
    enum Unit: String, Codable { case percent, first, second }
    var axis: PartitionAxis
    var unit: Unit = .percent
    var value: Int = 50

    func position(in length: CGFloat) -> CGFloat {
        switch unit {
        case .percent: (length * CGFloat(value) / 100).rounded()
        case .first: CGFloat(value)
        case .second: length - CGFloat(value)
        }
    }

    static let snapTargets: [Int] = [33, 50, 67]
    static let snapTolerance: CGFloat = 2

    static func snappedPercent(from position: CGFloat, length: CGFloat, step: Int = 5) -> Int {
        let raw = min(99, max(1, 100 * position / max(length, 1)))
        if let target = snapTargets.min(by: { abs(CGFloat($0) - raw) < abs(CGFloat($1) - raw) }),
           abs(CGFloat(target) - raw) <= snapTolerance {
            return target
        }
        let stepSize = max(1, step)
        let stepped = Int((raw / CGFloat(stepSize)).rounded()) * stepSize
        return min(95, max(5, stepped))
    }

    func equalized(in length: CGFloat) -> Partition {
        switch unit {
        case .percent:
            return Partition(axis: axis, unit: .percent, value: 50)
        case .first, .second:
            return Partition(axis: axis, unit: unit, value: max(1, Int((length / 2).rounded())))
        }
    }

    func setting(_ position: CGFloat, length: CGFloat, unit: Unit) -> Partition {
        let value: CGFloat
        switch unit {
        case .percent: value = min(99, max(1, 100 * position / max(length, 1)))
        case .first: value = max(1, position)
        case .second: value = max(1, length - position)
        }
        return Partition(axis: axis, unit: unit, value: Int(value.rounded()))
    }

    mutating func flip() {
        switch unit {
        case .percent: value = 100 - value
        case .first: unit = .second
        case .second: unit = .first
        }
    }
}

// 路径的 0 和 1 分别对应左／右或上／下。叶子由所在的位置决定，模板里只保存分割线。
struct Template: Identifiable, Equatable, Codable, Sendable {
    var id = UUID()
    var name = ""
    var cuts: [String: Partition] = [:]
    var title: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? tr("未命名布局", "Untitled Layout") : trimmed
    }
    static let development = Template(id: UUID(uuidString: "148B6930-92B4-4378-86C7-341956263D89")!, cuts: [
        "": Partition(axis: .columns, value: 70), "1": Partition(axis: .rows, value: 40),
    ])

    mutating func merge(_ path: String) {
        cuts = cuts.filter { !$0.key.hasPrefix(path) }
    }

    mutating func swap(_ path: String) {
        guard var cut = cuts[path] else { return }
        let children = cuts.filter { $0.key.hasPrefix(path) && $0.key != path }
        merge(path)
        cut.flip()
        cuts[path] = cut
        for (key, child) in children {
            let suffix = key.dropFirst(path.count)
            cuts[path + (suffix.first == "0" ? "1" : "0") + suffix.dropFirst()] = child
        }
    }

    func geometry(in area: CGRect, gap: CGFloat) -> TemplateGeometry {
        var result = TemplateGeometry()
        let gap = max(0, gap.rounded())
        func visit(_ path: String, _ rect: CGRect) {
            guard let cut = cuts[path] else {
                result.cells.append(.init(id: path, frame: rect))
                return
            }
            let axis = cut.axis
            let length = axis.length(rect) - gap
            let size = cut.position(in: length)
            // 缩略图在狭窄区域仍保留可编辑的分隔线。实际落位仅使用有效的几何结果。
            let fits = size >= 1 && size < length
            if !fits { result.fits = false }
            let localGap = min(gap, axis.length(rect) * 0.5)
            let available = axis.length(rect) - localGap
            let edge: CGRectEdge = axis == .columns ? .minXEdge : .minYEdge
            let (first, rest) = rect.divided(atDistance: fits ? size : available / 2, from: edge)
            let (line, second) = rest.divided(atDistance: localGap, from: edge)
            result.dividers.append(.init(id: path, cut: cut, area: rect, line: line, length: length))
            visit(path + "0", first)
            visit(path + "1", second)
        }
        visit("", area.insetBy(dx: gap, dy: gap))
        return result
    }
}

struct TemplateGeometry {
    struct Cell: Identifiable {
        let id: String
        let frame: CGRect
    }
    struct Handle: Identifiable {
        let id: String
        let cut: Partition
        let area: CGRect
        let line: CGRect
        let length: CGFloat
    }
    var cells = [Cell]()
    var dividers = [Handle]()
    var fits = true
}

extension CGRect {
    func projected(from source: CGRect, into destination: CGRect) -> CGRect {
        let sx = destination.width / source.width
        let sy = destination.height / source.height
        return CGRect(x: destination.minX + (minX - source.minX) * sx,
                      y: destination.minY + (minY - source.minY) * sy, width: width * sx, height: height * sy)
    }
}

// 先把实际分区扩到分隔线中心，再按示意图的尺寸留边。内外留白各自只扣一次。
struct ZoneProjection {
    let source: CGRect
    let bounds: CGRect
    let halfGap: CGFloat
    let halfGutter: CGFloat

    init(area: CGRect, gap: CGFloat, canvas: CGRect, padding: CGFloat, gutter: CGFloat) {
        halfGap = max(0, gap.rounded()) / 2
        source = area.insetBy(dx: halfGap, dy: halfGap)
        halfGutter = gutter / 2
        let inset = min(padding - halfGutter, min(canvas.width, canvas.height) / 4)
        bounds = canvas.insetBy(dx: inset, dy: inset)
    }

    func zone(_ frame: CGRect) -> CGRect {
        let expanded = frame.insetBy(dx: -halfGap, dy: -halfGap).projected(from: source, into: bounds)
        let dx = min(halfGutter, expanded.width / 4)
        let dy = min(halfGutter, expanded.height / 4)
        return expanded.insetBy(dx: dx, dy: dy)
    }
}

struct DisplayDiagram {
    private let source: CGRect
    private let bounds: CGRect
    let gap: CGFloat

    init(screens: [Display], size: CGSize, gap: CGFloat) {
        self.gap = gap
        let area = screens.reduce(CGRect.null) { $0.union($1.flipped($1.frame)) }
        source = area.isEmpty ? CGRect(x: 0, y: 0, width: 1, height: 1) : area
        let scale = min(size.width / source.width, size.height / source.height)
        let width = source.width * scale, height = source.height * scale
        bounds = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    func screen(_ display: Display) -> CGRect {
        let rect = display.flipped(display.frame).projected(from: source, into: bounds)
        let inset = min(4, min(rect.width, rect.height) / 8)
        return rect.insetBy(dx: inset, dy: inset)
    }

    func zone(_ item: Zone) -> CGRect {
        let area: CGRect
        let canvas: CGRect
        if let span = DisplayGroup.canvasArea(item.screens) {
            area = span
            canvas = span.projected(from: source, into: bounds).insetBy(dx: 4, dy: 4)
        } else {
            area = item.display.workArea
            canvas = screen(item.display)
        }
        return ZoneProjection(area: area, gap: gap, canvas: canvas, padding: 5, gutter: 2).zone(item.frame)
    }
}

struct StripSelection: Codable, Equatable {
    var presets = Set(LayoutPreset.allCases)
    var templates = Set<UUID>()
    var groups = Set<UUID>()
}

struct StripContents {
    var presets = LayoutPreset.allCases
    var boards: [Board] = []
    var count: Int { presets.count + boards.count }

    func geometry(style: PaletteGeometry.Style, maxWidth: CGFloat, portrait: Bool) -> PaletteGeometry {
        let width: CGFloat = style == .demo ? 12 + 57 * CGFloat(count) : 24 + 94 * CGFloat(count)
        return PaletteGeometry(width: min(width, maxWidth), portrait: portrait, style: style,
                               presets: presets, boardCount: boards.count)
    }
}

@MainActor final class Templates: ObservableObject {
    private let defaults: UserDefaults
    @Published var stripSelection: StripSelection? {
        didSet {
            if let stripSelection, let data = try? JSONEncoder().encode(stripSelection) {
                defaults.set(data, forKey: "stripSelection")
            } else { defaults.removeObject(forKey: "stripSelection") }
        }
    }
    @Published var groups: [DisplayGroup] {
        didSet {
            if let data = try? JSONEncoder().encode(groups) { defaults.set(data, forKey: "displayGroups") }
        }
    }
    @Published var saved: [Template] {
        didSet {
            if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: "templates") }
        }
    }
    @Published var selection: UUID {
        didSet { defaults.set(selection.uuidString, forKey: "activeTemplate") }
    }
    var active: Template {
        get { saved.first { $0.id == selection } ?? saved[0] }
        set {
            if let index = saved.firstIndex(where: { $0.id == newValue.id }) { saved[index] = newValue }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "stripSelection") {
            stripSelection = try? JSONDecoder().decode(StripSelection.self, from: data)
        }
        let groupData = defaults.data(forKey: "displayGroups") ?? Data()
        groups = (try? JSONDecoder().decode([DisplayGroup].self, from: groupData)) ?? []
        let data = defaults.data(forKey: "templates") ?? Data()
        var saved = (try? JSONDecoder().decode([Template].self, from: data)) ?? []
        if saved.isEmpty { saved = [.development] }
        self.saved = saved
        selection = saved.first { $0.id.uuidString == defaults.string(forKey: "activeTemplate") }?.id ?? saved[0].id
    }

    func add(copy: Bool) {
        let title = copy ? active.title + tr(" 副本", " copy") : tr("布局 \(saved.count + 1)", "Layout \(saved.count + 1)")
        let item = Template(name: title, cuts: copy ? active.cuts : [:])
        saved.append(item)
        selection = item.id
    }

    func delete() {
        guard saved.count > 1 else { return }
        let id = selection
        saved.removeAll { $0.id == id }
        selection = saved[0].id
    }
}

struct Zone: Sendable {
    let display: Display
    let frame: CGRect
    var members: [Display] = []
    var screens: [Display] { members.isEmpty ? [display] : members }
}

struct Board: Identifiable, Sendable {
    let id: UUID
    let title: String
    let displays: [Display]
    let gap: CGFloat
    var labels: [CGDirectDisplayID: String] = [:]
    var zones: [Zone]
    var problem: String?

    init(id: UUID, title: String, displays: [Display], gap: CGFloat, zones: [Zone], problem: String?) {
        self.id = id
        self.title = title
        self.displays = displays
        self.gap = gap
        self.zones = zones
        self.problem = problem
    }

    func blocked(_ message: String) -> Board {
        Board(id: id, title: title, displays: displays, gap: gap, zones: [], problem: message)
    }

    func projection(into canvas: CGRect, padding: CGFloat, gutter: CGFloat) -> ZoneProjection {
        let members = zones.first?.screens ?? displays
        let area = DisplayGroup.canvasArea(members) ?? members.first?.workArea ?? canvas
        return ZoneProjection(area: area, gap: gap, canvas: canvas, padding: padding, gutter: gutter)
    }

    init(_ template: Template, on display: Display, gap: CGFloat) {
        id = template.id
        title = template.title
        displays = [display]
        self.gap = gap
        let result = template.geometry(in: display.workArea, gap: gap)
        zones = result.fits ? result.cells.map { Zone(display: display, frame: $0.frame) } : []
        problem = result.fits ? nil : tr("此屏幕放不下该布局。", "Layout too large for this display.")
    }

    init(_ preset: LayoutPreset, on display: Display, gap: CGFloat) {
        let zones = preset.tiles.map { Zone(display: display, frame: $0.frame(in: display.workArea, gap: gap)) }
        self.init(id: UUID(), title: preset.title, displays: [display], gap: gap, zones: zones, problem: nil)
    }
}

struct Assignment: Sendable {
    let snapshot: Snapshot
    let zone: Zone
}
