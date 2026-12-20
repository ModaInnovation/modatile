import AppKit
import ModaAppCore

extension Templates {
    func defaultStrip(on screen: Display, screens: [Display], gap: CGFloat, separateSpaces: Bool) -> StripSelection {
        for group in groups {
            if group.stripBoard(on: screen, screens: screens, templates: saved, gap: gap, separateSpaces: separateSpaces) != nil {
                return StripSelection(groups: [group.id])
            }
        }
        return StripSelection(templates: [active.id])
    }

    func strip(on screen: Display, screens: [Display], gap: CGFloat, separateSpaces: Bool) -> StripContents {
        let selection = stripSelection ?? defaultStrip(on: screen, screens: screens, gap: gap, separateSpaces: separateSpaces)
        let presets = LayoutPreset.allCases.filter(selection.presets.contains)
        var boards = saved.filter { selection.templates.contains($0.id) }
            .map { Board($0, on: screen, gap: gap) }.filter { $0.problem == nil }
        for group in groups where selection.groups.contains(group.id) {
            if let board = group.stripBoard(on: screen, screens: screens, templates: saved, gap: gap, separateSpaces: separateSpaces) {
                boards.append(board)
            }
        }
        return StripContents(presets: presets, boards: boards)
    }

    func quickLayout(on screen: Display, screens: [Display], gap: CGFloat) -> Board? {
        for group in groups {
            let matches = group.matched(to: screens)
            guard group.slots.allSatisfy({ !$0.included || matches[$0.id] != nil }),
                  let slot = group.slots.first(where: { $0.included && !$0.spans && matches[$0.id] == screen }) else { continue }
            let layout = slot.templateID == nil ? Template(name: Tile.fill.name) : saved.first { $0.id == slot.templateID }
            guard let layout else { continue }
            let quick = Board(layout, on: screen, gap: gap)
            if quick.problem == nil { return quick }
        }
        let quick = Board(active, on: screen, gap: gap)
        return quick.problem == nil ? quick : nil
    }

    func boards(on screen: Display, screens: [Display], gap: CGFloat, separateSpaces: Bool) -> [Board] {
        let ordered = [active] + saved.filter { $0.id != selection }
        var boards = ordered.map { Board($0, on: screen, gap: gap) }
        var combinations = groups.map { $0.board(screens: screens, templates: saved, gap: gap, separateSpaces: separateSpaces) }
        if screens.count > 1 {
            var all = DisplayGroup(name: tr("全部显示器", "All displays"), screens: screens)
            for index in all.slots.indices { all.slots[index].templateID = active.id }
            combinations.append(all.board(screens: screens, templates: saved, gap: gap, separateSpaces: separateSpaces))
            let full = DisplayGroup(name: tr("每屏一窗", "One per display"), screens: screens)
            combinations.append(full.board(screens: screens, templates: saved, gap: gap, separateSpaces: separateSpaces))
        }
        boards.insert(contentsOf: combinations.filter { $0.problem == nil }, at: 0)
        boards.append(contentsOf: combinations.filter { $0.problem != nil })
        return boards
    }
}

struct ScreenSlot: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    let key: String
    let model: String
    let frame: CGRect
    var label = ""
    var included = true
    var spans = false
    var templateID: UUID?

    init(_ display: Display) {
        key = display.key
        model = display.model
        frame = display.flipped(display.frame)
    }
}

struct DisplayGroup: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var slots: [ScreenSlot]
    var canvasID: UUID?

    init(name: String, screens: [Display]) {
        self.name = name
        slots = screens.sorted { Self.precedes($0.flipped($0.frame), $1.flipped($1.frame)) }.map(ScreenSlot.init)
    }

    private static func precedes(_ a: CGRect, _ b: CGRect) -> Bool {
        if a.midY == b.midY { return a.midX < b.midX }
        return a.midY < b.midY
    }

    // 同型号双屏可能交换连接端口。按系统排列匹配它们的位置，跨方向变化则使用唯一标识。
    func matched(to screens: [Display]) -> [UUID: Display] {
        var matches: [UUID: Display] = [:]
        for model in Set(slots.map(\.model)) {
            let saved = slots.filter { $0.model == model }.sorted { Self.precedes($0.frame, $1.frame) }
            let connected = screens.filter { $0.model == model }.sorted { Self.precedes($0.flipped($0.frame), $1.flipped($1.frame)) }
            if saved.count == 2 && connected.count == 2 {
                let a = saved[0].frame, b = saved[1].frame
                let c = connected[0].frame, d = connected[1].frame
                let horizontal = abs(a.midX - b.midX) > abs(a.midY - b.midY)
                if horizontal == (abs(c.midX - d.midX) > abs(c.midY - d.midY)) {
                    let orderedSlots = horizontal ? saved.sorted { $0.frame.midX < $1.frame.midX } : saved
                    let orderedScreens = horizontal ? connected.sorted { $0.frame.midX < $1.frame.midX } : connected
                    for (slot, display) in zip(orderedSlots, orderedScreens) { matches[slot.id] = display }
                    continue
                }
            }
            for slot in saved {
                let exact = connected.filter { $0.key == slot.key }
                if exact.count == 1 && saved.filter({ $0.key == slot.key }).count == 1 {
                    matches[slot.id] = exact[0]
                } else if saved.count == 1 && connected.count == 1 {
                    matches[slot.id] = connected[0]
                }
            }
        }
        return matches
    }

    fileprivate func stripBoard(on display: Display, screens: [Display], templates: [Template], gap: CGFloat,
                                separateSpaces: Bool) -> Board? {
        var layout = board(screens: screens, templates: templates, gap: gap, separateSpaces: separateSpaces)
        layout.zones = layout.zones.filter { $0.screens.contains(display) }
        return layout.zones.isEmpty ? nil : layout
    }

    func board(screens: [Display], templates: [Template], gap: CGFloat, separateSpaces: Bool) -> Board {
        let matches = matched(to: screens)
        let enabled = slots.filter(\.included)
        let displays = enabled.compactMap { matches[$0.id] }
        var result = Board(id: id, title: name, displays: displays, gap: gap, zones: [], problem: nil)
        guard !enabled.isEmpty else { return result.blocked(tr("请选择显示器。", "Select a display.")) }
        guard displays.count == enabled.count else {
            return result.blocked(tr("组合中的显示器未连接或无法识别。", "A display is missing or could not be identified."))
        }
        for (slot, display) in zip(enabled, displays) {
            let name = slot.label.trimmingCharacters(in: .whitespacesAndNewlines)
            result.labels[display.id] = name.isEmpty ? display.name : name
        }
        func addLayout(_ templateID: UUID?, area: CGRect, on members: [Display]) -> Bool {
            let frames: [CGRect]
            if let templateID {
                guard let template = templates.first(where: { $0.id == templateID }) else { return false }
                let geometry = template.geometry(in: area, gap: gap)
                guard geometry.fits else { return false }
                frames = geometry.cells.map(\.frame)
            } else { frames = [Tile.fill.frame(in: area, gap: gap)] }
            for rawFrame in frames {
                let frame = Self.sanitizeSpanZone(rawFrame, on: members)
                guard let display = Display.containing(frame, in: members) else { return false }
                result.zones.append(Zone(display: display, frame: frame, members: members))
            }
            return true
        }
        let canvas = enabled.filter(\.spans).compactMap { matches[$0.id] }
        if !canvas.isEmpty {
            guard !separateSpaces else {
                return result.blocked(tr("独立空间已开启，请使用每屏布局。", "Displays have separate Spaces. Use per-display layouts."))
            }
            guard let area = Self.canvasArea(canvas) else {
                return result.blocked(tr("跨屏画布需要水平或垂直相邻的显示器。", "A canvas needs adjacent displays in a row or column."))
            }
            guard addLayout(canvasID, area: area, on: canvas) else { return result.blocked(Self.invalidLayout) }
        }
        for slot in enabled where !slot.spans {
            guard let display = matches[slot.id], addLayout(slot.templateID, area: display.workArea, on: [display]) else {
                return result.blocked(Self.invalidLayout)
            }
        }
        return result
    }

    private static var invalidLayout: String {
        tr("模板缺失或放不下，请在显示器设置中重新选择。", "A template is missing or too large. Check display settings.")
    }

    static func sanitizeSpanZone(_ frame: CGRect, on members: [Display]) -> CGRect {
        guard members.count >= 2 else { return frame }
        var rect = frame
        for display in members {
            let full = display.flipped(display.frame)
            let work = display.workArea
            guard rect.maxX > work.minX && rect.minX < work.maxX else { continue }
            // Avoid placing a spanning zone's top edge inside a secondary display's menu bar band.
            if rect.minY >= full.minY && rect.minY < work.minY && rect.maxY > work.minY {
                let delta = work.minY - rect.minY
                rect.origin.y = work.minY
                rect.size.height -= delta
            }
            // Avoid placing a spanning zone's bottom edge inside a display's Dock/bottom reserved band.
            if rect.maxY > work.maxY && rect.maxY <= full.maxY && rect.minY < work.maxY {
                rect.size.height = work.maxY - rect.minY
            }
        }
        return rect.height > 0 && rect.width > 0 ? rect : frame
    }

    static func canvasArea(_ screens: [Display]) -> CGRect? {
        guard screens.count >= 2 else { return nil }
        // Use full display frames (tolerance <= 2pt) to detect horizontal/vertical adjacency,
        // then map/merge usable workAreas so menu bars or docks on stacked displays don't break adjacency.
        let fullFrames = screens.map { $0.flipped($0.frame) }
        let tolerance: CGFloat = 2
        for across in [true, false] {
            let paired = zip(screens, fullFrames).sorted {
                across ? $0.1.minX < $1.1.minX : $0.1.minY < $1.1.minY
            }
            let adjacent = zip(paired, paired.dropFirst()).allSatisfy { lhs, rhs in
                across
                    ? abs(lhs.1.maxX - rhs.1.minX) <= tolerance
                    : abs(lhs.1.maxY - rhs.1.minY) <= tolerance
            }
            guard adjacent else { continue }
            let workAreas = paired.map { $0.0.workArea }
            var strip = workAreas[0]
            var valid = true
            for rect in workAreas.dropFirst() {
                let start = across ? max(strip.minY, rect.minY) : max(strip.minX, rect.minX)
                let end = across ? min(strip.maxY, rect.maxY) : min(strip.maxX, rect.maxX)
                guard end > start else { valid = false; break }
                if across { strip = CGRect(x: strip.minX, y: start, width: rect.maxX - strip.minX, height: end - start) }
                else { strip = CGRect(x: start, y: strip.minY, width: end - start, height: rect.maxY - strip.minY) }
            }
            if valid { return strip }
        }
        return nil
    }
}
