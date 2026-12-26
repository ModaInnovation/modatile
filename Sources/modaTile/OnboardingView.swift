import AppKit
import ModaAppCore
import ModaDesign
import ModaPermissions
import SwiftUI

struct OnboardingView: View {
    static var windowTitle: String { tr("欢迎使用 modaTile", "Welcome to modaTile") }

    let app: TileController
    @ObservedObject var access: TileAccessState
    let onFinish: () -> Void

    @ViewState private var step = 0
    @ViewState private var nativeTilingEnabled = NativeTilingDetector.isEdgeDragTilingEnabled()
    @ViewState private var triedShortcut = false

    private var steps: [ModaOnboardingStep] {
        [
            ModaOnboardingStep(
                id: "access",
                title: tr("授予窗口控制权限", "Grant window access"),
                subtitle: tr("modaTile 需要辅助功能权限来移动和调整其他应用窗口。授权后将自动继续。", "modaTile needs Accessibility access to move and resize other windows. It advances automatically once granted."),
                symbol: "hand.raised.fill"
            ),
            ModaOnboardingStep(
                id: "tips",
                title: tr("快速上手", "Quick setup"),
                subtitle: tr("检查是否与系统窗口平铺冲突，再试按一次分屏快捷键。", "Check native tiling conflicts and try a tiling shortcut."),
                symbol: "rectangle.split.2x1.fill"
            ),
        ]
    }

    var body: some View {
        ModaOnboardingFlow(
            productSuffix: "Tile",
            appIcon: TileAssets.appIcon,
            steps: steps,
            currentStep: $step,
            canContinue: true,
            onSkip: onFinish,
            onComplete: onFinish
        ) { index in
            if index == 0 {
                accessStep
            } else {
                tipsStep
            }
        }
        .frame(width: 560, height: 420)
        .modaAppearance()
        .onChange(of: access.access) { _, next in
            if next == .full && step == 0 {
                withAnimation(.easeOut(duration: 0.16)) {
                    step = 1
                }
            }
        }
    }

    private var accessStep: some View {
        VStack(alignment: .leading, spacing: ModaSpacing.md) {
            ModaSettingsCard {
                ModaPermissionRow(
                    tr("辅助功能", "Accessibility"),
                    kind: .accessibility,
                    monitor: app.permissionMonitor,
                    detail: tr("用于读取并调整窗口位置与大小。", "Used to read and resize window frames."),
                    prominentAction: true
                )
            }

            if access.access == .full {
                ModaInlineBanner(
                    tone: .success,
                    message: tr("权限已就绪，点击「下一步」继续。", "Access is ready. Click Next to continue.")
                )
            } else {
                ModaAccessGuideCard(
                    appName: "modaTile",
                    access: access.access,
                    isWaiting: app.permissionMonitor.isPolling,
                    primaryActionTitle: tr("打开系统设置", "Open System Settings"),
                    onPrimaryAction: { _ = app.permissionMonitor.openSettings(.accessibility) }
                )
            }
        }
    }

    private var tipsStep: some View {
        VStack(alignment: .leading, spacing: ModaSpacing.md) {
            if nativeTilingEnabled {
                ModaInlineBanner(
                    tone: .info,
                    message: tr("若拖动窗口时出现双重吸附框，建议在「系统设置 → 桌面与程序坞」中关闭拖移窗口至屏幕边缘平铺的选项。", "If you see duplicate snap outlines while dragging, turn off the options for dragging windows to screen edges in System Settings → Desktop & Dock."),
                    title: tr("系统自带的窗口平铺已开启", "macOS window edge tiling is enabled"),
                    actionTitle: tr("打开设置", "Open Settings"),
                    onAction: { NativeTilingDetector.openSystemSettings() }
                )
            } else {
                ModaInlineBanner(
                    tone: .success,
                    message: tr("系统自带的边缘平铺已关闭，不会与拖动吸附冲突。", "No native edge-tiling conflict detected.")
                )
            }

            ModaSettingsCard {
                HStack(spacing: ModaSpacing.md) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tr("试按左半屏快捷键", "Try the left half shortcut"))
                            .font(ModaTypography.rowTitle)
                            .foregroundStyle(ModaTheme.textPrimary)
                        Text(tr("连续按下可在 1/2 → 2/3 → 1/3 间循环切换。", "Press repeatedly to cycle 1/2 → 2/3 → 1/3."))
                            .font(ModaTypography.caption)
                            .foregroundStyle(ModaTheme.textSecondary)
                    }
                    Spacer()
                    if let combo = app.activeShortcutDisplay(.leftHalf) {
                        KeyCap(text: combo)
                    }
                }
                ModaSettingsDivider()
                HStack(spacing: ModaSpacing.md) {
                    Text(triedShortcut ? tr("很棒！更多快捷键可在设置中查看与自定义。", "Nice! Customize more shortcuts in Settings.") : tr("也可以随时从菜单栏图标一键分屏。", "You can also tile in one click from the menu bar icon."))
                        .font(ModaTypography.caption)
                        .foregroundStyle(triedShortcut ? ModaTheme.success : ModaTheme.textSecondary)
                    Spacer()
                    Button(tr("标记已体验", "Got it")) {
                        triedShortcut = true
                    }
                    .buttonStyle(ActionStyle(size: .small))
                    .opacity(triedShortcut ? 0 : 1)
                }
            }
        }
        .onAppear {
            nativeTilingEnabled = NativeTilingDetector.isEdgeDragTilingEnabled()
        }
    }
}
