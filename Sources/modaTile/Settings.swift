import AppKit
import ServiceManagement
import SwiftUI

final class SettingsWindow: NSWindow {
    static var localizedTitle: String { tr("modaTile 设置", "modaTile Settings") }
    private static let width: CGFloat = 656

    init(controller: TileController) {
        let initial = CGSize(width: Self.width, height: 610)
        super.init(contentRect: CGRect(origin: .zero, size: initial),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        title = Self.localizedTitle
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        toolbarStyle = .unified
        toolbar = NSToolbar(identifier: "modaTile.settings")
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .aqua)
        backgroundColor = NSColor(Theme.canvas)
        let host = NSHostingView(rootView: SettingsView(app: controller) { [weak self] height in
            self?.resize(to: height)
        })
        host.safeAreaRegions = []
        host.sizingOptions = []
        contentView = host
        center()
    }

    // 切页时保持标题栏和鼠标下的导航位置稳定。
    private func resize(to height: CGFloat) {
        let limit = (screen ?? NSScreen.main)?.visibleFrame ?? frame
        let height = min(ceil(height), limit.height)
        guard height > 0, abs(height - frame.height) >= 1 else { return }
        let next = CGRect(x: frame.minX, y: max(frame.maxY - height, limit.minY), width: Self.width, height: height)
        setFrame(next, display: true, animate: isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}

enum SettingsPage: String, CaseIterable {
    case general, keys, custom, updates

    var title: String {
        switch self {
        case .general: tr("布局", "Layouts")
        case .keys: tr("快捷键", "Shortcuts")
        case .updates: tr("更新", "Updates")
        case .custom: tr("自定义", "Custom")
        }
    }

    var icon: String {
        switch self {
        case .general: "rectangle.split.2x1"
        case .keys: "keyboard"
        case .updates: "arrow.triangle.2.circlepath"
        case .custom: "rectangle.3.group"
        }
    }
}

private struct SettingsView: View {
    @ObservedObject var app: TileController
    let resize: (CGFloat) -> Void
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    private let headerHeight: CGFloat = 62

    var body: some View {
        VStack(spacing: 0) {
            SettingsToolbar(app: app).frame(height: headerHeight)
            ScrollView {
                VStack(spacing: 14) {
                    switch app.page {
                    case .general: GeneralSettings(app: app, library: app.templates)
                    case .keys: KeySettings(keys: app.shortcuts)
                    case .updates: UpdatePreferences()
                    case .custom:
                        LayoutPreferences(app: app)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 18)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                    resize(height + headerHeight)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.automatic)
            .id(app.page)
            .transition(reducedMotion ? .identity : .opacity)
        }
        .animation(reducedMotion ? nil : .easeOut(duration: 0.15), value: app.page)
        .environment(\.locale, Locale(identifier: AppLocale.shared.language.rawValue))
        .background(Theme.canvas).foregroundStyle(Theme.ink)
        .tint(Theme.tint).preferredColorScheme(.light).ignoresSafeArea()
        .onChange(of: app.page) { app.shortcuts.cancel() }
    }
}

private struct SettingsToolbar: View {
    @ObservedObject var app: TileController
    @ObservedObject private var updates = UpdateCenter.shared
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @ViewState private var hover: SettingsPage?

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Image(nsImage: Theme.appIcon).resizable().frame(width: 32, height: 32)
                    .shadow(color: Theme.ink.opacity(0.10), radius: 2, y: 1).accessibilityHidden(true)
                BrandName(size: 19)
            }
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                ForEach(SettingsPage.allCases, id: \.self) { page in
                    let current = page == app.page
                    Button { app.page = page } label: {
                        HStack(spacing: 6) {
                            Image(systemName: page.icon).font(.system(size: 14, weight: .medium))
                                .frame(width: 18).accessibilityHidden(true)
                            Text(page.title).font(.system(size: 13, weight: current ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(current ? Theme.tint : Theme.quiet)
                        .frame(width: 98, height: 32)
                        .background {
                            if current {
                                Capsule().fill(.white)
                                    .shadow(color: .black.opacity(0.09), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "selection", in: selection)
                            } else if hover == page { Capsule().fill(.white.opacity(0.55)) }
                        }
                        .overlay(alignment: .topTrailing) {
                            if page == .updates, updates.availableVersion != nil {
                                Circle().fill(Theme.tint).frame(width: 6, height: 6).padding(5)
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain).onHover { hover = $0 ? page : nil }
                    .accessibilityAddTraits(current ? .isSelected : [])
                    .help(page.title)
                }
            }
            .padding(3).background(Theme.well, in: Capsule())
            .animation(reducedMotion ? nil : .snappy(duration: 0.24), value: app.page)
        }
        .padding(.leading, 90).padding(.trailing, 21).padding(.bottom, 8)
    }
}

private struct GeneralSettings: View {
    @ObservedObject var app: TileController
    @ObservedObject var library: Templates
    @ViewState private var choosing = false

    private var screen: Display? {
        app.screens.first { $0.visible == app.editorArea } ?? app.screens.first
    }

    var body: some View {
        VStack(spacing: 14) {
            if let screen {
                let strip = library.strip(on: screen, screens: app.screens, gap: CGFloat(app.gap),
                                          separateSpaces: NSScreen.screensHaveSeparateSpaces)
                StripDemo(contents: strip, gap: CGFloat(app.gap), portrait: screen.visible.height > screen.visible.width)
                    .id(AppLocale.shared.language)
                Instructions(keys: app.shortcuts, trigger: strip.count == 0 ? .off : app.trigger)
            }
            VStack(spacing: 0) {
                SettingRow(tr("窗口控制权限", "Window access"), "hand.raised", value: app.access.title) {
                    if app.access == .full {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
                    } else {
                        Button(accessButton, action: app.requestAccess).buttonStyle(ActionStyle(prominent: true))
                        IconAction(title: tr("重新检测", "Refresh access"), symbol: "arrow.clockwise", action: app.refresh)
                    }
                }
                if app.access != .full {
                    Text(permissionGuide).font(.system(size: 12)).foregroundStyle(Theme.quiet)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 35).padding(.bottom, 12)
                }
                Divider()
                SettingRow(tr("拖动时显示布局", "Show layouts while dragging"), "cursorarrow.motionlines") {
                    Picker("", selection: $app.trigger) {
                        ForEach(Trigger.allCases, id: \.self) { value in Text(value.label).tag(value) }
                    }.labelsHidden().frame(width: 166)
                    Button(tr("选择布局…", "Choose layouts…")) { choosing = true }
                        .buttonStyle(ActionStyle())
                        .popover(isPresented: $choosing, arrowEdge: .trailing) {
                            if let screen {
                                StripSettings(library: library, screen: screen, screens: app.screens,
                                              gap: CGFloat(app.gap), presented: $choosing)
                            }
                        }
                }
                Divider()
                SettingRow(tr("空位候选窗口", "Suggestions for open zones"), "rectangle.stack.badge.plus") {
                    Picker("", selection: $app.fillMode) {
                        ForEach(FillMode.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                    }.labelsHidden().frame(width: 180)
                }
                if app.fillMode == .previews && !CGPreflightScreenCaptureAccess() {
                    HStack {
                        Text(tr("缩略图需要录屏权限。授权前显示图标和标题。",
                                "Previews need Screen Recording access. Icons and titles are available now."))
                            .font(.callout).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(tr("允许访问…", "Allow access…")) {
                            if !CGRequestScreenCaptureAccess(), let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }.buttonStyle(.link)
                    }.padding(.leading, 35).padding(.bottom, 12)
                }
                Divider()
                SettingRow(tr("窗口间距", "Window spacing"), "rectangle.split.2x1", value: tr("\(app.gap) 点", "\(app.gap) pt")) {
                    Slider(value: Binding(get: { Double(app.gap) }, set: { app.gap = Int($0) }), in: 0...32, step: 1)
                        .frame(width: 145).accessibilityLabel(tr("窗口间距", "Window spacing"))
                }
                Divider()
                SettingRow(tr("登录时启动", "Launch at login"), "power") {
                    if app.login == .requiresApproval {
                        Button(tr("前往批准", "Review")) { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(.link)
                    }
                    Toggle(tr("登录时启动", "Launch at login"), isOn: Binding(get: { app.login == .enabled }, set: app.setLogin))
                        .labelsHidden()
                }
            }.padding(.horizontal, 9)
            if !app.message.isEmpty { Text(app.message).font(.callout).foregroundStyle(Theme.warning) }
        }
    }

    private var accessButton: String {
        if AccessPane.current == .protection, app.accessTarget?.bundleIdentifier != nil {
            return tr("允许访问此 App", "Allow this app")
        }
        return tr("打开系统设置", "Open System Settings")
    }

    private var permissionGuide: String {
        let pane = AccessPane.current.name
        if AccessPane.current == .protection {
            if let name = app.accessTarget?.localizedName, app.accessTarget?.bundleIdentifier != nil {
                return tr("允许 modaTile 移动「\(name)」的窗口并调整大小。若未弹出提示，在「\(pane)」中添加或选中 modaTile，授权「\(name)」。",
                          "Allow modaTile to move and resize windows in \(name). If no prompt appears, add or select modaTile in \(pane) and allow \(name).")
            }
            return tr("在「隐私与安全 → \(pane)」中添加 modaTile，选择允许移动窗口和调整大小的 App。",
                      "Add modaTile in Privacy & Security → \(pane). Choose the apps whose windows modaTile can move and resize.")
        }
        return tr("在「隐私与安全 → \(pane)」中开启 modaTile，以便移动窗口和调整大小。",
                  "Enable modaTile in Privacy & Security → \(pane) to move and resize windows.")
    }
}

private struct MiniWindow: View {
    let title: String
    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.94))
            HStack(spacing: 4) {
                ForEach([Color.red, .orange, .green], id: \.self) { color in Circle().fill(color).frame(width: 7, height: 7) }
            }.padding(10)
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.tint)
                .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, 7)
        }.shadow(color: .black.opacity(0.16), radius: 8, y: 3)
    }
}

private struct StripDemo: View {
    let contents: StripContents
    let gap: CGFloat
    let portrait: Bool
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
        let geometry = contents.geometry(style: .demo, maxWidth: 560, portrait: portrait)
        if contents.count > 0 {
            ZStack(alignment: .top) {
                Wallpaper()
                GeometryReader { geo in
                    let y = 24 + geometry.size.height
                    let area = CGRect(x: 28, y: y, width: geo.size.width - 56, height: geo.size.height - y - 20)
                    if let tile = selectedTile {
                        mini(tile.name, frame: tile.frame(in: area, gap: gap / 3))
                    } else if let selectedZone {
                        let board = contents.boards[selectedZone.board]
                        let item = board.zones[selectedZone.zone]
                        let projection = board.projection(into: area, padding: gap / 3, gutter: gap / 3)
                        mini(board.title, frame: projection.zone(item.frame))
                    }
                }
                DemoPalette(contents: contents, portrait: portrait, tile: selectedTile, zone: selectedZone) { next, index in
                    tile = next
                    zone = index
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .shadow(color: .black.opacity(0.16), radius: 7, y: 2).padding(.top, 12)
            }
            .frame(height: 302 + geometry.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Theme.line))
        } else {
            Wallpaper()
                .frame(height: 350)
                .overlay {
                    Text(tr("当前屏幕无可用布局，请点「选择布局…」。", "No layouts for this display. Click Choose layouts…"))
                        .font(.callout.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                }
                .clipShape(RoundedRectangle(cornerRadius: 15))
        }
    }

    private func mini(_ name: String, frame: CGRect) -> some View {
        MiniWindow(title: name).frame(width: frame.width, height: frame.height)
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
    var body: some View {
        HStack(spacing: 7) {
            if trigger == .automatic {
                Image(systemName: "cursorarrow.motionlines").accessibilityHidden(true)
                Text(tr("拖动标题栏，松手放入顶部小格", "Drag a title bar to a zone at the top"))
                Spacer()
            } else if trigger != .off {
                KeyCap(text: trigger.label, compact: true)
                Text(tr("拖动标题栏，在小格上松手", "Drag a title bar and release over a zone"))
                Spacer()
            }
            if keys.failed.contains(.layout) {
                Text(tr("快捷键已占用，请重新设置。", "Shortcut in use. Choose another.")).foregroundStyle(Theme.warning)
            } else if let combo = keys.bindings[.layout] {
                KeyCap(text: combo.display, compact: true)
                Text(tr("方向键选择，回车确认", "Arrow keys to select, Return to apply"))
            } else {
                Text(tr("也可从菜单栏选择布局", "Or choose a layout from the menu bar"))
            }
        }.font(.system(size: 13)).foregroundStyle(Theme.quiet).padding(.horizontal, 10)
    }
}
