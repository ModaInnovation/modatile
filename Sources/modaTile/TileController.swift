import AppKit
import ModaAppCore
import ModaDesign
import ModaDiagnostics
import ModaHotKey
import ModaPermissions
import ModaUpdate
import SwiftUI

@MainActor
final class TileController: NSObject, ObservableObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let shortcuts = Shortcuts.makeModaTile()
    let templates = Templates()
    let loginItem = LoginItemController()
    let diagnostics: DiagnosticCenter = .shared
    let diagnosticStore = TileDiagnosticSnapshotStore()
    lazy var diagnosticContributor = TileDiagnosticContributor(store: diagnosticStore) { [weak self] in
        self?.diagnosticSnapshot() ?? .empty
    }
    @Published private(set) var screens = Display.current()
    var editorArea: CGRect {
        settings?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }
    private lazy var placement = PlacementController(templates: templates)
    private var status: NSStatusItem?
    private var settings: ModaSettingsWindow?
    private var menuApp: NSRunningApplication?
    private var menuLookup: Task<Void, Never>?
    private var displayRefreshTask: Task<Void, Never>?
    @Published var page: SettingsPage = .layouts
    @Published private(set) var access = AccessibilityAccess.current()
    @Published private(set) var screenCaptureAccess = ScreenCaptureAccess.preflight()
    @Published private(set) var accessTarget: NSRunningApplication?
    @Published var message = ""
    @Published var fillMode = FillMode(rawValue: UserDefaults.standard.string(forKey: "fillMode") ?? "") ?? .icons {
        didSet {
            UserDefaults.standard.set(fillMode.rawValue, forKey: "fillMode")
            placement.fillMode = fillMode
            syncDiagnosticSnapshot()
        }
    }
    @Published var trigger = Trigger(rawValue: UserDefaults.standard.string(forKey: "trigger") ?? "") ?? .automatic {
        didSet {
            UserDefaults.standard.set(trigger.rawValue, forKey: "trigger")
            placement.trigger = trigger
            syncDiagnosticSnapshot()
        }
    }
    @Published var gap = min(32, max(0, UserDefaults.standard.object(forKey: "gap") as? Int ?? 10)) {
        didSet {
            UserDefaults.standard.set(gap, forKey: "gap")
            placement.gap = CGFloat(gap)
            syncDiagnosticSnapshot()
        }
    }

    override init() {
        super.init()
        syncDiagnosticSnapshot()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launch = AppLaunch.current()
        guard launch.claimInstance(onReopenFailure: { [diagnostics] error in
            TileDiagnostics.recordReopenFailure(center: diagnostics, error: error)
        }) else { exit(0) }

        UpdateCenter.shared.onEvent = diagnostics.updateEventHandler()
        shortcuts.onFailure = { [diagnostics] action, combo, reason in
            TileDiagnostics.recordHotKeyFailure(center: diagnostics, action: action, combo: combo, reason: reason)
        }
        syncDiagnosticSnapshot()
        diagnostics.info(category: "app", event: "launched")

        placement.fillMode = fillMode
        placement.trigger = trigger
        placement.gap = CGFloat(gap)
        placement.needsAccess = { [weak self] app in
            self?.page = .layouts
            self?.showSettings()
            self?.accessTarget = app
        }
        placement.layoutShortcut = { [weak self] in
            guard let keys = self?.shortcuts, !keys.failed.contains(.layout) else { return nil }
            return keys.bindings[.layout]?.display
        }
        shortcuts.perform = { [weak self] action in
            guard let self else { return }
            switch action {
            case .layout: placement.choose(for: NSWorkspace.shared.frontmostApplication)
            case .undo: placement.undo()
            case .recall: placement.recall()
            }
        }
        shortcuts.start()
        placement.start()
        UpdateCenter.shared.start()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: CGRect(x: 1, y: 2, width: 8, height: 14), xRadius: 2.5, yRadius: 2.5).fill()
            for y in [2, 10] { NSBezierPath(ovalIn: CGRect(x: 11, y: y, width: 6, height: 6)).fill() }
            return true
        }
        icon.isTemplate = true
        item.button?.image = icon
        item.button?.toolTip = "modaTile"
        item.button?.setAccessibilityLabel("modaTile")
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        status = item
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshSystemLocale),
            name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applyLanguageChange),
            name: ModaLocale.changedNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(displayChanged), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(displayChanged), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screensSleeping), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        if !loginItem.isEnabled || access == .basic { showSettings() }
    }

    @objc private func displayChanged() {
        placement.screenChanged()
        displayRefreshTask?.cancel()
        displayRefreshTask = Task { @MainActor [weak self] in
            let delays: [Duration] = [.zero, .milliseconds(150), .milliseconds(500)]
            for (index, delay) in delays.enumerated() {
                if index > 0 { try? await Task.sleep(for: delay) }
                guard !Task.isCancelled, let self else { return }
                self.screens = Display.current()
                self.syncDiagnosticSnapshot()
            }
            self?.displayRefreshTask = nil
        }
    }

    @objc private func screensSleeping() {
        displayRefreshTask?.cancel()
        displayRefreshTask = nil
        placement.screenChanged()
    }

    func windowDidChangeScreen(_ notification: Notification) { screens = Display.current() }
    @objc private func spaceChanged() { placement.cancel() }

    func applicationWillTerminate(_ notification: Notification) {
        displayRefreshTask?.cancel()
        placement.stop()
        shortcuts.stop()
        NotificationCenter.default.removeObserver(self)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) { refresh() }
    func windowDidResignKey(_ notification: Notification) { shortcuts.cancelRecording() }

    @objc private func refreshSystemLocale() {
        _ = ModaLocale.shared.refresh()
    }

    @objc private func applyLanguageChange() {
        settings?.title = SettingsView.windowTitle
        if NSApp.activationPolicy() == .regular { buildMainMenu() }
        placement.refreshLanguage()
        shortcuts.message = ""
        message = ""
    }

    func diagnosticSnapshot() -> TileDiagnosticSnapshot {
        let enabledPresets = templates.stripSelection?.presets.count ?? LayoutPreset.allCases.count
        return TileDiagnosticSnapshot(
            builtInPresetCount: LayoutPreset.allCases.count,
            enabledPresetCount: enabledPresets,
            customTemplateCount: templates.saved.count,
            displayGroupCount: templates.groups.count,
            shortcutBindingCount: shortcuts.bindings.count,
            failedShortcutCount: shortcuts.failed.count,
            accessibilityAccess: access,
            screenCaptureAccess: screenCaptureAccess,
            screenCount: screens.count,
            dragTrigger: trigger,
            fillMode: fillMode,
            windowGap: gap,
            loginItemEnabled: loginItem.isEnabled
        )
    }

    func syncDiagnosticSnapshot() {
        diagnosticStore.update(diagnosticSnapshot())
    }

    func refresh() {
        _ = ModaLocale.shared.refresh()
        refreshAccess()
        loginItem.refresh()
        syncDiagnosticSnapshot()
        message = ""
    }

    private func refreshAccess() {
        access = AccessibilityAccess.current()
        screenCaptureAccess = ScreenCaptureAccess.preflight()
        if accessTarget?.isTerminated == true || access.permits(accessTarget?.bundleIdentifier) { accessTarget = nil }
        syncDiagnosticSnapshot()
    }

    func requestAccess() {
        message = ""
        let scope: AccessibilityAccess.TargetScope = if let bundleID = accessTarget?.bundleIdentifier, !bundleID.isEmpty {
            .bundleIdentifier(bundleID)
        } else {
            .allApplications
        }
        if !AccessibilityAccess.openSettings(promptScope: scope) {
            message = tr("请手动打开「\(AccessPane.current.fullPath())」。",
                         "Open \(AccessPane.current.fullPath()).")
        }
        refreshAccess()
    }

    func requestScreenCaptureAccess() {
        _ = ScreenCaptureAccess.requestOrOpenSettings()
        refreshAccess()
    }

    @objc func showSettings() {
        placement.cancel()
        if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() {
            accessTarget = app
        }
        refresh()
        if settings == nil {
            let window = ModaSettingsWindow(
                title: SettingsView.windowTitle,
                size: CGSize(width: 800, height: 640),
                tabCount: SettingsPage.allCases.count,
                onSelectTabIndex: { [weak self] index in
                    guard let self, SettingsPage.allCases.indices.contains(index) else { return }
                    self.page = SettingsPage.allCases[index]
                },
                onDidBecomeKey: { [weak self] in
                    self?.refreshAccess()
                    self?.loginItem.refresh()
                },
                onWillClose: { [weak self] in
                    self?.shortcuts.cancelRecording()
                }
            ) {
                SettingsView(app: self).appLocale()
            }
            window.delegate = self
            settings = window
        }
        if settings?.isMiniaturized == true { settings?.deminiaturize(nil) }
        let needsMenu = NSApp.activationPolicy() != .regular || NSApp.mainMenu == nil
        settings?.present()
        if needsMenu { buildMainMenu() }
    }

    private func buildMainMenu() {
        let main = NSMenu()
        let app = NSMenu(title: "modaTile")
        main.addItem(withTitle: app.title, action: nil, keyEquivalent: "").submenu = app
        app.addItem(withTitle: tr("设置…", "Settings…"), action: #selector(showSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: tr("隐藏 modaTile", "Hide modaTile"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: tr("退出 modaTile", "Quit modaTile"), action: #selector(quit), keyEquivalent: "q").target = self

        let edit = NSMenu(title: tr("编辑", "Edit"))
        main.addItem(withTitle: edit.title, action: nil, keyEquivalent: "").submenu = edit
        for (title, action, key) in [(tr("剪切", "Cut"), "cut:", "x"), (tr("复制", "Copy"), "copy:", "c"),
                                     (tr("粘贴", "Paste"), "paste:", "v"), (tr("全选", "Select All"), "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }

        let window = NSMenu(title: tr("窗口", "Window"))
        main.addItem(withTitle: window.title, action: nil, keyEquivalent: "").submenu = window
        window.addItem(withTitle: tr("最小化", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: tr("关闭", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(.separator())
        for (index, page) in SettingsPage.allCases.enumerated() {
            let item = window.addItem(withTitle: page.title, action: #selector(selectPage(_:)), keyEquivalent: String(index + 1))
            item.target = self
            item.representedObject = page
        }
        NSApp.mainMenu = main
    }

    @objc private func selectPage(_ sender: NSMenuItem) {
        guard let selected = sender.representedObject as? SettingsPage else { return }
        page = selected
        if settings?.isKeyWindow != true { showSettings() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menuLookup?.cancel()
        menuApp = NSWorkspace.shared.frontmostApplication
        menu.removeAllItems()
        func add(_ title: String, _ symbol: String, _ action: Selector, enabled: Bool = true) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.target = self
            item.isEnabled = enabled
        }
        func title(_ action: Action) -> String {
            let name = action == .undo && placement.comparing ? tr("结束对照", "End comparison") : action.title
            guard let combo = shortcuts.bindings[action], !shortcuts.failed.contains(action) else { return name }
            return name + "　" + combo.display
        }
        add(title(.layout), Action.layout.symbol, #selector(chooseLayout))
        if placement.canContinue {
            add(tr("接着排…", "Continue arranging…"), "rectangle.grid.2x2", #selector(continueArranging))
        }
        add(title(.recall), Action.recall.symbol, #selector(recallGroup), enabled: placement.canRecall)
        if placement.canRecall { addGroupMenu(to: menu) }
        if placement.needsMain {
            add(tr("设为主窗", "Set as main window"), "macwindow", #selector(selectMain), enabled: menuApp != nil)
        }
        add(title(.undo), Action.undo.symbol, #selector(undoLayout), enabled: placement.canUndo)
        menu.addItem(.separator())
        add(tr("设置…", "Settings…"), "gearshape", #selector(showSettings))
        if let version = UpdateCenter.shared.availableVersion {
            add(tr("更新到 ", "Update to ") + version, "arrow.down.circle.fill", #selector(checkUpdates))
        } else {
            add(tr("检测更新…", "Check for Updates…"), "arrow.triangle.2.circlepath", #selector(checkUpdates))
        }
        menu.addItem(.separator())
        add(tr("退出 modaTile", "Quit modaTile"), "power", #selector(quit))
    }

    func menuDidClose(_ menu: NSMenu) {
        menuLookup?.cancel()
        menuLookup = nil
    }

    private func addGroupMenu(to menu: NSMenu) {
        let title = tr("组内窗口", "Group windows")
        let parent = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        parent.image = NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: nil)
        let members = NSMenu(title: title)
        members.autoenablesItems = false
        parent.submenu = members
        members.addItem(withTitle: tr("正在检查…", "Checking…"), action: nil, keyEquivalent: "").isEnabled = false
        menuLookup = Task { [weak self] in
            guard let self, let rows = try? await placement.groupStatus(), !Task.isCancelled else { return }
            let ready = rows.filter { $0.issue == nil }.count
            parent.title = title + tr("（\(ready)／\(rows.count) 可用）", " (\(ready)/\(rows.count) available)")
            members.removeAllItems()
            members.addItem(.sectionHeader(title: tr("选择主窗并回组", "Choose a main window and return")))
            for (index, row) in rows.enumerated() {
                let name = row.name.count > 52 ? String(row.name.prefix(25)) + "…" + String(row.name.suffix(24)) : row.name
                let reason = row.issue.map { " · " + $0.reason } ?? ""
                let item = members.addItem(withTitle: name + reason, action: #selector(recallMember(_:)), keyEquivalent: "")
                item.state = index == 0 ? .on : .off
                item.toolTip = row.name + reason
                item.isEnabled = row.issue == nil
                item.representedObject = row.window
                item.target = self
            }
        }
    }

    @objc private func recallMember(_ sender: NSMenuItem) {
        guard let window = sender.representedObject as? WindowRef else { return }
        placement.recall(member: window)
    }

    @objc private func chooseLayout() { placement.choose(for: menuApp) }
    @objc private func undoLayout() { placement.undo() }
    @objc private func recallGroup() { placement.recall() }
    @objc private func selectMain() { placement.recall(selectingMainFrom: menuApp) }
    @objc private func continueArranging() { placement.continueArranging() }
    @objc func checkUpdates() {
        page = .updates
        showSettings()
        UpdateCenter.shared.check()
    }
    @objc func quit() { NSApp.terminate(nil) }
}
