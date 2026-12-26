import ModaAppCore
import ModaDesign
import SwiftUI

struct LayoutPreferences: View {
    private enum CustomTab: CaseIterable, Hashable { case templates, workspaces, displays }
    let app: TileController
    @ObservedObject var settings: TileSettingsState
    @ObservedObject var screens: TileScreenState
    @ViewState private var tab: CustomTab = .templates

    init(app: TileController) {
        self.app = app
        self.settings = app.settingsState
        self.screens = app.screenState
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ModaSegmentedPicker(tr("自定义", "Custom"), selection: $tab, options: CustomTab.allCases) { item in
                switch item {
                case .templates: tr("布局模板", "Templates")
                case .workspaces: tr("工作区方案", "Workspaces")
                case .displays: tr("显示器组合", "Display groups")
                }
            }

            ModaSettingsCard(paddingHorizontal: 14, paddingVertical: 14) {
                switch tab {
                case .templates:
                    TemplateEditor(library: app.templates, area: app.editorArea, gap: CGFloat(settings.gap))
                case .workspaces:
                    WorkspaceProfileEditor(
                        store: app.workspaces,
                        onCapture: { app.captureCurrentWorkspace() },
                        onApply: { app.applyProfile($0) }
                    )
                case .displays:
                    DisplayEditor(library: app.templates, screens: screens.screens, gap: CGFloat(settings.gap))
                }
            }
        }
    }
}

struct DisplayEditor: View {
    @ObservedObject var library: Templates
    let screens: [Display]
    let gap: CGFloat
    @ViewState private var draft: DisplayGroup
    @ViewState private var autoSaveSuppressedForDraft: DisplayGroup?
    @ViewState private var deleting = false

    init(library: Templates, screens: [Display], gap: CGFloat) {
        self.library = library
        self.screens = screens
        self.gap = gap
        _draft = ViewState(initialValue: library.groups.first ?? DisplayGroup(name: "", screens: screens))
    }

    static func deleteGroup(id: UUID, from groups: inout [DisplayGroup], screens: [Display]) -> DisplayGroup {
        groups.removeAll { $0.id == id }
        return groups.first ?? DisplayGroup(name: "", screens: screens)
    }

    @discardableResult
    static func autoSave(
        _ candidate: DisplayGroup,
        into groups: inout [DisplayGroup],
        screens: [Display],
        templates: [Template],
        gap: CGFloat,
        separateSpaces: Bool
    ) -> Bool {
        let trimmed = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let board = candidate.board(screens: screens, templates: templates, gap: gap, separateSpaces: separateSpaces)
        guard board.problem == nil else { return false }
        var normalized = candidate
        normalized.name = trimmed
        if let index = groups.firstIndex(where: { $0.id == normalized.id }) {
            if groups[index] != normalized {
                groups[index] = normalized
            }
        } else {
            groups.append(normalized)
        }
        return true
    }

    private var saved: Bool { library.groups.contains { $0.id == draft.id } }
    private var canvas: Bool { draft.slots.contains { $0.included && $0.spans } }
    private var current: Board {
        draft.board(screens: screens, templates: library.saved, gap: gap, separateSpaces: NSScreen.screensHaveSeparateSpaces)
    }

    var body: some View {
        let board = current
        let matches = draft.matched(to: screens)
        VStack(spacing: 11) {
            HStack(spacing: 6) {
                NameSwitcher(prompt: tr("组合名称", "Group name"), label: tr("组合名称", "Group name"),
                             switchLabel: tr("切换组合", "Switch group"), name: $draft.name,
                             canSwitch: library.groups.contains { $0.id != draft.id }) {
                    ForEach(library.groups) { group in Button(group.name) { applyProgrammaticDraft(group) } }
                }
                IconAction(title: tr("新建组合", "New group"), symbol: "plus") {
                    let created = DisplayGroup(name: tr("组合 \(library.groups.count + 1)", "Group \(library.groups.count + 1)"), screens: screens)
                    applyProgrammaticDraft(created)
                    Self.autoSave(created, into: &library.groups, screens: screens, templates: library.saved, gap: gap, separateSpaces: NSScreen.screensHaveSeparateSpaces)
                }
                IconAction(title: tr("按已连接的显示器重建", "Reset to connected displays"), symbol: "arrow.clockwise") {
                    draft.slots = DisplayGroup(name: draft.name, screens: screens).slots
                }
                Spacer()
                IconAction(title: tr("删除组合", "Delete group"), symbol: "trash") { deleting = true }.disabled(!saved)
            }
            diagram(board, matches: matches).frame(height: 210)
            ForEach($draft.slots) { $slot in
                let screen = matches[slot.id]
                HStack(spacing: 8) {
                    Toggle("", isOn: $slot.included).toggleStyle(.checkbox).labelsHidden()
                        .accessibilityLabel(tr("加入组合", "Include in group"))
                    number(slot)
                    TextField(screen?.name ?? tr("未连接", "Disconnected"), text: $slot.label)
                        .textFieldStyle(.roundedBorder).accessibilityLabel(tr("显示器名称", "Display name"))
                    if screen == nil { Image(systemName: "exclamationmark.triangle").foregroundStyle(ModaTheme.warning) }
                    if draft.slots.count > 1 {
                        Toggle(tr("跨屏画布", "Span"), isOn: $slot.spans).toggleStyle(.checkbox)
                            .disabled(!slot.included || (NSScreen.screensHaveSeparateSpaces && !slot.spans))
                            .help(tr("将相邻屏幕合成一个画布", "Join adjacent screens into one canvas"))
                    }
                    layout($slot.templateID).disabled(!slot.included || slot.spans)
                }.frame(height: 30)
            }
            if canvas {
                HStack {
                    Label(tr("跨屏画布", "Spanning canvas"), systemImage: "rectangle.on.rectangle")
                    Spacer()
                    layout($draft.canvasID)
                }
            }
            Divider()
            HStack {
                if let problem = board.problem {
                    Text(problem).foregroundStyle(ModaTheme.warning).font(.callout)
                } else if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(tr("请输入组合名称以自动保存。", "Enter a group name to save automatically."))
                        .font(.callout).foregroundStyle(ModaTheme.warning)
                } else if NSScreen.screensHaveSeparateSpaces && screens.count > 1 {
                    Text(tr("独立空间已开启，跨屏画布不可用。", "Spanning is unavailable with separate Spaces."))
                        .font(.callout).foregroundStyle(ModaTheme.quiet)
                } else if saved {
                    Text(tr("更改已自动保存", "Changes saved automatically"))
                        .font(.callout).foregroundStyle(ModaTheme.quiet)
                }
                Spacer()
            }
        }
        .onChange(of: draft) { _, updated in
            if autoSaveSuppressedForDraft == updated {
                autoSaveSuppressedForDraft = nil
                return
            }
            autoSaveSuppressedForDraft = nil
            autoSave(updated)
        }
        .onChange(of: screens) { _, new in
            if !saved && draft.slots.allSatisfy({ $0.label.isEmpty && $0.included && !$0.spans && $0.templateID == nil }) {
                applyProgrammaticDraft(DisplayGroup(name: draft.name, screens: new))
            }
        }
        .alert(tr("删除当前组合？", "Delete this group?"), isPresented: $deleting) {
            Button(tr("删除", "Delete"), role: .destructive) {
                let replacement = Self.deleteGroup(id: draft.id, from: &library.groups, screens: screens)
                applyProgrammaticDraft(replacement)
            }
            Button(tr("取消", "Cancel"), role: .cancel) {}
        }
    }

    private func applyProgrammaticDraft(_ next: DisplayGroup) {
        if next != draft {
            autoSaveSuppressedForDraft = next
            draft = next
        }
    }

    private func autoSave(_ candidate: DisplayGroup) {
        Self.autoSave(
            candidate,
            into: &library.groups,
            screens: screens,
            templates: library.saved,
            gap: gap,
            separateSpaces: NSScreen.screensHaveSeparateSpaces
        )
    }

    private func position(_ slot: ScreenSlot) -> String {
        String((draft.slots.firstIndex { $0.id == slot.id } ?? 0) + 1)
    }

    private func layout(_ selection: Binding<UUID?>) -> some View {
        let current = selection.wrappedValue
        let deleted = current.map { id in !library.saved.contains { $0.id == id } } ?? false
        return ModaMenuPicker(tr("布局模板", "Template"), selection: selection,
                              options: [nil] + library.saved.map { Optional($0.id) } + (deleted ? [current] : [])) { id in
            guard let id else { return Tile.fill.name }
            return library.saved.first { $0.id == id }?.title ?? tr("模板已删除", "Deleted template")
        }
            .frame(width: 182, alignment: .trailing)
    }

    private func number(_ slot: ScreenSlot) -> some View {
        Text(position(slot)).font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.white).frame(width: 18, height: 18)
            .background(slot.included ? ModaTheme.accentFill : ModaTheme.quiet, in: RoundedRectangle(cornerRadius: 5))
    }

    private func diagram(_ board: Board, matches: [UUID: Display]) -> some View {
        GeometryReader { proxy in
            let diagram = DisplayDiagram(screens: screens, size: proxy.size, gap: gap)
            ZStack(alignment: .topLeading) {
                ForEach(screens, id: \.id) { display in
                    ScreenOutline(frame: diagram.screen(display))
                }
                ForEach(board.zones.indices, id: \.self) { index in
                    let frame = diagram.zone(board.zones[index])
                    RoundedRectangle(cornerRadius: 3.5).fill(ModaTheme.tint.opacity(0.21))
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                }
                ForEach(draft.slots) { slot in
                    if let screen = matches[slot.id] {
                        let frame = diagram.screen(screen)
                        let scale = min(1, min(frame.width, frame.height) / 36)
                        number(slot).scaleEffect(scale)
                            .position(x: frame.minX + 18 * scale, y: frame.minY + 18 * scale)
                    }
                }
            }
        }.padding(10)
            .background(ModaTheme.well, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ScreenOutline: View {
    let frame: CGRect

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(ModaTheme.card)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(ModaTheme.ink.opacity(0.16), lineWidth: 1))
            .shadow(color: ModaTheme.ink.opacity(0.09), radius: 2, y: 1)
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
    }
}
