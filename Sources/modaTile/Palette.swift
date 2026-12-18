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

private final class OutlineView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 13, yRadius: 13)
        accent.withAlphaComponent(0.18).setFill()
        outline.fill()
        NSColor.white.withAlphaComponent(0.85).setStroke()
        outline.lineWidth = 4
        outline.stroke()
        accent.setStroke()
        outline.lineWidth = 2.5
        outline.stroke()
    }
}

final class PaletteView: NSView {
    var selected: Tile? { didSet { needsDisplay = true } }
    var suggestion: Tile? { didSet { needsDisplay = true } }
    var hover: ((Tile?) -> Void)?
    var choose: ((Tile) -> Void)?
    private var tracking: NSTrackingArea?
    override var isFlipped: Bool { true }
    var geometry: PaletteGeometry { PaletteGeometry(width: bounds.width) }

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
        let titles = Tile.titles
        for (index, tiles) in Tile.groups.enumerated() {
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
            let text = (choice?.name ?? titles[index]) as NSString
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
    private(set) var screenInfo: Display?
    private(set) var dragging = false
    private var gap: CGFloat = 0
    var suggestion: Tile? { view.suggestion }
    var onSelect: ((Tile) -> Void)?
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { !dragging }
    override var canBecomeMain: Bool { false }

    override init() {
        super.init()
        hasShadow = true
        title = tr("选择窗口布局", "Choose layout")
        contentView = view
        acceptsMouseMovedEvents = true
        view.hover = { [weak self] tile in
            guard let self, !self.dragging else { return }
            self.highlight(tile)
        }
        view.choose = { [weak self] tile in self?.onSelect?(tile) }
        outline.hasShadow = false
        outline.contentView = OutlineView()
        outline.level = .init(rawValue: level.rawValue - 1)
    }

    func present(on display: Display, near point: CGPoint, dragging: Bool, gap: CGFloat, suggestion: Tile?) {
        screenInfo = display
        self.dragging = dragging
        self.gap = gap
        ignoresMouseEvents = dragging
        let geometry = PaletteGeometry(width: min(494, display.visible.width - 12))
        setFrame(display.panelFrame(near: point, size: geometry.size), display: true)
        view.suggestion = suggestion
        view.selected = nil
        outline.orderOut(nil)
        if dragging {
            orderFrontRegardless()
            track(point)
        } else {
            makeKeyAndOrderFront(nil)
            highlight(suggestion ?? .left)
        }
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
        outline.setFrame(display.flipped(target), display: true)
        outline.orderFrontRegardless()
    }

    override func keyDown(with event: NSEvent) {
        let selected = view.selected ?? view.suggestion ?? .left
        switch event.keyCode {
        case 53: onCancel?()
        case 123: highlight(selected.neighbor(.left))
        case 124: highlight(selected.neighbor(.right))
        case 125: highlight(selected.neighbor(.down))
        case 126: highlight(selected.neighbor(.up))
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
        outline.orderOut(nil)
        orderOut(nil)
    }
}
