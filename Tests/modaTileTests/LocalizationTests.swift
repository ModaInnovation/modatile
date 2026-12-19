import Carbon.HIToolbox
import Foundation
import ModaAppCore
import ModaHotKey
import Testing
@testable import modaTile

struct LocalizationTests {
    @Test func preferredLanguageOrder() {
        #expect(ModaLanguage.system.resolved(preferences: ["zh-Hans-CN", "en"]) == .chinese)
        #expect(ModaLanguage.system.resolved(preferences: ["ja-JP", "zh-Hant-HK", "en-US"]) == .chinese)
        #expect(ModaLanguage.system.resolved(preferences: ["fr", "en-GB", "zh"]) == .english)
        #expect(ModaLanguage.system.resolved(preferences: ["de-DE", "ja"]) == .english)
        #expect(ModaLanguage.system.resolved(preferences: []) == .english)
    }

    @Test @MainActor func runtimeLanguageSwitchAndSavedShortcuts() throws {
        let locale = ModaLocale.shared
        let originalSaved = UserDefaults.standard.string(forKey: ModaLocale.defaultsKey)
        let originalPref = locale.preference
        defer {
            locale.preference = originalPref
            if let originalSaved {
                UserDefaults.standard.set(originalSaved, forKey: ModaLocale.defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: ModaLocale.defaultsKey)
            }
            _ = locale.refresh()
        }

        let saved = try JSONEncoder().encode(KeyCombo(code: UInt32(kVK_Space), modifiers: UInt32(optionKey), name: "空格"))
        let shortcut = try JSONDecoder().decode(KeyCombo.self, from: saved)

        locale.preference = .english
        #expect(locale.language == .english)
        #expect(shortcut.display == "⌥Space")
        #expect(Action.layout.title == "Choose layout")
        #expect(Action.recall.title == "Return to group")
        #expect(Tile.wideLeft.name == "Left ⅔")
        #expect(SettingsPage.layouts.title == "Layouts")
        #expect(SettingsPage.general.title == "General")
        #expect(SettingsPage.updates.title == "Updates")

        locale.preference = .chinese
        #expect(locale.language == .chinese)
        #expect(shortcut.display == "⌥空格")
        #expect(Action.layout.title == "选择窗口布局")
        #expect(Action.recall.title == "回到这组")
        #expect(Tile.wideLeft.name == "左侧 ⅔")
        #expect(SettingsPage.layouts.title == "布局")
        #expect(SettingsPage.general.title == "通用")
        #expect(SettingsPage.updates.title == "更新")
    }

    @Test func isolatedLocaleRefreshTracksSystemPreferences() {
        let domain = UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        var currentPreferences = ["en-US"]
        let locale = ModaLocale(defaults: defaults, preferredLanguages: { currentPreferences })
        #expect(locale.language == .english)
        currentPreferences = ["en-GB"]
        #expect(!locale.refresh())
        currentPreferences = ["zh-CN"]
        #expect(locale.refresh())
        #expect(locale.language == .chinese)
    }
}
