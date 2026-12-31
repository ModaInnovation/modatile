import AppKit
import Carbon.HIToolbox
import Foundation
import ModaAppCore
import ModaHotKey
import Testing
@testable import modaTile

@Suite(.serialized)
struct Wave3BTests {
    private let laptop = Display(
        id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visible: CGRect(x: 0, y: 0, width: 1440, height: 875), primaryTop: 900, key: "laptop"
    )
    private let ultrawide = Display(
        id: 2, frame: CGRect(x: 1440, y: 0, width: 3440, height: 1440),
        visible: CGRect(x: 1440, y: 0, width: 3440, height: 1415), primaryTop: 900, key: "ultrawide"
    )
    private let retina2x = Display(
        id: 3, frame: CGRect(x: 1440, y: 0, width: 2880, height: 1800),
        visible: CGRect(x: 1440, y: 0, width: 2880, height: 1750), primaryTop: 900, key: "retina2x"
    )

    @Test @MainActor func thirdsGeometryBottomEdgeSnapAndShortcutsMigration() throws {
        let area = ultrawide.workArea
        for gap: CGFloat in [0, 1, 10, 21, 32] {
            let first = Tile.firstThird.frame(in: area, gap: gap)
            let center = Tile.centerThird.frame(in: area, gap: gap)
            let last = Tile.lastThird.frame(in: area, gap: gap)
            #expect(first.maxX + gap == center.minX)
            #expect(center.maxX + gap == last.minX)
            #expect(abs(first.width - center.width) <= 1 && abs(first.width - last.width) <= 1)
            #expect(first.union(center).union(last) == area.insetBy(dx: gap, dy: gap))
            #expect(first.integral == first && center.integral == center && last.integral == last)
        }
        let targetLast = Tile.lastThird.frame(in: area, gap: 10)
        let origin = WindowService.alignedOrigin(size: CGSize(width: targetLast.width + 60, height: targetLast.height), target: targetLast, tile: .lastThird, area: area)
        #expect(origin.x + targetLast.width + 60 == area.maxX - 10)

        // Bottom edge snap & Dock band + corner precedence + stacked seam suppression
        let docked = Display(id: 10, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                             visible: CGRect(x: 0, y: 60, width: 1440, height: 815), primaryTop: 900, key: "docked")
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 720, y: 72), in: docked) == .tile(.bottom))
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 720, y: 20), in: docked) == .tile(.bottom))
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 720, y: 73), in: docked) == nil)
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 20, y: 72), in: docked) == .tile(.bottomLeft))
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 1420, y: 72), in: docked) == .tile(.bottomRight))
        let upper = Display(id: 11, frame: CGRect(x: 0, y: 900, width: 1440, height: 900),
                            visible: CGRect(x: 0, y: 900, width: 1440, height: 875), primaryTop: 1800, key: "upper")
        #expect(EdgeSnapDetector.zone(for: CGPoint(x: 720, y: 905), in: upper, screens: [docked, upper]) == nil)

        // Non-destructive thirds shortcut migration preserves existing user bindings
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        // modaBar uses ⌃⌥F for search, and only one running app can hold it.
        let modaBarSearch = KeyCombo(code: UInt32(kVK_ANSI_F), modifiers: UInt32(controlKey | optionKey), name: "F")
        #expect(Action.allCases.allSatisfy { $0.standard.id != modaBarSearch.id })
        #expect(Set(Action.allCases.map(\.standard.id)).count == Action.allCases.count)
        let existing: [Action: KeyCombo] = [.leftHalf: Action.firstThird.standard, .centerThird: Action.center.standard]
        defaults.set(try JSONEncoder().encode(existing), forKey: "shortcuts")
        let keys = Shortcuts.makeModaTile(defaults: defaults)
        #expect(keys.bindings[.leftHalf] == Action.firstThird.standard)
        #expect(keys.bindings[.firstThird] == nil) // conflict avoided
        #expect(keys.bindings[.centerThird] == Action.center.standard) // existing kept
        #expect(keys.bindings[.lastThird] == Action.lastThird.standard)
        #expect(keys.bindings[.leftTwoThirds] == Action.leftTwoThirds.standard)
        #expect(keys.bindings[.rightTwoThirds] == Action.rightTwoThirds.standard)
    }

    @Test func proportionalCrossDisplayThrow() {
        let sameCopy = Display(id: 9, frame: laptop.frame, visible: laptop.visible, primaryTop: laptop.primaryTop, key: "copy")
        let frame = CGRect(x: 144, y: 112, width: 720, height: 438)
        #expect(Display.movedFrame(frame, from: laptop, to: sameCopy, gap: 0) == frame)

        // 1x -> 2x and 2x -> 1x proportional scaling
        let srcRect = CGRect(x: 144, y: 25 + 100, width: 720, height: 400)
        let scaledUp = Display.movedFrame(srcRect, from: laptop, to: retina2x, gap: 0)
        #expect(scaledUp == CGRect(x: retina2x.workArea.minX + 288, y: retina2x.workArea.minY + 200, width: 1440, height: 800))
        let scaledDown = Display.movedFrame(scaledUp, from: retina2x, to: laptop, gap: 0)
        #expect(scaledDown == srcRect)

        // Ultrawide <-> smaller laptop clamping with gap
        let wideHalf = CGRect(x: ultrawide.workArea.minX + 1720, y: ultrawide.workArea.minY + 200, width: 1200, height: 900)
        let onLaptop = Display.movedFrame(wideHalf, from: ultrawide, to: laptop, gap: 10)
        #expect(laptop.workArea.insetBy(dx: 10, dy: 10).contains(onLaptop))
        #expect(abs(onLaptop.width / laptop.workArea.width - 1200.0 / 3440.0) < 0.01)

        // Partially off-screen source frame clamps cleanly inside destination bounds
        let offscreen = CGRect(x: -500, y: -300, width: 2000, height: 1500)
        let clamped = Display.movedFrame(offscreen, from: laptop, to: ultrawide, gap: 12)
        #expect(ultrawide.workArea.insetBy(dx: 12, dy: 12).contains(clamped))
        #expect(clamped.width > 0 && clamped.height > 0)
    }

    @Test @MainActor func templateJSONExportImportAndValidation() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let custom = Template(
            name: "Mixed Cuts",
            cuts: ["": Partition(axis: .columns, unit: .first, value: 320),
                   "1": Partition(axis: .rows, unit: .second, value: 260)]
        )
        let data = try TemplateTransfer.exportJSON([Template.development, custom])
        let decoded = try TemplateTransfer.decodeAndValidate(data)
        #expect(decoded.count == 2)
        #expect(decoded[1].cuts == custom.cuts)
        #expect(decoded[1].normalizedZones().allSatisfy { $0.isValid() })

        // Reject malformed, bad version, oversized, empty, invalid ID/name, bad zones, orphan cuts, duplicate names
        #expect(throws: TemplateTransferError.invalidJSON) { try TemplateTransfer.decodeAndValidate(Data("{bad".utf8)) }
        let badVersion = Data(#"{"schemaVersion":2,"templates":[]}"#.utf8)
        #expect(throws: TemplateTransferError.unsupportedVersion(2)) { try TemplateTransfer.decodeAndValidate(badVersion) }
        let oversized = Data(repeating: 0x20, count: TemplateTransfer.maxPayloadBytes + 1)
        #expect(throws: TemplateTransferError.payloadTooLarge) { try TemplateTransfer.decodeAndValidate(oversized) }
        let empty = Data(#"{"schemaVersion":1,"templates":[]}"#.utf8)
        #expect(throws: TemplateTransferError.emptyPayload) { try TemplateTransfer.decodeAndValidate(empty) }

        func bundleJSON(_ templates: [ExportedTemplate]) throws -> Data {
            try JSONEncoder().encode(TemplateExportBundle(schemaVersion: 1, templates: templates))
        }
        let tooMany = (0...TemplateTransfer.maxTemplateCount).map {
            ExportedTemplate(id: UUID().uuidString, name: "T\($0)", cuts: [:], zones: [NormalizedZone(id: "r", x: 0, y: 0, width: 1, height: 1)])
        }
        #expect(throws: TemplateTransferError.tooManyTemplates) { try TemplateTransfer.decodeAndValidate(bundleJSON(tooMany)) }
        let badID = [ExportedTemplate(id: "not-a-uuid", name: "A", cuts: [:], zones: [NormalizedZone(id: "r", x: 0, y: 0, width: 1, height: 1)])]
        #expect(throws: TemplateTransferError.invalidTemplateID) { try TemplateTransfer.decodeAndValidate(bundleJSON(badID)) }
        let badName = [ExportedTemplate(id: UUID().uuidString, name: "   ", cuts: [:], zones: [NormalizedZone(id: "r", x: 0, y: 0, width: 1, height: 1)])]
        #expect(throws: TemplateTransferError.invalidTemplateName) { try TemplateTransfer.decodeAndValidate(bundleJSON(badName)) }
        let outOfRange = [ExportedTemplate(id: UUID().uuidString, name: "OOR", cuts: [:], zones: [NormalizedZone(id: "r", x: 0.5, y: 0, width: 0.8, height: 1)])]
        #expect(throws: TemplateTransferError.invalidZones) { try TemplateTransfer.decodeAndValidate(bundleJSON(outOfRange)) }
        let overlap = [ExportedTemplate(id: UUID().uuidString, name: "OVL", cuts: ["": Partition(axis: .columns, value: 50)], zones: [
            NormalizedZone(id: "0", x: 0, y: 0, width: 0.7, height: 1),
            NormalizedZone(id: "1", x: 0.4, y: 0, width: 0.6, height: 1),
        ])]
        #expect(throws: TemplateTransferError.invalidZones) { try TemplateTransfer.decodeAndValidate(bundleJSON(overlap)) }
        let orphanCut = [ExportedTemplate(id: UUID().uuidString, name: "ORPH", cuts: ["1": Partition(axis: .rows, value: 50)], zones: [
            NormalizedZone(id: "0", x: 0, y: 0, width: 0.5, height: 1),
            NormalizedZone(id: "1", x: 0.5, y: 0, width: 0.5, height: 1),
        ])]
        #expect(throws: TemplateTransferError.invalidCuts) { try TemplateTransfer.decodeAndValidate(bundleJSON(orphanCut)) }
        let dupPayload = [
            ExportedTemplate(id: UUID().uuidString, name: "Same", cuts: [:], zones: [NormalizedZone(id: "r", x: 0, y: 0, width: 1, height: 1)]),
            ExportedTemplate(id: UUID().uuidString, name: "same", cuts: [:], zones: [NormalizedZone(id: "r", x: 0, y: 0, width: 1, height: 1)]),
        ]
        #expect(throws: TemplateTransferError.duplicateName("same")) { try TemplateTransfer.decodeAndValidate(bundleJSON(dupPayload)) }

        // Safe duplicate handling without overwriting built-in or existing templates
        let store = Templates(defaults: defaults)
        let devData = try TemplateTransfer.exportJSON([Template.development])
        #expect(throws: TemplateTransferError.builtInConflict) { try store.importJSON(devData, duplicatePolicy: .reject) }
        let renamed = try store.importJSON(devData, duplicatePolicy: .rename)
        #expect(renamed.remappedIDCount == 1 && renamed.renamedCount == 1)
        #expect(store.saved.count == 2)
        #expect(store.saved[0].id == Template.development.id)
        #expect(store.saved[1].id != Template.development.id)
        #expect(store.saved[1].name.hasSuffix("(2)"))
    }

    @Test @MainActor func deepLinkRoutingInfoPlistAndAppIntents() async throws {
        let id = UUID().uuidString
        #expect(try DeepLinkRouter.parse(URL(string: "modatile://snap/center-third")!) == .snap(.centerThird))
        #expect(try DeepLinkRouter.parse(URL(string: "modatile://snap/left-two-thirds")!) == .snap(.wideLeft))
        #expect(try DeepLinkRouter.parse(URL(string: "modatile://snap/first-third")!) == .snap(.firstThird))
        #expect(try DeepLinkRouter.parse(URL(string: "modatile://snap/left")!) == .snap(.left))
        #expect(try DeepLinkRouter.parse(URL(string: "modatile://template/\(id)")!) == .template(id))
        #expect(try DeepLinkRouter.parse(URL(string: "modatile://template/development")!) == .template("development"))
        #expect(try DeepLinkRouter.parse(URL(string: "modatile://profile/coding")!) == .profile("coding"))
        #expect(try DeepLinkRouter.parse(URL(string: "modatile://undo")!) == .undo)

        // Rejections
        #expect(throws: DeepLinkError.invalidScheme) { try DeepLinkRouter.parse(URL(string: "https://snap/left")!) }
        #expect(throws: DeepLinkError.unknownHost) { try DeepLinkRouter.parse(URL(string: "modatile://exec/foo")!) }
        #expect(throws: DeepLinkError.unknownZone) { try DeepLinkRouter.parse(URL(string: "modatile://snap/nonexistent")!) }
        #expect(throws: DeepLinkError.pathTraversal) { try DeepLinkRouter.parse(URL(string: "modatile://template/../etc")!) }
        #expect(throws: DeepLinkError.pathTraversal) { try DeepLinkRouter.parse(URL(string: "modatile://template/%2e%2e")!) }
        #expect(throws: DeepLinkError.pathTraversal) { try DeepLinkRouter.parse(URL(string: "modatile://snap/left%2fright")!) }
        #expect(throws: DeepLinkError.pathTraversal) { try DeepLinkRouter.parse(URL(string: "modatile://snap//left")!) }
        #expect(throws: DeepLinkError.malformedURL) { try DeepLinkRouter.parse(URL(string: "modatile://profile/a/b")!) }
        #expect(throws: DeepLinkError.malformedURL) { try DeepLinkRouter.parse(URL(string: "modatile://undo/now")!) }
        #expect(throws: DeepLinkError.malformedURL) { try DeepLinkRouter.parse(URL(string: "modatile://snap/left?x=1")!) }
        #expect(throws: DeepLinkError.malformedURL) { try DeepLinkRouter.parse(URL(string: "modatile://snap")!) }
        let longURL = URL(string: "modatile://profile/" + String(repeating: "a", count: DeepLinkRouter.maxURLLength))!
        #expect(throws: DeepLinkError.urlTooLong) { try DeepLinkRouter.parse(longURL) }

        // Info.plist registers modatile URL scheme
        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let plistData = try Data(contentsOf: repoRoot.appendingPathComponent("Resources/Info.plist"))
        let plist = try #require(PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
        let urlTypes = try #require(plist["CFBundleURLTypes"] as? [[String: Any]])
        let schemes = urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        #expect(schemes.contains("modatile"))

        // AppIntents return non-empty status text both unwired and wired
        let bridge = TileIntentBridge.shared
        defer { bridge.performSnap = nil; bridge.performTemplate = nil; bridge.performProfile = nil; bridge.performUndo = nil }
        #expect(!(await bridge.runSnap(.left)).message.isEmpty)
        #expect(!(await bridge.runTemplate("dev")).message.isEmpty)
        #expect(!(await bridge.runProfile("work")).message.isEmpty)
        #expect(!(await bridge.runUndo()).message.isEmpty)

        bridge.performSnap = { TileActionResult(succeeded: true, message: "snapped:\($0.slug)") }
        bridge.performTemplate = { TileActionResult(succeeded: true, message: "tpl:\($0)") }
        bridge.performProfile = { TileActionResult(succeeded: true, message: "prof:\($0)") }
        bridge.performUndo = { TileActionResult(succeeded: true, message: "undone") }

        let snap = SnapActiveWindowIntent(); snap.zone = .centerThird
        #expect(try await snap.perform().value == "snapped:center-third")
        let tpl = ApplyTemplateIntent(); tpl.template = "dev"
        #expect(try await tpl.perform().value == "tpl:dev")
        let prof = ApplyWorkspaceProfileIntent(); prof.profile = "coding"
        #expect(try await prof.perform().value == "prof:coding")
        let undo = UndoLastPlacementIntent()
        #expect(try await undo.perform().value == "undone")
    }

    @Test @MainActor func workspaceProfileCapturePlanPersistenceAndExcludedApps() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = WorkspaceStore(defaults: defaults)
        #expect(store.addExcluded("  COM.APPLE.Music "))
        #expect(!store.addExcluded("com.apple.music"))
        #expect(store.isExcluded("com.apple.Music"))
        let controller = PlacementController(templates: Templates(defaults: defaults))
        controller.excludedBundleIDs = store.excludedSet
        #expect(controller.isExcluded("COM.APPLE.MUSIC"))

        func win(_ id: UInt32, bundle: String, frame: CGRect, on display: Display) -> CapturedWindow {
            CapturedWindow(snapshot: Snapshot(window: WindowRef(element: AXUIElementCreateApplication(pid_t(id))), frame: frame, desktopID: id),
                           bundleIdentifier: bundle, appName: bundle, display: display)
        }
        let screens = [laptop, ultrawide]
        let captured = [
            win(1, bundle: "com.apple.Safari", frame: Tile.left.frame(in: laptop.workArea, gap: 10), on: laptop),
            win(2, bundle: "com.microsoft.VSCode", frame: CGRect(x: ultrawide.workArea.minX + 100, y: ultrawide.workArea.minY + 100, width: 1200, height: 800), on: ultrawide),
            win(3, bundle: "com.apple.music", frame: Tile.right.frame(in: laptop.workArea, gap: 10), on: laptop),
            win(4, bundle: WorkspaceProfile.selfBundleID, frame: Tile.fill.frame(in: laptop.workArea, gap: 10), on: laptop),
        ]
        let profile = try #require(WorkspaceProfile.capture(name: "Coding", windows: captured, screens: screens, gap: 10, excludedBundleIDs: store.excludedSet))
        #expect(profile.rules.count == 2)
        if case .tile(let slug) = profile.rules[0].zone { #expect(slug == "left") } else { Issue.record("Expected tile zone") }
        if case .normalizedRect(let rect) = profile.rules[1].zone { #expect(rect.isValid()) } else { Issue.record("Expected normalized rect") }
        store.save(profile)
        let reloaded = WorkspaceStore(defaults: defaults)
        #expect(reloaded.profiles == [profile])
        #expect(reloaded.resolveProfile("coding") == profile)
        #expect(reloaded.isExcluded("com.apple.music"))

        let withExcludedRule = WorkspaceProfile(name: "Test", rules: profile.rules + [
            WorkspaceAppRule(bundleIdentifier: "com.apple.music", appName: "Music", zone: .tile("right"), displayKey: "laptop", displayIndex: 0),
            WorkspaceAppRule(bundleIdentifier: "com.missing.app", appName: "Missing", zone: .tile("center"), displayKey: nil, displayIndex: 0),
        ])
        let plan = withExcludedRule.planAssignments(windows: [
            win(10, bundle: "com.apple.Safari", frame: CGRect(x: 0, y: 25, width: 500, height: 500), on: laptop),
            win(11, bundle: "com.microsoft.VSCode", frame: CGRect(x: 1500, y: 25, width: 800, height: 600), on: ultrawide),
        ], screens: screens, gap: 10, excludedBundleIDs: store.excludedSet)
        #expect(plan.assignments.count == 2)
        #expect(plan.skippedExcludedCount == 1)
        #expect(plan.unmatchedRules.count == 1)
        #expect(plan.assignments[0].zone.display == laptop)
        #expect(plan.assignments[1].zone.display == ultrawide)

        reloaded.removeExcluded("COM.APPLE.MUSIC")
        #expect(!reloaded.isExcluded("com.apple.music"))
    }

    @Test @MainActor func localizationParityForNewWave3BStrings() {
        let locale = ModaLocale.shared
        let originalPref = locale.preference
        let originalSaved = UserDefaults.standard.string(forKey: ModaLocale.defaultsKey)
        defer {
            locale.preference = originalPref
            if let originalSaved { UserDefaults.standard.set(originalSaved, forKey: ModaLocale.defaultsKey) }
            else { UserDefaults.standard.removeObject(forKey: ModaLocale.defaultsKey) }
            _ = locale.refresh()
        }
        func sample() -> [String] {
            let errors: [Error] = [
                TemplateTransferError.payloadTooLarge, TemplateTransferError.invalidJSON, TemplateTransferError.unsupportedVersion(2),
                TemplateTransferError.emptyPayload, TemplateTransferError.tooManyTemplates, TemplateTransferError.invalidTemplateID,
                TemplateTransferError.duplicateID("ID"),
                TemplateTransferError.invalidTemplateName, TemplateTransferError.invalidCuts, TemplateTransferError.invalidZones,
                TemplateTransferError.duplicateName("X"), TemplateTransferError.builtInConflict,
                DeepLinkError.urlTooLong, DeepLinkError.invalidScheme, DeepLinkError.unknownHost,
                DeepLinkError.pathTraversal, DeepLinkError.malformedURL, DeepLinkError.unknownZone,
            ]
            return [
                LayoutPreset.thirds.title, Tile.firstThird.name, Tile.centerThird.name, Tile.lastThird.name,
                ShortcutGroup.thirds.title, Action.firstThird.title, Action.centerThird.title, Action.lastThird.title,
                Action.leftTwoThirds.title, Action.rightTwoThirds.title,
                WorkspaceProfile(name: "", rules: []).title,
                WorkspaceApplySummary(placedCount: 2, unmatchedCount: 1, skippedExcludedCount: 1, failedCount: 1, profileTitle: "Work").message,
            ] + errors.map(\.localizedDescription)
        }
        locale.preference = .english
        let en = sample()
        locale.preference = .chinese
        let zh = sample()
        #expect(en.count == zh.count)
        for (e, z) in zip(en, zh) {
            #expect(!e.isEmpty && !z.isEmpty)
            #expect(e != z)
        }
    }

    @Test func thirdsVerticalNavAndMovedFrameEdgeCases() {
        for tile in [Tile.firstThird, .centerThird, .lastThird] {
            #expect(tile.neighbor(.up) == tile)
            #expect(tile.neighbor(.down) == tile)
        }
        let dockedLaptop = Display(id: 21, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                   visible: CGRect(x: 0, y: 64, width: 1440, height: 811), primaryTop: 900, key: "docked-laptop")
        let dockedWide = Display(id: 22, frame: CGRect(x: 1440, y: 0, width: 3440, height: 1440),
                                 visible: CGRect(x: 1440, y: 70, width: 3440, height: 1345), primaryTop: 900, key: "docked-wide")
        let dstBounds = dockedWide.workArea.insetBy(dx: 10, dy: 10)
        for bad in [
            CGRect(x: 100, y: 100, width: 0, height: 0),
            CGRect(x: CGFloat.nan, y: 10, width: 400, height: 300),
            CGRect(x: CGFloat.infinity, y: 10, width: 400, height: 300),
            CGRect(x: -CGFloat.infinity, y: 10, width: 400, height: 300),
            CGRect(x: 10, y: 10, width: CGFloat.infinity, height: 300),
        ] {
            let moved = Display.movedFrame(bad, from: dockedLaptop, to: dockedWide, gap: 10)
            #expect(moved.minX.isFinite && moved.minY.isFinite && moved.width.isFinite && moved.height.isFinite)
            #expect(dstBounds.contains(moved))
        }
        let leftHalfLaptop = CGRect(x: dockedLaptop.workArea.minX, y: dockedLaptop.workArea.minY,
                                    width: dockedLaptop.workArea.width / 2, height: dockedLaptop.workArea.height / 2)
        let thrownToWide = Display.movedFrame(leftHalfLaptop, from: dockedLaptop, to: dockedWide, gap: 10)
        #expect(dstBounds.contains(thrownToWide))
        #expect(abs(thrownToWide.width / dockedWide.workArea.width - 0.5) < 0.01)
        #expect(abs(thrownToWide.height / dockedWide.workArea.height - 0.5) < 0.01)
    }

    @Test @MainActor func templateStrictBoundsDuplicateIDsAndSymlinkImportGuards() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        for bad in [
            NormalizedZone(id: "a", x: 0.5, y: 0, width: 0.50005, height: 1),
            NormalizedZone(id: "b", x: 0, y: 0.5, width: 1, height: 0.50005),
            NormalizedZone(id: "c", x: 1.01, y: 0, width: 0.1, height: 1),
        ] {
            #expect(!bad.isValid())
        }
        for pct in 1...99 {
            let nested = Template(name: "P\(pct)", cuts: ["": Partition(axis: .columns, value: pct), "1": Partition(axis: .rows, value: 100 - pct)])
            let data = try TemplateTransfer.exportJSON([nested])
            let roundTrip = try TemplateTransfer.decodeAndValidate(data)
            #expect(roundTrip.first?.normalizedZones().allSatisfy { $0.isValid() } == true)
        }
        let sharedID = UUID()
        let dupIDPayload = try JSONEncoder().encode(TemplateExportBundle(schemaVersion: 1, templates: [
            ExportedTemplate(id: sharedID.uuidString, name: "One", cuts: [:], zones: [NormalizedZone(id: "r", x: 0, y: 0, width: 1, height: 1)]),
            ExportedTemplate(id: sharedID.uuidString, name: "Two", cuts: [:], zones: [NormalizedZone(id: "r", x: 0, y: 0, width: 1, height: 1)]),
        ]))
        #expect(throws: TemplateTransferError.duplicateID(sharedID.uuidString)) { try TemplateTransfer.decodeAndValidate(dupIDPayload) }

        let store = Templates(defaults: defaults)
        let userTemplate = Template(id: sharedID, name: "Existing", cuts: [:])
        store.saved.append(userTemplate)
        let sameIDDiffName = try TemplateTransfer.exportJSON([Template(id: sharedID, name: "Renamed", cuts: [:])])
        #expect(throws: TemplateTransferError.duplicateID(sharedID.uuidString)) {
            try store.importJSON(sameIDDiffName, duplicatePolicy: .reject)
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("modatile-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(throws: TemplateTransferError.invalidJSON) { try TemplateTransfer.loadImportData(from: dir) }
        let huge = dir.appendingPathComponent("huge.json")
        try Data(repeating: 0x20, count: TemplateTransfer.maxPayloadBytes + 10).write(to: huge)
        let link = dir.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: huge)
        #expect(throws: TemplateTransferError.payloadTooLarge) { try TemplateTransfer.loadImportData(from: link) }
    }

    @Test @MainActor func deepLinkControlBytesColdLaunchSerialDrainAndLiveSync() async throws {
        for bad in [
            "modatile://template/foo%0abar", "modatile://template/foo%0dbar",
            "modatile://template/foo%09bar", "modatile://template/foo%0bbar",
            "modatile://template/foo%7fbar", "modatile://template/foo%00bar",
            "modatile://template/foo%5cbar",
        ] {
            let url = try #require(URL(string: bad))
            #expect(throws: (any Error).self) { try DeepLinkRouter.parse(url) }
        }
        #expect(try DeepLinkRouter.parse(URL(string: "modatile://template/My%20Layout")!) == .template("My Layout"))

        // Cold-launch buffering, FIFO serial execution, rejection & failure handling
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let controller = TileController(defaults: defaults)
        var events: [String] = []
        controller.deepLinkExecutor = { route in
            events.append("start:\(route.diagnosticName)")
            try? await Task.sleep(for: .milliseconds(10))
            events.append("end:\(route.diagnosticName)")
            return TileActionResult(succeeded: route != .undo, message: route == .undo ? "nothing to undo" : "ok")
        }
        controller.enqueueDeepLinks([
            URL(string: "modatile://snap/left")!,
            URL(string: "modatile://exec/bad")!,
            URL(string: "modatile://profile/coding")!,
            URL(string: "modatile://undo")!,
        ])
        #expect(events.isEmpty) // buffered until markDeepLinkReady()
        controller.markDeepLinkReady()
        await controller.waitForDeepLinkDrain()
        #expect(events == ["start:snap", "end:snap", "start:profile", "end:profile", "start:undo", "end:undo"])

        // Live excluded-apps sync & profile deletion diagnostics (no Combine willSet lag)
        #expect(controller.workspaces.addExcluded("COM.APPLE.Music"))
        #expect(controller.excludedBundleIDsForPlacement == ["com.apple.music"])
        #expect(controller.diagnosticStore.current().excludedAppCount == 1)
        #expect(controller.workspaces.addExcluded("com.apple.Finder"))
        #expect(controller.excludedBundleIDsForPlacement == ["com.apple.finder", "com.apple.music"])
        #expect(controller.diagnosticStore.current().excludedAppCount == 2)
        controller.workspaces.removeExcluded("com.apple.music")
        #expect(controller.excludedBundleIDsForPlacement == ["com.apple.finder"])
        #expect(controller.diagnosticStore.current().excludedAppCount == 1)
        let profile = WorkspaceProfile(name: "Desk", rules: [])
        controller.workspaces.save(profile)
        #expect(controller.diagnosticStore.current().workspaceProfileCount == 1)
        controller.workspaces.delete(id: profile.id)
        #expect(controller.diagnosticStore.current().workspaceProfileCount == 0)
    }

    @Test @MainActor func workspaceFallbackBestEffortPermissionEmptySlugAndIntentBridge() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        func win(_ id: UInt32, bundle: String, on display: Display) -> CapturedWindow {
            CapturedWindow(snapshot: Snapshot(window: WindowRef(element: AXUIElementCreateApplication(pid_t(id))),
                                              frame: CGRect(x: display.workArea.minX, y: display.workArea.minY, width: 500, height: 400), desktopID: id),
                           bundleIdentifier: bundle, appName: bundle, display: display)
        }
        // Disconnected display key + out-of-range index falls back to window display; same app maps two distinct windows
        let profile = WorkspaceProfile(name: "!!!", rules: [
            WorkspaceAppRule(bundleIdentifier: "com.apple.Safari", appName: "Safari", zone: .tile("left"), displayKey: "missing", displayIndex: 9),
            WorkspaceAppRule(bundleIdentifier: "com.apple.Safari", appName: "Safari", zone: .tile("right"), displayKey: "missing", displayIndex: 9),
        ])
        let w1 = win(1, bundle: "com.apple.Safari", on: laptop)
        let w2 = win(2, bundle: "com.apple.Safari", on: ultrawide)
        let plan = profile.planAssignments(windows: [w1, w2], screens: [laptop, ultrawide], gap: 10, excludedBundleIDs: [])
        #expect(plan.assignments.count == 2)
        #expect(plan.assignments[0].snapshot.desktopID == 1 && plan.assignments[0].zone.display == laptop)
        #expect(plan.assignments[1].snapshot.desktopID == 2 && plan.assignments[1].zone.display == ultrawide)

        // Best-effort placement preserves windows 1 & 3 when window 2 fails
        let service = WindowService()
        let w3 = win(3, bundle: "com.microsoft.VSCode", on: laptop)
        let assignments = [w1, w2, w3].map { Assignment(snapshot: $0.snapshot, zone: Zone(display: $0.display, frame: $0.snapshot.frame)) }
        let placed = await service.placeWorkspaceAssignmentsForTesting(
            assignments, screens: [laptop, ultrawide],
            validateEntry: { _, _ in },
            moveEntry: { snap, zone in
                if snap.desktopID == 2 { throw WindowProblem.overlap }
                return Placement(before: snap, after: zone.frame, display: zone.display, tile: .fill, desktopID: snap.desktopID)
            }
        )
        #expect(placed.placed.map(\.desktopID) == [1, 3])
        #expect(placed.failedCount == 1)

        // visibleStandardWindows throws permission when access is .basic
        do {
            _ = try await service.visibleStandardWindows(screens: [laptop], accessProvider: { .basic })
            Issue.record("Expected WindowProblem.permission")
        } catch let problem as WindowProblem {
            #expect(problem == .permission)
        }

        // Empty slug rejection ("!!!" must not match "---")
        let templates = Templates(defaults: defaults)
        templates.saved.append(Template(name: "!!!", cuts: [:]))
        #expect(templates.resolveTemplate("---") == nil)
        let workspaces = WorkspaceStore(defaults: defaults)
        workspaces.save(profile)
        #expect(workspaces.resolveProfile("---") == nil)

        // TileIntentBridge empty-message fallback & waitIfLaunching wakes on markReady
        let bridge = TileIntentBridge.shared
        defer { bridge.performUndo = nil; bridge.markReady() }
        bridge.performUndo = { TileActionResult(succeeded: true, message: "   ") }
        let undo = UndoLastPlacementIntent()
        let undoValue = try #require(try await undo.perform().value)
        #expect(!undoValue.isEmpty)
        bridge.isLaunching = true
        let waitTask = Task { await bridge.waitIfLaunching(timeout: 2.0) }
        try await Task.sleep(for: .milliseconds(30))
        bridge.markReady()
        await waitTask.value
        #expect(!bridge.isLaunching)
    }
}
