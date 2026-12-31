import AppKit
import Combine
import Foundation
import ModaAppCore
import Testing
@testable import modaTile

@Suite(.serialized)
struct SwiftUIStateTests {
    @Test func runningChoicesSkipSelfExcludedAndDuplicateApps() {
        let apps = [
            RunningAppRecord(bundleIdentifier: "com.apple.Safari", localizedName: "Safari", processIdentifier: 11, isRegular: true),
            RunningAppRecord(bundleIdentifier: "COM.APPLE.SAFARI", localizedName: "Safari Duplicate", processIdentifier: 12, isRegular: true),
            RunningAppRecord(bundleIdentifier: "com.apple.Music", localizedName: "Music", processIdentifier: 13, isRegular: true),
            RunningAppRecord(bundleIdentifier: "com.apple.finder", localizedName: "Finder", processIdentifier: 14, isRegular: true),
            RunningAppRecord(bundleIdentifier: "com.modainnovation.modatile", localizedName: "modaTile", processIdentifier: 99, isRegular: true),
            RunningAppRecord(bundleIdentifier: "com.apple.dock", localizedName: "Dock", processIdentifier: 15, isRegular: false),
            RunningAppRecord(bundleIdentifier: nil, localizedName: "No ID", processIdentifier: 16, isRegular: true),
            RunningAppRecord(bundleIdentifier: "  ", localizedName: "Blank", processIdentifier: 17, isRegular: true),
        ]

        let choices = ExcludedAppSnapshot.runningChoices(
            apps: apps,
            excluded: ["com.apple.music"],
            selfPID: 99
        )

        #expect(choices.map(\.bundleID) == ["com.apple.finder", "com.apple.safari"])
        #expect(choices.map(\.name) == ["Finder", "Safari"])
    }

    @Test func displayNameFallsBackToBundleIDWhenAppIsMissing() {
        #expect(ExcludedAppSnapshot.displayName(bundleID: "com.example.missing", applicationPath: nil, displayNameAtPath: { _ in "Ignored" }) == "com.example.missing")
        var resolvedPath: String?
        #expect(ExcludedAppSnapshot.displayName(bundleID: "com.example.app", applicationPath: "/Applications/Example.app", displayNameAtPath: { path in
            resolvedPath = path
            return "Example"
        }) == "Example")
        #expect(resolvedPath == "/Applications/Example.app")

        let names = ExcludedAppSnapshot.displayNames(
            for: ["com.example.app", "com.example.missing"],
            resolvePath: { $0 == "com.example.app" ? "/Applications/Example.app" : nil },
            displayNameAtPath: { _ in "Example" }
        )
        #expect(names["com.example.app"] == "Example")
        #expect(names["com.example.missing"] == "com.example.missing")
    }

    @Test @MainActor func excludedCatalogSnapshotsOnStartAndRefreshesFromWorkspaceEvents() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = WorkspaceStore(defaults: defaults)
        #expect(store.addExcluded("com.apple.Music"))

        var loads = 0
        var apps = [
            RunningAppRecord(bundleIdentifier: "com.apple.Safari", localizedName: "Safari", processIdentifier: 21, isRegular: true),
            RunningAppRecord(bundleIdentifier: "com.apple.Music", localizedName: "Music", processIdentifier: 22, isRegular: true),
        ]
        let center = NotificationCenter()
        let catalog = ExcludedAppsCatalog(
            loadApps: {
                loads += 1
                return apps
            },
            resolvePath: { id in id == "com.apple.music" ? "/System/Applications/Music.app" : nil },
            displayNameAtPath: { _ in "Music" },
            selfPID: 1,
            notificationCenter: center
        )

        catalog.start(store: store)
        #expect(loads == 1)
        #expect(catalog.runningChoices.map(\.bundleID) == ["com.apple.safari"])
        #expect(catalog.displayName(for: "com.apple.music") == "Music")

        apps.append(RunningAppRecord(bundleIdentifier: "com.apple.Notes", localizedName: "Notes", processIdentifier: 23, isRegular: true))
        center.post(name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        #expect(loads == 2)
        #expect(catalog.runningChoices.map(\.bundleID) == ["com.apple.notes", "com.apple.safari"])

        #expect(store.addExcluded("com.apple.Safari"))
        #expect(catalog.runningChoices.map(\.bundleID) == ["com.apple.notes"])
        #expect(catalog.displayName(for: "com.apple.safari") == "com.apple.safari")

        catalog.stop()
        apps.removeAll()
        center.post(name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        #expect(loads == 2)
    }

    @Test @MainActor func stripShowsOnDragUnlessTurnedOff() {
        let key = "alwaysShowStripOnDrag"
        let previous = UserDefaults.standard.object(forKey: key)
        defer { restoreStandardDefault(key, previous) }
        UserDefaults.standard.removeObject(forKey: key)
        #expect(TileSettingsState().alwaysShowStripOnDrag)
        UserDefaults.standard.set(false, forKey: key)
        #expect(!TileSettingsState().alwaysShowStripOnDrag)
    }

    @Test @MainActor func splitStatePublishersStayIndependent() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        let previousGap = UserDefaults.standard.object(forKey: "gap")
        let previousStrip = UserDefaults.standard.object(forKey: "alwaysShowStripOnDrag")
        defer {
            restoreStandardDefault("gap", previousGap)
            restoreStandardDefault("alwaysShowStripOnDrag", previousStrip)
        }

        let controller = TileController(defaults: defaults)
        var settingsFires = 0
        var accessFires = 0
        var screenFires = 0
        var navigationFires = 0
        var controllerFires = 0
        var bags = Set<AnyCancellable>()
        controller.settingsState.objectWillChange.sink { _ in settingsFires += 1 }.store(in: &bags)
        controller.accessState.objectWillChange.sink { _ in accessFires += 1 }.store(in: &bags)
        controller.screenState.objectWillChange.sink { _ in screenFires += 1 }.store(in: &bags)
        controller.navigation.objectWillChange.sink { _ in navigationFires += 1 }.store(in: &bags)
        controller.objectWillChange.sink { _ in controllerFires += 1 }.store(in: &bags)

        controller.settingsState.alwaysShowStripOnDrag.toggle()
        #expect(settingsFires == 1)
        #expect(accessFires == 0)
        #expect(screenFires == 0)
        #expect(navigationFires == 0)
        #expect(controllerFires == 0)
        #expect(controller.alwaysShowStripOnDrag == controller.settingsState.alwaysShowStripOnDrag)

        controller.message = "permission"
        #expect(accessFires == 1)
        #expect(settingsFires == 1)
        #expect(controller.message == "permission")

        controller.page = .general
        #expect(navigationFires == 1)
        #expect(controller.page == .general)
        #expect(settingsFires == 1)
        #expect(accessFires == 1)

        controller.windowDidChangeScreen(Notification(name: NSWindow.didChangeScreenNotification))
        #expect(screenFires == 1)
        #expect(controller.screens == controller.screenState.screens)
        #expect(settingsFires == 1)
        #expect(accessFires == 1)
        #expect(navigationFires == 1)
        #expect(controllerFires == 0)
    }

    @Test @MainActor func popoverHostingReusesControllerAndUpdatesRootView() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let controller = TileController(defaults: defaults)
        let firstID = UUID()
        let secondID = UUID()
        let firstView = MenuBarPopoverView(app: controller, targetApp: nil, sessionID: firstID) { _ in }
        let host = MenuBarPopoverHosting.controller(reusing: nil, rootView: firstView)
        #expect(host.rootView.sessionID == firstID)

        let secondView = MenuBarPopoverView(app: controller, targetApp: nil, sessionID: secondID) { _ in }
        let reused = MenuBarPopoverHosting.controller(reusing: host, rootView: secondView)
        #expect(reused === host)
        #expect(reused.rootView.sessionID == secondID)
    }

    /// 弹窗底色要跟应用自己的外观，不能跟菜单栏，也不能透出后面的颜色；弹窗会复用，切换外观后要跟着变。
    @Test @MainActor func popoverFollowsAppAppearanceInsteadOfMenuBar() async throws {
        _ = NSApplication.shared
        let preference = ModaAppearancePreference.shared, original = preference.mode
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { preference.mode = original; defaults.removePersistentDomain(forName: domain) }
        let controller = TileController(defaults: defaults)
        let visible = try #require(NSScreen.screens.first).visibleFrame
        let window = NSWindow(contentRect: CGRect(x: visible.midX, y: visible.maxY - 24, width: 40, height: 24), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let button = NSButton(frame: CGRect(x: 0, y: 0, width: 40, height: 24))
        window.contentView?.addSubview(button)
        window.orderFrontRegardless()
        for (mode, menuBar) in [(ModaAppearanceMode.light, NSAppearance.Name.darkAqua), (.dark, .aqua)] {
            preference.mode = mode
            preference.applyToApplication()
            window.appearance = NSAppearance(named: menuBar)
            controller.togglePopover(button)
            let popover = try #require(controller.popover)
            try await Task.sleep(for: .milliseconds(500))
            let content = try #require(popover.contentViewController?.view)
            let panel = try #require(content.window)
            #expect(panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == mode.nsAppearanceName)
            // 居中挂在按钮正下方，箭头才会对准按钮。
            #expect(abs(panel.frame.midX - window.frame.midX) < 20)
            #expect(panel.frame.maxY <= window.frame.maxY + 30)
            // 底色盖住整个外框（含箭头），内容四周留白一致。
            let frame = try #require(content.superview)
            let box = try #require(frame.subviews.compactMap { $0 as? NSBox }.first)
            #expect(frame.subviews.filter { $0 is NSBox }.count == 1)
            #expect(box.frame == frame.bounds)
            #expect(abs(content.frame.minX - (frame.bounds.width - content.frame.maxX)) <= 1)
            #expect(!popover.hasFullSizeContent)
            let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            // 左边距中部没有文字和控件，只有底色。
            let base = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 50, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
            #expect(base.alphaComponent > 0.99)
            #expect(mode == .light ? base.brightnessComponent > 0.9 : base.brightnessComponent < 0.2)
            controller.togglePopover(button)
            for _ in 0..<20 where popover.isShown { try await Task.sleep(for: .milliseconds(100)) }
        }
    }
}

private func restoreStandardDefault(_ key: String, _ previous: Any?) {
    if let previous {
        UserDefaults.standard.set(previous, forKey: key)
    } else {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
