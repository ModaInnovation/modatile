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

    @Test func resizedWindowIsRememberedAgainForRestore() {
        var history = PlacementHistory()
        let first = CGRect(x: 100, y: 100, width: 640, height: 480)
        let resized = CGRect(x: 200, y: 150, width: 900, height: 600)
        let left = CGRect(x: 0, y: 0, width: 720, height: 875)
        let wide = CGRect(x: 0, y: 0, width: 960, height: 875)

        history.record([placement(id: 7, before: first, after: left)], as: .placement)
        // Cycling and small self-adjustments by the app keep the first free frame.
        history.record([placement(id: 7, before: left.insetBy(dx: 2, dy: 2), after: wide)], as: .placement)
        #expect(history.originalFrame(for: "cg:7") == first)
        // Undo puts the window back at `left`; tiling again from there still keeps it.
        history.finishUndo()
        history.record([placement(id: 7, before: left, after: wide)], as: .placement)
        #expect(history.originalFrame(for: "cg:7") == first)
        // The user resized the tiled window by hand, so that is the size to return to.
        history.record([placement(id: 7, before: resized, after: left)], as: .placement)
        #expect(history.originalFrame(for: "cg:7") == resized)
    }

    @Test func pointerAtVeryTopStillSnaps() {
        // AppKit reports y == frame.maxY when the pointer is pushed against the top of the screen.
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 200, y: 900), in: primary) == .tile(.fill))
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 720, y: 900), in: primary) == .stripDock)
        let upper = Display(id: 5, frame: CGRect(x: 0, y: 900, width: 1440, height: 900),
                            visible: CGRect(x: 0, y: 900, width: 1440, height: 875), primaryTop: 900, key: "above")
        #expect([upper, primary].first { $0.holds(CGPoint(x: 200, y: 900)) } == primary)
    }

    @Test func edgeSnappingNeedsAutomaticTrigger() {
        #expect(Trigger.allCases.filter(\.snapsToEdges) == [.automatic])
    }

    @Test func edgesStaySnappableBesideAVisibleStrip() {
        let strip = primary.dragPanelFrame(size: CGSize(width: 776, height: 96))
        func edge(_ x: CGFloat, _ y: CGFloat) -> Tile? {
            let point = CGPoint(x: x, y: y)
            return EdgeSnapDetector.edgeTile(EdgeSnapDetector.zone(for: point, in: primary, stripWidth: 776), at: point, besideStrip: strip)
        }
        #expect(edge(4, 400) == .left)
        #expect(edge(1436, 400) == .right)
        #expect(edge(20, 860) == .topLeft)
        #expect(edge(720, 4) == .bottom)
        #expect(edge(200, 895) == .fill)
        // The menu bar right above the strip belongs to the strip, even past its center hot zone.
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: strip.minX + 10, y: 895), in: primary, stripWidth: 776) == .tile(.fill))
        #expect(edge(strip.minX + 10, 895) == nil)
        #expect(edge(720, 500) == nil)
    }

    @Test func minimumSizeNoticeIgnoresCharacterGridRounding() {
        let target = CGSize(width: 720, height: 875)
        #expect(!CGSize(width: 714, height: 862).exceeds(target))
        #expect(CGSize(width: 900, height: 875).exceeds(target))
    }

    @Test func restoreFrameFromDisconnectedDisplayStaysVisible() {
        let onExternal = external.flipped(CGRect(x: 2000, y: 300, width: 800, height: 600))
        let current = CGRect(x: 0, y: 25, width: 720, height: 875)
        #expect(Display.reachable(onExternal, near: current, in: [primary, external], gap: 10) == onExternal)
        let kept = Display.reachable(onExternal, near: current, in: [primary], gap: 10)
        #expect(primary.workArea.contains(kept))
        #expect(kept.size == onExternal.size)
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

    @Test func sideBySideAndStackedDisplaySeamsSuppressEdgeAndCornerSnap() {
        // Side-by-side: primary [0..1440, 0..900] | right [1440..2880, 0..900]
        let right = Display(
            id: 3,
            frame: CGRect(x: 1440, y: 0, width: 1440, height: 900),
            visible: CGRect(x: 1440, y: 0, width: 1440, height: 875),
            primaryTop: 900,
            key: "right"
        )
        let sideBySide = [primary, right]

        // Shared internal seam (primary right edge & right left edge) + seam corners suppressed
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 1435, y: 400), in: primary, screens: sideBySide) == nil)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 1420, y: 860), in: primary, screens: sideBySide) == nil)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 1420, y: 20), in: primary, screens: sideBySide) == nil)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 1445, y: 400), in: right, screens: sideBySide) == nil)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 1460, y: 860), in: right, screens: sideBySide) == nil)

        // Outer edges & corners remain active
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 5, y: 400), in: primary, screens: sideBySide) == .tile(.left))
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 20, y: 860), in: primary, screens: sideBySide) == .tile(.topLeft))
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 2875, y: 400), in: right, screens: sideBySide) == .tile(.right))
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 2860, y: 860), in: right, screens: sideBySide) == .tile(.topRight))

        // Stacked: primary [0..1440, 0..900] with upper [0..1440, 900..1800]
        let upper = Display(
            id: 4,
            frame: CGRect(x: 0, y: 900, width: 1440, height: 900),
            visible: CGRect(x: 0, y: 900, width: 1440, height: 875),
            primaryTop: 1800,
            key: "upper"
        )
        let stacked = [primary, upper]

        // Shared top seam suppresses stripDock, fill, and top corners on primary
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 720, y: 865), in: primary, screens: stacked) == nil)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 200, y: 865), in: primary, screens: stacked) == nil)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 20, y: 860), in: primary, screens: stacked) == nil)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 1420, y: 860), in: primary, screens: stacked) == nil)
        // Bottom corners of upper touching primary top seam are suppressed
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 20, y: 915), in: upper, screens: stacked) == nil)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 1420, y: 915), in: upper, screens: stacked) == nil)
        // Top edge of upper remains active
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 720, y: 1760), in: upper, screens: stacked) == .stripDock)
    }

    @Test func dragTransitionSyncsDisplayAndClearsStaleEdgeTile() {
        let snapshot = Snapshot(window: WindowRef(element: AXUIElementCreateApplication(1)), frame: CGRect(x: 100, y: 100, width: 600, height: 400), desktopID: 1)
        let drag = PlacementController.Drag(start: CGPoint(x: 150, y: 110), original: snapshot, allowPointerDrag: false)
        drag.engaged = true
        drag.display = primary
        drag.edgeTile = .right
        drag.stripRequestedByHotZone = true

        #expect(drag.transition(to: primary) == false)
        #expect(drag.edgeTile == .right)

        #expect(drag.transition(to: external) == true)
        #expect(drag.display == external)
        #expect(drag.edgeTile == nil)
        #expect(drag.stripRequestedByHotZone == false)
    }

    @Test func undoOnceKeepsOriginalFrameWhileWindowRemainsInStack() {
        var history = PlacementHistory()
        let free = CGRect(x: 100, y: 100, width: 640, height: 480)
        let left = CGRect(x: 0, y: 0, width: 720, height: 875)
        let wide = CGRect(x: 0, y: 0, width: 960, height: 875)

        history.record([placement(id: 7, before: free, after: left, tile: .left)], as: .placement)
        history.record([placement(id: 7, before: left, after: wide, tile: .wideLeft)], as: .placement)
        #expect(history.originalFrame(for: "cg:7") == free)

        // Pop top entry: window 7 is still referenced by the bottom entry, so originalFrame must remain.
        history.finishUndo()
        #expect(history.undoStack.count == 1)
        #expect(history.originalFrame(for: "cg:7") == free)

        // Pop final entry referencing window 7: now originalFrame can be cleared.
        history.finishUndo()
        #expect(history.undoStack.isEmpty)
        #expect(history.originalFrame(for: "cg:7") == nil)
    }

    @Test @MainActor func previewOverlaySkipsDuplicateAnimationsAndResetsOnOrderOut() {
        let panel = PreviewOverlayPanel()
        let rect = CGRect(x: 100, y: 100, width: 500, height: 400)
        let other = CGRect(x: 200, y: 100, width: 500, height: 400)

        panel.move(to: rect, animated: true)
        #expect(panel.targetFrame == rect)
        #expect(panel.animationCount == 0)

        // Repeated calls with same target (within 0.5pt) must not restart animations.
        panel.move(to: rect, animated: true)
        panel.move(to: rect.offsetBy(dx: 0.2, dy: -0.2), animated: true)
        #expect(panel.animationCount == 0)

        // Moving to a different rect triggers animation once (when Reduce Motion is off).
        panel.move(to: other, animated: true)
        let countAfterMove = panel.animationCount
        panel.move(to: other, animated: true)
        #expect(panel.animationCount == countAfterMove)

        // orderOut resets targetFrame.
        panel.orderOut(nil)
        #expect(panel.targetFrame == nil)
    }

    @Test func windowServiceSerializeRunsStrictlyFIFOAndDoesNotInterleave() async {
        let service = WindowService()
        final class Log: @unchecked Sendable {
            private let lock = NSLock()
            var events: [String] = []
            func append(_ event: String) {
                lock.lock()
                events.append(event)
                lock.unlock()
            }
        }
        let log = Log()
        await withTaskGroup(of: Void.self) { group in
            for id in 1...3 {
                group.addTask {
                    await service.serialize {
                        log.append("start-\(id)")
                        try? await Task.sleep(for: .milliseconds(15))
                        log.append("end-\(id)")
                    }
                }
            }
        }
        #expect(log.events.count == 6)
        // Verify strict non-interleaving: every start-X is immediately followed by end-X.
        for index in stride(from: 0, to: log.events.count, by: 2) {
            let start = log.events[index]
            let end = log.events[index + 1]
            #expect(start.hasPrefix("start-"))
            #expect(end == start.replacingOccurrences(of: "start-", with: "end-"))
        }
    }

    @Test func displaySwitchShortcutsUseDistinctSymbols() {
        #expect(Action.previousDisplay.symbol != Action.nextDisplay.symbol)
    }
}
