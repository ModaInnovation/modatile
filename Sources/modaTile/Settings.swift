import AppKit
import Combine
import ModaAppCore
import ModaDesign
import ModaDiagnostics
import ModaHotKey
import ModaPermissions
import ModaUpdate
import SwiftUI
import UniformTypeIdentifiers

typealias ViewState<Value> = SwiftUI.State<Value>

enum TileAssets {
    static let appIcon: NSImage = NSImage(named: "modaTile") ?? NSApplication.shared.applicationIconImage
    static let coast: NSImage? = NSImage(named: "Coast")
}

enum SettingsPage: String, CaseIterable, Hashable {
    case layouts
    case custom
    case shortcuts
    case general
    case updates

    var title: String {
        switch self {
        case .layouts: tr("布局", "Layouts")
        case .custom: tr("自定义", "Custom")
        case .shortcuts: tr("快捷键", "Shortcuts")
        case .general: tr("通用")
        case .updates: tr("更新")
        }
    }

    var symbol: String {
        switch self {
        case .layouts: "rectangle.split.2x1"
        case .custom: "rectangle.3.group"
        case .shortcuts: "keyboard"
        case .general: "gearshape"
        case .updates: "arrow.triangle.2.circlepath"
        }
    }

    var group: ModaSettingsNavGroup {
        switch self {
        case .layouts, .custom, .shortcuts: .primary
        case .general, .updates: .system
        }
    }
}

struct SettingsView: View {
    static var windowTitle: String { tr("modaTile 设置", "modaTile Settings") }

    let app: TileController
    @ObservedObject var navigation: TileNavigationState
    @ObservedObject private var updates = UpdateCenter.shared

    init(app: TileController) {
        self.app = app
        self.navigation = app.navigation
    }

    private var navItems: [ModaSettingsNavItem<SettingsPage>] {
        SettingsPage.allCases.map { page in
            ModaSettingsNavItem(
                id: page,
                title: page.title,
                symbol: page.symbol,
                group: page.group,
                hasBadge: page == .updates && updates.availableVersion != nil
            )
        }
    }

    var body: some View {
        ModaSettingsContainer(
            productSuffix: "Tile",
            appIcon: TileAssets.appIcon,
            items: navItems,
            selection: $navigation.page,
            pageTitle: navigation.page.title
        ) {
            switch navigation.page {
            case .layouts:
                LayoutsPreferences(
                    app: app,
                    library: app.templates,
                    settings: app.settingsState,
                    access: app.accessState,
                    screens: app.screenState
                )
            case .custom:
                LayoutPreferences(app: app)
            case .shortcuts:
                ShortcutPreferences(keys: app.shortcuts)
            case .general:
                GeneralPreferences(
                    loginItem: app.loginItem,
                    diagnostics: app.diagnostics,
                    contributor: app.diagnosticContributor
                )
            case .updates:
                ModaUpdateView(
                    productSuffix: "Tile",
                    appIcon: TileAssets.appIcon,
                    repositoryURL: URL(string: "https://github.com/ModaInnovation/modatile")!,
                    releasesURL: URL(string: "https://github.com/ModaInnovation/modatile/releases")!
                )
            }
        }
        .onChange(of: navigation.page) { app.shortcuts.cancelRecording() }
        .modaAppearance()
    }
}

private struct LayoutsPreferences: View {
    let app: TileController
    @ObservedObject var library: Templates
    @ObservedObject var settings: TileSettingsState
    @ObservedObject var access: TileAccessState
    @ObservedObject var screens: TileScreenState
    @ViewState private var choosing = false

    private var screen: Display? {
        screens.screens.first { $0.visible == app.editorArea } ?? screens.screens.first
    }

    var body: some View {
        if let screen {
            let strip = library.strip(on: screen, screens: screens.screens, gap: CGFloat(settings.gap),
                                      separateSpaces: NSScreen.screensHaveSeparateSpaces)
            VStack(spacing: 10) {
                StripDemo(
                    contents: strip,
                    gap: CGFloat(settings.gap),
                    portrait: screen.visible.height > screen.visible.width,
                    onRestoreDefaults: { library.stripSelection = nil }
                )
                    .id(ModaLocale.shared.language)
                Instructions(keys: app.shortcuts, trigger: strip.count == 0 ? .off : settings.trigger,
                             needsTopCenter: !settings.alwaysShowStripOnDrag)
            }
        }

        ModaSettingsSection(tr("布局与拖动", "Layout & dragging")) {
            ModaPermissionRow(
                tr("窗口控制权限", "Window access"),
                symbol: "hand.raised",
                detail: access.access == .full ? nil : permissionGuide,
                status: ModaPermissionStatus(accessibility: access.access),
                statusLabel: access.access.title,
                actionTitle: accessButton,
                prominentAction: true,
                onAction: { app.requestAccess() },
                onRefresh: access.access == .full ? nil : { app.refresh() }
            )
            ModaSettingsDivider()
            ModaSettingRow(tr("拖动时显示布局", "Show layouts while dragging"), "cursorarrow.motionlines", detail: triggerDetail) {
                HStack(spacing: 8) {
                    ModaMenuPicker(tr("拖动时显示布局", "Show layouts while dragging"), selection: $settings.trigger, options: Trigger.allCases) { $0.label }
                    Button(tr("选择布局…", "Choose layouts…")) { choosing = true }
                        .buttonStyle(ActionStyle())
                        .popover(isPresented: $choosing, arrowEdge: .trailing) {
                            if let screen {
                                StripSettings(library: library, screen: screen, screens: screens.screens,
                                              gap: CGFloat(settings.gap), presented: $choosing)
                            }
                        }
                }
            }
            ModaSettingsDivider()
            ModaSettingRow(tr("总是显示顶部布局条", "Always show top strip on drag"), "dock.arrow.up.rectangle",
                           detail: settings.trigger == .automatic
                               ? tr("一拖动窗口就显示。关闭后，拖到屏幕顶部中间才显示。", "Shows as soon as you drag a window. When off, drag to the top center to show it.")
                               : automaticOnly) {
                Toggle(tr("总是显示顶部布局条", "Always show top strip on drag"), isOn: $settings.alwaysShowStripOnDrag)
                    .labelsHidden()
                    .accessibilityLabel(tr("总是显示顶部布局条", "Always show top strip on drag"))
                    .disabled(settings.trigger != .automatic)
            }
            ModaSettingsDivider()
            ModaSettingRow(tr("边缘与四角吸附", "Edge & corner snapping"), "rectangle.dashed", detail: edgeDetail) {
                Toggle(tr("边缘与四角吸附", "Edge & corner snapping"), isOn: $settings.edgeSnapEnabled)
                    .labelsHidden()
                    .accessibilityLabel(tr("边缘与四角吸附", "Edge & corner snapping"))
                    .disabled(!settings.trigger.snapsToEdges)
            }
            ModaSettingsDivider()
            ModaSettingRow(tr("空位候选窗口", "Suggestions for open zones"), "rectangle.stack.badge.plus",
                           detail: tr("放好一扇窗口后，推荐其他窗口填入剩余区域。", "After you place a window, suggest others for the remaining zones.")) {
                ModaMenuPicker(tr("空位候选窗口", "Suggestions for open zones"), selection: $settings.fillMode, options: FillMode.allCases) { $0.title }
            }
            if settings.fillMode == .previews && !access.screenCaptureAccess {
                HStack(spacing: 10) {
                    Text(tr("缩略图需要录屏权限。授权前显示图标和标题。",
                            "Previews need Screen Recording access. Icons and titles are available now."))
                        .font(.system(size: 12))
                        .foregroundStyle(ModaTheme.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(tr("允许访问…", "Allow access…"), action: app.requestScreenCaptureAccess)
                        .buttonStyle(.link)
                        .foregroundStyle(ModaTheme.accent)
                }
                .padding(.leading, 35)
                .padding(.bottom, 12)
            }
            ModaSettingsDivider()
            ModaSettingRow(tr("最小尺寸冲突时询问", "Ask before adjusting minimum size"), "exclamationmark.bubble", detail: tr("关闭时自动调整两扇窗口并提示。", "When off, both windows are adjusted automatically.")) {
                Toggle(tr("最小尺寸冲突时询问", "Ask before adjusting minimum size"), isOn: $settings.confirmMinSizeAdjustment)
                    .labelsHidden()
                    .accessibilityLabel(tr("最小尺寸冲突时询问", "Ask before adjusting minimum size"))
            }
            ModaSettingsDivider()
            ModaSettingRow(tr("窗口间距", "Window spacing"), "rectangle.split.2x1") {
                HStack(spacing: 10) {
                    Text(tr("\(settings.gap) 点", "\(settings.gap) pt"))
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(ModaTheme.quiet)
                    Slider(value: Binding(get: { Double(settings.gap) }, set: { settings.gap = Int($0.rounded()) }), in: 0...32)
                        .frame(width: 120)
                        .accessibilityLabel(tr("窗口间距", "Window spacing"))
                    let preset = SpacingPreset(rawValue: settings.gap)
                    ModaMenuPicker(tr("窗口间距预设", "Window spacing presets"), selection: Binding<SpacingPreset?>(
                        get: { SpacingPreset(rawValue: settings.gap) },
                        set: { if let preset = $0 { settings.gap = preset.rawValue } }
                    ), options: (preset == nil ? [nil] : []) + SpacingPreset.allCases.map(Optional.some)) { $0?.title ?? tr("自定义", "Custom") }
                }
            }
        }

        if !access.message.isEmpty {
            Text(access.message)
                .font(.system(size: 12))
                .foregroundStyle(ModaTheme.warning)
                .fixedSize(horizontal: false, vertical: true)
        }

        ExcludedAppsSection(store: app.workspaces)
    }

    private var automaticOnly: String {
        tr("仅在「拖动时显示布局」设为「自动显示」时可用。", "Available when Show layouts while dragging is set to Automatic.")
    }

    private var triggerDetail: String {
        switch settings.trigger {
        case .automatic where settings.alwaysShowStripOnDrag: tr("拖动标题栏时显示布局条。", "Shows the strip while you drag a title bar.")
        case .automatic: tr("拖到屏幕顶部中间时显示布局条。", "Shows the strip when you drag to the top center of the screen.")
        case .off: tr("拖动窗口时不显示布局条，也不吸附边缘。", "Dragging shows no strip and does not snap to edges.")
        default: tr("拖动时按住 \(settings.trigger.label) 显示布局条。", "Hold \(settings.trigger.label) while dragging to show the strip.")
        }
    }

    private var edgeDetail: String {
        if settings.trigger != .automatic { return automaticOnly }
        return tr("拖到左右与底边为半屏，四角为四分之一屏，顶边两侧为填满。", "Left, right, and bottom edges give halves, corners give quarters, and the top edge beside the strip fills the screen.")
    }

    private var accessButton: String {
        if AccessPane.current == .protection, access.accessTarget?.bundleIdentifier != nil {
            return tr("允许访问此 App", "Allow this app")
        }
        return tr("打开系统设置", "Open System Settings")
    }

    private var permissionGuide: String {
        let pane = AccessPane.current.title
        if AccessPane.current == .protection {
            if let name = access.accessTarget?.localizedName, access.accessTarget?.bundleIdentifier != nil {
                return tr("允许 modaTile 移动「\(name)」的窗口并调整大小。若未弹出提示，在「\(pane)」中添加或选中 modaTile，授权「\(name)」。",
                          "Allow modaTile to move and resize windows in \(name). If no prompt appears, add or select modaTile in \(pane) and allow \(name).")
            }
            return tr("在「\(AccessPane.current.shortPath())」中添加 modaTile，选择允许移动窗口和调整大小的 App。",
                      "Add modaTile in \(AccessPane.current.shortPath()). Choose the apps whose windows modaTile can move and resize.")
        }
        return tr("在「\(AccessPane.current.shortPath())」中开启 modaTile，以便移动窗口和调整大小。",
                  "Enable modaTile in \(AccessPane.current.shortPath()) to move and resize windows.")
    }
}

private struct ShortcutPreferences: View {
    @ObservedObject var keys: Shortcuts
    @ViewState private var resetting = false

    var body: some View {
        ForEach(ShortcutGroup.allCases, id: \.self) { group in
            ModaSettingsSection(group.title, subtitle: group.subtitle) {
                ForEach(Array(group.actions.enumerated()), id: \.element) { index, action in
                    if index > 0 { ModaSettingsDivider() }
                    ModaHotKeyRow(action: action, symbol: action.symbol, center: keys)
                }
            }
        }

        HStack(spacing: 12) {
            // 单个快捷键的错误已在对应行内显示。
            if !keys.message.isEmpty && keys.messageAction == nil && keys.editing == nil {
                Label(keys.message, systemImage: "exclamationmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(ModaTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(tr("恢复默认", "Restore defaults")) {
                resetting = true
            }
            .buttonStyle(ActionStyle())
            .alert(tr("恢复默认快捷键？", "Restore default shortcuts?"), isPresented: $resetting) {
                Button(tr("恢复默认", "Restore defaults"), role: .destructive) { keys.reset() }
                Button(tr("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(tr("你设置的快捷键会被替换。", "Your custom shortcuts will be replaced."))
            }
        }
    }
}

private struct GeneralPreferences: View {
    @ObservedObject var loginItem: LoginItemController
    let diagnostics: DiagnosticCenter
    let contributor: TileDiagnosticContributor
    @Bindable private var appLocale = ModaLocale.shared

    var body: some View {
        ModaSettingsSection(tr("启动")) {
            ModaLoginItemRow(controller: loginItem, locale: appLocale, symbol: "power")
        }

        ModaSettingsSection(tr("界面")) {
            ModaAppearanceRow(locale: appLocale, symbol: "circle.lefthalf.filled")
            ModaSettingsDivider()
            ModaLanguageRow(locale: appLocale, symbol: "globe")
        }

        ModaDiagnosticsSection(
            config: TileDiagnostics.feedbackConfig,
            center: diagnostics,
            locale: appLocale,
            extraSectionsProvider: { contributor.diagnosticSections() },
            extraAttachmentsProvider: { contributor.diagnosticAttachments() }
        )
        .onAppear { loginItem.refresh() }
    }
}

struct RunningAppRecord: Equatable, Sendable {
    var bundleIdentifier: String?
    var localizedName: String?
    var processIdentifier: pid_t
    var isRegular: Bool

    init(bundleIdentifier: String?, localizedName: String?, processIdentifier: pid_t, isRegular: Bool) {
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
        self.processIdentifier = processIdentifier
        self.isRegular = isRegular
    }

    init(_ app: NSRunningApplication) {
        self.init(
            bundleIdentifier: app.bundleIdentifier,
            localizedName: app.localizedName,
            processIdentifier: app.processIdentifier,
            isRegular: app.activationPolicy == .regular
        )
    }
}

struct ExcludedAppChoice: Equatable, Identifiable, Sendable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
}

enum ExcludedAppSnapshot {
    static func records(from apps: [NSRunningApplication]) -> [RunningAppRecord] {
        apps.map(RunningAppRecord.init)
    }

    static func runningChoices(
        apps: [RunningAppRecord],
        excluded: Set<String>,
        selfPID: pid_t
    ) -> [ExcludedAppChoice] {
        var seen = Set<String>()
        return apps.compactMap { app in
            guard app.isRegular, app.processIdentifier != selfPID,
                  let id = app.bundleIdentifier.flatMap(WorkspaceStore.normalizeBundleID),
                  !excluded.contains(id), seen.insert(id).inserted else { return nil }
            return ExcludedAppChoice(bundleID: id, name: app.localizedName ?? id)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func displayName(bundleID: String, applicationPath: String?, displayNameAtPath: (String) -> String) -> String {
        applicationPath.map(displayNameAtPath) ?? bundleID
    }

    static func displayNames(
        for ids: [String],
        resolvePath: (String) -> String?,
        displayNameAtPath: (String) -> String
    ) -> [String: String] {
        Dictionary(uniqueKeysWithValues: ids.map { id in
            (id, displayName(bundleID: id, applicationPath: resolvePath(id), displayNameAtPath: displayNameAtPath))
        })
    }
}

@MainActor
final class ExcludedAppsCatalog: ObservableObject {
    @Published private(set) var runningChoices: [ExcludedAppChoice] = []
    @Published private(set) var displayNames: [String: String] = [:]

    private let loadApps: () -> [RunningAppRecord]
    private let resolvePath: (String) -> String?
    private let displayNameAtPath: (String) -> String
    private let selfPID: pid_t
    private let notificationCenter: NotificationCenter
    private var excluded: Set<String> = []
    private var excludedIDs: [String] = []
    private var lastRunning: [RunningAppRecord] = []
    private var icons: [String: NSImage] = [:]
    private var observers: [NSObjectProtocol] = []
    private var subscriptions = Set<AnyCancellable>()

    init(
        loadApps: @escaping () -> [RunningAppRecord] = {
            ExcludedAppSnapshot.records(from: NSWorkspace.shared.runningApplications)
        },
        resolvePath: @escaping (String) -> String? = { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path
        },
        displayNameAtPath: @escaping (String) -> String = { FileManager.default.displayName(atPath: $0) },
        selfPID: pid_t = getpid(),
        notificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        self.loadApps = loadApps
        self.resolvePath = resolvePath
        self.displayNameAtPath = displayNameAtPath
        self.selfPID = selfPID
        self.notificationCenter = notificationCenter
    }

    func displayName(for bundleID: String) -> String {
        displayNames[bundleID] ?? bundleID
    }

    // 菜单按图片自身尺寸显示，列表再放大到所需大小。未安装时返回空。
    func icon(for bundleID: String) -> NSImage? {
        if let cached = icons[bundleID] { return cached }
        guard let path = resolvePath(bundleID),
              let icon = NSWorkspace.shared.icon(forFile: path).copy() as? NSImage else { return nil }
        icon.size = NSSize(width: 16, height: 16)
        icons[bundleID] = icon
        return icon
    }

    func start(store: WorkspaceStore) {
        stop()
        excludedIDs = store.excludedBundleIDs
        excluded = store.excludedSet
        refresh()
        store.$excludedBundleIDs.dropFirst().sink { [weak self] ids in
            guard let self else { return }
            excludedIDs = ids
            excluded = Set(ids.compactMap(WorkspaceStore.normalizeBundleID))
            recomputeChoices()
            refreshDisplayNames()
        }.store(in: &subscriptions)
        let names: [NSNotification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
        ]
        observers = names.map { name in
            notificationCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                if Thread.isMainThread {
                    MainActor.assumeIsolated { self?.refresh() }
                } else {
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.refresh() }
                    }
                }
            }
        }
    }

    func stop() {
        observers.forEach { notificationCenter.removeObserver($0) }
        observers.removeAll()
        subscriptions.removeAll()
    }

    func refresh() {
        lastRunning = loadApps()
        recomputeChoices()
        refreshDisplayNames()
    }

    private func recomputeChoices() {
        runningChoices = ExcludedAppSnapshot.runningChoices(apps: lastRunning, excluded: excluded, selfPID: selfPID)
    }

    private func refreshDisplayNames() {
        displayNames = ExcludedAppSnapshot.displayNames(
            for: excludedIDs,
            resolvePath: resolvePath,
            displayNameAtPath: displayNameAtPath
        )
    }
}

private struct ExcludedAppsSection: View {
    @ObservedObject var store: WorkspaceStore
    @StateObject private var catalog = ExcludedAppsCatalog()

    private var excludedIDs: [String] {
        store.excludedBundleIDs.sorted {
            catalog.displayName(for: $0).localizedCaseInsensitiveCompare(catalog.displayName(for: $1)) == .orderedAscending
        }
    }

    var body: some View {
        ModaSettingsSection(tr("排除的 App", "Excluded apps")) {
            ModaSettingRow(tr("不整理这些 App 的窗口", "Leave these apps alone"), "nosign",
                           detail: tr("拖动、快捷键和工作区都会跳过它们。", "Dragging, shortcuts, and workspaces skip their windows.")) {
                Menu {
                    if !catalog.runningChoices.isEmpty {
                        Section(tr("正在运行", "Running")) {
                            ForEach(catalog.runningChoices) { item in
                                Button { _ = store.addExcluded(item.bundleID) } label: {
                                    Label {
                                        Text(verbatim: item.name)
                                    } icon: {
                                        if let icon = catalog.icon(for: item.bundleID) { Image(nsImage: icon) }
                                    }
                                    .labelStyle(.titleAndIcon)
                                }
                            }
                        }
                    }
                    Button(tr("从「应用程序」中选择…", "Choose from Applications…"), action: chooseApps)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).foregroundStyle(ModaTheme.accent)
                        Text(tr("添加 App", "Add app"))
                    }
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(ActionStyle(size: .small))
            }
            ForEach(excludedIDs, id: \.self) { id in
                ModaSettingsDivider(hasIcon: true)
                ExcludedAppRow(name: catalog.displayName(for: id), bundleID: id, icon: catalog.icon(for: id)) {
                    store.removeExcluded(id)
                }
            }
        }
        .onAppear { catalog.start(store: store) }
        .onDisappear { catalog.stop() }
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.message = tr("选择要排除的 App", "Choose apps to exclude")
        panel.prompt = tr("排除", "Exclude")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK else { return }
        for id in panel.urls.compactMap({ Bundle(url: $0)?.bundleIdentifier }) { store.addExcluded(id) }
    }
}

private struct ExcludedAppRow: View {
    let name: String
    let bundleID: String
    let icon: NSImage?
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: ModaSpacing.md) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                } else {
                    Image(systemName: "app.dashed").font(.system(size: 16)).foregroundStyle(ModaTheme.quiet)
                }
            }
            .frame(width: 23)
            .accessibilityHidden(true)
            Text(verbatim: name).font(ModaTypography.rowTitle).lineLimit(1).truncationMode(.middle)
            if icon == nil {
                Text(tr("未安装", "Not installed")).font(ModaTypography.caption).foregroundStyle(ModaTheme.quiet)
            }
            Spacer(minLength: ModaSpacing.sm)
            IconAction(title: tr("移除「\(name)」", "Remove \(name)"), symbol: "xmark", action: onRemove)
        }
        .frame(minHeight: 38)
        .help(bundleID)
    }
}

private enum SpacingPreset: Int, CaseIterable {
    case none = 0
    case compact = 6
    case standard = 10
    case relaxed = 20

    var title: String {
        switch self {
        case .none: tr("无", "None")
        case .compact: tr("紧凑", "Compact")
        case .standard: tr("标准", "Standard")
        case .relaxed: tr("宽松", "Relaxed")
        }
    }
}

private struct MiniWindow: View {
    let title: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(ModaTheme.card)
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(ModaTheme.accent.opacity(0.45), lineWidth: 1))
            HStack(spacing: 3) {
                ForEach([Color.red, .orange, .green], id: \.self) { color in
                    Circle().fill(color.opacity(0.85)).frame(width: 5, height: 5)
                }
            }
            .padding(6)
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(ModaTheme.accent)
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 4)
        }
        .shadow(color: ModaTheme.ink.opacity(0.08), radius: 3, y: 1)
    }
}

private struct StripDemo: View {
    let contents: StripContents
    let gap: CGFloat
    let portrait: Bool
    let onRestoreDefaults: () -> Void
    @ViewState private var tile: Tile? = .wideLeft
    @ViewState private var zone: ZoneIndex?
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    private var selectedZone: ZoneIndex? {
        if let zone, contents.boards.indices.contains(zone.board),
           contents.boards[zone.board].zones.indices.contains(zone.zone) { return zone }
        if contents.presets.isEmpty && !contents.boards.isEmpty { return ZoneIndex(board: 0, zone: 0) }
        return nil
    }

    private var selectedTile: Tile? {
        if selectedZone != nil { return nil }
        if let tile, contents.presets.contains(where: { $0.tiles.contains(tile) }) { return tile }
        return contents.presets.first?.tiles.first
    }

    var body: some View {
        let geometry = contents.geometry(style: .demo, maxWidth: 540, portrait: portrait)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if contents.count > 0 {
            VStack(spacing: 8) {
                DemoPalette(contents: contents, portrait: portrait, tile: selectedTile, zone: selectedZone) { next, index in
                    tile = next
                    zone = index
                }
                .frame(width: geometry.size.width, height: geometry.size.height)

                GeometryReader { geo in
                    let area = CGRect(x: 0, y: 0, width: geo.size.width, height: geo.size.height)
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(ModaTheme.card.opacity(0.55))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ModaTheme.line, lineWidth: 0.75))
                        if let tile = selectedTile {
                            mini(tile.name, frame: tile.frame(in: area, gap: gap / 4))
                        } else if let selectedZone {
                            let board = contents.boards[selectedZone.board]
                            let item = board.zones[selectedZone.zone]
                            let projection = board.projection(into: area, padding: max(2, gap / 4), gutter: max(2, gap / 4))
                            mini(board.title, frame: projection.zone(item.frame))
                        }
                    }
                }
                .frame(height: 58)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .frame(height: max(128, geometry.size.height + 84))
            .background(ModaTheme.well, in: shape)
            .overlay(shape.strokeBorder(ModaTheme.line, lineWidth: 0.75))
        } else {
            ModaEmptyState(
                symbol: "rectangle.topthird.inset.filled",
                title: tr("顶部布局条为空", "Top layout strip is empty"),
                message: tr("当前屏幕未启用任何预设或模板，恢复默认即可重新显示。", "No presets or templates are enabled for this display."),
                actionTitle: tr("恢复默认", "Restore defaults"),
                onAction: onRestoreDefaults
            )
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(ModaTheme.well, in: shape)
            .overlay(shape.strokeBorder(ModaTheme.line, lineWidth: 0.75))
        }
    }

    private func mini(_ name: String, frame: CGRect) -> some View {
        MiniWindow(title: name)
            .frame(width: max(16, frame.width), height: max(16, frame.height))
            .position(x: frame.midX, y: frame.midY)
            .animation(reducedMotion ? nil : .easeOut(duration: 0.15), value: frame)
    }
}

private struct DemoPalette: NSViewRepresentable {
    let contents: StripContents
    let portrait: Bool
    let tile: Tile?
    let zone: ZoneIndex?
    let select: (Tile?, ZoneIndex?) -> Void

    func makeNSView(context: Context) -> PaletteView {
        let view = PaletteView()
        view.style = .demo
        view.choose = { select($0, nil) }
        view.hover = { if let value = $0 { select(value, nil) } }
        view.hoverZone = { if let value = $0 { select(nil, value) } }
        return view
    }

    func updateNSView(_ view: PaletteView, context: Context) {
        view.portrait = portrait
        view.contents = contents
        view.selected = tile
        view.activeZone = zone
    }
}

private struct Instructions: View {
    @ObservedObject var keys: Shortcuts
    let trigger: Trigger
    let needsTopCenter: Bool

    var body: some View {
        HStack(spacing: 7) {
            if trigger == .automatic {
                Image(systemName: "cursorarrow.motionlines").accessibilityHidden(true)
                Text(needsTopCenter ? tr("拖到屏幕顶部中间，在小格上松手", "Drag to a zone at the top center")
                                    : tr("拖动标题栏，在小格上松手", "Drag a title bar and release over a zone"))
                Spacer(minLength: 8)
            } else if trigger != .off {
                KeyCap(text: trigger.label, compact: true)
                Text(tr("拖动标题栏，在小格上松手", "Drag a title bar and release over a zone"))
                Spacer(minLength: 8)
            }
            if keys.failed.contains(.layout) {
                Text(tr("快捷键已占用，请重新设置。", "Shortcut in use. Choose another."))
                    .foregroundStyle(ModaTheme.warning)
            } else if let combo = keys.bindings[.layout] {
                KeyCap(text: combo.display, compact: true)
                Text(tr("方向键选择，回车确认", "Arrow keys to select, Return to apply"))
            } else {
                Text(tr("也可从菜单栏选择布局", "Or choose a layout from the menu bar"))
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(ModaTheme.quiet)
        .padding(.horizontal, 4)
    }
}
