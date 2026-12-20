import ModaAppCore
import ModaDesign
import SwiftUI

@MainActor final class BoardPicker: ObservableObject {
    let boards: [Board]
    let candidates: [Candidate]
    let anchor: Display
    let screens: [Display]
    @Published private(set) var boardIndex = 0
    @Published private(set) var slot = 0
    @Published private(set) var cursor = 0
    @Published private(set) var assigned: [Int: Int] = [:]
    @Published private(set) var notice: String?
    var preview: (() -> Void)?
    var identify: ((Display) -> Void)?
    var outline: ((CGRect?) -> Void)?
    var confirm: (([Assignment]) -> Void)?
    var back: (() -> Void)?

    init(boards: [Board], list: WindowList, anchor: Display, screens: [Display], initialZone: Int? = nil) {
        self.boards = boards
        self.anchor = anchor
        self.screens = screens
        candidates = [list.main] + list.others
        reset(initialZone: initialZone)
    }

    var board: Board { boards[boardIndex] }
    var assignments: [Assignment] {
        assigned.sorted { $0.value < $1.value }.map { Assignment(snapshot: candidates[$0.value].snapshot, zone: board.zones[$0.key]) }
    }

    private func reset(initialZone: Int? = nil) {
        let local = board.zones.indices.filter { board.zones[$0].screens == [anchor] }
        let primary = initialZone ?? (local.count == 1 ? local[0] : 0)
        assigned = board.zones.isEmpty ? [:] : [primary: 0]
        slot = board.zones.indices.first { assigned[$0] == nil } ?? primary
        cursor = min(1, candidates.count - 1)
        preview?()
    }

    func changeBoard(_ offset: Int) {
        guard boards.count > 1, offset != 0 else { return }
        boardIndex = (boardIndex + boards.count + offset) % boards.count
        reset()
    }

    func select(_ index: Int) {
        guard board.zones.indices.contains(index) else { return }
        slot = index
        notice = nil
        if let selected = assigned[slot] { cursor = selected }
        preview?()
    }

    func clear() {
        assigned[slot] = nil
        notice = nil
        preview?()
    }

    func sendCurrent() {
        guard board.zones.indices.contains(slot) else { return }
        confirm?([Assignment(snapshot: candidates[0].snapshot, zone: board.zones[slot])])
    }

    func assign(_ index: Int, identified: Bool = false) {
        guard candidates.indices.contains(index), !board.zones.isEmpty else { return }
        let item = candidates[index]
        if item.requiresClick && !identified {
            identify?(Display.containing(item.snapshot.frame, in: screens) ?? anchor)
            return
        }
        if !item.fits(board.zones[slot]) {
            notice = tr("这扇窗口的最小尺寸超过当前区域。", "This window's minimum size exceeds the selected zone.")
            return
        }
        notice = nil
        if let prior = assigned.first(where: { $0.value == index })?.key { assigned[prior] = assigned[slot] }
        assigned[slot] = index
        let count = board.zones.count
        if let next = (1...count).map({ (slot + $0) % count }).first(where: { assigned[$0] == nil }) { slot = next }
        cursor = candidates.indices.first(where: { !assigned.values.contains($0) }) ?? index
        preview?()
    }

    func handle(_ code: UInt16) {
        switch code {
        case 48: back?()
        case 123, 124:
            let count = board.zones.count
            if count > 0 { select((slot + count + (code == 123 ? -1 : 1)) % count) }
        case 125, 126:
            cursor = (cursor + candidates.count + (code == 125 ? 1 : -1)) % candidates.count
            outline?(candidates[cursor].snapshot.frame)
        case 49: assign(cursor)
        case 51, 117: clear()
        case 33, 30: changeBoard(code == 33 ? -1 : 1)
        case 36, 76: if !assigned.isEmpty { confirm?(assignments) }
        default: break
        }
    }
}

struct BoardView: View {
    @ObservedObject var picker: BoardPicker

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                IconAction(title: tr("返回布局", "Back"), symbol: "chevron.backward") { picker.back?() }
                Spacer()
                if picker.boards.count > 1 {
                    IconAction(title: tr("上一组", "Previous"), symbol: "chevron.left.circle") { picker.changeBoard(-1) }
                }
                if picker.boards.count > 1 {
                    Menu(picker.board.title) {
                        ForEach(picker.boards.indices, id: \.self) { index in
                            Button(picker.boards[index].title) { picker.changeBoard(index - picker.boardIndex) }
                        }
                    }.frame(width: 195)
                } else { Text(picker.board.title).font(.headline).lineLimit(1) }
                if picker.boards.count > 1 {
                    IconAction(title: tr("下一组", "Next"), symbol: "chevron.right.circle") { picker.changeBoard(1) }
                }
                Spacer()
                IconAction(title: tr("清空当前区域", "Clear zone"), symbol: "minus.circle") { picker.clear() }
                    .disabled(picker.assigned[picker.slot] == nil)
            }
            if let problem = picker.board.problem {
                Text(problem).foregroundStyle(ModaTheme.warning).frame(maxHeight: .infinity)
            } else {
                map.frame(height: 154)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(picker.candidates.indices, id: \.self) { index in
                                row(index).id(index)
                            }
                        }
                    }.scrollBounceBehavior(.basedOnSize).onChange(of: picker.cursor) { proxy.scrollTo(picker.cursor) }
                }
                Divider()
                if let notice = picker.notice {
                    Text(notice).font(.callout).foregroundStyle(ModaTheme.warning).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    let count = picker.assigned.count
                    VStack(alignment: .leading, spacing: 1) {
                        let zone = picker.board.zones[picker.slot]
                        if let label = picker.board.labels[zone.display.id] {
                            Text(verbatim: zone.screens.count > 1 ? tr("跨屏画布", "Spanning canvas") : label).lineLimit(1)
                        }
                        Text(tr("已选 \(count)／\(picker.board.zones.count)", "\(count) of \(picker.board.zones.count) assigned"))
                            .font(.callout).foregroundStyle(ModaTheme.quiet).monospacedDigit()
                    }
                    Spacer()
                    Button(tr("仅移当前窗", "Move current")) { picker.sendCurrent() }
                        .buttonStyle(ActionStyle())
                    Button(tr("应用布局", "Apply layout")) { picker.confirm?(picker.assignments) }
                        .buttonStyle(ActionStyle(prominent: true)).disabled(count == 0)
                }
            }
        }.padding(14).foregroundStyle(ModaTheme.ink)
            .background {
                ModaVisualEffectView(material: .popover, blendingMode: .behindWindow, state: .active, cornerRadius: 16)
            }
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ModaTheme.line))
    }

    private var map: some View {
        GeometryReader { proxy in
            let diagram = DisplayDiagram(screens: picker.board.displays, size: proxy.size, gap: picker.board.gap)
            ForEach(picker.board.displays, id: \.id) { display in
                ScreenOutline(frame: diagram.screen(display))
            }
            ForEach(picker.board.zones.indices, id: \.self) { index in
                let rect = diagram.zone(picker.board.zones[index])
                let active = index == picker.slot
                let chosen = picker.assigned[index]
                let color = active ? ModaTheme.tint : chosen == nil ? ModaTheme.quiet : TileTheme.companion
                Button { picker.select(index) } label: {
                    VStack(spacing: 2) {
                        Text(String(index + 1)).font(.system(size: 13, weight: .semibold))
                        if let chosen, rect.height > 46, rect.width > 50 {
                            Text(verbatim: name(chosen)).font(.caption).lineLimit(1).truncationMode(.middle)
                        }
                    }.foregroundStyle(color).padding(3)
                        .frame(width: rect.width, height: rect.height).clipped()
                        .background(color.opacity(active ? 0.15 : 0.09), in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(active ? ModaTheme.tint : .clear, lineWidth: 1.5))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).position(x: rect.midX, y: rect.midY)
                    .help(picker.board.labels[picker.board.zones[index].display.id] ?? picker.board.zones[index].display.name)
            }
        }
    }

    private func name(_ index: Int) -> String {
        let candidate = picker.candidates[index]
        let app = NSRunningApplication(processIdentifier: candidate.snapshot.window.pid)
        return candidate.title.isEmpty ? app?.localizedName ?? tr("窗口", "Window") : candidate.title
    }

    private func row(_ index: Int) -> some View {
        let candidate = picker.candidates[index]
        let app = NSRunningApplication(processIdentifier: candidate.snapshot.window.pid)
        let zone = picker.assigned.first(where: { $0.value == index })?.key
        return Button { picker.assign(index) } label: {
            HStack(spacing: 8) {
                if let icon = app?.icon { Image(nsImage: icon).resizable().frame(width: 23, height: 23) }
                Text(verbatim: name(index)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                if let zone { Text(String(zone + 1)).bold().foregroundStyle(TileTheme.companion) }
                else if candidate.requiresClick { Image(systemName: "cursorarrow.click").foregroundStyle(ModaTheme.quiet) }
            }.padding(.horizontal, 9).frame(height: 35)
                .background(index == picker.cursor ? ModaTheme.tint.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(name(index)).onHover { picker.outline?($0 ? candidate.snapshot.frame : nil) }
    }
}
