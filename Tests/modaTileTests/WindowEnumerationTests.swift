import AppKit
import ApplicationServices
import Testing
@testable import modaTile

struct WindowEnumerationTests {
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

    private func axValue<T>(_ type: AXValueType, _ value: inout T) -> AXValue {
        withUnsafePointer(to: &value) { AXValueCreate(type, $0)! }
    }

    private func scanValues(
        origin: CGPoint = CGPoint(x: 80, y: 90),
        size: CGSize = CGSize(width: 640, height: 480),
        role: String? = kAXWindowRole,
        subrole: String? = kAXStandardWindowSubrole,
        fullScreen: Bool = false,
        minimized: Bool = false,
        modal: Bool = false
    ) -> [String: CFTypeRef] {
        var point = origin
        var dimensions = size
        var values: [String: CFTypeRef] = [
            kAXPositionAttribute: axValue(.cgPoint, &point),
            kAXSizeAttribute: axValue(.cgSize, &dimensions),
            "AXFullScreen": fullScreen ? kCFBooleanTrue : kCFBooleanFalse,
            kAXMinimizedAttribute: minimized ? kCFBooleanTrue : kCFBooleanFalse,
            kAXModalAttribute: modal ? kCFBooleanTrue : kCFBooleanFalse,
        ]
        if let role { values[kAXRoleAttribute] = role as CFString }
        if let subrole { values[kAXSubroleAttribute] = subrole as CFString }
        return values
    }

    private func placement(_ id: UInt32, before: CGRect? = nil, after: CGRect? = nil) -> Placement {
        let window = WindowRef(element: AXUIElementCreateApplication(pid_t(id)))
        let free = before ?? CGRect(x: 40, y: 50, width: 640, height: 480)
        let placed = after ?? CGRect(x: 0, y: 0, width: 720, height: 875)
        let snapshot = Snapshot(window: window, frame: free, desktopID: id)
        return Placement(before: snapshot, after: placed, display: primary, tile: .left, desktopID: id)
    }

    @Test func scanAttributesCoverFrameAndCheckFields() {
        #expect(WindowEnumeration.scanConcurrencyLimit == 6)
        #expect(WindowEnumeration.scanAttributes == [
            kAXPositionAttribute,
            kAXSizeAttribute,
            "AXFullScreen",
            kAXRoleAttribute,
            kAXSubroleAttribute,
            kAXMinimizedAttribute,
            kAXModalAttribute,
        ])
        #expect(AXAttributeBatch.scanMessagingTimeout == 0.09)
    }

    @Test func singleSnapshotYieldsStandardFrameAndRejectsOtherWindows() {
        let valid = scanValues()
        #expect(WindowEnumeration.standardFrame(from: valid) == CGRect(x: 80, y: 90, width: 640, height: 480))

        #expect(WindowEnumeration.standardFrame(from: scanValues(subrole: kAXDialogSubrole)) == nil)
        #expect(WindowEnumeration.standardFrame(from: scanValues(role: kAXButtonRole)) == nil)
        #expect(WindowEnumeration.standardFrame(from: scanValues(subrole: nil)) == nil)

        var missingSize = valid
        missingSize.removeValue(forKey: kAXSizeAttribute)
        #expect(WindowEnumeration.standardFrame(from: missingSize) == nil)

        let zeroSize = scanValues(size: CGSize(width: 0, height: 480))
        #expect(WindowEnumeration.standardFrame(from: zeroSize) == nil)
    }

    @Test func scanValidationUsesSnapshotAndDefersSettableChecks() throws {
        try WindowEnumeration.validateScanAttributes(scanValues(), canMove: true, canResize: true)

        func assertProblem(_ expected: WindowProblem, values: [String: CFTypeRef], canMove: Bool = true, canResize: Bool = true) {
            do {
                try WindowEnumeration.validateScanAttributes(values, canMove: canMove, canResize: canResize)
                Issue.record("Expected \(expected)")
            } catch let problem as WindowProblem {
                #expect(problem == expected)
            } catch {
                Issue.record("Unexpected error: \(error)")
            }
        }

        assertProblem(.fullScreen, values: scanValues(fullScreen: true))
        assertProblem(.unavailable, values: scanValues(minimized: true))
        assertProblem(.unavailable, values: scanValues(modal: true))
        assertProblem(.unavailable, values: scanValues(subrole: kAXFloatingWindowSubrole))
        assertProblem(.fixed, values: scanValues(), canMove: false)
        assertProblem(.fixed, values: scanValues(), canResize: false)

        var settableReads = 0
        func countedSettable() -> Bool {
            settableReads += 1
            return true
        }
        do {
            try WindowEnumeration.validateScanAttributes(
                scanValues(minimized: true),
                canMove: countedSettable(),
                canResize: countedSettable()
            )
            Issue.record("Expected minimized window to fail")
        } catch is WindowProblem {
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(settableReads == 0)

        try WindowEnumeration.validateScanAttributes(
            scanValues(),
            canMove: countedSettable(),
            canResize: countedSettable()
        )
        #expect(settableReads == 2)
    }

    @Test func visibleWindowsFilterOneDesktopSnapshot() {
        let snapshot = [
            DesktopWindow(pid: 11, id: 101, frame: CGRect(x: 80, y: 90, width: 640, height: 480)),
            DesktopWindow(pid: 12, id: 202, frame: CGRect(x: 1600, y: 120, width: 800, height: 600)),
            DesktopWindow(pid: 13, id: 303, frame: CGRect(x: 8000, y: 8000, width: 200, height: 160)),
        ]
        let screens = [primary, external]

        let allVisible = WindowEnumeration.visibleWindows(from: snapshot, on: screens)
        #expect(allVisible.map(\.id) == [101, 202])

        let primaryOnly = WindowEnumeration.visibleWindows(from: snapshot, on: screens, display: primary)
        #expect(primaryOnly.map(\.id) == [101])

        let externalOnly = WindowEnumeration.visibleWindows(from: snapshot, on: screens, display: external)
        #expect(externalOnly.map(\.id) == [202])

        let indexMap = WindowEnumeration.indexMap(for: allVisible)
        #expect(indexMap[101] == 0)
        #expect(indexMap[202] == 1)
        #expect(indexMap[303] == nil)
    }

    @Test func scanMatchingUsesProvidedDesktopSnapshot() {
        let pid = getpid()
        let ref = WindowRef(element: AXUIElementCreateApplication(pid))
        let frame = CGRect(x: 100, y: 120, width: 800, height: 600)
        let snapshot = [
            DesktopWindow(pid: pid, id: 101, frame: frame),
            DesktopWindow(pid: pid, id: 202, frame: CGRect(x: 200, y: 200, width: 500, height: 400)),
        ]
        let visible = WindowEnumeration.visibleWindows(from: snapshot, on: [primary])
        let visibleByID = WindowEnumeration.indexMap(for: visible)

        let exactResolver: AXWindowIdentifier.Resolver = { _, out in
            out.pointee = 202
            return .success
        }
        #expect(visible.index(for: ref, frame: .zero, byID: visibleByID, resolver: exactResolver) == 1)
        #expect(visible.resolveID(for: ref, frame: .zero, resolver: exactResolver) == 202)

        let offSpaceResolver: AXWindowIdentifier.Resolver = { _, out in
            out.pointee = 999
            return .success
        }
        #expect(visible.index(for: ref, frame: frame, byID: visibleByID, resolver: offSpaceResolver) == nil)
        #expect(visible.resolveID(for: ref, frame: frame, resolver: offSpaceResolver) == nil)

        #expect(visible.index(for: ref, frame: frame, byID: visibleByID, resolver: nil) == 0)
        #expect(visible.resolveID(for: ref, frame: frame, resolver: nil) == 101)
    }

    @Test func recordEvictsFrameMapsBeyondUndoStack() {
        var history = PlacementHistory()
        let free = CGRect(x: 40, y: 50, width: 640, height: 480)
        history.record([placement(1, before: free)], as: .placement)
        #expect(history.originalFrame(for: "cg:1") == free)
        #expect(history.placedFrame(for: "cg:1") != nil)

        for id in 2...11 {
            history.record([placement(UInt32(id))], as: .placement)
        }
        #expect(history.undoStack.count == PlacementHistory.maxUndoDepth)
        #expect(history.originalFrame(for: "cg:1") == nil)
        #expect(history.placedFrame(for: "cg:1") == nil)
        #expect(history.originalFrame(for: "cg:2") != nil)
        #expect(history.placedFrame(for: "cg:11") != nil)
        #expect(history.originalFrames.count == PlacementHistory.maxUndoDepth)
    }

    @Test func undoEvictsFrameMapsForWindowsLeavingHistory() {
        var history = PlacementHistory()
        let first = CGRect(x: 40, y: 50, width: 640, height: 480)
        let second = CGRect(x: 80, y: 90, width: 500, height: 400)
        history.record([placement(7, before: first)], as: .placement)
        history.record([placement(8, before: second)], as: .placement)
        #expect(history.originalFrame(for: "cg:7") == first)
        #expect(history.originalFrame(for: "cg:8") == second)

        history.finishUndo()
        #expect(history.originalFrame(for: "cg:8") == nil)
        #expect(history.placedFrame(for: "cg:8") == nil)
        #expect(history.originalFrame(for: "cg:7") == first)
        #expect(history.placedFrame(for: "cg:7") != nil)

        history.finishUndo()
        #expect(history.undoStack.isEmpty)
        #expect(history.originalFrame(for: "cg:7") == nil)
        #expect(history.placedFrame(for: "cg:7") == nil)
    }

    @Test func activeGroupKeepsFrameMapsAfterUndoStackDrop() {
        var history = PlacementHistory()
        let first = CGRect(x: 10, y: 20, width: 600, height: 400)
        let second = CGRect(x: 30, y: 40, width: 620, height: 420)
        history.record([placement(1, before: first), placement(2, before: second)], as: .layout)
        #expect(history.group.map(\.desktopID) == [1, 2])

        for id in 3...12 {
            history.record([placement(UInt32(id))], as: .placement)
        }
        #expect(history.undoStack.count == PlacementHistory.maxUndoDepth)
        #expect(history.undoStack.contains { $0.placements.contains { $0.desktopID == 1 } } == false)
        #expect(history.group.map(\.desktopID) == [1, 2])
        #expect(history.originalFrame(for: "cg:1") == first)
        #expect(history.originalFrame(for: "cg:2") == second)
        #expect(history.placedFrame(for: "cg:1") != nil)
        #expect(history.placedFrame(for: "cg:2") != nil)
        #expect(history.originalFrame(for: "cg:3") != nil)
    }

    @Test func partialUndoKeepsRetryWindowsAndEvictsRestoredOnes() {
        var history = PlacementHistory()
        history.record([placement(1), placement(2)], as: .layout)
        history.finishUndo(failures: [0: .offSpace, 1: .changed])
        #expect(history.undo.map(\.desktopID) == [1])
        #expect(history.group.map(\.desktopID) == [1, 2])
        #expect(history.originalFrame(for: "cg:1") != nil)
        #expect(history.originalFrame(for: "cg:2") != nil)
        #expect(history.placedFrame(for: "cg:1") != nil)

        history.finishUndo()
        #expect(history.undo.isEmpty)
        #expect(history.group.isEmpty)
        #expect(history.originalFrame(for: "cg:1") == nil)
        #expect(history.placedFrame(for: "cg:2") == nil)
    }
}
