import AppKit
import ModaAppCore

// 候选面板只修改草稿。首窗和已有窗口占用的区域始终保留。
@MainActor final class FillPicker: ObservableObject {
    let board: Board
    let first: Placement
    let initial: Int
    let locked: Set<Int>
    let slots: [Int]
    let candidates: [Candidate]
    let screens: [Display]
    var shortcut: String?
    var singleClickApply = false
    @Published private(set) var slot: Int
    @Published private(set) var cursor = 0
    @Published private(set) var selected: [Int: Snapshot] = [:]
    @Published private(set) var notice: String?
    @Published var interactive = false
    var changed: (() -> Void)?
    var outline: ((CGRect?) -> Void)?
    var identify: ((Display) -> Void)?
    var confirm: (() -> Void)?
    var cancel: (() -> Void)?
    var expand: (() -> Void)?
    private var picking: Int?

    init?(board: Board, initial: Int, first: Placement, list: WindowList, screens: [Display], desktop: [DesktopWindow]) {
        guard board.zones.indices.contains(initial), board.problem == nil, let id = first.desktopID,
              first.before.window == list.main.snapshot.window, list.main.snapshot.desktopID == id,
              list.main.snapshot.frame == first.after else { return nil }
        var occupied: Set<Int> = [initial]
        for (index, zone) in board.zones.enumerated() where index != initial {
            if zone.frame.intersects(first.after) || desktop.contains(where: { $0.id != id && $0.occupies(zone.frame) }) {
                occupied.insert(index)
            }
        }
        let free = board.zones.indices.filter { !occupied.contains($0) }
        let choices = list.others.filter { item in
            guard item.snapshot.window != first.before.window, item.snapshot.desktopID != id else { return false }
            return !board.zones.contains { item.snapshot.frame.matches($0.frame, tolerance: 3) }
        }
        guard !choices.isEmpty, let start = free.first(where: { index in
            choices.contains { $0.fits(board.zones[index]) }
        }) else { return nil }
        self.board = board
        self.first = first
        self.initial = initial
        self.locked = occupied
        self.slots = free
        self.slot = start
        self.screens = screens
        self.candidates = choices
        resetCursor()
    }

    var zone: Zone { board.zones[slot] }
    var complete: Bool { selected.count == slots.count }
    var assignments: [Assignment] {
        selected.sorted { $0.key < $1.key }.map { Assignment(snapshot: $0.value, zone: board.zones[$0.key]) }
    }

    // 同屏优先，各屏内沿用窗口前后顺序。已经选过的窗口只能占一格。
    var choices: [Int] {
        let available = candidates.indices.filter { index in
            !selected.values.contains { $0.window == candidates[index].snapshot.window }
        }
        var nearby = [Int](), other = [Int](), tooLarge = [Int]()
        for index in available {
            let item = candidates[index]
            if !item.fits(zone) { tooLarge.append(index) }
            else if let display = Display.containing(item.snapshot.frame, in: screens), zone.screens.contains(display) { nearby.append(index) }
            else { other.append(index) }
        }
        return nearby + other + tooLarge
    }

    private func resetCursor() {
        cursor = choices.first ?? -1
        notice = nil
        changed?()
    }

    func select(_ index: Int) {
        guard slots.contains(index) else { return }
        slot = index
        resetCursor()
    }

    func clear() {
        selected[slot] = nil
        resetCursor()
    }

    func choose(_ index: Int, applyImmediately: Bool = false) {
        guard !complete, choices.contains(index) else { return }
        let item = candidates[index]
        guard item.fits(zone) else {
            notice = tr("这扇窗口放不下，请换一个区域。", "This window needs a larger zone.")
            return
        }
        if item.requiresClick || item.snapshot.desktopID == nil {
            picking = index
            identify?(Display.containing(item.snapshot.frame, in: screens) ?? zone.display)
        } else {
            assign(item.snapshot)
            if applyImmediately { confirm?() }
        }
    }

    func identifyOriginal(_ hit: Snapshot?) {
        defer { picking = nil }
        guard let index = picking, let hit, hit.desktopID != nil else {
            notice = tr("无法确认窗口，请重新点选。", "Could not identify this window. Try again.")
            return
        }
        let original = candidates[index].snapshot
        guard original.window == hit.window, original.frame == hit.frame,
              original.desktopID == nil || original.desktopID == hit.desktopID else {
            notice = tr("请点选刚才选中的那扇窗口。", "Click the original window you selected.")
            return
        }
        assign(hit)
    }

    private func assign(_ snapshot: Snapshot) {
        selected[slot] = snapshot
        if let next = slots.first(where: { selected[$0] == nil }) { slot = next }
        resetCursor()
    }

    func handle(_ code: UInt16) {
        switch code {
        case 123, 124:
            guard let current = slots.firstIndex(of: slot) else { return }
            select(slots[(current + (code == 123 ? -1 : 1) + slots.count) % slots.count])
        case 125, 126:
            guard !complete else { return }
            let items = choices
            guard let current = items.firstIndex(of: cursor) else { return }
            cursor = items[(current + (code == 125 ? 1 : -1) + items.count) % items.count]
            outline?(candidates[cursor].snapshot.frame)
        case 49: choose(cursor)
        case 51, 117: clear()
        case 36, 76:
            if selected.isEmpty { choose(cursor) } else { confirm?() }
        case 48: expand?()
        default: break
        }
    }
}

extension Candidate {
    func fits(_ zone: Zone) -> Bool {
        minimum.width <= zone.frame.width && minimum.height <= zone.frame.height
    }
}

extension DesktopWindow {
    func occupies(_ area: CGRect) -> Bool { frame.matches(area, tolerance: 3) }
}
