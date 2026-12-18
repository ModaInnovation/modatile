import AppKit
import Testing
@testable import modaTile

@MainActor struct FillPickerTests {
    private let screen = Display(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                 visible: CGRect(x: 0, y: 0, width: 1440, height: 900), primaryTop: 900)
    private let other = Display(id: 2, frame: CGRect(x: 1440, y: 0, width: 1440, height: 900),
                                visible: CGRect(x: 1440, y: 0, width: 1440, height: 900), primaryTop: 900)
    private var board: Board { Board(Template.development, on: screen, gap: 10) }

    private func candidate(_ id: UInt32, frame: CGRect = CGRect(x: 80, y: 90, width: 700, height: 490),
                           title: String = "Document", minimum: CGSize = .zero) -> Candidate {
        let window = WindowRef(element: AXUIElementCreateApplication(pid_t(id)))
        let snapshot = Snapshot(window: window, frame: frame, desktopID: id)
        return Candidate(snapshot: snapshot, title: title, minimum: minimum)
    }

    private func picker(_ others: [Candidate], occupied: [DesktopWindow] = []) -> FillPicker? {
        let before = candidate(1).snapshot
        let first = Placement(before: before, after: board.zones[0].frame, display: screen, tile: .fill, desktopID: 1)
        let main = Candidate(snapshot: first.current, title: "Editor", minimum: .zero)
        return FillPicker(board: board, initial: 0, first: first, list: WindowList(main: main, others: others),
                          screens: [screen, other], desktop: occupied)
    }

    @Test func occupiedZonesAndDuplicateCandidatesAreExcluded() throws {
        let occupied = board.zones[1].frame
        let sameSpot = candidate(2, frame: occupied)
        let desktop = [DesktopWindow(pid: 2, id: 2, frame: occupied)]
        let fill = try #require(picker([candidate(1), sameSpot, candidate(3)], occupied: desktop))
        #expect(fill.slots == [2])
        #expect(fill.choices.count == 1)
        fill.select(0)
        #expect(fill.slot == 2)
        fill.choose(0)
        #expect(fill.assignments.first?.snapshot.desktopID == 3)
        #expect(fill.assignments.first?.zone.frame == board.zones[2].frame)
        #expect(picker([sameSpot], occupied: desktop) == nil)
        #expect(picker([candidate(3)], occupied: desktop + [DesktopWindow(pid: 4, id: 4, frame: board.zones[2].frame)]) == nil)
    }

    @Test func prioritizeNearbyCandidatesAndKnownSizes() throws {
        let remote = candidate(2, frame: CGRect(x: 1800, y: 40, width: 640, height: 580))
        let tall = candidate(3, minimum: CGSize(width: 400, height: 500))
        let fill = try #require(picker([remote, tall, candidate(4)]))
        #expect(fill.choices == [2, 0, 1])
        fill.choose(1)
        #expect(fill.notice != nil)
        #expect(fill.assignments.isEmpty)
        fill.handle(124)
        #expect(fill.slot == 2)
        fill.choose(1)
        #expect(fill.selected[2]?.desktopID == 3)
        #expect(!fill.choices.contains(1))
        #expect(fill.slot == 1)
        #expect(picker([tall])?.slot == 2)
    }

    @Test func keyboardUsesDraftUntilExplicitConfirmation() throws {
        let fill = try #require(picker([candidate(2), candidate(3)]))
        var confirmed = [Assignment]()
        fill.confirm = { confirmed = fill.assignments }
        defer { fill.confirm = nil }
        fill.handle(125)
        fill.handle(49)
        fill.handle(49)
        #expect(fill.complete)
        #expect(confirmed.isEmpty)
        fill.handle(51)
        #expect(!fill.complete)
        fill.handle(49)
        fill.handle(36)
        #expect(confirmed.map(\.snapshot.desktopID) == [3, 2])
        #expect(confirmed.map(\.zone.frame) == board.zones.dropFirst().map(\.frame))
    }

    @Test func originalClickMustMatchElementNumberAndBounds() throws {
        let blank = candidate(2, title: "")
        let fill = try #require(picker([blank, candidate(3)]))
        var requested = 0
        fill.identify = { _ in requested += 1 }
        var changed = blank.snapshot
        changed.desktopID = 99
        for wrong in [changed, candidate(3).snapshot, candidate(2, frame: screen.workArea).snapshot] {
            fill.choose(0)
            fill.identifyOriginal(wrong)
            #expect(fill.selected.isEmpty)
        }
        fill.choose(0)
        fill.identifyOriginal(blank.snapshot)
        #expect(requested == 4)
        #expect(fill.selected[1] == blank.snapshot)
    }

    @Test func expandedLayoutKeepsOriginalUndoAndSourceScreen() {
        let original = candidate(1, frame: other.workArea).snapshot
        var first = Placement(before: original, after: board.zones[0].frame, display: screen, tile: .left, desktopID: 1)
        first.trackSource(in: [screen, other])
        #expect(first.requiredDisplays == [other])
        let continued = Placement(before: first.current, after: board.zones[1].frame, display: screen, tile: .fill,
                                  desktopID: 1, requiredDisplays: [screen])
        let merged = continued.extending(first)
        #expect(merged.before == original)
        #expect(merged.after == continued.after)
        #expect(merged.requiredDisplays == [screen, other])
        let unrelated = Placement(before: candidate(3).snapshot, after: screen.workArea, display: screen, tile: .fill)
        #expect(unrelated.extending(first).before == unrelated.before)
    }
}
