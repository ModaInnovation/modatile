import ModaAppCore
import ModaDesign
import SwiftUI

struct StripSettings: View {
    @ObservedObject var library: Templates
    let screen: Display
    let screens: [Display]
    let gap: CGFloat
    @Binding var presented: Bool

    private var selection: StripSelection {
        library.stripSelection ?? library.defaultStrip(on: screen, screens: screens, gap: gap,
                                                      separateSpaces: NSScreen.screensHaveSeparateSpaces)
    }

    private func binding<ID>(_ path: WritableKeyPath<StripSelection, Set<ID>>, _ id: ID) -> Binding<Bool> {
        Binding(get: { selection[keyPath: path].contains(id) }, set: { enabled in
            var next = selection
            if enabled { next[keyPath: path].insert(id) }
            else { next[keyPath: path].remove(id) }
            library.stripSelection = next
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("顶部布局条", "Top layout strip")).font(.headline)
                Spacer()
                Button(tr("恢复默认", "Restore defaults")) { library.stripSelection = nil }
                    .buttonStyle(.link).disabled(library.stripSelection == nil)
                IconAction(title: tr("关闭", "Close"), symbol: "xmark") { presented = false }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(LayoutPreset.allCases, id: \.self) { preset in
                    presetButton(preset)
                }
            }
            Divider()
            savedLayouts
            Divider()
            HStack {
                Button(tr("全选", "Select all")) {
                    library.stripSelection = StripSelection(templates: Set(library.saved.map(\.id)), groups: Set(library.groups.map(\.id)))
                }.buttonStyle(.link)
                Button(tr("清空", "Clear")) { library.stripSelection = StripSelection(presets: []) }.buttonStyle(.link)
                Spacer()
                Button(tr("完成", "Done")) { presented = false }.buttonStyle(ActionStyle(prominent: true))
            }
        }.padding(16).frame(width: 400).background(ModaTheme.canvas).foregroundStyle(ModaTheme.ink).tint(ModaTheme.tint)
            .preferredColorScheme(.light)
    }

    private func presetButton(_ preset: LayoutPreset) -> some View {
        let enabled = binding(\.presets, preset)
        return Button { enabled.wrappedValue.toggle() } label: {
            VStack(spacing: 4) {
                let box = CGRect(x: 0, y: 0, width: 62, height: 37)
                ZStack(alignment: .topLeading) {
                    ForEach(preset.tiles, id: \.self) { tile in
                        let rect = tile.frame(in: box, gap: 2)
                        RoundedRectangle(cornerRadius: 3).fill(enabled.wrappedValue ? ModaTheme.tint : ModaTheme.quiet.opacity(0.4))
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                    }
                }.frame(width: box.width, height: box.height, alignment: .topLeading)
                Text(preset.title).font(.system(size: 12, weight: .medium))
            }
            .frame(maxWidth: .infinity, minHeight: 74)
            .background(enabled.wrappedValue ? ModaTheme.tint.opacity(0.06) : .white, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(enabled.wrappedValue ? ModaTheme.tint.opacity(0.55) : ModaTheme.line))
            .overlay(alignment: .topTrailing) {
                if enabled.wrappedValue {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(ModaTheme.tint).padding(6)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(preset.title)
            .accessibilityAddTraits(enabled.wrappedValue ? .isSelected : [])
    }

    private var listHeight: CGFloat {
        let rowCount = library.saved.count + library.groups.count
        let headers = library.groups.isEmpty ? 24 : 54
        return min(204, CGFloat(headers + 32 * rowCount))
    }

    private var savedLayouts: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("布局模板", "Templates")).font(.subheadline.weight(.semibold)).foregroundStyle(ModaTheme.quiet)
                ForEach(library.saved) { item in
                    option(item.title, isOn: binding(\.templates, item.id))
                }
                if !library.groups.isEmpty {
                    Text(tr("显示器组合", "Display groups")).font(.subheadline.weight(.semibold))
                        .foregroundStyle(ModaTheme.quiet).padding(.top, 6)
                    ForEach(library.groups) { item in
                        option(item.name, isOn: binding(\.groups, item.id))
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.scrollBounceBehavior(.basedOnSize)
            .frame(height: listHeight)
    }

    private func option(_ name: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(verbatim: name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.checkbox).frame(height: 26).help(name)
    }
}
