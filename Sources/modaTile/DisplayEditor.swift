import SwiftUI

struct LayoutPreferences: View {
    @ObservedObject var app: TileController
    @ViewState private var displays = false

    var body: some View {
        Picker(tr("自定义", "Custom"), selection: $displays) {
            Text(tr("布局模板", "Templates")).tag(false)
            Text(tr("显示器组合", "Display groups")).tag(true)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 306)
        if displays {
            DisplayEditor(library: app.templates, screens: app.screens, gap: CGFloat(app.gap))
        } else {
            TemplateEditor(library: app.templates, area: app.editorArea, gap: CGFloat(app.gap))
        }
    }
}

struct DisplayEditor: View {
    @ObservedObject var library: Templates
    let screens: [Display]
    let gap: CGFloat
    @ViewState private var draft: DisplayGroup
    @ViewState private var deleting = false

    init(library: Templates, screens: [Display], gap: CGFloat) {
        self.library = library
        self.screens = screens
        self.gap = gap
        _draft = ViewState(initialValue: library.groups.first ?? DisplayGroup(name: tr("办公室", "Office"), screens: screens))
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
            HStack {
                Menu(saved ? draft.name : tr("新组合", "New group")) {
                    ForEach(library.groups) { group in Button(group.name) { draft = group } }
                }.frame(width: 166).disabled(library.groups.isEmpty)
                IconAction(title: tr("新建组合", "New group"), symbol: "plus") {
                    draft = DisplayGroup(name: tr("组合 \(library.groups.count + 1)", "Group \(library.groups.count + 1)"), screens: screens)
                }
                IconAction(title: tr("按已连接的显示器重建", "Reset to connected displays"), symbol: "arrow.clockwise") {
                    draft.slots = DisplayGroup(name: draft.name, screens: screens).slots
                }
                Spacer()
                TextField(tr("组合名称", "Group name"), text: $draft.name).textFieldStyle(.roundedBorder).frame(width: 204)
                IconAction(title: tr("删除组合", "Delete group"), symbol: "trash") { deleting = true }.disabled(!saved)
            }
            diagram(board, matches: matches).frame(height: 192)
            ForEach($draft.slots) { $slot in
                let screen = matches[slot.id]
                HStack(spacing: 8) {
                    Toggle("", isOn: $slot.included).toggleStyle(.checkbox).labelsHidden()
                        .accessibilityLabel(tr("加入组合", "Include in group"))
                    Text(position(slot)).font(.body.bold()).foregroundStyle(Theme.tint).frame(width: 18)
                    TextField(screen?.name ?? tr("未连接", "Disconnected"), text: $slot.label)
                        .textFieldStyle(.roundedBorder).accessibilityLabel(tr("显示器名称", "Display name"))
                    if screen == nil { Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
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
                    Text(problem).foregroundStyle(Theme.warning).font(.callout)
                } else if NSScreen.screensHaveSeparateSpaces && screens.count > 1 {
                    Text(tr("独立空间已开启，跨屏画布不可用。", "Spanning is unavailable with separate Spaces."))
                        .font(.callout).foregroundStyle(Theme.quiet)
                }
                Spacer()
                Button(tr("保存组合", "Save group")) {
                    draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    library.groups = [draft] + library.groups.filter { $0.id != draft.id }
                }.buttonStyle(ActionStyle(prominent: true))
                    .disabled(board.problem != nil || draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || library.groups.first == draft)
            }
        }.padding(.horizontal, 6)
        .onChange(of: screens) { _, new in
            if !saved && draft.slots.allSatisfy({ $0.label.isEmpty && $0.included && !$0.spans && $0.templateID == nil }) {
                draft = DisplayGroup(name: draft.name, screens: new)
            }
        }
        .alert(tr("删除当前组合？", "Delete this group?"), isPresented: $deleting) {
            Button(tr("删除", "Delete"), role: .destructive) {
                library.groups.removeAll { $0.id == draft.id }
                draft = library.groups.first ?? DisplayGroup(name: tr("办公室", "Office"), screens: screens)
            }
            Button(tr("取消", "Cancel"), role: .cancel) {}
        }
    }

    private func position(_ slot: ScreenSlot) -> String {
        String((draft.slots.firstIndex { $0.id == slot.id } ?? 0) + 1)
    }

    private func layout(_ selection: Binding<UUID?>) -> some View {
        Picker(tr("布局模板", "Template"), selection: selection) {
            Text(Tile.fill.name).tag(nil as UUID?)
            ForEach(library.saved) { item in Text(item.title).tag(Optional(item.id)) }
            if let id = selection.wrappedValue, !library.saved.contains(where: { $0.id == id }) {
                Text(tr("模板已删除", "Deleted template")).tag(Optional(id))
            }
        }.labelsHidden().frame(width: 182)
    }

    private func diagram(_ board: Board, matches: [UUID: Display]) -> some View {
        GeometryReader { proxy in
            let source = screens.reduce(CGRect.null) { $0.union($1.flipped($1.frame)) }
            let scale = min((proxy.size.width - 28) / max(1, source.width), (proxy.size.height - 24) / max(1, source.height))
            let box = CGRect(x: (proxy.size.width - source.width * scale) / 2, y: (proxy.size.height - source.height * scale) / 2,
                             width: source.width * scale, height: source.height * scale)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12).fill(Theme.well)
                ForEach(screens, id: \.id) { display in
                    let frame = display.flipped(display.frame).projected(from: source, into: box)
                    RoundedRectangle(cornerRadius: 8).fill(.white)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line, lineWidth: 2))
                        .frame(width: max(1, frame.width - 3), height: max(1, frame.height - 3))
                        .position(x: frame.midX, y: frame.midY)
                }
                ForEach(board.zones.indices, id: \.self) { index in
                    let frame = board.zones[index].frame.projected(from: source, into: box)
                    RoundedRectangle(cornerRadius: 5).fill(Theme.tint.opacity(0.2))
                        .frame(width: max(1, frame.width - 5), height: max(1, frame.height - 5))
                        .position(x: frame.midX, y: frame.midY)
                }
                ForEach(draft.slots) { slot in
                    if let screen = matches[slot.id] {
                        let frame = screen.flipped(screen.frame).projected(from: source, into: box)
                        Text(position(slot)).font(.headline).foregroundStyle(slot.included ? Theme.tint : Theme.quiet)
                            .frame(width: 25, height: 25).background(.white, in: Circle())
                            .position(x: frame.midX, y: frame.midY)
                    }
                }
            }
        }
    }
}
