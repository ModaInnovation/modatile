import Carbon.HIToolbox
import Combine
import Foundation
import ModaAppCore
import ModaHotKey
import ObjectiveC

enum Action: String, CaseIterable, Codable, HotKeyAction {
    case layout, undo, recall

    var title: String {
        switch self {
        case .layout: tr("选择窗口布局", "Choose layout")
        case .undo: tr("撤销上次布局", "Undo last placement")
        case .recall: tr("回到这组", "Return to group")
        }
    }

    var symbol: String {
        switch self {
        case .layout: "rectangle.split.2x1"
        case .undo: "arrow.uturn.backward"
        case .recall: "rectangle.stack"
        }
    }

    var defaultCombo: KeyCombo? { standard }

    var standard: KeyCombo {
        let code: Int
        let name: String
        switch self {
        case .layout: (code, name) = (kVK_ANSI_T, "T")
        case .undo: (code, name) = (kVK_ANSI_Z, "Z")
        case .recall: (code, name) = (kVK_ANSI_R, "R")
        }
        return KeyCombo(code: UInt32(code), modifiers: UInt32(controlKey | optionKey), name: name)
    }
}

typealias Shortcuts = HotKeyCenter<Action>

private nonisolated(unsafe) var recallFlagSubscriptionKey: UInt8 = 0

extension HotKeyCenter where Action == modaTile.Action {
    static let modaTileSignature: OSType = 0x4d54_494c
    static let recallMigrationKey = "hasRecallShortcut"

    static func makeModaTile(
        defaults: UserDefaults = .standard,
        backend: (any HotKeyRegistrationBackend)? = nil
    ) -> HotKeyCenter<modaTile.Action> {
        let center = HotKeyCenter<modaTile.Action>(
            defaults: defaults,
            storageKey: "shortcuts",
            signature: modaTileSignature,
            backend: backend,
            migrateLoaded: { saved, defaults in
                // 旧版可能已清除某个快捷键，或将新的默认组合键配给了其他操作。
                if !defaults.bool(forKey: recallMigrationKey) {
                    let combo = modaTile.Action.recall.standard
                    if saved[.recall] == nil, !saved.values.contains(where: { $0.id == combo.id }) {
                        saved[.recall] = combo
                    }
                }
            }
        )
        let subscription = center.$bindings
            .dropFirst()
            .sink { _ in
                defaults.set(true, forKey: recallMigrationKey)
            }
        objc_setAssociatedObject(center, &recallFlagSubscriptionKey, subscription, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return center
    }
}
