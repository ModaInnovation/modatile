import ApplicationServices
import Carbon.HIToolbox
import Foundation
import ModaDiagnostics
import ModaHotKey
import ModaPermissions
import ModaUpdate
import Testing
@testable import modaTile

struct DiagnosticsTests {
    @Test func contributorReportsRedactedSummaryForAllAccessibilityStates() {
        let cases: [(AccessibilityAccess, String, Bool, String)] = [
            (.basic, "basic", false, "denied"),
            (.limited, "limited", false, "denied"),
            (.full, "full", true, "granted"),
        ]

        for (access, expectedAccess, screenCapture, expectedCapture) in cases {
            let snapshot = TileDiagnosticSnapshot(
                builtInPresetCount: LayoutPreset.allCases.count,
                enabledPresetCount: 4,
                customTemplateCount: 3,
                displayGroupCount: 2,
                shortcutBindingCount: 3,
                failedShortcutCount: 1,
                accessibilityAccess: access,
                screenCaptureAccess: screenCapture,
                screenCount: 2,
                dragTrigger: .shift,
                fillMode: .previews,
                windowGap: 12,
                loginItemEnabled: true
            )

            let contributor = TileDiagnosticContributor(snapshot: snapshot)
            let sections = contributor.diagnosticSections()
            #expect(sections.count == 1)
            #expect(contributor.diagnosticAttachments().isEmpty)

            let section = sections[0]
            #expect(section.id == "modatile-status")
            #expect(section.title == "modaTile")

            let pairs = Dictionary(uniqueKeysWithValues: section.items.map { ($0.key, $0.value) })
            #expect(pairs["Built-in layouts"] == "4/\(LayoutPreset.allCases.count)")
            #expect(pairs["Custom templates"] == "3")
            #expect(pairs["Display groups"] == "2")
            #expect(pairs["Shortcut bindings"] == "3 (failed: 1)")
            #expect(pairs["Accessibility access"] == expectedAccess)
            #expect(pairs["Screen recording access"] == expectedCapture)
            #expect(pairs["Displays"] == "2")
            #expect(pairs["Drag trigger"] == "shift")
            #expect(pairs["Open zone suggestions"] == "previews")
            #expect(pairs["Window spacing"] == "12pt")
            #expect(pairs["Launch at login"] == "enabled")

            let markdown = section.markdown(home: "/Users/alice")
            #expect(DiagnosticRedactor.detectSensitiveLeak(in: markdown, home: "/Users/alice") == nil)
        }
    }

    @Test @MainActor func contributorExcludesTemplateNamesWindowTitlesAndFilePaths() {
        let domain = UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }

        let templates = Templates(defaults: defaults)
        templates.saved = [
            Template(name: "/Users/alice/SecretProject — Confidential Window", cuts: [:]),
            Template(name: "alice@example.com private workspace", cuts: [:]),
        ]

        let snapshot = TileDiagnosticSnapshot(
            builtInPresetCount: LayoutPreset.allCases.count,
            enabledPresetCount: LayoutPreset.allCases.count,
            customTemplateCount: templates.saved.count,
            displayGroupCount: templates.groups.count,
            shortcutBindingCount: 2,
            failedShortcutCount: 0,
            accessibilityAccess: .full,
            screenCaptureAccess: true,
            screenCount: 1,
            dragTrigger: .automatic,
            fillMode: .icons,
            windowGap: 10,
            loginItemEnabled: false
        )

        let contributor = TileDiagnosticContributor(snapshot: snapshot)
        let markdown = contributor.diagnosticSections().map { $0.markdown(home: "/Users/alice") }.joined(separator: "\n")
        #expect(!markdown.contains("SecretProject"))
        #expect(!markdown.contains("Confidential"))
        #expect(!markdown.contains("/Users/alice"))
        #expect(!markdown.contains("alice@example.com"))
        #expect(markdown.contains("Custom templates: 2"))
        #expect(DiagnosticRedactor.detectSensitiveLeak(in: markdown, home: "/Users/alice") == nil)
    }

    @Test @MainActor func dragsLeaveATraceAndRepeatedHotKeyFailuresDoNotFloodTheLog() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("modatile-trace-\(UUID().uuidString)", isDirectory: true)
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }
        let center = DiagnosticCenter(directoryURL: folder, fileName: "trace.log", appName: "modaTile", homeDirectory: "/Users/alice")
        let controller = PlacementController(templates: Templates(defaults: defaults), diagnostics: center)
        let window = WindowRef(element: AXUIElementCreateApplication(getpid()))
        controller.beginDragForTesting(
            start: CGPoint(x: 120, y: 100),
            original: Snapshot(window: window, frame: CGRect(x: 80, y: 80, width: 640, height: 480)),
            screens: []
        )
        controller.cancel()
        controller.cancel()
        let drags = center.recentEntries(category: "drag")
        #expect(drags.map(\.event) == ["started", "finished"])
        #expect(drags.last?.fields["outcome"] == "not_engaged")
        #expect(Set(drags.compactMap { $0.fields["traceID"] }).count == 1)
        #expect(center.recentEntries(category: "runtime").map(\.event) == ["activity_finished"])

        let failed = TileDiagnostics.hotKeyFailureHandler(center: center)
        let combo = KeyCombo(code: UInt32(kVK_ANSI_F), modifiers: UInt32(controlKey | optionKey), name: "F")
        for _ in 0..<3 { failed(.centerThird, combo, .registrationFailed(-9878)) }
        failed(.layout, combo, .registrationFailed(-9878))
        #expect(center.recentEntries(category: "hotkey").count == 2)
    }

    @Test func feedbackConfigPointsToModaTileRepoAndSupportEmail() {
        let config = TileDiagnostics.feedbackConfig
        #expect(config.appName == "modaTile")
        #expect(config.issueURL.absoluteString == "https://github.com/ModaInnovation/modatile/issues/new")
        #expect(config.supportEmail == "support@modainnovation.com")
    }

    @Test func eventHandlersRecordUpdateHotKeyAndReopenEventsWithRedaction() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("modatile-diag-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let home = "/Users/alice"
        let center = DiagnosticCenter(
            directoryURL: tempDir,
            fileName: "modatile-test.log",
            appName: "modaTile",
            homeDirectory: home
        )

        let updateHandler: (UpdateEvent) -> Void = center.updateEventHandler()
        updateHandler(.started)
        updateHandler(.updateAvailable("0.9.0"))
        updateHandler(.error("Failed to open /Users/alice/Downloads/modaTile.dmg"))

        let combo = KeyCombo(code: UInt32(kVK_ANSI_T), modifiers: UInt32(controlKey | optionKey), name: "T")
        TileDiagnostics.recordHotKeyFailure(center: center, action: nil, combo: nil, reason: .handlerInstallFailed(-50))
        TileDiagnostics.recordHotKeyFailure(center: center, action: .layout, combo: combo, reason: .reservedBySystem)
        TileDiagnostics.recordHotKeyFailure(center: center, action: .recall, combo: combo, reason: .registrationFailed(-9878))

        let reopenError = NSError(
            domain: "com.modainnovation.modatile.test",
            code: -600,
            userInfo: [NSLocalizedDescriptionKey: "Cannot reopen /Users/alice/Applications/modaTile.app"]
        )
        TileDiagnostics.recordReopenFailure(center: center, error: reopenError)

        let entries = center.recentEntries()
        #expect(entries.count == 7)

        #expect(entries[0].category == "updater")
        #expect(entries[0].event == "started")
        #expect(entries[0].level == .info)

        #expect(entries[1].category == "updater")
        #expect(entries[1].event == "updateAvailable")
        #expect(entries[1].fields["version"] == "0.9.0")

        #expect(entries[2].category == "updater")
        #expect(entries[2].level == .error)
        #expect(!(entries[2].fields["detail"] ?? "").contains("/Users/alice"))

        #expect(entries[3].category == "hotkey")
        #expect(entries[3].event == "handler_install_failed")
        #expect(entries[3].level == .error)
        #expect(entries[3].fields["status"] == "-50")

        #expect(entries[4].category == "hotkey")
        #expect(entries[4].event == "reserved_by_system")
        #expect(entries[4].level == .warning)
        #expect(entries[4].fields["action"] == "layout")

        #expect(entries[5].category == "hotkey")
        #expect(entries[5].event == "registration_failed")
        #expect(entries[5].level == .warning)
        #expect(entries[5].fields["action"] == "recall")
        #expect(entries[5].fields["status"] == "-9878")

        #expect(entries[6].category == "launch")
        #expect(entries[6].event == "reopen_failed")
        #expect(entries[6].level == .error)
        #expect(!(entries[6].fields["message"] ?? "").contains("/Users/alice"))

        let logs = center.recentLogs()
        #expect(!logs.contains("/Users/alice"))
        #expect(DiagnosticRedactor.detectSensitiveLeak(in: logs, home: home) == nil)
    }

    @Test func contributorIsSafeToCallFromBackgroundThread() async {
        let initial = TileDiagnosticSnapshot(
            builtInPresetCount: LayoutPreset.allCases.count,
            enabledPresetCount: 5,
            customTemplateCount: 2,
            displayGroupCount: 1,
            shortcutBindingCount: 3,
            failedShortcutCount: 0,
            accessibilityAccess: .limited,
            screenCaptureAccess: false,
            screenCount: 2,
            dragTrigger: .command,
            fillMode: .icons,
            windowGap: 8,
            loginItemEnabled: true
        )
        let refreshed = TileDiagnosticSnapshot(
            builtInPresetCount: LayoutPreset.allCases.count,
            enabledPresetCount: 6,
            customTemplateCount: 4,
            displayGroupCount: 2,
            shortcutBindingCount: 3,
            failedShortcutCount: 1,
            accessibilityAccess: .full,
            screenCaptureAccess: true,
            screenCount: 3,
            dragTrigger: .automatic,
            fillMode: .previews,
            windowGap: 16,
            loginItemEnabled: false
        )

        let store = TileDiagnosticSnapshotStore(initial: initial)
        let contributor = TileDiagnosticContributor(store: store) {
            refreshed
        }

        // 1. Background call must not trap and must return the lock-protected snapshot.
        let backgroundSections: [DiagnosticSection] = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                #expect(!Thread.isMainThread)
                continuation.resume(returning: contributor.diagnosticSections())
            }
        }
        #expect(backgroundSections.count == 1)
        let initialPairs = Dictionary(uniqueKeysWithValues: backgroundSections[0].items.map { ($0.key, $0.value) })
        #expect(initialPairs["Accessibility access"] == "limited")
        #expect(initialPairs["Custom templates"] == "2")
        #expect(initialPairs["Displays"] == "2")

        // 2. Main-thread call refreshes live state and updates the store for future background reads.
        let mainSections: [DiagnosticSection] = await MainActor.run {
            contributor.diagnosticSections()
        }
        let mainPairs = Dictionary(uniqueKeysWithValues: mainSections[0].items.map { ($0.key, $0.value) })
        #expect(mainPairs["Accessibility access"] == "full")
        #expect(mainPairs["Custom templates"] == "4")
        #expect(mainPairs["Displays"] == "3")

        let afterRefreshBackground: [DiagnosticSection] = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                #expect(!Thread.isMainThread)
                continuation.resume(returning: contributor.diagnosticSections())
            }
        }
        let afterPairs = Dictionary(uniqueKeysWithValues: afterRefreshBackground[0].items.map { ($0.key, $0.value) })
        #expect(afterPairs["Accessibility access"] == "full")
        #expect(afterPairs["Custom templates"] == "4")
        #expect(afterPairs["Displays"] == "3")
    }
}
