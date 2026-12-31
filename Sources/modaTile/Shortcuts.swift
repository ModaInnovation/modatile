import Carbon.HIToolbox
import Combine
import Foundation
import ModaAppCore
import ModaHotKey
import ObjectiveC

enum ShortcutGroup: String, CaseIterable {
    case basic
    case thirds
    case quartersAndDisplays
    case panelsAndUndo

    var title: String {
        switch self {
        case .basic: tr("基础分屏", "Basic tiling")
        case .thirds: tr("三栏与超宽屏", "Thirds & ultrawide")
        case .quartersAndDisplays: tr("四角与屏幕", "Quarters & displays")
        case .panelsAndUndo: tr("面板与撤销", "Panels & undo")
        }
    }

    var subtitle: String? {
        switch self {
        case .basic: tr("1.5 秒内连按左半屏或右半屏可循环切换 1/2 → 2/3 → 1/3。", "Press left/right half repeatedly within 1.5s to cycle 1/2 → 2/3 → 1/3.")
        case .thirds, .quartersAndDisplays: nil
        case .panelsAndUndo: tr("按 Esc 取消录制，按退格键清除当前快捷键。", "Press Esc to cancel recording, or Delete to clear a shortcut.")
        }
    }

    var actions: [Action] {
        switch self {
        case .basic: [.leftHalf, .rightHalf, .topHalf, .bottomHalf, .fill, .center, .restore]
        case .thirds: Action.thirdsActions
        case .quartersAndDisplays: [.topLeft, .topRight, .bottomLeft, .bottomRight, .previousDisplay, .nextDisplay]
        case .panelsAndUndo: [.layout, .recall, .undo]
        }
    }
}

enum Action: String, CaseIterable, Codable, HotKeyAction {
    case leftHalf, rightHalf, topHalf, bottomHalf, fill, center, restore
    case firstThird, centerThird, lastThird, leftTwoThirds, rightTwoThirds
    case topLeft, topRight, bottomLeft, bottomRight, previousDisplay, nextDisplay
    case layout, undo, recall

    static let thirdsActions: [Action] = [.firstThird, .centerThird, .lastThird, .leftTwoThirds, .rightTwoThirds]
    static let directActions: [Action] = [
        .leftHalf, .rightHalf, .topHalf, .bottomHalf, .fill, .center, .restore,
        .firstThird, .centerThird, .lastThird, .leftTwoThirds, .rightTwoThirds,
        .topLeft, .topRight, .bottomLeft, .bottomRight, .previousDisplay, .nextDisplay,
    ]

    var title: String {
        switch self {
        case .leftHalf: tr("左半屏（循环）", "Left half (cycle)")
        case .rightHalf: tr("右半屏（循环）", "Right half (cycle)")
        case .topHalf: tr("上半屏", "Top half")
        case .bottomHalf: tr("下半屏", "Bottom half")
        case .fill: tr("填满", "Fill")
        case .center: tr("居中", "Center")
        case .restore: tr("恢复原尺寸", "Restore size")
        case .firstThird: tr("左栏 ⅓", "First third")
        case .centerThird: tr("中栏 ⅓", "Center third")
        case .lastThird: tr("右栏 ⅓", "Last third")
        case .leftTwoThirds: tr("左侧 ⅔", "Left ⅔")
        case .rightTwoThirds: tr("右侧 ⅔", "Right ⅔")
        case .topLeft: tr("左上角", "Top left")
        case .topRight: tr("右上角", "Top right")
        case .bottomLeft: tr("左下角", "Bottom left")
        case .bottomRight: tr("右下角", "Bottom right")
        case .previousDisplay: tr("移至上一显示器", "Previous display")
        case .nextDisplay: tr("移至下一显示器", "Next display")
        case .layout: tr("选择窗口布局", "Choose layout")
        case .undo: tr("撤销上次布局", "Undo last placement")
        case .recall: tr("回到这组", "Return to group")
        }
    }

    var symbol: String {
        switch self {
        case .leftHalf: "rectangle.lefthalf.filled"
        case .rightHalf: "rectangle.righthalf.filled"
        case .topHalf: "rectangle.tophalf.filled"
        case .bottomHalf: "rectangle.bottomhalf.filled"
        case .fill: "rectangle.inset.filled"
        case .center: "rectangle.center.inset.filled"
        case .restore: "arrow.uturn.left.square"
        case .firstThird: "rectangle.leadingthird.inset.filled"
        case .centerThird: "rectangle.center.inset.filled"
        case .lastThird: "rectangle.trailingthird.inset.filled"
        case .leftTwoThirds: "rectangle.leftthird.inset.filled"
        case .rightTwoThirds: "rectangle.rightthird.inset.filled"
        case .topLeft: "rectangle.inset.topleft.filled"
        case .topRight: "rectangle.inset.topright.filled"
        case .bottomLeft: "rectangle.inset.bottomleft.filled"
        case .bottomRight: "rectangle.inset.bottomright.filled"
        case .previousDisplay: "arrow.left.to.line.compact"
        case .nextDisplay: "arrow.right.to.line.compact"
        case .layout: "rectangle.split.2x1"
        case .undo: "arrow.uturn.backward"
        case .recall: "rectangle.stack"
        }
    }

    var defaultCombo: KeyCombo? { standard }

    var standard: KeyCombo {
        let base = UInt32(controlKey | optionKey)
        let withShift = UInt32(controlKey | optionKey | shiftKey)
        let withCmd = UInt32(controlKey | optionKey | cmdKey)
        switch self {
        case .leftHalf: return KeyCombo(code: UInt32(kVK_LeftArrow), modifiers: base, name: "←")
        case .rightHalf: return KeyCombo(code: UInt32(kVK_RightArrow), modifiers: base, name: "→")
        case .topHalf: return KeyCombo(code: UInt32(kVK_UpArrow), modifiers: base, name: "↑")
        case .bottomHalf: return KeyCombo(code: UInt32(kVK_DownArrow), modifiers: base, name: "↓")
        case .fill: return KeyCombo(code: UInt32(kVK_Return), modifiers: base, name: "↩")
        case .center: return KeyCombo(code: UInt32(kVK_ANSI_C), modifiers: base, name: "C")
        case .restore: return KeyCombo(code: UInt32(kVK_Delete), modifiers: base, name: "⌫")
        case .firstThird: return KeyCombo(code: UInt32(kVK_ANSI_D), modifiers: base, name: "D")
        // ⌃⌥F 是 modaBar 的「查找」，两款同时运行时只有一个能注册。
        case .centerThird: return KeyCombo(code: UInt32(kVK_ANSI_V), modifiers: base, name: "V")
        case .lastThird: return KeyCombo(code: UInt32(kVK_ANSI_G), modifiers: base, name: "G")
        case .leftTwoThirds: return KeyCombo(code: UInt32(kVK_LeftArrow), modifiers: withShift, name: "←")
        case .rightTwoThirds: return KeyCombo(code: UInt32(kVK_RightArrow), modifiers: withShift, name: "→")
        case .topLeft: return KeyCombo(code: UInt32(kVK_ANSI_U), modifiers: base, name: "U")
        case .topRight: return KeyCombo(code: UInt32(kVK_ANSI_I), modifiers: base, name: "I")
        case .bottomLeft: return KeyCombo(code: UInt32(kVK_ANSI_J), modifiers: base, name: "J")
        case .bottomRight: return KeyCombo(code: UInt32(kVK_ANSI_K), modifiers: base, name: "K")
        case .previousDisplay: return KeyCombo(code: UInt32(kVK_LeftArrow), modifiers: withCmd, name: "←")
        case .nextDisplay: return KeyCombo(code: UInt32(kVK_RightArrow), modifiers: withCmd, name: "→")
        case .layout: return KeyCombo(code: UInt32(kVK_ANSI_T), modifiers: base, name: "T")
        case .undo: return KeyCombo(code: UInt32(kVK_ANSI_Z), modifiers: base, name: "Z")
        case .recall: return KeyCombo(code: UInt32(kVK_ANSI_R), modifiers: base, name: "R")
        }
    }
}

typealias Shortcuts = HotKeyCenter<Action>

private nonisolated(unsafe) var recallFlagSubscriptionKey: UInt8 = 0

extension HotKeyCenter where Action == modaTile.Action {
    static let modaTileSignature: OSType = 0x4d54_494c
    static let recallMigrationKey = "hasRecallShortcut"
    static let directShortcutsMigrationKey = "hasDirectTilingShortcuts"
    static let thirdsShortcutsMigrationKey = "hasThirdsShortcuts"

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
                if !defaults.bool(forKey: directShortcutsMigrationKey) {
                    for action in modaTile.Action.directActions {
                        let combo = action.standard
                        if saved[action] == nil, !saved.values.contains(where: { $0.id == combo.id }) {
                            saved[action] = combo
                        }
                    }
                }
                if !defaults.bool(forKey: thirdsShortcutsMigrationKey) {
                    for action in modaTile.Action.thirdsActions {
                        let combo = action.standard
                        if saved[action] == nil, !saved.values.contains(where: { $0.id == combo.id }) {
                            saved[action] = combo
                        }
                    }
                }
            }
        )
        let subscription = center.$bindings
            .dropFirst()
            .sink { _ in
                defaults.set(true, forKey: recallMigrationKey)
                defaults.set(true, forKey: directShortcutsMigrationKey)
                defaults.set(true, forKey: thirdsShortcutsMigrationKey)
            }
        objc_setAssociatedObject(center, &recallFlagSubscriptionKey, subscription, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return center
    }
}
