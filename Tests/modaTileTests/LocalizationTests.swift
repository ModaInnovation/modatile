import Carbon.HIToolbox
import Foundation
import Testing
@testable import modaTile

struct LocalizationTests {
    @Test func preferredLanguageOrder() {
        #expect(AppLanguage.resolve(["zh-Hans-CN", "en"]) == .chinese)
        #expect(AppLanguage.resolve(["ja-JP", "zh-Hant-HK", "en-US"]) == .chinese)
        #expect(AppLanguage.resolve(["fr", "en-GB", "zh"]) == .english)
        #expect(AppLanguage.resolve(["de-DE", "ja"]) == .english)
        #expect(AppLanguage.resolve([]) == .english)
    }

    @Test @MainActor func languageRefreshAndSavedShortcuts() throws {
        let locale = AppLocale.shared
        let original = locale.language
        defer { _ = locale.refresh(preferences: [original.rawValue]) }
        let saved = try JSONEncoder().encode(KeyCombo(code: UInt32(kVK_Space), modifiers: UInt32(optionKey), name: "空格"))
        let shortcut = try JSONDecoder().decode(KeyCombo.self, from: saved)
        _ = locale.refresh(preferences: ["en-US"])
        #expect(shortcut.display == "⌥Space")
        #expect(Action.layout.title == "Choose layout")
        #expect(Action.recall.title == "Return to group")
        #expect(Tile.wideLeft.name == "Left ⅔")
        #expect(SettingsPage.updates.title == "Updates")
        #expect(!locale.refresh(preferences: ["en-GB"]))
        #expect(locale.refresh(preferences: ["zh-CN"]))
        #expect(shortcut.display == "⌥空格")
        #expect(Action.layout.title == "选择窗口布局")
        #expect(Action.recall.title == "回到这组")
        #expect(Tile.wideLeft.name == "左侧 ⅔")
        #expect(SettingsPage.updates.title == "更新")
    }
}
