import AppKit
import Combine
import Foundation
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
}

private func restoreStandardDefault(_ key: String, _ previous: Any?) {
    if let previous {
        UserDefaults.standard.set(previous, forKey: key)
    } else {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
