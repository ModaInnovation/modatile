import ModaAppCore
import ModaDesign
import ModaPermissions
import ScreenCaptureKit
import SwiftUI

enum FillMode: String, CaseIterable {
    case icons, previews, off

    var title: String {
        switch self {
        case .icons: tr("图标和标题", "Icons and titles")
        case .previews: tr("窗口缩略图", "Window previews")
        case .off: tr("关闭", "Off")
        }
    }
}

struct FillView: View {
    @ObservedObject var picker: FillPicker
    let showPreviews: Bool
    @ViewState private var windows: [CGWindowID: SCWindow] = [:]
    @ViewState private var hovered: Int?

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                diagram.frame(width: 100, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(picker.complete ? tr("确认布局", "Review layout") : tr("填入空位", "Fill open zones"))
                        .font(.system(size: 16, weight: .semibold))
                    Text(verbatim: destination).font(.callout).foregroundStyle(ModaTheme.quiet).lineLimit(1)
                }
                Spacer(minLength: 0)
                IconAction(title: tr("关闭（Esc）", "Dismiss (Esc)"), symbol: "xmark") { picker.cancel?() }
            }
            Divider()
            list
            if let notice = picker.notice {
                Text(notice).font(.callout).foregroundStyle(ModaTheme.warning).lineLimit(2)
            } else {
                Text(hint).font(.caption).foregroundStyle(ModaTheme.quiet).lineLimit(1)
            }
            Divider()
            HStack(spacing: 6) {
                Button(tr("多窗布局…", "Arrange…")) { picker.expand?() }.buttonStyle(.link)
                Spacer()
                if picker.selected[picker.slot] != nil && !picker.complete {
                    IconAction(title: tr("清空当前区域", "Clear zone"), symbol: "minus.circle") { picker.clear() }
                }
                Button(tr("应用布局", "Apply layout")) { picker.confirm?() }
                    .buttonStyle(ActionStyle(prominent: true)).disabled(picker.selected.isEmpty)
            }
        }
        .padding(14).foregroundStyle(ModaTheme.ink)
        .background {
            ModaVisualEffectView(material: .popover, blendingMode: .behindWindow, state: .active, cornerRadius: 16)
        }
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ModaTheme.line))
        .task {
            guard showPreviews, ScreenCaptureAccess.preflight(),
                  let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
                  !Task.isCancelled else { return }
            let ids = Set(picker.candidates.compactMap(\.snapshot.desktopID))
            for window in content.windows where ids.contains(window.windowID) { windows[window.windowID] = window }
        }
    }

    private var hint: String {
        if picker.complete { return tr("回车应用  Esc 取消", "Return to apply  Esc to cancel") }
        if !picker.interactive, let shortcut = picker.shortcut {
            return tr("点选窗口直接填入，或按 \(shortcut) 用键盘选择", "Click a window to place immediately, or press \(shortcut) for keyboard")
        }
        if !picker.interactive { return tr("点选窗口直接放入此区域", "Click a window to place it here") }
        return tr("← → 选区  ↑ ↓ 选窗  空格分配", "← → Zone  ↑ ↓ Window  Space to assign")
    }

    private var destination: String {
        if picker.complete { return picker.board.title }
        let label = picker.board.labels[picker.zone.display.id] ?? picker.board.title
        return label + tr(" · 区域 \(picker.slot + 1)", " · Zone \(picker.slot + 1)")
    }

    private var diagram: some View {
        GeometryReader { proxy in
            let diagram = DisplayDiagram(screens: picker.board.displays, size: proxy.size, gap: picker.board.gap)
            ForEach(picker.board.displays, id: \.id) { ScreenOutline(frame: diagram.screen($0)) }
            ForEach(picker.board.zones.indices, id: \.self) { index in
                let frame = diagram.zone(picker.board.zones[index])
                let active = index == picker.slot
                let chosen = picker.selected[index] != nil
                let locked = picker.locked.contains(index)
                Button { picker.select(index) } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 3).fill(active ? ModaTheme.accentFill : chosen ? ModaTheme.success.opacity(0.2) : ModaTheme.well)
                        if min(frame.width, frame.height) > 12 {
                            if locked || chosen { Image(systemName: locked ? "lock.fill" : "checkmark") }
                            else { Text(String(index + 1)) }
                        }
                    }.font(.system(size: 10, weight: .semibold)).foregroundStyle(active ? Color.white : ModaTheme.quiet)
                        .frame(width: frame.width, height: frame.height).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(locked).position(x: frame.midX, y: frame.midY)
                    .accessibilityLabel(tr("区域 \(index + 1)", "Zone \(index + 1)"))
            }
        }
    }

    @ViewBuilder private var list: some View {
        let choices = picker.choices
        if picker.complete || choices.isEmpty {
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(picker.selected.keys.sorted(), id: \.self) { slot in selectedRow(slot) }
                }
            }.scrollBounceBehavior(.basedOnSize)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(choices, id: \.self) { index in row(index).id(index) }
                    }
                }.scrollBounceBehavior(.basedOnSize)
                    .onChange(of: picker.cursor) { proxy.scrollTo(picker.cursor) }
            }
        }
    }

    @ViewBuilder private func selectedRow(_ slot: Int) -> some View {
        if let snapshot = picker.selected[slot],
           let item = picker.candidates.first(where: { $0.snapshot.window == snapshot.window }) {
            let app = NSRunningApplication(processIdentifier: snapshot.window.pid)
            HStack(spacing: 9) {
                if let icon = app?.icon { Image(nsImage: icon).resizable().frame(width: 26, height: 26) }
                Text(verbatim: item.title.isEmpty ? app?.localizedName ?? tr("窗口", "Window") : item.title)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(tr("区域 \(slot + 1)", "Zone \(slot + 1)")).font(.callout).foregroundStyle(ModaTheme.tint)
                IconAction(title: tr("移除", "Remove"), symbol: "minus.circle") {
                    picker.select(slot)
                    picker.clear()
                }
            }.frame(height: 44)
        }
    }

    private func row(_ index: Int) -> some View {
        let item = picker.candidates[index]
        let app = NSRunningApplication(processIdentifier: item.snapshot.window.pid)
        let name = app?.localizedName ?? tr("窗口", "Window")
        let fits = item.fits(picker.zone)
        let highlighted = hovered == index || (hovered == nil && picker.interactive && picker.cursor == index)
        let window = item.snapshot.desktopID.flatMap { windows[$0] }
        return Button { picker.choose(index, applyImmediately: picker.singleClickApply) } label: {
            HStack(spacing: 10) {
                WindowPreview(item: item, app: app, window: window)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.title.isEmpty ? name : item.title).font(.system(size: 13, weight: .medium))
                        .lineLimit(1).truncationMode(.middle)
                    if !fits { Text(tr("此区域放不下", "Needs more space")).foregroundStyle(ModaTheme.warning) }
                    else if item.requiresClick || item.snapshot.desktopID == nil {
                        Text(tr("点选原窗确认", "Click original to confirm")).foregroundStyle(ModaTheme.quiet)
                    } else { Text(verbatim: name).lineLimit(1).foregroundStyle(ModaTheme.quiet) }
                }.font(.caption)
                Spacer(minLength: 0)
                if highlighted && fits { Image(systemName: "arrow.right.circle.fill").foregroundStyle(ModaTheme.tint) }
            }.padding(.horizontal, 9).frame(height: 50)
                .background(highlighted ? ModaTheme.tint.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!fits).help(item.title)
            .onHover { inside in
                hovered = inside ? index : nil
                picker.outline?(inside ? item.snapshot.frame : nil)
            }
    }
}

private struct WindowPreview: View {
    let item: Candidate
    let app: NSRunningApplication?
    let window: SCWindow?
    @ViewState private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFit()
                    .frame(width: 58, height: 39).clipShape(RoundedRectangle(cornerRadius: 4))
            } else if let icon = app?.icon {
                Image(nsImage: icon).resizable().frame(width: 32, height: 32)
            } else { Image(systemName: "macwindow").frame(width: 32, height: 32) }
        }.accessibilityHidden(true).task(id: window?.windowID) {
            guard let window, !item.requiresClick, window.owningApplication?.processID == item.snapshot.window.pid,
                  window.frame.matches(item.snapshot.frame, tolerance: 3) else { return }
            let config = SCStreamConfiguration()
            let scale = min(116 / window.frame.width, 78 / window.frame.height)
            config.width = max(1, Int(window.frame.width * scale))
            config.height = max(1, Int(window.frame.height * scale))
            config.ignoreShadowsSingleWindow = true
            config.showsCursor = false
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let preview = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            if !Task.isCancelled { image = preview }
        }
    }
}
