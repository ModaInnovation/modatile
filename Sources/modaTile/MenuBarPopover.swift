import AppKit
import ModaAppCore
import ModaDesign
import ModaUpdate
import SwiftUI

enum MenuBarPopoverHosting {
    @MainActor
    static func controller(
        reusing existing: NSHostingController<MenuBarPopoverView>?,
        rootView: MenuBarPopoverView
    ) -> NSHostingController<MenuBarPopoverView> {
        if let existing {
            existing.rootView = rootView
            return existing
        }
        let host = NSHostingController(rootView: rootView)
        // 弹窗铺满到箭头后，显示前就要知道尺寸，否则位置和箭头会偏。
        host.sizingOptions = .preferredContentSize
        return host
    }
}

struct MenuBarPopoverView: View {
    let app: TileController
    @ObservedObject private var updates = UpdateCenter.shared
    let targetApp: NSRunningApplication?
    var sessionID = UUID()
    let onClose: ((() -> Void)?) -> Void

    @ViewState private var groupExpanded = false
    @ViewState private var groupRows: [GroupMemberStatus] = []
    @ViewState private var loadingGroup = false
    @ViewState private var templatesExpanded = false
    @ViewState private var profilesExpanded = false

    private let row1: [Tile] = [.left, .right, .top, .bottom, .center, .fill]
    private let row2: [Tile] = [.firstThird, .centerThird, .lastThird, .wideLeft, .wideRight]
    private let row3: [Tile] = [.topLeft, .topRight, .bottomLeft, .bottomRight]

    private var externalTarget: NSRunningApplication? {
        guard let targetApp, targetApp.processIdentifier != getpid(), !targetApp.isTerminated else { return nil }
        return targetApp
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(spacing: 8) {
                Image(nsImage: TileAssets.appIcon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                BrandName("Tile", size: 15)
                Spacer(minLength: 4)
                if let name = externalTarget?.localizedName {
                    Text(verbatim: name)
                        .font(.system(size: 11.5))
                        .foregroundStyle(ModaTheme.quiet)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            // 3-row graphical tiling grid
            VStack(spacing: 6) {
                ForEach([row1, row2, row3], id: \.self) { row in
                    HStack(spacing: 5) {
                        ForEach(row, id: \.self) { tile in
                            tileButton(tile)
                        }
                    }
                }
            }

            Divider()

            // Primary actions
            VStack(alignment: .leading, spacing: 2) {
                actionRow(
                    title: Action.layout.title,
                    symbol: Action.layout.symbol,
                    shortcut: app.activeShortcutDisplay(.layout),
                    enabled: externalTarget != nil
                ) {
                    let target = externalTarget
                    onClose {
                        target?.activate()
                        app.chooseLayout(for: target)
                    }
                }

                if app.canContinueArranging {
                    actionRow(
                        title: tr("接着排…", "Continue arranging…"),
                        symbol: "rectangle.grid.2x2",
                        shortcut: nil,
                        enabled: true
                    ) {
                        onClose {
                            app.continueArranging()
                        }
                    }
                }

                actionRow(
                    title: Action.recall.title,
                    symbol: Action.recall.symbol,
                    shortcut: app.activeShortcutDisplay(.recall),
                    enabled: app.canRecallGroup
                ) {
                    onClose {
                        app.recallGroup()
                    }
                }

                if app.canRecallGroup {
                    quickSection(title: tr("组内窗口", "Group windows"), symbol: "macwindow.on.rectangle",
                                 expanded: $groupExpanded, itemCount: loadingGroup ? 1 : max(1, groupRows.count),
                                 onToggle: { if groupExpanded && groupRows.isEmpty { loadGroupRows() } }) {
                        if loadingGroup {
                            Text(tr("正在检查…", "Checking…")).font(.system(size: 11.5)).foregroundStyle(ModaTheme.quiet)
                                .padding(.horizontal, 28).padding(.vertical, 3)
                        } else {
                            ForEach(Array(groupRows.enumerated()), id: \.offset) { index, row in
                                Button { onClose { app.recallMember(row.window) } } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: index == 0 ? "checkmark" : "macwindow").font(.system(size: 10.5)).frame(width: 14)
                                            .foregroundStyle(row.issue == nil ? ModaTheme.accent : ModaTheme.quiet)
                                        Text(verbatim: row.name).font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
                                            .foregroundStyle(row.issue == nil ? ModaTheme.ink : ModaTheme.quiet)
                                        Spacer(minLength: 4)
                                        if let issue = row.issue { Text(issue.reason).font(.system(size: 10.5)).foregroundStyle(ModaTheme.warning) }
                                    }
                                    .padding(.leading, 22).padding(.trailing, 8).frame(height: 23).contentShape(Rectangle())
                                }
                                .buttonStyle(PopoverRowButtonStyle()).disabled(row.issue != nil)
                            }
                        }
                    }
                }

                if app.needsMainWindow {
                    actionRow(
                        title: tr("设为主窗", "Set as main window"),
                        symbol: "macwindow",
                        shortcut: nil,
                        enabled: externalTarget != nil
                    ) {
                        let target = externalTarget
                        onClose {
                            target?.activate()
                            app.selectMain(from: target)
                        }
                    }
                }

                actionRow(
                    title: app.isComparing ? tr("结束对照", "End comparison") : Action.undo.title,
                    symbol: Action.undo.symbol,
                    shortcut: app.activeShortcutDisplay(.undo),
                    enabled: app.canUndoPlacement
                ) {
                    onClose {
                        app.undoLayout()
                    }
                }

                actionRow(
                    title: Action.restore.title,
                    symbol: Action.restore.symbol,
                    shortcut: app.activeShortcutDisplay(.restore),
                    enabled: externalTarget != nil
                ) {
                    let target = externalTarget
                    onClose {
                        target?.activate()
                        app.restoreOriginal(for: target)
                    }
                }

                if !app.templates.saved.isEmpty || !app.templates.groups.isEmpty {
                    quickSection(
                        title: tr("快速模板", "Quick templates"),
                        symbol: "rectangle.3.group",
                        expanded: $templatesExpanded,
                        itemCount: app.templates.saved.count
                    ) {
                        ForEach(app.templates.saved) { item in
                            subRow(item.title, symbol: "rectangle.split.2x2") {
                                onClose { app.applyTemplate(item) }
                            }
                        }
                    }
                }

                quickSection(
                    title: tr("工作区方案", "Workspace profiles"),
                    symbol: "square.stack.3d.up",
                    expanded: $profilesExpanded,
                    itemCount: app.workspaces.profiles.count + 1
                ) {
                    ForEach(app.workspaces.profiles) { profile in
                        subRow(profile.title, symbol: "macwindow.on.rectangle") {
                            onClose { app.applyProfile(profile) }
                        }
                    }
                    subRow(tr("捕获当前窗口", "Capture current windows"), symbol: "plus.rectangle.on.rectangle") {
                        onClose { app.captureCurrentWorkspace() }
                    }
                }

                if !app.templates.saved.isEmpty || !app.templates.groups.isEmpty {
                    actionRow(
                        title: tr("自定义布局…", "Custom layouts…"),
                        symbol: "slider.horizontal.3",
                        shortcut: nil,
                        enabled: true
                    ) {
                        onClose {
                            app.page = .custom
                            app.showSettings()
                        }
                    }
                }
            }

            Divider()

            // Footer
            HStack(spacing: 4) {
                footerButton(tr("设置…", "Settings…"), symbol: "gearshape") {
                    onClose {
                        app.showSettings()
                    }
                }
                footerButton(
                    updates.availableVersion.map { tr("更新 \($0)", "Update \($0)") } ?? tr("更新", "Updates"),
                    symbol: updates.availableVersion != nil ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath",
                    badge: updates.availableVersion != nil
                ) {
                    onClose {
                        app.checkUpdates()
                    }
                }
                Spacer(minLength: 4)
                footerButton(tr("退出", "Quit"), symbol: "power") {
                    onClose {
                        app.quit()
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 286)
        .id(sessionID)
        // 半透明底会透出后面的颜色，浅色模式下可能变成深灰，文字看不清。
        .background(ModaTheme.canvas)
        .foregroundStyle(ModaTheme.ink)
        .tint(ModaTheme.accent)
        .modaAppearance()
        .onChange(of: sessionID) { _, _ in
            groupExpanded = false
            groupRows = []
            loadingGroup = false
            templatesExpanded = false
            profilesExpanded = false
        }
    }

    private func loadGroupRows() {
        loadingGroup = true
        Task {
            let rows = (try? await app.groupStatus()) ?? []
            groupRows = rows
            loadingGroup = false
        }
    }

    private func tileButton(_ tile: Tile) -> some View {
        let shortcut = shortcutFor(tile)
        let tip = shortcut.map { "\(tile.name) (\($0))" } ?? tile.name
        let target = externalTarget
        return Button {
            onClose {
                target?.activate()
                app.applyQuickTile(tile, for: target)
            }
        } label: {
            TileMiniGlyph(tile: tile)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(ModaTheme.well, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(ModaTheme.line, lineWidth: 0.75))
                .contentShape(Rectangle())
        }
        .buttonStyle(TileGridButtonStyle())
        .disabled(target == nil)
        .opacity(target == nil ? 0.4 : 1)
        .help(tip)
        .accessibilityLabel(tip)
    }

    private func shortcutFor(_ tile: Tile) -> String? {
        let action: Action? = switch tile {
        case .left: .leftHalf
        case .right: .rightHalf
        case .top: .topHalf
        case .bottom: .bottomHalf
        case .firstThird: .firstThird
        case .centerThird: .centerThird
        case .lastThird: .lastThird
        case .wideLeft: .leftTwoThirds
        case .wideRight: .rightTwoThirds
        case .topLeft: .topLeft
        case .topRight: .topRight
        case .bottomLeft: .bottomLeft
        case .bottomRight: .bottomRight
        case .center: .center
        case .fill: .fill
        default: nil
        }
        return action.flatMap { app.activeShortcutDisplay($0) }
    }

    private func quickSection<Content: View>(
        title: String,
        symbol: String,
        expanded: Binding<Bool>,
        itemCount: Int,
        onToggle: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Group {
            Button {
                withAnimation(.easeOut(duration: 0.14)) { expanded.wrappedValue.toggle() }
                onToggle?()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 12.5)).frame(width: 16).foregroundStyle(ModaTheme.quiet)
                    Text(title).font(.system(size: 12.5)).foregroundStyle(ModaTheme.ink)
                    Spacer(minLength: 4)
                    Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(ModaTheme.quiet)
                }
                .padding(.horizontal, 8).frame(height: 26).contentShape(Rectangle())
            }
            .buttonStyle(PopoverRowButtonStyle())
            if expanded.wrappedValue {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) { content() }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(168, CGFloat(max(1, itemCount)) * 25))
            }
        }
    }

    private func subRow(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10.5)).frame(width: 14).foregroundStyle(ModaTheme.quiet)
                Text(verbatim: title).font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle).foregroundStyle(ModaTheme.ink)
                Spacer(minLength: 4)
            }
            .padding(.leading, 22).padding(.trailing, 8).frame(height: 23).contentShape(Rectangle())
        }
        .buttonStyle(PopoverRowButtonStyle())
    }

    private func actionRow(
        title: String,
        symbol: String,
        shortcut: String?,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5))
                    .frame(width: 16)
                    .foregroundStyle(enabled ? ModaTheme.quiet : ModaTheme.textTertiary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(enabled ? ModaTheme.ink : ModaTheme.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let shortcut, !shortcut.isEmpty {
                    Text(shortcut)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(enabled ? ModaTheme.quiet : ModaTheme.textTertiary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 27)
            .contentShape(Rectangle())
        }
        .buttonStyle(PopoverRowButtonStyle())
        .disabled(!enabled)
    }

    private func footerButton(_ title: String, symbol: String, badge: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5))
                    .foregroundStyle(badge ? ModaTheme.accent : ModaTheme.quiet)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(badge ? ModaTheme.accent : ModaTheme.ink)
            }
            .padding(.horizontal, 7)
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(PopoverRowButtonStyle())
    }
}

private struct TileMiniGlyph: View {
    let tile: Tile

    var body: some View {
        GeometryReader { geo in
            let rect = CGRect(x: 5, y: 4, width: max(1, geo.size.width - 10), height: max(1, geo.size.height - 8))
            let target = tile.frame(in: rect, gap: 0)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .strokeBorder(ModaTheme.quiet.opacity(0.35), lineWidth: 0.75)
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(ModaTheme.accent)
                    .frame(width: max(2, target.width), height: max(2, target.height))
                    .offset(x: target.minX, y: target.minY)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct TileGridButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct PopoverRowButtonStyle: ButtonStyle {
    @ViewState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                (configuration.isPressed ? ModaTheme.selectedFill : (hovered ? ModaTheme.well : Color.clear)),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .onHover { hovered = $0 }
    }
}
