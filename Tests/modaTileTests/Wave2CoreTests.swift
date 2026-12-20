import AppKit
import ModaPermissions
import Testing
@testable import modaTile

struct Wave2CoreTests {
    private let primary = Display(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visible: CGRect(x: 0, y: 0, width: 1440, height: 875),
        primaryTop: 900,
        key: "primary"
    )
    private let external = Display(
        id: 2,
        frame: CGRect(x: 1440, y: 0, width: 2560, height: 1440),
        visible: CGRect(x: 1440, y: 0, width: 2560, height: 1415),
        primaryTop: 900,
        key: "external"
    )

    private func placement(id: UInt32, before: CGRect, after: CGRect, tile: Tile = .left) -> Placement {
        let window = WindowRef(element: AXUIElementCreateApplication(pid_t(id)))
        let snapshot = Snapshot(window: window, frame: before, desktopID: id)
        return Placement(before: snapshot, after: after, display: primary, tile: tile, desktopID: id)
    }

    @Test func cycleStateCyclesAndResetsOnTimeoutWindowOrSide() {
        var cycle = TileCycleState()
        let t0 = Date(timeIntervalSince1970: 1000)

        // Same window, left side within 1.5s: 1/2 -> 2/3 -> 1/3 -> 1/2
        #expect(cycle.next(side: .left, windowKey: "w1", now: t0) == .left)
        #expect(cycle.next(side: .left, windowKey: "w1", now: t0.addingTimeInterval(0.4)) == .wideLeft)
        #expect(cycle.next(side: .left, windowKey: "w1", now: t0.addingTimeInterval(1.0)) == .narrowLeft)
        #expect(cycle.next(side: .left, windowKey: "w1", now: t0.addingTimeInterval(1.8)) == .left)

        // Timeout >= 1.5s resets to 1/2
        #expect(cycle.next(side: .left, windowKey: "w1", now: t0.addingTimeInterval(3.3)) == .left)

        // Different side resets to right 1/2 and cycles
        #expect(cycle.next(side: .right, windowKey: "w1", now: t0.addingTimeInterval(3.5)) == .right)
        #expect(cycle.next(side: .right, windowKey: "w1", now: t0.addingTimeInterval(3.9)) == .wideRight)
        #expect(cycle.next(side: .right, windowKey: "w1", now: t0.addingTimeInterval(4.3)) == .narrowRight)

        // Different window resets to 1/2
        #expect(cycle.next(side: .right, windowKey: "w2", now: t0.addingTimeInterval(4.5)) == .right)
    }

    @Test func edgeSnapDetectsSidesCornersTopFlanksAndCenterDock() {
        // Left & right 12pt edges
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 4, y: 400), in: primary) == .tile(.left))
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 12, y: 400), in: primary) == .tile(.left))
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 13, y: 400), in: primary) == nil)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 1435, y: 400), in: primary) == .tile(.right))

        // Four 48x48 corners
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 20, y: 860), in: primary) == .tile(.topLeft))
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 1420, y: 860), in: primary) == .tile(.topRight))
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 20, y: 20), in: primary) == .tile(.bottomLeft))
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 1420, y: 20), in: primary) == .tile(.bottomRight))

        // Top 40pt hot zone: center triggers strip dock, flanks trigger fill
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 720, y: 865), in: primary, stripWidth: 588) == .stripDock)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 720, y: 895), in: primary, stripWidth: 588) == .stripDock)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 200, y: 865), in: primary, stripWidth: 588) == .tile(.fill))
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 1240, y: 865), in: primary, stripWidth: 588) == .tile(.fill))

        // When no strip contents exist, center also previews fill
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 720, y: 865), in: primary, hasStripContents: false) == .tile(.fill))

        // Interior stays nil (normal window move never triggers)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 720, y: 500), in: primary) == nil)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 720, y: 830), in: primary) == nil)

        // Snap dock sits flush against top of visible frame (zero 12pt gap)
        let dock = primary.dragPanelFrame(size: CGSize(width: 588, height: 96))
        #expect(dock.maxY == primary.visible.maxY)
    }

    @Test func undoStackCapsAtTenAndFreeDragDoesNotPollute() {
        var history = PlacementHistory()
        let initialFree = CGRect(x: 100, y: 120, width: 640, height: 480)
        let firstSnap = CGRect(x: 0, y: 0, width: 720, height: 875)
        let secondSnap = CGRect(x: 0, y: 0, width: 960, height: 875)

        // First snap remembers original free frame; second snap preserves it
        history.record([placement(id: 1, before: initialFree, after: firstSnap, tile: .left)], as: .placement)
        history.record([placement(id: 1, before: firstSnap, after: secondSnap, tile: .wideLeft)], as: .placement)
        #expect(history.originalFrame(for: "cg:1") == initialFree)
        #expect(history.undoStack.count == 2)

        // Push 10 more entries -> total capped at 10
        for step in 2...11 {
            let rect = CGRect(x: CGFloat(step * 10), y: 20, width: 500, height: 400)
            history.record([placement(id: UInt32(step), before: initialFree, after: rect, tile: .center)], as: .placement)
        }
        #expect(history.undoStack.count == PlacementHistory.maxUndoDepth)
        #expect(history.undo.first?.desktopID == 11)

        // Free drag must NOT push to or overwrite undo stack, and clears originalFrame for that window
        history.recordFreeDrag(windowKey: "cg:1")
        #expect(history.undoStack.count == PlacementHistory.maxUndoDepth)
        #expect(history.undo.first?.desktopID == 11)
        #expect(history.originalFrame(for: "cg:1") == nil)

        // Undo pops LIFO
        history.finishUndo()
        #expect(history.undoStack.count == 9)
        #expect(history.undo.first?.desktopID == 10)
    }

    @Test func onboardingDoesNotPopupForDisabledLoginItem() {
        #expect(TileController.shouldShowOnboardingOnLaunch(hasCompletedOnboarding: true, access: .full) == false)
        #expect(TileController.shouldShowOnboardingOnLaunch(hasCompletedOnboarding: true, access: .limited) == false)
        #expect(TileController.shouldShowOnboardingOnLaunch(hasCompletedOnboarding: false, access: .full) == true)
        #expect(TileController.shouldShowOnboardingOnLaunch(hasCompletedOnboarding: true, access: .basic) == true)
    }

    @Test func adjacentDisplayOrderingAndMovedFrame() {
        #expect(Display.adjacent(to: primary, in: [external, primary], direction: 1) == external)
        #expect(Display.adjacent(to: primary, in: [external, primary], direction: -1) == external)
        #expect(Display.adjacent(to: external, in: [external, primary], direction: 1) == primary)
        #expect(Display.adjacent(to: primary, in: [primary], direction: 1) == nil)

        let moved = Display.movedFrame(CGRect(x: 100, y: 100, width: 800, height: 600), from: primary, to: external, gap: 10)
        #expect(external.workArea.insetBy(dx: 10, dy: 10).contains(moved))
    }

    @Test @MainActor func fillPickerSingleClickAppliesImmediately() throws {
        let board = Board(Template.development, on: primary, gap: 10)
        let firstWindow = WindowRef(element: AXUIElementCreateApplication(1))
        let secondWindow = WindowRef(element: AXUIElementCreateApplication(2))
        let first = Placement(
            before: Snapshot(window: firstWindow, frame: primary.workArea, desktopID: 1),
            after: board.zones[0].frame,
            display: primary,
            tile: .fill,
            desktopID: 1
        )
        let list = WindowList(
            main: Candidate(snapshot: first.current, title: "Main", minimum: .zero),
            others: [Candidate(snapshot: Snapshot(window: secondWindow, frame: CGRect(x: 20, y: 20, width: 600, height: 400), desktopID: 2), title: "Other", minimum: .zero)]
        )
        let picker = try #require(FillPicker(board: board, initial: 0, first: first, list: list, screens: [primary], desktop: []))
        picker.singleClickApply = true
        var applied = false
        picker.confirm = { applied = true }
        picker.choose(0, applyImmediately: picker.singleClickApply)
        #expect(applied == true)
    }

    @Test func nativeTilingDetectorHonorsDefaults() {
        let domain = UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(false, forKey: "EnableTilingByEdgeDrag")
        #expect(NativeTilingDetector.isEdgeDragTilingEnabled(defaults: defaults) == false)
        defaults.set(true, forKey: "EnableTilingByEdgeDrag")
        #expect(NativeTilingDetector.isEdgeDragTilingEnabled(defaults: defaults) == true)
    }
}
