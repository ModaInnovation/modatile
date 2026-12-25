import AppKit
import ModaAppCore
import ModaDesign
import SwiftUI
import UniformTypeIdentifiers

// 名称只显示一次：输入框直接改名，右侧箭头切换到其他条目。
struct NameSwitcher<Items: View>: View {
    let prompt: String
    let label: String
    let switchLabel: String
    @Binding var name: String
    let canSwitch: Bool
    @ViewBuilder let items: Items

    var body: some View {
        HStack(spacing: 4) {
            TextField(prompt, text: $name)
                .textFieldStyle(.roundedBorder).frame(width: 202).accessibilityLabel(label)
            Menu { items } label: { Image(systemName: "chevron.up.chevron.down") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .tint(ModaTheme.quiet).help(switchLabel).accessibilityLabel(switchLabel)
                .disabled(!canSwitch)
        }
    }
}

struct TemplateEditor: View {
    @ObservedObject var library: Templates
    let area: CGRect
    let gap: CGFloat
    @ViewState private var cell = ""
    @ViewState private var divider = ""
    @ViewState private var deleting = false
    @ViewState private var transferMessage = ""
    @ViewState private var transferIsError = false
    @ViewState private var preservedSelectionMessageID: UUID?

    var body: some View {
        let geometry = library.active.geometry(in: area, gap: gap)
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                NameSwitcher(prompt: tr("未命名布局", "Untitled Layout"), label: tr("模板名称", "Template name"),
                             switchLabel: tr("切换模板", "Switch template"), name: $library.active.name,
                             canSwitch: library.saved.count > 1) {
                    Picker(tr("当前模板", "Active template"), selection: $library.selection) {
                        ForEach(library.saved) { item in Text(item.title).tag(item.id) }
                    }.pickerStyle(.inline).labelsHidden()
                }
                IconAction(title: tr("新建模板", "New template"), symbol: "plus", action: { library.add(copy: false) })
                IconAction(title: tr("复制模板", "Duplicate template"), symbol: "doc.on.doc", action: { library.add(copy: true) })
                IconAction(title: tr("导出模板 JSON", "Export templates JSON"), symbol: "square.and.arrow.up", action: exportTemplates)
                IconAction(title: tr("导入模板 JSON", "Import templates JSON"), symbol: "square.and.arrow.down", action: importTemplates)
                Spacer()
                IconAction(title: tr("删除模板", "Delete template"), symbol: "trash", action: { deleting = true })
                    .disabled(library.saved.count == 1)
            }
            canvas(geometry)
            HStack(spacing: 10) {
                Button(tr("左右分割", "Split left/right"), systemImage: "rectangle.split.2x1") { split(.columns, geometry) }
                Button(tr("上下分割", "Split top/bottom"), systemImage: "rectangle.split.1x2") { split(.rows, geometry) }
                Spacer()
                Button(tr("交换", "Swap"), systemImage: "arrow.left.arrow.right") {
                    library.active.swap(divider)
                    selectFirst(in: divider)
                }.disabled(geometry.dividers.isEmpty)
                Button(tr("合并", "Merge"), systemImage: "rectangle") {
                    let path = divider
                    library.active.merge(path)
                    select(path)
                }.disabled(geometry.dividers.isEmpty)
            }.buttonStyle(ActionStyle())
            if let handle = geometry.dividers.first(where: { $0.id == divider }) {
                Divider()
                controls(handle)
            }
            if !geometry.fits {
                Text(tr("分区超出了可用空间，请调整数值或间距。", "The zones exceed the available space. Adjust the size or spacing."))
                    .font(.callout).foregroundStyle(ModaTheme.warning)
            }
            if !transferMessage.isEmpty {
                Text(transferMessage)
                    .font(.callout)
                    .foregroundStyle(transferIsError ? ModaTheme.warning : ModaTheme.quiet)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onChange(of: library.selection, initial: true) { _, next in
            selectFirst(in: "")
            divider = ""
            if preservedSelectionMessageID == next {
                preservedSelectionMessageID = nil
            } else {
                transferMessage = ""
            }
        }
        .alert(tr("删除当前模板？", "Delete this template?"), isPresented: $deleting) {
            Button(tr("删除", "Delete"), role: .destructive) { library.delete() }
            Button(tr("取消", "Cancel"), role: .cancel) {}
        } message: {
            if library.groups.contains(where: { group in
                group.canvasID == library.selection || group.slots.contains { $0.templateID == library.selection }
            }) {
                Text(tr("引用此模板的显示器组合需要重新选择布局。", "Choose a replacement layout for any display group that uses this template."))
            }
        }
    }

    private func select(_ path: String) {
        cell = path
        divider = String(path.dropLast())
    }

    private func exportTemplates() {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = "modatile-templates.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try library.exportJSON().write(to: url, options: .atomic)
            transferIsError = false; transferMessage = tr("已导出 \(library.saved.count) 个模板。", "Exported \(library.saved.count) templates.")
        } catch { transferIsError = true; transferMessage = error.localizedDescription }
    }

    private func importTemplates() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try TemplateTransfer.loadImportData(from: url)
            let result = try library.importJSON(data, duplicatePolicy: .rename)
            preservedSelectionMessageID = result.imported.first?.id
            transferIsError = false; transferMessage = tr("已导入 \(result.imported.count) 个模板。", "Imported \(result.imported.count) templates.")
        } catch { transferIsError = true; transferMessage = error.localizedDescription }
    }

    private func selectFirst(in path: String) {
        var next = path
        while library.active.cuts[next] != nil { next += "0" }
        cell = next
    }

    private func split(_ axis: PartitionAxis, _ geometry: TemplateGeometry) {
        guard geometry.cells.contains(where: { $0.id == cell }) else { return }
        library.active.cuts[cell] = Partition(axis: axis)
        select(cell + "0")
    }

    private func canvas(_ geometry: TemplateGeometry) -> some View {
        GeometryReader { proxy in
            let projection = ZoneProjection(area: area, gap: gap, canvas: CGRect(origin: .zero, size: proxy.size),
                                            padding: 16, gutter: 8)
            ZStack(alignment: .topLeading) {
                ModaTheme.well.allowsHitTesting(false)
                ForEach(Array(geometry.cells.enumerated()), id: \.element.id) { index, item in
                    let rect = projection.zone(item.frame)
                    let active = item.id == cell
                    Button { select(item.id) } label: {
                        VStack(spacing: 4) {
                            if rect.height >= 25 && rect.width >= 22 {
                                Text(String(index + 1)).font(.system(size: 19, weight: .semibold, design: .rounded))
                            }
                            if rect.height > 55 && rect.width > 108 {
                                Text(verbatim: "\(Int(item.frame.width)) × \(Int(item.frame.height))").font(.caption.monospacedDigit())
                            }
                        }
                        .foregroundStyle(active ? ModaTheme.tint : ModaTheme.quiet)
                        .frame(width: max(1, rect.width), height: max(1, rect.height))
                        .background(ModaTheme.tint.opacity(active ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 8))
                        .background(ModaTheme.card, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(active ? ModaTheme.tint : ModaTheme.line, lineWidth: active ? 1.5 : 1))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).position(x: rect.midX, y: rect.midY)
                        .accessibilityLabel(tr("区域 \(index + 1)", "Zone \(index + 1)"))
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
                ForEach(geometry.dividers) { handle in
                    let rect = handle.line.projected(from: projection.source, into: projection.bounds)
                    let vertical = handle.cut.axis == .columns
                    Capsule().fill(divider == handle.id ? ModaTheme.tint : ModaTheme.ink.opacity(0.36))
                        .frame(width: vertical ? 3 : min(26, rect.width), height: vertical ? min(26, rect.height) : 3)
                        .frame(width: vertical ? 13 : rect.width, height: vertical ? rect.height : 13)
                        .contentShape(Rectangle())
                        .help(tr("拖动调整（吸附 33%/50%/67%），双击均分", "Drag to adjust (snaps to 33%/50%/67%), double-click to equalize"))
                        .onTapGesture(count: 2) {
                            divider = handle.id
                            library.active.cuts[handle.id] = handle.cut.equalized(in: handle.length)
                        }
                        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("editor"))
                            .onChanged { event in
                                divider = handle.id
                                guard hypot(event.translation.width, event.translation.height) > 1 else { return }
                                let axis = handle.cut.axis
                                let rawPosition = axis.start(projection.source) + (axis.coordinate(event.location) - axis.start(projection.bounds))
                                    * axis.length(projection.source) / axis.length(projection.bounds) - axis.start(handle.area) - projection.halfGap
                                let clamped = min(max(1, rawPosition), handle.length - 1)
                                if handle.cut.unit == .percent {
                                    let percent = Partition.snappedPercent(from: clamped, length: handle.length)
                                    library.active.cuts[handle.id] = Partition(axis: axis, unit: .percent, value: percent)
                                } else {
                                    library.active.cuts[handle.id] = handle.cut.setting(clamped, length: handle.length, unit: handle.cut.unit)
                                }
                            })
                        .position(x: rect.midX, y: rect.midY)
                }
            }.coordinateSpace(name: "editor")
        }.frame(height: 282).clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func controls(_ handle: TemplateGeometry.Handle) -> some View {
        let cut = handle.cut
        let axis = cut.axis
        let maximum = cut.unit == .percent ? 99 : max(1, Int(handle.length) - 1)
        let value = Binding<Int>(get: { cut.value }, set: { newValue in
            var updated = cut
            updated.value = max(1, min(maximum, newValue))
            library.active.cuts[handle.id] = updated
        })
        let unit = Binding<Partition.Unit>(get: { cut.unit }, set: { unit in
            library.active.cuts[handle.id] = cut.setting(cut.position(in: handle.length), length: handle.length, unit: unit)
        })
        return HStack(spacing: 10) {
            let dividers = library.active.geometry(in: area, gap: gap).dividers.map(\.id)
            ModaMenuPicker(tr("分隔线", "Divider"), selection: $divider, options: dividers) { id in
                let index = (dividers.firstIndex(of: id) ?? 0) + 1
                return tr("分隔线 \(index)", "Divider \(index)")
            }
            ModaSegmentedPicker(tr("尺寸", "Sizing"), selection: unit, options: [.percent, .first, .second]) { unit in
                switch unit {
                case .percent: axis.leading + " %"
                case .first: axis.leading + tr("（点）", " (pt)")
                case .second: axis.trailing + tr("（点）", " (pt)")
                }
            }
            Spacer(minLength: 0)
            TextField(tr("尺寸", "Size"), value: value, format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 61)
                .id(handle.id + cut.unit.rawValue)
            Stepper(tr("调整分隔线", "Adjust divider"), value: value, in: 1...maximum).labelsHidden()
            if cut.unit == .percent { Text("\(100 - cut.value)%").monospacedDigit().foregroundStyle(ModaTheme.quiet).frame(width: 40, alignment: .trailing) }
        }
    }
}
