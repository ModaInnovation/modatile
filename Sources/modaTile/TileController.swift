import AppKit
import Combine
import ModaAppCore
import ModaDesign
import ModaDiagnostics
import ModaHotKey
import ModaPermissions
import ModaUpdate
import SwiftUI

enum TileSettingField {
    case fillMode, trigger, edgeSnap, alwaysShowStrip, confirmMinSize, gap
}

@MainActor
final class TileSettingsState: ObservableObject {
    var didChange: ((TileSettingField) -> Void)?

    @Published var fillMode: FillMode {
        didSet {
            UserDefaults.standard.set(fillMode.rawValue, forKey: "fillMode")
            didChange?(.fillMode)
        }
    }
    @Published var trigger: Trigger {
        didSet {
            UserDefaults.standard.set(trigger.rawValue, forKey: "trigger")
            didChange?(.trigger)
        }
    }
    @Published var edgeSnapEnabled: Bool {
        didSet {
            UserDefaults.standard.set(edgeSnapEnabled, forKey: "edgeSnapEnabled")
            didChange?(.edgeSnap)
        }
    }
    @Published var alwaysShowStripOnDrag: Bool {
        didSet {
            UserDefaults.standard.set(alwaysShowStripOnDrag, forKey: "alwaysShowStripOnDrag")
            didChange?(.alwaysShowStrip)
        }
    }
    @Published var confirmMinSizeAdjustment: Bool {
        didSet {
            UserDefaults.standard.set(confirmMinSizeAdjustment, forKey: "confirmMinSizeAdjustment")
            didChange?(.confirmMinSize)
        }
    }
    @Published var gap: Int {
        didSet {
            UserDefaults.standard.set(gap, forKey: "gap")
            didChange?(.gap)
        }
    }

    init() {
        fillMode = FillMode(rawValue: UserDefaults.standard.string(forKey: "fillMode") ?? "") ?? .off
        trigger = Trigger(rawValue: UserDefaults.standard.string(forKey: "trigger") ?? "") ?? .automatic
        edgeSnapEnabled = UserDefaults.standard.object(forKey: "edgeSnapEnabled") as? Bool ?? true
        alwaysShowStripOnDrag = UserDefaults.standard.object(forKey: "alwaysShowStripOnDrag") as? Bool ?? true
        confirmMinSizeAdjustment = UserDefaults.standard.bool(forKey: "confirmMinSizeAdjustment")
        gap = min(32, max(0, UserDefaults.standard.object(forKey: "gap") as? Int ?? 10))
    }
}

@MainActor
final class TileAccessState: ObservableObject {
    @Published fileprivate(set) var access = AccessibilityAccess.current()
    @Published fileprivate(set) var screenCaptureAccess = ScreenCaptureAccess.preflight()
    @Published fileprivate(set) var accessTarget: NSRunningApplication?
    @Published var message = ""

    func refresh() {
        access = AccessibilityAccess.current()
        screenCaptureAccess = ScreenCaptureAccess.preflight()
        if accessTarget?.isTerminated == true || access.permits(accessTarget?.bundleIdentifier) { accessTarget = nil }
    }

    func setAccessTarget(_ app: NSRunningApplication?) {
        accessTarget = app
    }
}

@MainActor
final class TileScreenState: ObservableObject {
    @Published private(set) var screens = Display.current()

    func replace(_ screens: [Display]) {
        self.screens = screens
    }
}

@MainActor
final class TileNavigationState: ObservableObject {
    @Published var page: SettingsPage = .layouts
}

@MainActor
final class TileController: NSObject, ObservableObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    static let onboardingCompletedKey = "hasCompletedOnboarding"

    nonisolated static func shouldShowOnboardingOnLaunch(hasCompletedOnboarding: Bool, access: AccessibilityAccess) -> Bool {
        !hasCompletedOnboarding || access == .basic
    }

    static let maxQueuedDeepLinks = 8

    let shortcuts: Shortcuts
    let templates: Templates
    let workspaces: WorkspaceStore
    let loginItem = LoginItemController()
    let permissionMonitor = PermissionMonitor(kinds: [.accessibility])
    let diagnostics: DiagnosticCenter = .shared
    let diagnosticStore = TileDiagnosticSnapshotStore()
    lazy var diagnosticContributor = TileDiagnosticContributor(store: diagnosticStore) { [weak self] in
        self?.diagnosticSnapshot() ?? .empty
    }
    let settingsState = TileSettingsState()
    let accessState = TileAccessState()
    let screenState = TileScreenState()
    let navigation = TileNavigationState()
    var screens: [Display] { screenState.screens }
    var editorArea: CGRect {
        settings?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }
    private lazy var placement = PlacementController(templates: templates, diagnostics: diagnostics)
    private var diagnosticRun: DiagnosticRun?
    private var status: NSStatusItem?
    private(set) var popover: NSPopover?
    private var popoverHost: NSHostingController<MenuBarPopoverView>?
    private var afterPopoverClose: (() -> Void)?
    private var lastExternalApp: NSRunningApplication?
    private var settings: ModaSettingsWindow?
    private var onboardingWindow: NSWindow?
    private var displayRefreshTask: Task<Void, Never>?
    private var workspaceSubscriptions = Set<AnyCancellable>()
    private var isDeepLinkReady = false
    private var pendingDeepLinks: [URL] = []
    private var deepLinkDrainTask: Task<Void, Never>?
    var deepLinkExecutor: (@MainActor (DeepLinkRoute) async -> TileActionResult)?
    var excludedBundleIDsForPlacement: Set<String> { placement.excludedBundleIDs }
    var page: SettingsPage {
        get { navigation.page }
        set { navigation.page = newValue }
    }
    var access: AccessibilityAccess { accessState.access }
    var screenCaptureAccess: Bool { accessState.screenCaptureAccess }
    var accessTarget: NSRunningApplication? {
        get { accessState.accessTarget }
        set { accessState.setAccessTarget(newValue) }
    }
    var message: String {
        get { accessState.message }
        set { accessState.message = newValue }
    }
    var fillMode: FillMode {
        get { settingsState.fillMode }
        set { settingsState.fillMode = newValue }
    }
    var trigger: Trigger {
        get { settingsState.trigger }
        set { settingsState.trigger = newValue }
    }
    var edgeSnapEnabled: Bool {
        get { settingsState.edgeSnapEnabled }
        set { settingsState.edgeSnapEnabled = newValue }
    }
    var alwaysShowStripOnDrag: Bool {
        get { settingsState.alwaysShowStripOnDrag }
        set { settingsState.alwaysShowStripOnDrag = newValue }
    }
    var confirmMinSizeAdjustment: Bool {
        get { settingsState.confirmMinSizeAdjustment }
        set { settingsState.confirmMinSizeAdjustment = newValue }
    }
    var gap: Int {
        get { settingsState.gap }
        set { settingsState.gap = newValue }
    }

    var canUndoPlacement: Bool { placement.canUndo }
    var canRecallGroup: Bool { placement.canRecall }
    var canContinueArranging: Bool { placement.canContinue }
    var needsMainWindow: Bool { placement.needsMain }
    var isComparing: Bool { placement.comparing }

    override convenience init() {
        self.init(defaults: .standard)
    }

    init(defaults: UserDefaults) {
        self.shortcuts = Shortcuts.makeModaTile(defaults: defaults)
        self.templates = Templates(defaults: defaults)
        self.workspaces = WorkspaceStore(defaults: defaults)
        super.init()
        permissionMonitor.onStatusChanged = { [weak self] kind, _, _ in
            guard kind == .accessibility else { return }
            self?.refreshAccess()
        }
        permissionMonitor.onGranted = { [weak self] kind in
            guard kind == .accessibility else { return }
            self?.refreshAccess()
        }
        bindSettingsState()
        bindWorkspaceStore()
        syncDiagnosticSnapshot()
    }

    private func bindSettingsState() {
        settingsState.didChange = { [weak self] field in
            guard let self else { return }
            switch field {
            case .fillMode:
                placement.fillMode = fillMode
                syncDiagnosticSnapshot()
            case .trigger:
                placement.trigger = trigger
                syncDiagnosticSnapshot()
            case .edgeSnap:
                placement.edgeSnapEnabled = edgeSnapEnabled
            case .alwaysShowStrip:
                placement.alwaysShowStripOnDrag = alwaysShowStripOnDrag
            case .confirmMinSize:
                placement.confirmMinSizeAdjustment = confirmMinSizeAdjustment
            case .gap:
                placement.gap = CGFloat(gap)
                syncDiagnosticSnapshot()
            }
        }
    }

    private func bindWorkspaceStore() {
        placement.excludedBundleIDs = workspaces.excludedSet
        workspaces.$excludedBundleIDs.dropFirst().sink { [weak self] ids in
            guard let self else { return }
            let normalized = Set(ids.compactMap(WorkspaceStore.normalizeBundleID))
            placement.excludedBundleIDs = normalized
            syncDiagnosticSnapshot(excludedAppCount: normalized.count)
        }.store(in: &workspaceSubscriptions)
        workspaces.$profiles.dropFirst().sink { [weak self] profiles in
            self?.syncDiagnosticSnapshot(workspaceProfileCount: profiles.count)
        }.store(in: &workspaceSubscriptions)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launch = AppLaunch.current()
        guard launch.claimInstance(onReopenFailure: { [diagnostics] error in
            TileDiagnostics.recordReopenFailure(center: diagnostics, error: error)
        }) else { exit(0) }
        diagnosticRun = DiagnosticRun(center: diagnostics)

        ModaAppearancePreference.shared.applyToApplication()
        UpdateCenter.shared.onEvent = diagnostics.updateEventHandler()
        shortcuts.onFailure = TileDiagnostics.hotKeyFailureHandler(center: diagnostics)
        syncDiagnosticSnapshot()
        diagnostics.info(category: "app", event: "launched")

        placement.fillMode = fillMode
        placement.trigger = trigger
        placement.edgeSnapEnabled = edgeSnapEnabled
        placement.alwaysShowStripOnDrag = alwaysShowStripOnDrag
        placement.confirmMinSizeAdjustment = confirmMinSizeAdjustment
        placement.gap = CGFloat(gap)
        wireIntentBridge()
        markDeepLinkReady()
        placement.needsAccess = { [weak self] app in
            self?.page = .layouts
            self?.showSettings()
            self?.accessTarget = app
        }
        placement.layoutShortcut = { [weak self] in
            self?.activeShortcutDisplay(.layout)
        }
        placement.undoShortcut = { [weak self] in
            self?.activeShortcutDisplay(.undo)
        }
        shortcuts.perform = { [weak self] action in
            guard let self else { return }
            // 欢迎窗口或设置窗口在前时，作用于之前使用的 App，与菜单栏一致。
            let front = resolvedTargetApp()
            switch action {
            case .layout: placement.choose(for: front)
            case .undo: placement.undo()
            case .recall: placement.recall()
            default: placement.performDirect(action, for: front)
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
        if let button = item.button {
            button.image = icon
            button.toolTip = "modaTile"
            button.setAccessibilityLabel("modaTile")
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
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
        workspace.addObserver(self, selector: #selector(externalAppActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() {
            lastExternalApp = front
        }

        // Never pop Settings/Onboarding solely because loginItem is disabled.
        let completedOnboarding = UserDefaults.standard.bool(forKey: Self.onboardingCompletedKey)
        if Self.shouldShowOnboardingOnLaunch(hasCompletedOnboarding: completedOnboarding, access: access) {
            showOnboarding()
        }
    }

    @objc private func externalAppActivated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != getpid(),
              !app.isTerminated else { return }
        lastExternalApp = app
    }

    private func resolvedTargetApp() -> NSRunningApplication? {
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid(), !front.isTerminated {
            return front
        }
        if let cached = lastExternalApp, cached.processIdentifier != getpid(), !cached.isTerminated {
            return cached
        }
        return nil
    }

    @objc func togglePopover(_ sender: NSView) {
        if let popover, popover.isShown {
            popover.performClose(sender)
            return
        }
        let targetApp = resolvedTargetApp()
        let panel = popover ?? {
            let next = NSPopover()
            next.behavior = .transient
            next.animates = true
            next.delegate = self
            self.popover = next
            return next
        }()
        // 不指定时会沿用菜单栏的深浅，与内容配色对不上。弹窗会复用，每次打开都要更新。
        panel.appearance = NSApp.effectiveAppearance
        let view = MenuBarPopoverView(app: self, targetApp: targetApp, sessionID: UUID()) { [weak self, weak panel] completion in
            self?.afterPopoverClose = completion
            panel?.performClose(nil)
            // Fallback in case popover was already closed without triggering delegate.
            if panel?.isShown != true, let pending = self?.afterPopoverClose {
                self?.afterPopoverClose = nil
                pending()
            }
        }
        let host = MenuBarPopoverHosting.controller(reusing: popoverHost, rootView: view)
        popoverHost = host
        if panel.contentViewController !== host {
            panel.contentViewController = host
        }
        panel.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        // 底色铺在弹窗外框上，连箭头一起盖住；弹窗会复用，只加一次。
        // 不能用 hasFullSizeContent：发布包按旧版 SDK 标记，系统会多算一圈边距。
        if let frame = host.view.superview, !frame.subviews.contains(where: { $0 is NSBox }) {
            let base = NSBox(frame: frame.bounds)
            base.boxType = .custom
            base.borderWidth = 0
            base.fillColor = ModaTheme.nsCanvas
            base.autoresizingMask = [.width, .height]
            frame.addSubview(base, positioned: .below, relativeTo: host.view)
        }
        panel.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        guard let pending = afterPopoverClose else { return }
        afterPopoverClose = nil
        pending()
    }

    func activeShortcutDisplay(_ action: Action) -> String? {
        guard !shortcuts.failed.contains(action) else { return nil }
        return shortcuts.bindings[action]?.display
    }

    func groupStatus() async throws -> [GroupMemberStatus] {
        try await placement.groupStatus()
    }

    func applyQuickTile(_ tile: Tile, for app: NSRunningApplication?) { placement.applyQuickTile(tile, for: app) }
    func chooseLayout(for app: NSRunningApplication?) { placement.choose(for: app) }
    func continueArranging() { placement.continueArranging() }
    func recallGroup() { placement.recall() }
    func recallMember(_ window: WindowRef) { placement.recall(member: window) }
    func selectMain(from app: NSRunningApplication?) { placement.recall(selectingMainFrom: app) }
    func undoLayout() { placement.undo() }
    func restoreOriginal(for app: NSRunningApplication?) { placement.restoreOriginal(for: app) }
    func applyTemplate(_ template: Template) { Task { [self] in _ = await placement.applyTemplate(template, preferredApp: resolvedTargetApp()) } }
    func applyProfile(_ profile: WorkspaceProfile) { Task { [self] in _ = await placement.applyProfile(profile) } }
    func captureCurrentWorkspace() {
        Task { [self] in
            let name = tr("工作区 \(workspaces.profiles.count + 1)", "Workspace \(workspaces.profiles.count + 1)")
            let outcome = await placement.captureProfile(named: name)
            if let profile = outcome.profile { workspaces.save(profile); syncDiagnosticSnapshot() }
        }
    }

    private func wireIntentBridge() {
        let bridge = TileIntentBridge.shared
        bridge.performSnap = { [weak self] tile in
            guard let self else { return TileIntentBridge.unavailable }
            return await placement.snapActiveWindow(tile, for: resolvedTargetApp())
        }
        bridge.performTemplate = { [weak self] query in
            guard let self else { return TileIntentBridge.unavailable }
            guard let template = templates.resolveTemplate(query) else {
                return TileActionResult(succeeded: false, message: tr("未找到模板：\(query)。", "Template not found: \(query)."))
            }
            return await placement.applyTemplate(template, preferredApp: resolvedTargetApp())
        }
        bridge.performProfile = { [weak self] query in
            guard let self else { return TileIntentBridge.unavailable }
            guard let profile = workspaces.resolveProfile(query) else {
                return TileActionResult(succeeded: false, message: tr("未找到工作区：\(query)。", "Workspace profile not found: \(query)."))
            }
            return await placement.applyProfile(profile)
        }
        bridge.performUndo = { [weak self] in
            guard let self else { return TileIntentBridge.unavailable }
            return await placement.undoAsync()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) { enqueueDeepLinks(Array(urls.prefix(4))) }

    func handleDeepLink(_ url: URL) { enqueueDeepLinks([url]) }

    func enqueueDeepLinks(_ urls: [URL]) {
        let remaining = max(0, Self.maxQueuedDeepLinks - pendingDeepLinks.count)
        if remaining > 0 { pendingDeepLinks.append(contentsOf: urls.prefix(remaining)) }
        if isDeepLinkReady { startDeepLinkDrainIfNeeded() }
    }

    func markDeepLinkReady() {
        isDeepLinkReady = true
        TileIntentBridge.shared.markReady()
        startDeepLinkDrainIfNeeded()
    }

    func waitForDeepLinkDrain() async { await deepLinkDrainTask?.value }

    private func startDeepLinkDrainIfNeeded() {
        guard deepLinkDrainTask == nil, !pendingDeepLinks.isEmpty else { return }
        deepLinkDrainTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                deepLinkDrainTask = nil
                if isDeepLinkReady && !pendingDeepLinks.isEmpty { startDeepLinkDrainIfNeeded() }
            }
            while !pendingDeepLinks.isEmpty && !Task.isCancelled {
                let url = pendingDeepLinks.removeFirst()
                let route: DeepLinkRoute
                do {
                    route = try DeepLinkRouter.parse(url)
                } catch {
                    diagnostics.warning(category: "deeplink", event: "rejected", fields: ["reason": String(describing: error)])
                    placement.showFeedback(error.localizedDescription)
                    continue
                }
                let result = await executeDeepLinkRoute(route)
                if !result.succeeded {
                    diagnostics.warning(category: "deeplink", event: "failed", fields: ["route": route.diagnosticName])
                    placement.showFeedback(result.message)
                }
            }
        }
    }

    private func executeDeepLinkRoute(_ route: DeepLinkRoute) async -> TileActionResult {
        if let deepLinkExecutor { return await deepLinkExecutor(route) }
        switch route {
        case .snap(let tile): return await TileIntentBridge.shared.runSnap(tile)
        case .template(let query): return await TileIntentBridge.shared.runTemplate(query)
        case .profile(let query): return await TileIntentBridge.shared.runProfile(query)
        case .undo: return await TileIntentBridge.shared.runUndo()
        }
    }

    func showOnboarding() {
        placement.cancel()
        refresh()
        if onboardingWindow == nil {
            let view = OnboardingView(app: self, access: accessState) { [weak self] in
                UserDefaults.standard.set(true, forKey: Self.onboardingCompletedKey)
                self?.onboardingWindow?.close()
                self?.onboardingWindow = nil
            }.appLocale()
            let host = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: host)
            window.title = OnboardingView.windowTitle
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.center()
            window.delegate = self
            onboardingWindow = window
        }
        if NSApp.mainMenu == nil { buildMainMenu() }
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let closing = notification.object as? NSWindow, closing === onboardingWindow {
            UserDefaults.standard.set(true, forKey: Self.onboardingCompletedKey)
            permissionMonitor.stopPolling()
            onboardingWindow = nil
        }
    }

    @objc private func displayChanged() {
        placement.screenChanged()
        displayRefreshTask?.cancel()
        displayRefreshTask = Task { @MainActor [weak self] in
            let delays: [Duration] = [.zero, .milliseconds(150), .milliseconds(500)]
            for (index, delay) in delays.enumerated() {
                if index > 0 { try? await Task.sleep(for: delay) }
                guard !Task.isCancelled, let self else { return }
                if index > 0 { Display.invalidateMetadataCache() }
                self.screenState.replace(Display.current())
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

    func windowDidChangeScreen(_ notification: Notification) { screenState.replace(Display.current()) }
    @objc private func spaceChanged() {
        screenState.replace(Display.current())
        placement.cancel()
    }

    func applicationWillTerminate(_ notification: Notification) {
        deepLinkDrainTask?.cancel()
        deepLinkDrainTask = nil
        pendingDeepLinks.removeAll()
        isDeepLinkReady = false
        TileIntentBridge.shared.performSnap = nil
        TileIntentBridge.shared.performTemplate = nil
        TileIntentBridge.shared.performProfile = nil
        TileIntentBridge.shared.performUndo = nil
        TileIntentBridge.shared.markReady()
        displayRefreshTask?.cancel()
        permissionMonitor.stopPolling()
        placement.stop()
        shortcuts.stop()
        diagnosticRun?.finish()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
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
        onboardingWindow?.title = OnboardingView.windowTitle
        if NSApp.activationPolicy() == .regular { buildMainMenu() }
        placement.refreshLanguage()
        shortcuts.message = ""
        message = ""
    }

    func diagnosticSnapshot(workspaceProfileCount: Int? = nil, excludedAppCount: Int? = nil) -> TileDiagnosticSnapshot {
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
            loginItemEnabled: loginItem.isEnabled,
            workspaceProfileCount: workspaceProfileCount ?? workspaces.profiles.count,
            excludedAppCount: excludedAppCount ?? workspaces.excludedSet.count
        )
    }

    func syncDiagnosticSnapshot(workspaceProfileCount: Int? = nil, excludedAppCount: Int? = nil) {
        diagnosticStore.update(diagnosticSnapshot(workspaceProfileCount: workspaceProfileCount, excludedAppCount: excludedAppCount))
    }

    func refresh() {
        _ = ModaLocale.shared.refresh()
        refreshAccess()
        loginItem.refresh()
        syncDiagnosticSnapshot()
        message = ""
    }

    private func refreshAccess() {
        accessState.refresh()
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
        } else {
            permissionMonitor.startPolling(for: .accessibility)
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
                size: CGSize(width: 800, height: 660),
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
                    self?.permissionMonitor.stopPolling()
                }
            ) {
                SettingsView(app: self).appLocale().modaAppearance()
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

    @objc func checkUpdates() {
        page = .updates
        showSettings()
        UpdateCenter.shared.check()
    }

    @objc func quit() { NSApp.terminate(nil) }
}
