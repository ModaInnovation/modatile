import AppKit
import Testing
@testable import modaTile

struct ComparisonTests {
    private let display = Display(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 800),
                                  visible: CGRect(x: 0, y: 0, width: 1440, height: 760), primaryTop: 800)

    private func candidate(_ title: String, width: CGFloat, app: pid_t = getpid()) -> Candidate {
        let ref = WindowRef(element: AXUIElementCreateApplication(app))
        return Candidate(snapshot: Snapshot(window: ref, frame: display.workArea), title: title,
                         minimum: CGSize(width: width, height: 180))
    }

    @Test @MainActor func comparePreviewAndKeys() throws {
        let main = candidate("Draft", width: 720)
        let first = candidate("Research", width: 500, app: 1)
        let second = candidate("Notes", width: 740, app: 2)
        let list = WindowList(main: main, others: [first, second])
        let picker = PairPicker(list: list, display: display, gap: 10, tile: .left)
        var confirmed: Adjustment?
        picker.onConfirm = { confirmed = $0 }
        picker.handle(124)
        #expect(picker.tile == .wideLeft)
        #expect(picker.split?.first.width == 910)
        #expect(picker.split?.second.width == 500)
        picker.handle(125)
        #expect(picker.split?.tile == .top)
        #expect(confirmed == nil)
        picker.handle(36)
        let request = try #require(confirmed)
        #expect(request.first == main.snapshot)
        #expect(request.second == second.snapshot)
        #expect(request.split == picker.split)
        picker.handle(125)
        #expect(picker.selected == 0)
    }

    @Test @MainActor func verifyAmbiguousWindowBeforeConfirmation() {
        let main = candidate("Draft", width: 720)
        let reference = candidate("", width: 500, app: 1)
        let list = WindowList(main: main, others: [reference])
        let picker = PairPicker(list: list, display: display, gap: 10, tile: .fill)
        var asked = false, confirmed = false
        picker.onIdentify = { asked = true }
        picker.onConfirm = { _ in confirmed = true }
        picker.handle(36)
        #expect(asked && !confirmed)
        picker.select(0, identified: true)
        picker.handle(36)
        #expect(confirmed)
    }

    @Test @MainActor func noSpaceForEitherAxis() {
        let list = WindowList(main: candidate("Draft", width: 1440), others: [candidate("Ref", width: 720, app: 1)])
        let picker = PairPicker(list: list, display: display, gap: 10, tile: .top)
        var confirmed = false
        picker.onConfirm = { _ in confirmed = true }
        picker.handle(36)
        #expect(picker.split == nil)
        #expect(!confirmed)
    }

    @Test func ambiguousDesktopIdentity() {
        let snapshot = candidate("Draft", width: 720).snapshot
        let active = DesktopWindow(pid: getpid(), id: 21, frame: snapshot.frame)
        let sameBounds = DesktopWindow(pid: getpid(), id: 34, frame: snapshot.frame)
        #expect([active].uniqueID(for: snapshot) == 21)
        #expect([active, sameBounds].uniqueID(for: snapshot) == nil)
        #expect(Display.containing(display.workArea.offsetBy(dx: 2000, dy: 0), in: [display]) == nil)
    }
}
