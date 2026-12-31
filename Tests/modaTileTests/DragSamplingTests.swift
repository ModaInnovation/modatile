import AppKit
import ApplicationServices
import Testing
@testable import modaTile

struct DragSamplingTests {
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

    private func snapshot(frame: CGRect = CGRect(x: 80, y: 80, width: 640, height: 480), desktopID: CGWindowID? = 11) -> Snapshot {
        Snapshot(
            window: WindowRef(element: AXUIElementCreateApplication(getpid())),
            frame: frame,
            desktopID: desktopID
        )
    }

    private func dragSession(screens: [Display] = []) -> PlacementController.DragSession {
        PlacementController.DragSession(
            start: CGPoint(x: 120, y: 100),
            original: snapshot(),
            allowPointerDrag: false,
            screens: screens
        )
    }

    @Test func dragSessionCachesDisplaysAtStartAndLooksUpFromTheSnapshot() {
        let drag = dragSession(screens: [primary, external])
        #expect(drag.screens == [primary, external])
        #expect(drag.screen(holding: CGPoint(x: 200, y: 400)) == primary)
        #expect(drag.screen(holding: CGPoint(x: 1600, y: 400)) == external)
        #expect(drag.screen(holding: CGPoint(x: -20, y: 400)) == nil)

        drag.cacheDisplays([primary])
        #expect(drag.screens == [primary])
        #expect(drag.screen(holding: CGPoint(x: 1600, y: 400)) == nil)
    }

    @Test func refreshDisplaysReplacesTheSnapshotAndClearsStripCache() {
        let drag = dragSession(screens: [primary])
        drag.cachedStripScreen = primary
        drag.cachedStripGap = 10
        drag.cachedStripWidth = 420
        drag.cachedHasStripContents = true

        drag.refreshDisplays([external])
        #expect(drag.screens == [external])
        #expect(drag.cachedStripScreen == nil)
        #expect(drag.cachedStripGap == nil)
        #expect(drag.screen(holding: CGPoint(x: 200, y: 400)) == nil)
        #expect(drag.screen(holding: CGPoint(x: 1600, y: 400)) == external)
    }

    @Test @MainActor func screenChangedRefreshesActiveDragDisplaysWithoutEndingTheSession() {
        let controller = PlacementController(templates: Templates())
        let stale = Display(
            id: 99,
            frame: CGRect(x: 0, y: 0, width: 800, height: 600),
            visible: CGRect(x: 0, y: 0, width: 800, height: 575),
            primaryTop: 600,
            key: "stale"
        )
        controller.beginDragForTesting(
            start: CGPoint(x: 120, y: 100),
            original: snapshot(),
            screens: [stale]
        )
        #expect(controller.isDraggingForTesting)
        #expect(controller.activeDragScreensForTesting == [stale])

        controller.screenChanged()
        #expect(controller.isDraggingForTesting)
        #expect(controller.activeDragScreensForTesting == Display.current())
        #expect(controller.activeDragScreensForTesting != [stale])
        controller.cancel()
        #expect(!controller.isDraggingForTesting)
    }

    @Test @MainActor func screenChangedStillCancelsWhenNoDragIsActive() {
        let controller = PlacementController(templates: Templates())
        controller.recordDragAnchorForTesting(at: CGPoint(x: 300, y: 880))
        #expect(controller.shouldStartTrackingForTesting(at: CGPoint(x: 300, y: 880)) == false)
        controller.screenChanged()
        #expect(controller.shouldStartTrackingForTesting(at: CGPoint(x: 304, y: 880)) == false)
        guard case .idle = controller.sessionState else {
            Issue.record("Expected screenChanged() without a drag to return to idle")
            return
        }
    }

    @Test func preEngageMovementUsesFrameOnlyAndHonorsTitleBarTravel() {
        let originFrame = CGRect(x: 100, y: 100, width: 800, height: 600)
        let origin = DragOrigin(frame: originFrame, point: CGPoint(x: 180, y: 120))
        let moved = CGRect(x: 140, y: 130, width: 800, height: 600)
        let pointer = CGPoint(x: 220, y: 150)

        #expect(WindowService.pointerTravelAllowsMovementCheck(from: origin, pointer: pointer, allowPointerDrag: false))
        #expect(WindowService.confirmsMovement(from: origin, currentFrame: moved, pointer: pointer, allowPointerDrag: false))
        #expect(!WindowService.confirmsMovement(from: origin, currentFrame: originFrame, pointer: pointer, allowPointerDrag: false))
        #expect(!WindowService.confirmsMovement(
            from: origin,
            currentFrame: CGRect(x: 100, y: 100, width: 860, height: 600),
            pointer: pointer,
            allowPointerDrag: false
        ))
        #expect(!WindowService.confirmsMovement(
            from: DragOrigin(frame: originFrame, point: CGPoint(x: 180, y: 400)),
            currentFrame: moved,
            pointer: CGPoint(x: 220, y: 430),
            allowPointerDrag: false
        ))
        #expect(!WindowService.pointerTravelAllowsMovementCheck(
            from: origin,
            pointer: CGPoint(x: 181, y: 121),
            allowPointerDrag: false
        ))
    }

    @Test func pointerDragQuirkConfirmsMovementBeforeAXFrameCatchesUp() {
        let originFrame = CGRect(x: 100, y: 100, width: 800, height: 600)
        let origin = DragOrigin(frame: originFrame, point: CGPoint(x: 120, y: 130))
        let pointer = CGPoint(x: 150, y: 160)

        #expect(WindowService.confirmsMovement(
            from: origin,
            currentFrame: originFrame,
            pointer: pointer,
            allowPointerDrag: true
        ))
        #expect(!WindowService.confirmsMovement(
            from: origin,
            currentFrame: nil,
            pointer: pointer,
            allowPointerDrag: true
        ))
        #expect(!WindowService.confirmsMovement(
            from: origin,
            currentFrame: originFrame,
            pointer: pointer,
            allowPointerDrag: false
        ))
    }

    @Test func redundantMovementProbeSkipsUnchangedAXFramesUnlessPointerDragIsAllowed() {
        let frame = CGRect(x: 40, y: 50, width: 500, height: 400)
        let moved = CGRect(x: 48, y: 58, width: 500, height: 400)

        #expect(!WindowService.shouldSkipRedundantMovementProbe(lastFrame: nil, currentFrame: frame, allowPointerDrag: false))
        #expect(WindowService.shouldSkipRedundantMovementProbe(lastFrame: frame, currentFrame: frame, allowPointerDrag: false))
        #expect(!WindowService.shouldSkipRedundantMovementProbe(lastFrame: frame, currentFrame: moved, allowPointerDrag: false))
        #expect(!WindowService.shouldSkipRedundantMovementProbe(lastFrame: frame, currentFrame: frame, allowPointerDrag: true))
        #expect(!WindowService.shouldSkipRedundantMovementProbe(lastFrame: frame, currentFrame: nil, allowPointerDrag: false))
    }

    @Test func slowWindowLookupStillCountsFromWhereTheDragStarted() {
        // The app answered only after its window had already been dragged away and stopped.
        let start = CGRect(x: 80, y: 80, width: 640, height: 480), late = start.offsetBy(dx: 300, dy: 120)
        let desktop = [DesktopWindow(pid: getpid(), id: 7, frame: start)]
        let grab = CGPoint(x: 120, y: 100), pointer = CGPoint(x: 420, y: 220)
        #expect(!DragOrigin(frame: late, point: grab).onTitleBar)

        let frame = WindowService.dragStartFrame(late, id: 7, in: desktop)
        #expect(frame == start)
        #expect(WindowService.confirmsMovement(
            from: DragOrigin(frame: frame, point: grab), currentFrame: late, pointer: pointer, allowPointerDrag: false
        ))
        // Unknown windows and resized ones keep the reported frame.
        #expect(WindowService.dragStartFrame(late, id: nil, in: desktop) == late)
        #expect(WindowService.dragStartFrame(late.insetBy(dx: 20, dy: 0), id: 7, in: desktop) == late.insetBy(dx: 20, dy: 0))
    }

    @Test func slowWindowLookupIgnoresWhateverTheDraggedWindowUncovered() {
        let desktop = [
            DesktopWindow(pid: 10, id: 7, frame: CGRect(x: 0, y: 30, width: 2560, height: 1347)),
            DesktopWindow(pid: 20, id: 8, frame: CGRect(x: 0, y: 30, width: 1128, height: 661)),
        ]
        let grab = CGPoint(x: 190, y: 47)
        func behind(_ id: CGWindowID?, _ isStandard: Bool) -> Bool {
            WindowService.dragHitWasBehind(id, isStandard: isStandard, at: grab, in: desktop)
        }
        #expect(!behind(7, true))
        #expect(behind(8, true))
        #expect(behind(nil, false)) // the bare desktop
        #expect(!behind(99, true)) // a floating panel above normal windows
        #expect(!WindowService.dragHitWasBehind(8, isStandard: true, at: CGPoint(x: -50, y: 0), in: desktop))
    }

    @Test func underPointerHelpersReuseOneDesktopSnapshotAndPreferWindowIdentity() {
        let pid = getpid()
        let front = DesktopWindow(pid: pid, id: 11, frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let behind = DesktopWindow(pid: pid, id: 22, frame: CGRect(x: 50, y: 50, width: 400, height: 300))
        let desktop = [front, behind]
        let point = CGPoint(x: 80, y: 80)

        #expect(WindowService.frontDesktopWindow(at: point, in: desktop)?.id == 11)
        #expect(WindowService.frontDesktopWindow(at: CGPoint(x: 900, y: 900), in: desktop) == nil)

        struct FakeWindow: Equatable {
            var id: CGWindowID?
            var frame: CGRect
        }
        let identityMatch = FakeWindow(id: 11, frame: CGRect(x: 12, y: 12, width: 10, height: 10))
        let frameMatch = FakeWindow(id: 99, frame: front.frame)
        let matched = WindowService.matchingAXWindow(
            in: [frameMatch, identityMatch],
            desktop: front,
            id: { $0.id },
            frame: { $0.frame }
        )
        #expect(matched == identityMatch)

        let fallback = WindowService.matchingAXWindow(
            in: [FakeWindow(id: nil, frame: CGRect(x: 1, y: 1, width: 20, height: 20)), frameMatch],
            desktop: front,
            id: { $0.id },
            frame: { $0.frame }
        )
        #expect(fallback == frameMatch)

        let window = WindowRef(element: AXUIElementCreateApplication(pid))
        let resolved = WindowService.desktopID(
            for: Snapshot(window: window, frame: front.frame),
            at: point,
            in: desktop,
            resolver: nil
        )
        #expect(resolved == 11)

        let exactResolver: AXWindowIdentifier.Resolver = { _, out in
            out.pointee = 22
            return .success
        }
        #expect(WindowService.desktopID(
            for: Snapshot(window: window, frame: front.frame),
            at: point,
            in: desktop,
            resolver: exactResolver
        ) == 22)
    }
}
