import AppIntents
import Foundation
import ModaAppCore

struct TileActionResult: Equatable, Sendable { let succeeded: Bool, message: String }

@MainActor final class TileIntentBridge {
    static let shared = TileIntentBridge()
    var isLaunching = false
    var performSnap: (@MainActor (Tile) async -> TileActionResult)?
    var performTemplate: (@MainActor (String) async -> TileActionResult)?
    var performProfile: (@MainActor (String) async -> TileActionResult)?
    var performUndo: (@MainActor () async -> TileActionResult)?

    nonisolated static var unavailable: TileActionResult {
        TileActionResult(succeeded: false, message: tr("modaTile 尚未就绪或未在运行。", "modaTile is not running or not ready."))
    }

    func markReady() { isLaunching = false }

    func waitIfLaunching(timeout: TimeInterval = 2.0) async {
        guard isLaunching else { return }
        let deadline = Date().addingTimeInterval(timeout)
        while isLaunching && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    func runSnap(_ tile: Tile) async -> TileActionResult {
        await waitIfLaunching()
        return await performSnap?(tile) ?? Self.unavailable
    }
    func runTemplate(_ query: String) async -> TileActionResult {
        await waitIfLaunching()
        return await performTemplate?(query) ?? Self.unavailable
    }
    func runProfile(_ query: String) async -> TileActionResult {
        await waitIfLaunching()
        return await performProfile?(query) ?? Self.unavailable
    }
    func runUndo() async -> TileActionResult {
        await waitIfLaunching()
        return await performUndo?() ?? Self.unavailable
    }
}

enum SnapZoneAppEnum: String, AppEnum {
    case left = "left", right = "right", top = "top", bottom = "bottom", fill = "fill", center = "center"
    case firstThird = "first-third", centerThird = "center-third", lastThird = "last-third"
    case leftTwoThirds = "left-two-thirds", rightTwoThirds = "right-two-thirds"
    case narrowLeft = "narrow-left", narrowRight = "narrow-right"
    case topLeft = "top-left", topRight = "top-right", bottomLeft = "bottom-left", bottomRight = "bottom-right"

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Snap Zone")
    static let caseDisplayRepresentations: [SnapZoneAppEnum: DisplayRepresentation] = [
        .left: "Left Half", .right: "Right Half", .top: "Top Half", .bottom: "Bottom Half",
        .fill: "Fill", .center: "Center",
        .firstThird: "First Third", .centerThird: "Center Third", .lastThird: "Last Third",
        .leftTwoThirds: "Left Two Thirds", .rightTwoThirds: "Right Two Thirds",
        .narrowLeft: "Narrow Left Third", .narrowRight: "Narrow Right Third",
        .topLeft: "Top Left", .topRight: "Top Right", .bottomLeft: "Bottom Left", .bottomRight: "Bottom Right",
    ]
    var tile: Tile { Tile.fromSlug(rawValue) ?? .fill }
}

private func intentResult(_ result: TileActionResult) -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let trimmed = result.message.trimmingCharacters(in: .whitespacesAndNewlines)
    let text = trimmed.isEmpty
        ? (result.succeeded ? tr("操作已完成。", "Action completed.") : TileIntentBridge.unavailable.message)
        : trimmed
    return .result(value: text, dialog: IntentDialog(stringLiteral: text))
}

struct SnapActiveWindowIntent: AppIntent {
    static let title: LocalizedStringResource = "Snap Active Window"
    static let openAppWhenRun = false
    @Parameter(title: "Zone") var zone: SnapZoneAppEnum
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        intentResult(await TileIntentBridge.shared.runSnap(zone.tile))
    }
}

struct ApplyTemplateIntent: AppIntent {
    static let title: LocalizedStringResource = "Apply Layout Template"
    static let openAppWhenRun = false
    @Parameter(title: "Template Name or ID") var template: String
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        intentResult(await TileIntentBridge.shared.runTemplate(template))
    }
}

struct ApplyWorkspaceProfileIntent: AppIntent {
    static let title: LocalizedStringResource = "Apply Workspace Profile"
    static let openAppWhenRun = false
    @Parameter(title: "Profile Name or ID") var profile: String
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        intentResult(await TileIntentBridge.shared.runProfile(profile))
    }
}

struct UndoLastPlacementIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo Last Window Placement"
    static let openAppWhenRun = false
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        intentResult(await TileIntentBridge.shared.runUndo())
    }
}

struct TileAppShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SnapActiveWindowIntent(), phrases: ["Snap active window with \(.applicationName)"],
                    shortTitle: "Snap Window", systemImageName: "rectangle.split.2x1")
        AppShortcut(intent: UndoLastPlacementIntent(), phrases: ["Undo last placement with \(.applicationName)"],
                    shortTitle: "Undo Placement", systemImageName: "arrow.uturn.backward")
    }
}
