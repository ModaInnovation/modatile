import AppKit
import Testing
@testable import modaTile

struct DisplayGroupTests {
    private func screen(_ id: UInt32, x: CGFloat = 0, y: CGFloat = 0, key: String, model: String = "fold") -> Display {
        let frame = CGRect(x: x, y: y, width: 1280, height: 800)
        return Display(id: id, frame: frame, visible: frame, primaryTop: 800, key: key, model: model, name: model)
    }

    @Test func officeStackAndReversedPorts() throws {
        let laptop = screen(1, key: "internal", model: "laptop")
        let top = screen(2, x: 1280, y: 800, key: "a")
        let bottom = screen(3, x: 1280, y: 0, key: "b")
        var office = DisplayGroup(name: "Office", screens: [bottom, laptop, top])
        office.slots[0].label = "Top"
        office.slots[0].templateID = Template.development.id
        let connected = [screen(5, x: 1280, y: 0, key: "a"), laptop, screen(4, x: 1280, y: 800, key: "b")]
        let board = office.board(screens: connected, templates: [.development], gap: 10, separateSpaces: true)
        #expect(board.problem == nil)
        #expect(board.zones.count == 5)
        #expect(board.labels[4] == "Top")
        #expect(board.zones.prefix(3).allSatisfy { $0.display.id == 4 && $0.frame.minY < 0 })
        #expect(board.zones.allSatisfy { $0.display.workArea.contains($0.frame) })
        #expect(office.board(screens: [laptop, top], templates: [.development], gap: 10, separateSpaces: false).zones.isEmpty)
        #expect(office.board(screens: connected, templates: [], gap: 10, separateSpaces: false).problem != nil)
    }

    @Test func consistentDiagramSpacing() {
        let display = Display(id: 2, frame: CGRect(x: -1280, y: 800, width: 1280, height: 800),
                              visible: CGRect(x: -1210, y: 812, width: 1210, height: 758), primaryTop: 800)
        let screens = [display, screen(3, x: -1280, key: "lower")]
        for gap: CGFloat in [0, 10, 32] {
            let board = Board(.development, on: display, gap: gap)
            let diagram = DisplayDiagram(screens: screens, size: CGSize(width: 580, height: 190), gap: board.gap)
            let screenFrame = diagram.screen(display)
            let frames = board.zones.map(diagram.zone)
            let outer = frames.reduce(CGRect.null) { $0.union($1) }
            #expect(outer.matches(screenFrame.insetBy(dx: 5, dy: 5), tolerance: 0.001))
            #expect(abs(frames[1].minX - frames[0].maxX - 2) < 0.001)
            #expect(abs(frames[2].minY - frames[1].maxY - 2) < 0.001)
            #expect(frames[1].minX == frames[2].minX)
        }
    }

    @Test func sideBySideIdenticalIDsAndMissingDisplay() {
        let left = screen(2, x: -1280, y: 150, key: "duplicate")
        let right = screen(3, key: "duplicate")
        var group = DisplayGroup(name: "Desk", screens: [right, left])
        let matches = group.matched(to: [right, left])
        #expect(matches[group.slots[0].id] == left)
        #expect(matches[group.slots[1].id] == right)
        #expect(group.matched(to: [left]).isEmpty)
        group.slots[0].included = false
        let board = group.board(screens: [right, left], templates: [], gap: 0, separateSpaces: true)
        #expect(board.zones.count == 1)
        #expect(board.zones.first?.display == right)
    }

    @Test func canvasAndIndependentSpaces() {
        let first = screen(2, x: -1280, y: 100, key: "a")
        let second = screen(3, key: "b")
        let screens = [first, second]
        var group = DisplayGroup(name: "Fold", screens: screens)
        group.slots[0].spans = true
        group.slots[1].spans = true
        let span = group.board(screens: screens, templates: [], gap: 10, separateSpaces: false)
        #expect(span.zones.first?.frame == CGRect(x: -1270, y: 10, width: 2540, height: 680))
        #expect(span.zones.first?.screens.count == 2)
        #expect(group.board(screens: screens, templates: [], gap: 10, separateSpaces: true).zones.isEmpty)
        let up = screen(4, y: 800, key: "a")
        #expect(DisplayGroup.canvasArea([up, second]) == CGRect(x: 0, y: -800, width: 1280, height: 1600))
        #expect(DisplayGroup.canvasArea([screen(4, x: -1290, key: "a"), second]) == nil)
        #expect(DisplayGroup.canvasArea([second]) == nil)
    }

    @Test @MainActor func groupPersistenceAndRouting() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let screens = [screen(1, key: "a"), screen(2, x: 1280, key: "b")]
        var group = DisplayGroup(name: "Office", screens: screens)
        group.slots[1].templateID = Template.development.id
        let store = Templates(defaults: defaults)
        store.groups = [group]
        let reopened = Templates(defaults: defaults)
        #expect(reopened.groups == [group])
        let boards = reopened.boards(on: screens[0], screens: screens, gap: 10, separateSpaces: true)
        let office = try #require(boards.first)
        #expect(office.zones.count == 4)
        let snapshot = Snapshot(window: WindowRef(element: AXUIElementCreateApplication(getpid())), frame: screens[0].workArea)
        let candidate = Candidate(snapshot: snapshot, title: "Draft", minimum: .zero)
        let picker = BoardPicker(boards: boards, list: WindowList(main: candidate, others: []), anchor: screens[0], screens: screens)
        var applied: [Assignment] = []
        picker.confirm = { applied = $0 }
        picker.select(2)
        picker.sendCurrent()
        #expect(applied.count == 1)
        #expect(applied.first?.zone.display == screens[1])
        #expect(applied.first?.snapshot == snapshot)
    }
}
