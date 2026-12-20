import AppKit
import ModaAppCore
import Testing
@testable import modaTile

struct Wave2Batch2Tests {
    private let primary = Display(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visible: CGRect(x: 0, y: 0, width: 1440, height: 875),
        primaryTop: 900,
        key: "primary"
    )

    @Test @MainActor func quickPickerArrowKeysTraverseBuiltInAndCustomZones() throws {
        let panel = QuickPickerPanel()
        let board = Board(Template.development, on: primary, gap: 10)
        panel.contentsFor = { _ in StripContents(boards: [board]) }
        var selectedZone: Zone?
        var selectedBoardID: UUID?
        panel.onZone = { zone, targetBoard in
            selectedZone = zone
            selectedBoardID = targetBoard.id
        }

        let shown = panel.present(on: primary, near: CGPoint(x: 720, y: 450), gap: 10, suggestion: .left)
        #expect(shown == true)
        #expect(panel.selectedTile == .left)
        #expect(panel.activeZone == nil)

        // Down from single-row built-in tile enters the custom template zone region.
        #expect(panel.handleKeyCode(125) == true)
        #expect(panel.selectedTile == nil)
        #expect(panel.activeZone?.board == 0)

        let entryZone = try #require(panel.activeZone)
        // Right cycles through all zones in the custom template.
        #expect(panel.handleKeyCode(124) == true)
        let secondZone = try #require(panel.activeZone)
        #expect(secondZone != entryZone)
        #expect(panel.handleKeyCode(124) == true)
        let thirdZone = try #require(panel.activeZone)
        #expect(thirdZone != secondZone)

        // Return applies the currently highlighted custom zone directly.
        #expect(panel.handleKeyCode(36) == true)
        #expect(selectedBoardID == board.id)
        #expect(selectedZone?.frame == board.zones[thirdZone.zone].frame)

        // Up from top custom zone returns cleanly back to the built-in tile grid.
        while let current = panel.activeZone {
            _ = panel.handleKeyCode(126)
            if panel.activeZone == current { break }
        }
        #expect(panel.activeZone == nil)
        #expect(panel.selectedTile == .left)

        panel.dismiss()
    }

    @Test @MainActor func sessionStateDragThresholdGatesTracking() {
        let controller = PlacementController(templates: Templates())
        guard case .idle = controller.sessionState else {
            Issue.record("Expected initial session state to be .idle")
            return
        }
        #expect(controller.isTrackingDragTimer == false)

        // Click without drag (0pt) and minor jitter (< 4pt) must NOT trigger tracking.
        controller.recordDragAnchorForTesting(at: CGPoint(x: 300, y: 880))
        #expect(controller.shouldStartTrackingForTesting(at: CGPoint(x: 300, y: 880)) == false)
        #expect(controller.shouldStartTrackingForTesting(at: CGPoint(x: 302, y: 882)) == false)
        #expect(controller.isTrackingDragTimer == false)
        guard case .idle = controller.sessionState else {
            Issue.record("Expected jitter below threshold to remain .idle")
            return
        }

        // Movement >= 4pt passes the drag threshold gate.
        #expect(controller.shouldStartTrackingForTesting(at: CGPoint(x: 304, y: 880)) == true)
        #expect(controller.shouldStartTrackingForTesting(at: CGPoint(x: 303, y: 883)) == true)
        controller.cancel()
    }

    @Test func verticalCanvasAreaHandlesMenuBarOnStackedDisplays() {
        // Bottom (primary): full frame y=[0, 900], 25pt menu bar -> visible y=[0, 875] -> workArea y=[25, 900]
        // Top: full frame y=[900, 1800], 25pt menu bar -> visible y=[900, 1775] -> workArea y=[-875, 0]
        let bottom = Display(
            id: 10,
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visible: CGRect(x: 0, y: 0, width: 1440, height: 875),
            primaryTop: 900,
            key: "bottom"
        )
        let top = Display(
            id: 11,
            frame: CGRect(x: 0, y: 900, width: 1440, height: 900),
            visible: CGRect(x: 0, y: 900, width: 1440, height: 875),
            primaryTop: 900,
            key: "top"
        )
        let canvas = DisplayGroup.canvasArea([bottom, top])
        #expect(canvas == CGRect(x: 0, y: -875, width: 1440, height: 1775))

        // Within 2pt seam tolerance succeeds; > 2pt gap fails.
        let nearTop = Display(
            id: 12,
            frame: CGRect(x: 0, y: 902, width: 1440, height: 900),
            visible: CGRect(x: 0, y: 902, width: 1440, height: 875),
            primaryTop: 900,
            key: "near-top"
        )
        #expect(DisplayGroup.canvasArea([bottom, nearTop]) != nil)

        let gapTop = Display(
            id: 13,
            frame: CGRect(x: 0, y: 905, width: 1440, height: 900),
            visible: CGRect(x: 0, y: 905, width: 1440, height: 875),
            primaryTop: 900,
            key: "gap-top"
        )
        #expect(DisplayGroup.canvasArea([bottom, gapTop]) == nil)
    }

    @Test @MainActor func templateEmptyNameFallbackAndDividerSnapping() {
        let locale = ModaLocale.shared
        let originalPref = locale.preference
        let originalSaved = UserDefaults.standard.string(forKey: ModaLocale.defaultsKey)
        defer {
            locale.preference = originalPref
            if let originalSaved {
                UserDefaults.standard.set(originalSaved, forKey: ModaLocale.defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: ModaLocale.defaultsKey)
            }
            _ = locale.refresh()
        }

        let blank = Template(name: "   ")
        locale.preference = .chinese
        #expect(blank.title == "未命名布局")
        locale.preference = .english
        #expect(blank.title == "Untitled Layout")

        // Magnetic snapping around 33%, 50%, and 67%.
        #expect(Partition.snappedPercent(from: 31.5, length: 100) == 33)
        #expect(Partition.snappedPercent(from: 34.5, length: 100) == 33)
        #expect(Partition.snappedPercent(from: 48.5, length: 100) == 50)
        #expect(Partition.snappedPercent(from: 51.8, length: 100) == 50)
        #expect(Partition.snappedPercent(from: 65.5, length: 100) == 67)
        #expect(Partition.snappedPercent(from: 68.5, length: 100) == 67)

        // 5% stepping outside magnetic snap bands.
        #expect(Partition.snappedPercent(from: 24, length: 100) == 25)
        #expect(Partition.snappedPercent(from: 41, length: 100) == 40)
        #expect(Partition.snappedPercent(from: 73, length: 100) == 75)
        #expect(Partition.snappedPercent(from: 2, length: 100) == 5)
        #expect(Partition.snappedPercent(from: 98, length: 100) == 95)

        // Equalizing percent and fixed-point dividers.
        #expect(Partition(axis: .columns, unit: .percent, value: 70).equalized(in: 1000).value == 50)
        #expect(Partition(axis: .rows, unit: .first, value: 300).equalized(in: 900).value == 450)
    }

    @Test func axWindowIdentifierFallsBackSafelyToRectMatch() {
        let pid = getpid()
        let ref = WindowRef(element: AXUIElementCreateApplication(pid))
        let frame = CGRect(x: 100, y: 120, width: 800, height: 600)
        let desktop = [
            DesktopWindow(pid: pid, id: 101, frame: frame),
            DesktopWindow(pid: pid, id: 202, frame: CGRect(x: 200, y: 200, width: 500, height: 400)),
        ]

        // Unavailable resolver (nil) falls back safely to frame match.
        #expect(AXWindowIdentifier.windowID(for: ref.element, resolver: nil) == nil)
        #expect(desktop.resolveID(for: ref, frame: frame, resolver: nil) == 101)
        #expect(desktop.index(for: ref, frame: frame, resolver: nil) == 0)

        // Resolver returning non-.success falls back safely to frame match.
        let failingResolver: AXWindowIdentifier.Resolver = { _, _ in .apiDisabled }
        #expect(AXWindowIdentifier.windowID(for: ref.element, resolver: failingResolver) == nil)
        #expect(desktop.resolveID(for: ref, frame: frame, resolver: failingResolver) == 101)

        // Resolver returning a valid CGWindowID absent from visible list must NOT fall back to frame match.
        let offSpaceResolver: AXWindowIdentifier.Resolver = { _, out in
            out.pointee = 999
            return .success
        }
        #expect(desktop.resolveID(for: ref, frame: frame, resolver: offSpaceResolver) == nil)
        #expect(desktop.index(for: ref, frame: frame, byID: [101: 0, 202: 1], resolver: offSpaceResolver) == nil)
        #expect(desktop.index(for: ref, frame: frame, byID: nil, resolver: offSpaceResolver) == nil)

        // Resolver returning a valid CGWindowID matches O(1) even if frame differs.
        let exactResolver: AXWindowIdentifier.Resolver = { _, out in
            out.pointee = 202
            return .success
        }
        #expect(desktop.resolveID(for: ref, frame: .zero, resolver: exactResolver) == 202)
        #expect(desktop.index(for: ref, frame: .zero, byID: [101: 0, 202: 1], resolver: exactResolver) == 1)
    }

    @Test func deletingLastDisplayGroupLeavesListEmptyWithoutResurrection() {
        let group = DisplayGroup(name: "Office", screens: [primary])
        var groups = [group]
        let replacement = DisplayEditor.deleteGroup(id: group.id, from: &groups, screens: [primary])
        #expect(groups.isEmpty)
        #expect(replacement.name.isEmpty)
        let saved = DisplayEditor.autoSave(
            replacement,
            into: &groups,
            screens: [primary],
            templates: [.development],
            gap: 10,
            separateSpaces: false
        )
        #expect(saved == false)
        #expect(groups.isEmpty)
    }

    @Test @MainActor func mouseDownDuringApplyingDoesNotInterruptPlacement() {
        let controller = PlacementController(templates: Templates())
        controller.enterApplyingForTesting()
        controller.handleMouseDown(at: CGPoint(x: 400, y: 880), top: 900)
        guard case .applying = controller.sessionState else {
            Issue.record("Expected mouseDown during .applying to keep sessionState == .applying")
            return
        }
        controller.cancel()
    }

    @Test func canvasAreaContinuesToVerticalWhenHorizontalDoesNotOverlap() {
        // Displays touch horizontally within the 2pt seam tolerance (maxX=1000 vs minX=998)
        // with zero vertical workArea overlap, yet align vertically (maxY=0 vs minY=0) with X overlap [998, 1000].
        // Previously `guard end > start else { return nil }` aborted before trying the vertical branch.
        let lower = Display(
            id: 21,
            frame: CGRect(x: 0, y: 0, width: 1000, height: 800),
            visible: CGRect(x: 0, y: 0, width: 1000, height: 800),
            primaryTop: 800,
            key: "diag-lower"
        )
        let upper = Display(
            id: 22,
            frame: CGRect(x: 998, y: 800, width: 1000, height: 800),
            visible: CGRect(x: 998, y: 800, width: 1000, height: 800),
            primaryTop: 800,
            key: "diag-upper"
        )
        let canvas = DisplayGroup.canvasArea([lower, upper])
        #expect(canvas == CGRect(x: 998, y: -800, width: 2, height: 1600))

        // Verify stacked spanning zone sanitization avoids the lower display's 25pt menu bar band.
        let bottom = Display(
            id: 23,
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visible: CGRect(x: 0, y: 0, width: 1440, height: 875),
            primaryTop: 900,
            key: "stack-bottom"
        )
        let top = Display(
            id: 24,
            frame: CGRect(x: 0, y: 900, width: 1440, height: 900),
            visible: CGRect(x: 0, y: 900, width: 1440, height: 875),
            primaryTop: 900,
            key: "stack-top"
        )
        let sanitized = DisplayGroup.sanitizeSpanZone(CGRect(x: 10, y: 10, width: 1420, height: 500), on: [bottom, top])
        #expect(sanitized.minY == 25)
        #expect(sanitized.maxY == 510)
    }

    @Test @MainActor func quickPickerUpFromFullHeightCustomZoneExitsInOnePress() throws {
        let panel = QuickPickerPanel()
        let board = Board(Template.development, on: primary, gap: 10)
        panel.contentsFor = { _ in StripContents(boards: [board]) }
        _ = panel.present(on: primary, near: CGPoint(x: 720, y: 450), gap: 10, suggestion: .left)

        // Move down into custom template, then navigate to Zone 0 (full-height left zone).
        _ = panel.handleKeyCode(125)
        var attempts = 0
        while panel.activeZone?.zone != 0 && attempts < 4 {
            _ = panel.handleKeyCode(123)
            attempts += 1
        }
        #expect(panel.activeZone == ZoneIndex(board: 0, zone: 0))

        // A single Up press from full-height Zone 0 returns immediately to built-in tiles.
        _ = panel.handleKeyCode(126)
        #expect(panel.activeZone == nil)
        #expect(panel.selectedTile == .left)

        panel.dismiss()
    }

    @Test func appDragQuirksTableMatchesWeChatSidebarOnly() {
        let frame = CGRect(x: 100, y: 100, width: 900, height: 600)
        #expect(AppDragQuirks.allowsFallbackDrag(bundleIdentifier: "com.tencent.xinWeChat", frame: frame, point: CGPoint(x: 140, y: 300)) == true)
        #expect(AppDragQuirks.allowsFallbackDrag(bundleIdentifier: "com.tencent.xinWeChat", frame: frame, point: CGPoint(x: 400, y: 300)) == false)
        #expect(AppDragQuirks.allowsFallbackDrag(bundleIdentifier: "com.apple.Safari", frame: frame, point: CGPoint(x: 140, y: 300)) == false)
    }
}
