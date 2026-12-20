import ModaAppCore
import ModaDesign
import SwiftUI

@MainActor
final class PairPicker: ObservableObject {
    let list: WindowList
    let display: Display
    let gap: CGFloat
    let layouts: [Tile]
    @Published private(set) var selected = 0
    @Published private(set) var tile: Tile
    @Published private(set) var identified: Int?
    var onPreview: ((Split?) -> Void)?
    var onOutline: ((CGRect?) -> Void)?
    var onIdentify: (() -> Void)?
    var onConfirm: ((Adjustment) -> Void)?
    var onBack: (() -> Void)?

    init(list: WindowList, display: Display, gap: CGFloat, tile: Tile) {
        self.list = list
        self.display = display
        self.gap = gap
        let portrait = display.visible.height > display.visible.width
        let horizontal: [Tile] = [.left, .wideLeft, .narrowLeft, .right, .wideRight, .narrowRight]
        layouts = portrait ? [.top, .bottom] + horizontal : horizontal + [.top, .bottom]
        self.tile = tile.pair == nil ? layouts[0] : tile
    }

    var reference: Candidate { list.others[selected] }
    var needsClick: Bool { reference.requiresClick && identified != selected }
    var split: Split? {
        Split.plan(tile: tile, area: display.workArea, gap: gap, first: list.main.minimum, second: reference.minimum)
    }

    func select(_ index: Int, identified: Bool = false) {
        selected = index
        if identified { self.identified = index }
        onOutline?(nil)
        onPreview?(split)
    }

    func choose(_ tile: Tile) {
        self.tile = tile
        onOutline?(nil)
        onPreview?(split)
    }

    func confirm() {
        guard let split else { return }
        if needsClick { onIdentify?(); return }
        onConfirm?(Adjustment(first: list.main.snapshot, second: reference.snapshot, display: display, gap: gap, split: split))
    }

    func handle(_ key: UInt16) {
        switch key {
        case 48: onBack?()
        case 125, 126:
            let count = list.others.count
            select((selected + count + (key == 125 ? 1 : -1)) % count)
        case 123, 124:
            let start = layouts.firstIndex(of: tile) ?? 0
            choose(layouts[(start + layouts.count + (key == 124 ? 1 : -1)) % layouts.count])
        case 36, 76, 49: confirm()
        default: break
        }
    }
}

struct PairPickerView: View {
    @ObservedObject var picker: PairPicker
    @ViewState private var hovered: Int?

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button { picker.onBack?() } label: {
                    Image(systemName: "chevron.backward").frame(width: 22, height: 26)
                }.buttonStyle(.plain).help(tr("返回布局", "Back to layouts"))
                Text(tr("临时对照", "Compare windows")).font(.system(size: 15, weight: .semibold))
                Spacer()
                windowLabel(picker.list.main, primary: true)
                    .frame(maxWidth: 245, alignment: .trailing)
            }
            HStack(spacing: 5) {
                ForEach(picker.layouts, id: \.self) { tile in
                    Button { picker.choose(tile) } label: {
                        let bounds = CGRect(x: 0, y: 0, width: 42, height: 29)
                        ZStack(alignment: .topLeading) {
                            zone(tile, bounds, ModaTheme.tint)
                            if let pair = tile.pair { zone(pair, bounds, TileTheme.companion.opacity(0.62)) }
                        }
                        .frame(width: 42, height: 29, alignment: .topLeading)
                        .frame(maxWidth: .infinity, minHeight: 37)
                        .background(picker.tile == tile ? ModaTheme.tint.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(picker.tile == tile ? ModaTheme.tint : ModaTheme.line))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(tile.name).accessibilityLabel(tile.name)
                        .accessibilityAddTraits(picker.tile == tile ? .isSelected : [])
                }
            }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(picker.list.others.indices, id: \.self) { index in
                            row(index).id(index)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: picker.selected) { proxy.scrollTo(picker.selected) }
            }
            Divider()
            HStack(spacing: 8) {
                if let split = picker.split {
                    let distance = Int(picker.gap)
                    Text(split.tile.name).foregroundStyle(ModaTheme.tint)
                    Text(dimensions(split)).monospacedDigit()
                    Text(tr("间距 \(distance) 点", "\(distance) pt gap")).foregroundStyle(ModaTheme.quiet)
                } else {
                    Text(tr("空间不足，请换一扇窗口。", "Not enough room. Choose another window.")).foregroundStyle(ModaTheme.warning)
                }
                Spacer(minLength: 0)
                Button(picker.needsClick ? tr("点选原窗…", "Identify…") : tr("开始对照", "Compare")) {
                    picker.confirm()
                }.buttonStyle(ActionStyle(prominent: true)).disabled(picker.split == nil)
            }.font(.system(size: 12))
        }
        .padding(14).foregroundStyle(ModaTheme.ink)
        .background {
            ModaVisualEffectView(material: .popover, blendingMode: .behindWindow, state: .active, cornerRadius: 16)
        }
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ModaTheme.line))
    }

    private func dimensions(_ split: Split) -> String {
        let a = Int(split.tile.stacked ? split.first.height : split.first.width)
        let b = Int(split.tile.stacked ? split.second.height : split.second.width)
        return tr("\(a) ＋ \(b) 点", "\(a) + \(b) pt")
    }

    private func zone(_ tile: Tile, _ bounds: CGRect, _ color: Color) -> some View {
        let rect = tile.frame(in: bounds, gap: 2)
        return RoundedRectangle(cornerRadius: 3).fill(color)
            .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
    }

    private func row(_ index: Int) -> some View {
        let candidate = picker.list.others[index]
        let active = picker.selected == index
        return Button { picker.select(index) } label: {
            HStack(spacing: 10) {
                windowLabel(candidate, primary: false)
                Spacer(minLength: 2)
                if active { Image(systemName: "checkmark").foregroundStyle(TileTheme.companion) }
            }
            .frame(height: 40).padding(.horizontal, 10)
            .background(active ? TileTheme.companion.opacity(0.11) : hovered == index ? ModaTheme.well : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
        .onHover { inside in
            hovered = inside ? index : nil
            picker.onOutline?(inside ? candidate.snapshot.frame : nil)
        }
    }

    private func windowLabel(_ item: Candidate, primary: Bool) -> some View {
        let app = NSRunningApplication(processIdentifier: item.snapshot.window.pid)
        let name = app?.localizedName ?? tr("窗口", "Window")
        return HStack(spacing: 7) {
            if let icon = app?.icon { Image(nsImage: icon).resizable().frame(width: primary ? 19 : 25, height: primary ? 19 : 25) }
            Text(verbatim: item.title.isEmpty ? name : item.title).font(.system(size: 13, weight: .medium))
                .foregroundStyle(primary ? ModaTheme.tint : ModaTheme.ink).truncationMode(.middle)
            if !primary && !item.title.isEmpty && item.title != name {
                Text(verbatim: name).font(.system(size: 12)).foregroundStyle(ModaTheme.quiet).layoutPriority(1)
            }
        }.lineLimit(1).help(item.title.isEmpty ? name : item.title)
    }
}
