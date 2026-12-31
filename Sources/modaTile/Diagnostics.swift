import Foundation
import ModaDiagnostics
import ModaHotKey
import ModaPermissions
import os

struct TileDiagnosticSnapshot: Equatable, Sendable {
    let builtInPresetCount: Int
    let enabledPresetCount: Int
    let customTemplateCount: Int
    let displayGroupCount: Int
    let shortcutBindingCount: Int
    let failedShortcutCount: Int
    let accessibilityAccess: AccessibilityAccess
    let screenCaptureAccess: Bool
    let screenCount: Int
    let dragTrigger: Trigger
    let fillMode: FillMode
    let windowGap: Int
    let loginItemEnabled: Bool
    var workspaceProfileCount: Int = 0
    var excludedAppCount: Int = 0

    static let empty = TileDiagnosticSnapshot(
        builtInPresetCount: LayoutPreset.allCases.count,
        enabledPresetCount: LayoutPreset.allCases.count,
        customTemplateCount: 0,
        displayGroupCount: 0,
        shortcutBindingCount: 0,
        failedShortcutCount: 0,
        accessibilityAccess: .basic,
        screenCaptureAccess: false,
        screenCount: 0,
        dragTrigger: .automatic,
        fillMode: .off,
        windowGap: 10,
        loginItemEnabled: false,
        workspaceProfileCount: 0,
        excludedAppCount: 0
    )
}

final class TileDiagnosticSnapshotStore: @unchecked Sendable {
    private let lock: OSAllocatedUnfairLock<TileDiagnosticSnapshot>

    init(initial: TileDiagnosticSnapshot = .empty) {
        self.lock = OSAllocatedUnfairLock(initialState: initial)
    }

    func update(_ snapshot: TileDiagnosticSnapshot) {
        lock.withLock { $0 = snapshot }
    }

    func current() -> TileDiagnosticSnapshot {
        lock.withLock { $0 }
    }
}

struct TileDiagnosticContributor: DiagnosticContributor, @unchecked Sendable {
    private let store: TileDiagnosticSnapshotStore
    private let mainThreadRefresh: (@MainActor () -> TileDiagnosticSnapshot)?

    init(snapshot: TileDiagnosticSnapshot) {
        self.store = TileDiagnosticSnapshotStore(initial: snapshot)
        self.mainThreadRefresh = nil
    }

    init(
        store: TileDiagnosticSnapshotStore,
        mainThreadRefresh: (@MainActor () -> TileDiagnosticSnapshot)? = nil
    ) {
        self.store = store
        self.mainThreadRefresh = mainThreadRefresh
    }

    func diagnosticSections() -> [DiagnosticSection] {
        let snapshot: TileDiagnosticSnapshot
        if Thread.isMainThread, let mainThreadRefresh {
            let live = MainActor.assumeIsolated { mainThreadRefresh() }
            store.update(live)
            snapshot = live
        } else {
            snapshot = store.current()
        }
        return [
            DiagnosticSection(
                id: "modatile-status",
                title: "modaTile",
                pairs: [
                    ("Built-in layouts", "\(snapshot.enabledPresetCount)/\(snapshot.builtInPresetCount)"),
                    ("Custom templates", "\(snapshot.customTemplateCount)"),
                    ("Display groups", "\(snapshot.displayGroupCount)"),
                    ("Shortcut bindings", "\(snapshot.shortcutBindingCount) (failed: \(snapshot.failedShortcutCount))"),
                    ("Accessibility access", snapshot.accessibilityAccess.diagnosticValue),
                    ("Screen recording access", snapshot.screenCaptureAccess ? "granted" : "denied"),
                    ("Displays", "\(snapshot.screenCount)"),
                    ("Drag trigger", snapshot.dragTrigger.rawValue),
                    ("Open zone suggestions", snapshot.fillMode.rawValue),
                    ("Window spacing", "\(snapshot.windowGap)pt"),
                    ("Launch at login", snapshot.loginItemEnabled ? "enabled" : "disabled"),
                    ("Workspace profiles", "\(snapshot.workspaceProfileCount)"),
                    ("Excluded apps", "\(snapshot.excludedAppCount)"),
                ]
            )
        ]
    }
}

enum TileDiagnostics {
    static let feedbackConfig = FeedbackConfig(
        appName: "modaTile",
        issueURL: URL(string: "https://github.com/ModaInnovation/modatile/issues/new")!,
        supportEmail: FeedbackConfig.defaultSupportEmail
    )

    // 切换输入法、唤醒都会重新注册快捷键，同一个占用只记一次，避免冲掉其他记录。
    @MainActor
    static func hotKeyFailureHandler(center: DiagnosticCenter) -> (Action?, KeyCombo?, HotKeyFailureReason) -> Void {
        var seen = Set<String>()
        return { action, combo, reason in
            guard seen.insert("\(action?.rawValue ?? "")|\(combo?.display ?? "")|\(reason)").inserted else { return }
            recordHotKeyFailure(center: center, action: action, combo: combo, reason: reason)
        }
    }

    static func recordHotKeyFailure(
        center: DiagnosticCenter,
        action: Action?,
        combo: KeyCombo?,
        reason: HotKeyFailureReason
    ) {
        switch reason {
        case .handlerInstallFailed(let status):
            center.error(
                category: "hotkey",
                event: "handler_install_failed",
                fields: ["status": String(status)]
            )
        case .reservedBySystem:
            center.warning(
                category: "hotkey",
                event: "reserved_by_system",
                fields: [
                    "action": action?.rawValue ?? "none",
                    "combo": combo?.display ?? "none",
                ]
            )
        case .registrationFailed(let status):
            center.warning(
                category: "hotkey",
                event: "registration_failed",
                fields: [
                    "action": action?.rawValue ?? "none",
                    "combo": combo?.display ?? "none",
                    "status": String(status),
                ]
            )
        }
    }

    static func recordReopenFailure(center: DiagnosticCenter, error: Error) {
        center.recordError(error, category: "launch", event: "reopen_failed")
    }
}

extension AccessibilityAccess {
    var diagnosticValue: String {
        switch self {
        case .basic: "basic"
        case .limited: "limited"
        case .full: "full"
        }
    }
}
