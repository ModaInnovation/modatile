import AppKit

@MainActor
private let accent = NSColor(srgbRed: 0x51/255, green: 0x5A/255, blue: 0xDD/255, alpha: 1)

@MainActor
class FloatingPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        appearance = NSAppearance(named: .aqua)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isMovable = false
        animationBehavior = .none
    }
}

@MainActor
final class Feedback: FloatingPanel {
    private var expiration: Timer?

    func show(_ text: String, on display: Display?) {
        guard let area = display?.visible ?? NSScreen.main?.visibleFrame else { return }
        expiration?.invalidate()
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.sizeToFit()
        let box = NSView(frame: CGRect(x: 0, y: 0, width: min(label.frame.width + 40, area.width - 24), height: 46))
        box.wantsLayer = true
        box.layer?.cornerRadius = 15
        box.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.97).cgColor
        label.frame = CGRect(x: 12, y: 14, width: box.frame.width - 24, height: 20)
        box.addSubview(label)
        contentView = box
        setFrame(CGRect(x: area.midX - box.frame.width / 2, y: area.minY + 44,
                        width: box.frame.width, height: box.frame.height).integral, display: true)
        orderFrontRegardless()
        expiration = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.orderOut(nil) }
        }
    }
}

final class PaletteView: NSView {
    var selected: Tile? { didSet { needsDisplay = true } }
    var suggestion: Tile? { didSet { needsDisplay = true } }
    var hover: ((Tile?) -> Void)?
    var choose: ((Tile) -> Void)?
    private var tracking: NSTrackingArea?
    override var isFlipped: Bool { true }
    var portrait = false
    var geometry: PaletteGeometry { PaletteGeometry(width: bounds.width, portrait: portrait) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) {
        hover?(geometry.hit(convert(event.locationInWindow, from: nil)))
    }
    override func mouseDown(with event: NSEvent) {
        if let tile = geometry.hit(convert(event.locationInWindow, from: nil)) { choose?(tile) }
    }
    override func mouseExited(with event: NSEvent) { hover?(nil) }

    override func draw(_ dirtyRect: NSRect) {
        let shell = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 17, yRadius: 17)
        NSColor(srgbRed: 0.975, green: 0.98, blue: 1, alpha: 0.98).setFill()
        shell.fill()
        NSColor.black.withAlphaComponent(0.1).setStroke()
        shell.stroke()
        for (index, tiles) in geometry.groups.enumerated() {
            let group = geometry.group(index)
            let choice = tiles.first { $0 == selected }
            for tile in tiles {
                let area = tile.frame(in: group, gap: 3)
                let shape = NSBezierPath(roundedRect: area, xRadius: 5, yRadius: 5)
                if tile == selected { accent.setFill() }
                else if tile == suggestion { accent.withAlphaComponent(0.19).setFill() }
                else { NSColor(srgbRed: 0.80, green: 0.82, blue: 0.88, alpha: 1).setFill() }
                shape.fill()
                if tile == suggestion {
                    accent.setStroke()
                    shape.stroke()
                    (selected == tile ? NSColor.white : accent).setFill()
                    NSBezierPath(ovalIn: CGRect(x: area.midX - 3.5, y: area.midY - 3.5, width: 7, height: 7)).fill()
                }
            }
            let text = (choice?.name ?? tiles[0].groupName) as NSString
            let style: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: choice == nil ? NSColor.secondaryLabelColor : accent,
            ]
            text.draw(at: CGPoint(x: group.midX - text.size(withAttributes: style).width / 2, y: 77), withAttributes: style)
        }
    }
}

@MainActor
final class Palette: FloatingPanel {
    private let view = PaletteView()
    private let outline = FloatingPanel()
    private let companion = FloatingPanel()
    private var adjustment: Adjustment?
    var onAdjust: ((Adjustment) -> Void)?
    private(set) var screenInfo: Display?
    private(set) var dragging = false
    private var gap: CGFloat = 0
    var onSelect: ((Tile) -> Void)?
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { !dragging }
    override var canBecomeMain: Bool { false }

    override init() {
        super.init()
        hasShadow = true
        refreshLanguage()
        contentView = view
        acceptsMouseMovedEvents = true
        view.hover = { [weak self] tile in
            guard let self, !self.dragging else { return }
            self.highlight(tile)
        }
        view.choose = { [weak self] tile in self?.onSelect?(tile) }
        configure(outline, color: accent)
        configure(companion, color: NSColor.systemTeal)
    }

    private func configure(_ outline: FloatingPanel, color: NSColor) {
        outline.hasShadow = false
        // 预览覆盖大面积 Retina 桌面，使用合成图层避免逐像素重绘阻塞鼠标事件。
        let preview = NSView()
        preview.wantsLayer = true
        preview.layer?.cornerRadius = 13
        preview.layer?.borderWidth = 3
        preview.layer?.borderColor = color.cgColor
        preview.layer?.backgroundColor = color.withAlphaComponent(0.18).cgColor
        outline.contentView = preview
        outline.level = .init(rawValue: level.rawValue - 1)
    }

    func refreshLanguage() {
        title = Action.layout.title
        view.needsDisplay = true
    }

    func present(on display: Display, near point: CGPoint, dragging: Bool, gap: CGFloat, suggestion: Tile?) {
        screenInfo = display
        self.dragging = dragging
        self.gap = gap
        ignoresMouseEvents = dragging
        contentView = view
        view.portrait = display.visible.height > display.visible.width
        let geometry = PaletteGeometry(width: min(588, display.visible.width - 12))
        setFrame(display.panelFrame(near: point, size: geometry.size), display: true)
        view.suggestion = suggestion
        view.selected = nil
        outline.orderOut(nil)
        if dragging {
            orderFrontRegardless()
            track(point)
        } else {
            makeKeyAndOrderFront(nil)
            highlight(suggestion ?? (view.portrait ? .top : .left))
        }
    }

    func preview(_ split: Split, on display: Display) {
        outline.setFrame(display.flipped(split.first), display: false)
        companion.setFrame(display.flipped(split.second), display: false)
        outline.orderFrontRegardless()
        companion.orderFrontRegardless()
    }

    func ask(_ request: Adjustment) {
        adjustment = request
        let display = request.display
        screenInfo = display
        dragging = false
        ignoresMouseEvents = false
        let box = NSView(frame: CGRect(x: 0, y: 0, width: 372, height: 108))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.white.cgColor
        box.layer?.cornerRadius = 16
        let title = NSTextField(labelWithString: request.title)
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.frame = CGRect(x: 18, y: 67, width: 340, height: 22)
        let cancel = NSButton(title: tr("取消", "Cancel"), target: self, action: #selector(decline))
        let accept = NSButton(title: tr("调整两窗", "Fit both"), target: self, action: #selector(accept))
        cancel.frame = CGRect(x: 166, y: 14, width: 90, height: 32)
        accept.frame = CGRect(x: 252, y: 14, width: 108, height: 32)
        accept.keyEquivalent = "\r"
        let gap = Int(request.gap)
        let spacing = NSTextField(labelWithString: tr("间距 \(gap) 点", "\(gap) pt spacing"))
        spacing.textColor = .secondaryLabelColor
        spacing.frame = CGRect(x: 18, y: 20, width: 140, height: 22)
        for item in [title, spacing, cancel, accept] { box.addSubview(item) }
        setFrame(display.panelFrame(near: NSEvent.mouseLocation, size: box.frame.size), display: false)
        contentView = box
        preview(request.split, on: display)
        makeKeyAndOrderFront(nil)
    }

    @objc private func decline() { onCancel?() }
    @objc private func accept() {
        if let adjustment { onAdjust?(adjustment) }
    }

    func track(_ point: CGPoint) {
        highlight(tile(at: point))
    }

    func tile(at point: CGPoint) -> Tile? {
        view.geometry.hit(view.convert(convertPoint(fromScreen: point), from: nil))
    }

    private func highlight(_ tile: Tile?) {
        guard tile != view.selected else { return }
        view.selected = tile
        guard let tile, let display = screenInfo else { outline.orderOut(nil); return }
        let target = tile.frame(in: display.workArea, gap: gap)
        outline.setFrame(display.flipped(target), display: false)
        outline.orderFrontRegardless()
    }

    override func keyDown(with event: NSEvent) {
        if adjustment != nil {
            switch event.keyCode {
            case 53: decline()
            case 36, 76: accept()
            default: super.keyDown(with: event)
            }
            return
        }
        let selected = view.selected ?? view.suggestion ?? (view.portrait ? .top : .left)
        switch event.keyCode {
        case 53: onCancel?()
        case 123: highlight(selected.neighbor(.left, portrait: view.portrait))
        case 124: highlight(selected.neighbor(.right, portrait: view.portrait))
        case 125: highlight(selected.neighbor(.down, portrait: view.portrait))
        case 126: highlight(selected.neighbor(.up, portrait: view.portrait))
        case 36, 76, 49: if let tile = view.selected { onSelect?(tile) }
        default: super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) { onCancel?() }
    override func resignKey() {
        super.resignKey()
        if screenInfo != nil && !dragging { onCancel?() }
    }

    func dismiss() {
        screenInfo = nil
        adjustment = nil
        companion.orderOut(nil)
        outline.orderOut(nil)
        orderOut(nil)
    }
}
