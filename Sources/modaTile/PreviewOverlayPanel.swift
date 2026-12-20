import AppKit
import ModaAppCore
import ModaDesign

@MainActor
class FloatingPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isMovable = false
        animationBehavior = .none
    }
}

@MainActor
final class Feedback {
    func show(_ text: String, on display: Display?, tone: ModaBannerTone = .info, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        let screen = display.flatMap { info in
            NSScreen.screens.first { screen in
                (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) == info.id
            }
        }
        let duration: TimeInterval = text.count > 28 ? 3.8 : 2.4
        ModaHUD.shared.show(
            message: text,
            tone: tone,
            actionTitle: actionTitle,
            action: action,
            duration: duration,
            style: .adaptive(material: .hudWindow),
            on: screen
        )
    }

    func orderOut(_ sender: Any?) {
        ModaHUD.shared.dismiss()
    }
}

@MainActor
final class PreviewOverlayView: NSView {
    enum Style {
        case primary
        case companion
        case source
    }

    private let effectView = NSVisualEffectView()
    private let tintLayer = CALayer()
    var style: Style = .primary {
        didSet { updateColors() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = false

        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.alphaValue = 0.72
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 12
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true
        effectView.autoresizingMask = [.width, .height]
        effectView.frame = bounds
        addSubview(effectView)

        tintLayer.cornerRadius = 12
        tintLayer.cornerCurve = .continuous
        tintLayer.borderWidth = 1.5
        tintLayer.frame = bounds
        tintLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(tintLayer)

        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        effectView.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            switch style {
            case .primary:
                effectView.isHidden = false
                tintLayer.backgroundColor = TileTheme.nsPreviewFillPrimary.cgColor
                tintLayer.borderColor = TileTheme.nsPreviewBorderPrimary.cgColor
                tintLayer.borderWidth = 1.5
            case .companion:
                effectView.isHidden = false
                tintLayer.backgroundColor = TileTheme.nsPreviewFillCompanion.cgColor
                tintLayer.borderColor = TileTheme.nsPreviewBorderCompanion.cgColor
                tintLayer.borderWidth = 1.5
            case .source:
                effectView.isHidden = true
                tintLayer.backgroundColor = NSColor.clear.cgColor
                tintLayer.borderColor = ModaTheme.nsInk.withAlphaComponent(0.75).cgColor
                tintLayer.borderWidth = 1.5
            }
            CATransaction.commit()
        }
    }
}

@MainActor
final class PreviewOverlayPanel: FloatingPanel {
    private let overlayView = PreviewOverlayView()
    private(set) var targetFrame: CGRect?
    private(set) var animationCount = 0

    override init() {
        super.init()
        hasShadow = true
        contentView = overlayView
        level = .init(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
    }

    func setStyle(_ style: PreviewOverlayView.Style) {
        overlayView.style = style
    }

    override func orderOut(_ sender: Any?) {
        targetFrame = nil
        super.orderOut(sender)
    }

    func move(to target: CGRect, animated: Bool = true) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if isVisible && targetFrame?.matches(target, tolerance: 0.5) == true {
            return
        }
        if !isVisible || !animated || reduceMotion {
            targetFrame = target
            setFrame(target, display: true)
            orderFrontRegardless()
            return
        }
        if frame.matches(target, tolerance: 0.5) {
            targetFrame = target
            return
        }
        targetFrame = target
        animationCount += 1
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(target, display: true)
        }
    }
}
