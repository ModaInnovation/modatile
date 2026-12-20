import AppKit
import Carbon.HIToolbox
import ModaHotKey
import Testing
@testable import modaTile

struct WindowGroupTests {
    private func display(_ id: UInt32, x: CGFloat = 0, y: CGFloat = 0) -> Display {
        let frame = CGRect(x: x, y: y, width: 1440, height: 900)
        return Display(id: id, frame: frame, visible: frame, primaryTop: 900, key: String(id), model: id == 1 ? "Mac" : "Fold")
    }

    private func placement(_ id: UInt32) -> Placement {
        let window = WindowRef(element: AXUIElementCreateApplication(pid_t(id)))
        let screen = display(1)
        let before = Snapshot(window: window, frame: screen.workArea)
        return Placement(before: before, after: screen.workArea, display: screen, tile: .fill, desktopID: id)
    }

    @Test func groupAndUndoHaveIndependentLifetimes() {
        var history = PlacementHistory()
        let pair = [placement(1), placement(2)]
        history.record(pair, as: .comparison)
        #expect(history.comparing)
        #expect(history.group.map(\.desktopID) == [1, 2])
        history.record([placement(3)], as: .layout)
        #expect(!history.comparing)
        #expect(history.last?.desktopID == 3)
        history.finishUndo()
        #expect(history.comparing)
        #expect(history.undo.map(\.desktopID) == [1, 2])
        #expect(history.group.map(\.desktopID) == [1, 2])
        history.record([placement(3), placement(4)], as: .placement)
        history.finishUndo()
        #expect(history.group.map(\.desktopID) == [1, 2])
        history.finishUndo()
        #expect(history.undo.isEmpty)
        #expect(history.group.isEmpty)
    }

    @Test func recallStatusKeepsPartialResultsVisible() {
        let result = RecallResult(returned: 2, skipped: [.offSpace, .permission], mainFailure: .unavailable)
        let message = result.message
        #expect(message.contains("2"))
        #expect(message.contains(RecallFailure.offSpace.reason))
        #expect(message.contains(RecallFailure.permission.reason))
        #expect(message.contains(RecallFailure.unavailable.reason))
        #expect(!message.contains(RecallFailure.focus.reason))
    }

    @Test func skippedUndoKeepsGroupAndRetriesOnlyMissingDisplays() {
        var history = PlacementHistory()
        history.record([placement(1), placement(2)], as: .comparison)
        history.finishUndo(failures: [0: .offSpace, 1: .permission])
        #expect(history.group.count == 2)
        #expect(history.undo.count == 2)
        history.finishUndo(failures: [1: .offSpace])
        #expect(history.undo.map(\.desktopID) == [2])
        #expect(history.last == nil)
        #expect(history.group.count == 2)
        history.finishUndo()
        #expect(history.group.isEmpty)
        history.record([placement(1), placement(2)], as: .layout)
        history.finishUndo(failures: [0: .changed, 1: .changed])
        #expect(history.undo.isEmpty)
        #expect(history.group.count == 2)
    }

    @Test func missingDisplayRemainsForPartialRecovery() {
        var history = PlacementHistory()
        history.record([placement(1), placement(2)], as: .layout)
        history.finishUndo(failures: [0: .displayMissing, 1: .changed])
        #expect(history.undo.map(\.desktopID) == [1])
        #expect(history.group.count == 2)
    }

    @Test func reselectOnlyAmongParticipatingWindows() {
        var history = PlacementHistory()
        let group = [placement(3), placement(4), placement(5)]
        history.record(group, as: .layout)
        history.needsMain = true
        let unrelated = history.selectMain(placement(6).before.window)
        #expect(!unrelated)
        #expect(history.needsMain)
        let selected = history.selectMain(group[2].before.window)
        #expect(selected)
        #expect(!history.needsMain)
        #expect(history.group.map(\.desktopID) == [5, 3, 4])
        #expect(history.undo.map(\.desktopID) == [3, 4, 5])
        history.finishUndo()
        #expect(history.group.isEmpty)
    }

    @Test @MainActor func currentScreenPrefillWithIdenticalExternalDisplays() throws {
        let mac = display(1)
        let top = display(2, x: 1440, y: 900)
        let bottom = display(3, x: 1440)
        let screens = [bottom, top, mac]
        var group = DisplayGroup(name: "Office", screens: screens)
        let candidates = (1...3).map { Candidate(snapshot: placement(UInt32($0)).before, title: String($0), minimum: .zero) }
        let list = WindowList(main: candidates[0], others: Array(candidates.dropFirst()))
        func picker() -> BoardPicker {
            let board = group.board(screens: screens, templates: [.development], gap: 10, separateSpaces: true)
            return BoardPicker(boards: [board], list: list, anchor: mac, screens: screens)
        }
        let office = picker()
        #expect(office.assigned == [1: 0])
        #expect(office.slot == 0)
        office.handle(49)
        office.handle(49)
        #expect(office.assignments.map(\.zone.display) == [mac, top, bottom])
        office.select(0)
        office.assign(0)
        #expect(office.assignments.first?.zone.display == top)
        group.slots[1].templateID = Template.development.id
        #expect(picker().assigned == [0: 0])
    }

    @Test @MainActor func continueAtDroppedZone() throws {
        let screen = display(1)
        var placed = placement(1)
        var history = PlacementHistory()
        for board in [Board(Template.development, on: screen, gap: 10), Board(LayoutPreset.quarters, on: screen, gap: 10)] {
            history.record([placed], as: .layout, continuing: board, zone: board.zones[2].frame)
            let next = try #require(history.continuation)
            let snapshot = Snapshot(window: placed.before.window, frame: placed.after, desktopID: placed.desktopID)
            let list = WindowList(main: Candidate(snapshot: snapshot, title: "Doc", minimum: .zero), others: [])
            let picker = BoardPicker(boards: [next.board], list: list, anchor: screen, screens: [screen], initialZone: next.index)
            #expect(picker.assigned == [2: 0])
            #expect(picker.slot == 0)
            #expect(picker.assignments.first?.snapshot.desktopID == placed.desktopID)
            history.finishUndo()
            #expect(history.continuation == nil)
        }
        placed.desktopID = nil
        let board = Board(Template.development, on: screen, gap: 10)
        history.record([placed], as: .layout, continuing: board, zone: board.zones[0].frame)
        #expect(history.continuation == nil)
    }

    @Test @MainActor func candidateMinimumSizeBlocksOnlySelectedZone() throws {
        let screen = display(1)
        let main = Candidate(snapshot: placement(1).before, title: "Editor", minimum: .zero)
        let reference = Candidate(snapshot: placement(2).before, title: "Reference", minimum: CGSize(width: 900, height: 180))
        let list = WindowList(main: main, others: [reference])
        let board = Board(LayoutPreset.wideLeft, on: screen, gap: 10)
        let picker = BoardPicker(boards: [board], list: list, anchor: screen, screens: [screen])
        picker.assign(1)
        #expect(picker.assigned == [0: 0])
        #expect(picker.notice != nil)
        picker.select(0)
        picker.assign(1)
        #expect(picker.assigned == [0: 1])
        #expect(picker.notice == nil)
    }

    @Test @MainActor func legacyShortcutsAndClearedBinding() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var prior: [Action: KeyCombo] = [.layout: Action.recall.standard]
        defaults.set(try JSONEncoder().encode(prior), forKey: "shortcuts")
        let loadedFirst = Shortcuts.makeModaTile(defaults: defaults)
        #expect(loadedFirst.bindings[.layout] == Action.recall.standard)
        #expect(loadedFirst.bindings[.recall] == nil)
        #expect(loadedFirst.bindings[.leftHalf] == Action.leftHalf.standard)
        prior[.layout] = Action.layout.standard
        defaults.set(try JSONEncoder().encode(prior), forKey: "shortcuts")
        defaults.removeObject(forKey: Shortcuts.recallMigrationKey)
        defaults.removeObject(forKey: Shortcuts.directShortcutsMigrationKey)
        let keys = Shortcuts.makeModaTile(defaults: defaults)
        #expect(keys.bindings[.undo] == nil)
        #expect(keys.bindings[.recall]?.display == "⌃⌥R")
        keys.assign(nil, to: .recall)
        let reloaded = Shortcuts.makeModaTile(defaults: defaults)
        #expect(reloaded.bindings[.recall] == nil)
        #expect(reloaded.bindings[.layout] == Action.layout.standard)
        #expect(reloaded.bindings[.undo] == nil)
    }

    @Test @MainActor func rawLegacyUserDefaultsShortcutsPayloadDecodedLosslessly() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        // 模拟旧版 modaTile 写入的原始 UserDefaults["shortcuts"] JSON（含中文 Space 名称与无 recall 键）。
        let rawJSON = """
        ["layout",{"code":\(kVK_Space),"modifiers":\(optionKey),"name":"空格"},"undo",{"code":\(kVK_ANSI_U),"modifiers":\(controlKey | optionKey),"name":"U"}]
        """
        defaults.set(Data(rawJSON.utf8), forKey: "shortcuts")
        let keys = Shortcuts.makeModaTile(defaults: defaults)
        #expect(keys.bindings[.layout]?.code == UInt32(kVK_Space))
        #expect(keys.bindings[.layout]?.modifiers == UInt32(optionKey))
        #expect(keys.bindings[.undo]?.code == UInt32(kVK_ANSI_U))
        #expect(keys.bindings[.undo]?.display == "⌃⌥U")
        #expect(keys.bindings[.recall] == Action.recall.standard)
        keys.reset()
        #expect(keys.bindings[.layout] == Action.layout.standard)
        #expect(keys.bindings[.undo] == Action.undo.standard)
        #expect(keys.bindings[.recall] == Action.recall.standard)
    }
}
