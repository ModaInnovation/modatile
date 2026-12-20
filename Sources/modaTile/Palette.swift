import AppKit
import ModaAppCore
import ModaDesign
import SwiftUI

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

struct ZoneIndex: Equatable {
    let board: Int
    let zone: Int
}

final class PaletteBackdropView: NSVisualEffectView {
    var cornerRadius: CGFloat = 17 {
        didSet { applyCornerRadius() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        applyCornerRadius()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func applyCornerRadius() {
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.75
        updateBorder()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    private func updateBorder() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = ModaTheme.nsLine.cgColor
        }
    }
}

final class PaletteView: NSView {
    private let backdrop = PaletteBackdropView()
    var selected: Tile? { didSet { needsDisplay = true } }
    var suggestion: Tile? { didSet { needsDisplay = true } }
    var hover: ((Tile?) -> Void)?
    var choose: ((Tile) -> Void)?
    private var tracking: NSTrackingArea?
    override var isFlipped: Bool { true }
    var portrait = false
    var style: PaletteGeometry.Style = .keyboard {
        didSet {
            backdrop.cornerRadius = style == .demo ? 12 : 16
            needsDisplay = true
        }
    }
    var contents = StripContents() { didSet { needsDisplay = true } }
    var activeZone: ZoneIndex? { didSet { needsDisplay = true } }
    var selectZone: ((Zone) -> Void)?
    var hoverZone: ((ZoneIndex?) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backdrop.autoresizingMask = [.width, .height]
        backdrop.frame = bounds
        backdrop.cornerRadius = style == .demo ? 12 : 16
        addSubview(backdrop, positioned: .below, relativeTo: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func projection(for index: Int) -> ZoneProjection {
        contents.boards[index].projection(into: geometry.templateFrame(index), padding: 3, gutter: 2)
    }

    func zone(at point: CGPoint) -> ZoneIndex? {
        for (index, board) in contents.boards.enumerated() where geometry.templateFrame(index).contains(point) {
            let projection = projection(for: index)
            if let item = board.zones.firstIndex(where: { projection.zone($0.frame).contains(point) }) {
                return ZoneIndex(board: index, zone: item)
            }
        }
        return nil
    }

    func target(_ index: ZoneIndex) -> Zone {
        contents.boards[index.board].zones[index.zone]
    }

    var geometry: PaletteGeometry {
        PaletteGeometry(width: bounds.width, portrait: portrait, style: style,
                        presets: contents.presets, boardCount: contents.boards.count)
    }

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
        let point = convert(event.locationInWindow, from: nil)
        hoverZone?(zone(at: point))
        hover?(geometry.hit(point))
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = zone(at: point) {
            hoverZone?(index)
            selectZone?(target(index))
            return
        }
        if let tile = geometry.hit(point) { choose?(tile) }
    }
    override func mouseExited(with event: NSEvent) { hover?(nil) }

    override func draw(_ dirtyRect: NSRect) {
        let accent = ModaTheme.nsAccent
        let inactive = TileTheme.nsPaletteTileInactive
        let secondary = ModaTheme.nsQuiet

        for (boardIndex, board) in contents.boards.enumerated() {
            let projection = projection(for: boardIndex)
            for (index, zone) in board.zones.enumerated() {
                let frame = projection.zone(zone.frame)
                (ZoneIndex(board: boardIndex, zone: index) == activeZone ? accent : accent.withAlphaComponent(0.24)).setFill()
                NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4).fill()
            }
            if style == .drag {
                drawTitle(board.title, below: geometry.templateFrame(boardIndex), active: activeZone?.board == boardIndex)
            } else if style == .keyboard {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byTruncatingTail
                (board.title as NSString).draw(in: CGRect(x: 178, y: 130, width: max(0, bounds.width - 190), height: 19),
                    withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: ModaTheme.nsInk, .paragraphStyle: paragraph])
            }
        }
        for (index, tiles) in geometry.groups.enumerated() {
            let group = geometry.group(index)
            let choice = tiles.first { $0 == selected }
            for tile in tiles {
                let area = tile.frame(in: group, gap: 3)
                let shape = NSBezierPath(roundedRect: area, xRadius: 5, yRadius: 5)
                if tile == selected { accent.setFill() }
                else if tile == suggestion { accent.withAlphaComponent(0.20).setFill() }
                else { inactive.setFill() }
                shape.fill()
                if tile == suggestion {
                    accent.setStroke()
                    shape.stroke()
                    (selected == tile ? NSColor.white : accent).setFill()
                    NSBezierPath(ovalIn: CGRect(x: area.midX - 3.5, y: area.midY - 3.5, width: 7, height: 7)).fill()
                }
            }
            if style != .demo { drawTitle(choice?.name ?? tiles[0].groupName, below: group, active: choice != nil, secondary: secondary) }
        }
    }

    private func drawTitle(_ title: String, below group: CGRect, active: Bool, secondary: NSColor = ModaTheme.nsQuiet) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let bounds = CGRect(x: group.minX - 2, y: group.maxY + 4, width: group.width + 4, height: 18)
        (title as NSString).draw(in: bounds, withAttributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: active ? ModaTheme.nsAccent : secondary,
            .paragraphStyle: paragraph,
        ])
    }
}

@MainActor
final class Palette: FloatingPanel {
    private let view = PaletteView()
    private let outline = PreviewOverlayPanel()
    private let companion = PreviewOverlayPanel()
    private let sourceOutline = PreviewOverlayPanel()
    private let compare = NSButton()
    private let arrange = NSButton()
    private var boardPicker: BoardPicker?
    private(set) var fillPicker: FillPicker?
    private var hideSuggestion: Timer?
    private var previews: [PreviewOverlayPanel] = []
    var contentsFor: ((Display, Bool) -> StripContents)?
    var onArrange: (() -> Void)?
    var onZone: ((Zone, Board) -> Void)?
    var onPickFill: ((CGPoint, FillPicker) -> Void)?
    var onPickZone: ((CGPoint, BoardPicker) -> Void)?
    private var picker: PairPicker?
    private var pickingOriginal = false
    private var adjustment: Adjustment?
    var onCompare: ((Tile) -> Void)?
    var onPick: ((CGPoint, PairPicker) -> Void)?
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
        compare.target = self
        compare.action = #selector(beginComparison)
        compare.isBordered = false
        compare.bezelStyle = .inline
        compare.font = .systemFont(ofSize: 13, weight: .medium)
        compare.contentTintColor = ModaTheme.nsAccent
        compare.image = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: nil)
        compare.imagePosition = .imageLeading
        view.addSubview(compare)
        arrange.target = self
        arrange.action = #selector(openBoard)
        arrange.bezelStyle = .rounded
        view.addSubview(arrange)
        view.selectZone = { [weak self] zone in
            guard let self, let index = view.activeZone else { return }
            onZone?(zone, view.contents.boards[index.board])
        }
        view.hoverZone = { [weak self] index in
            guard let self, !self.dragging, let index else { return }
            self.highlightZone(index)
        }
        refreshLanguage()
        contentView = view
        acceptsMouseMovedEvents = true
        view.hover = { [weak self] tile in
            guard let self, !self.dragging else { return }
            if let tile { self.highlight(tile) }
        }
        view.choose = { [weak self] tile in self?.onSelect?(tile) }
        outline.setStyle(.primary)
        companion.setStyle(.companion)
        sourceOutline.setStyle(.source)
    }

    func refreshLanguage() {
        title = Action.layout.title
        arrange.title = tr("多窗布局…", "Arrange windows…")
        arrange.toolTip = tr("多窗布局（L）", "Arrange windows (L)")
        compare.title = tr(" 与窗口并排  ⇥", " Pair with window  ⇥")
        view.needsDisplay = true
    }

    func showEdgePreview(_ tile: Tile, on display: Display, gap: CGFloat) {
        let target = display.flipped(tile.frame(in: display.workArea, gap: gap))
        outline.setStyle(.primary)
        outline.move(to: target, animated: true)
    }

    func hideEdgePreview() {
        outline.orderOut(nil)
    }

    @discardableResult
    func present(on display: Display, near point: CGPoint, dragging: Bool, gap: CGFloat, suggestion: Tile?) -> Bool {
        let contents = contentsFor?(display, dragging) ?? StripContents()
        guard contents.count > 0 else { dismiss(); return false }
        screenInfo = display
        self.dragging = dragging
        self.gap = gap
        ignoresMouseEvents = dragging
        picker = nil
        clearBoard()
        companion.orderOut(nil)
        sourceOutline.orderOut(nil)
        contentView = view
        view.portrait = display.visible.height > display.visible.width
        view.contents = contents
        view.style = dragging ? .drag : .keyboard
        let maxWidth = display.visible.width - 12
        var size = contents.geometry(style: view.style, maxWidth: maxWidth, portrait: view.portrait).size
        view.activeZone = nil
        if !dragging {
            size = CGSize(width: min(588, maxWidth), height: contents.boards.isEmpty ? 140 : 219)
        }
        let frame = dragging ? display.dragPanelFrame(size: size) : display.panelFrame(near: point, size: size)
        setFrame(frame, display: true)
        compare.isHidden = dragging
        arrange.isHidden = dragging
        let y = size.height - 41
        compare.frame = CGRect(x: size.width / 2 - 187, y: y, width: 178, height: 32)
        arrange.frame = CGRect(x: size.width / 2 + 6, y: y, width: 180, height: 32)
        view.suggestion = suggestion
        view.selected = nil
        outline.orderOut(nil)
        if dragging {
            orderFrontRegardless()
        } else {
            makeKeyAndOrderFront(nil)
            highlight(suggestion ?? (view.portrait ? .top : .left))
        }
        return true
    }

    @objc private func beginComparison() {
        guard picker == nil, adjustment == nil, !dragging else { return }
        onCompare?(view.selected ?? (view.portrait ? .top : .left))
    }

    func loading(_ busy: Bool) {
        arrange.isEnabled = !busy
        compare.isEnabled = !busy
        if busy { compare.title = tr(" 正在查找窗口…", " Finding windows…") }
        else { refreshLanguage() }
    }

    func showPicker(_ picker: PairPicker) {
        self.picker = picker
        screenInfo = picker.display
        pickingOriginal = false
        hasShadow = true
        let display = picker.display
        picker.onPreview = { [weak self] split in
            if let split { self?.preview(split, on: display) }
            else { self?.outline.orderOut(nil); self?.companion.orderOut(nil) }
        }
        picker.onOutline = { [weak self] frame in
            guard let self else { return }
            guard let frame else { self.sourceOutline.orderOut(nil); return }
            self.sourceOutline.move(to: display.flipped(frame), animated: true)
        }
        picker.onIdentify = { [weak self] in self?.identify(on: display) }
        picker.onBack = { [weak self] in
            guard let self else { return }
            self.present(on: display, near: NSEvent.mouseLocation, dragging: false, gap: self.gap, suggestion: nil)
        }
        let height = CGFloat(173 + min(5, picker.list.others.count) * 42)
        let size = CGSize(width: min(478, display.visible.width - 12), height: min(height, display.visible.height - 12))
        let host = NSHostingView(rootView: PairPickerView(picker: picker).modaAppearance())
        host.sizingOptions = []
        setFrame(display.panelFrame(near: NSEvent.mouseLocation, size: size), display: false)
        contentView = host
        picker.onPreview?(picker.split)
        makeKeyAndOrderFront(nil)
    }

    @objc private func openBoard() { onArrange?() }

    private func clearBoard() {
        hideSuggestion?.invalidate()
        hideSuggestion = nil
        fillPicker = nil
        boardPicker = nil
        for preview in previews { preview.orderOut(nil) }
        previews.removeAll()
    }

    func showFill(_ model: FillPicker, previewsEnabled: Bool) {
        clearBoard()
        fillPicker = model
        dragging = false
        ignoresMouseEvents = false
        pickingOriginal = false
        hasShadow = true
        gap = model.board.gap
        screenInfo = model.zone.display
        let host = NSHostingView(rootView: FillView(picker: model, showPreviews: previewsEnabled).modaAppearance())
        host.sizingOptions = []
        contentView = host
        model.outline = { [weak self] frame in
            guard let self else { return }
            guard let frame, let display = screenInfo else { sourceOutline.orderOut(nil); return }
            sourceOutline.move(to: display.flipped(frame), animated: true)
        }
        model.identify = { [weak self] display in self?.identify(on: display) }
        model.changed = { [weak self, weak model] in
            guard let self, let model else { return }
            sourceOutline.orderOut(nil)
            let zone = model.zone
            let display = zone.display
            screenInfo = display
            let area = display.visible.insetBy(dx: 6, dy: 6)
            let target = display.flipped(zone.frame).intersection(area)
            let width = min(364, area.width)
            let reviewing = model.complete || model.choices.isEmpty
            let rows = reviewing ? model.selected.count : model.choices.count
            let rowHeight: CGFloat = reviewing ? 47 : 53
            let height = min(185 + rowHeight * CGFloat(min(3, max(1, rows))), area.height)
            let x = max(area.minX, min(target.midX - width / 2, area.maxX - width))
            let y = max(area.minY, min(target.midY - height / 2, area.maxY - height))
            setFrame(CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height), display: false)
            if model.interactive {
                outline.setStyle(.primary)
                outline.move(to: display.flipped(zone.frame), animated: true)
            }
        }
        model.changed?()
        if model.interactive { makeKeyAndOrderFront(nil) }
        else {
            // 初次建议只显示在空位里，输入仍交给刚放好的窗口。
            orderFrontRegardless()
            hideSuggestion = Timer.scheduledTimer(withTimeInterval: 7, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self, self.fillPicker?.interactive == false { self.onCancel?() }
                }
            }
        }
    }

    func engageFill() {
        guard let fillPicker, !fillPicker.interactive else { return }
        hideSuggestion?.invalidate()
        fillPicker.interactive = true
        makeKeyAndOrderFront(nil)
        fillPicker.changed?()
    }

    func showBoard(_ model: BoardPicker) {
        dragging = false
        ignoresMouseEvents = false
        gap = model.board.gap
        boardPicker = model
        screenInfo = model.anchor
        pickingOriginal = false
        hasShadow = true
        outline.orderOut(nil)
        model.preview = { [weak self, weak model] in
            guard let self, let model else { return }
            self.sourceOutline.orderOut(nil)
            for preview in self.previews { preview.orderOut(nil) }
            let indices = model.board.zones.indices.filter { model.assigned[$0] != nil || model.slot == $0 }
            for (position, index) in indices.enumerated() {
                let zone = model.board.zones[index]
                if position == self.previews.count { self.previews.append(PreviewOverlayPanel()) }
                let preview = self.previews[position]
                preview.setStyle(index == model.slot ? .primary : .companion)
                preview.move(to: zone.display.flipped(zone.frame), animated: true)
            }
        }
        model.outline = { [weak self] frame in
            guard let self else { return }
            guard let frame, let display = self.screenInfo else { self.sourceOutline.orderOut(nil); return }
            self.sourceOutline.move(to: display.flipped(frame), animated: true)
        }
        model.identify = { [weak self] display in self?.identify(on: display) }
        model.back = { [weak self, weak model] in
            guard let self, let model else { return }
            self.present(on: model.anchor, near: NSEvent.mouseLocation, dragging: false, gap: self.gap, suggestion: nil)
        }
        let host = NSHostingView(rootView: BoardView(picker: model).modaAppearance())
        host.sizingOptions = []
        let size = CGSize(width: min(496, model.anchor.visible.width - 12), height: min(472, model.anchor.visible.height - 12))
        setFrame(model.anchor.panelFrame(near: NSEvent.mouseLocation, size: size), display: false)
        contentView = host
        model.preview?()
        makeKeyAndOrderFront(nil)
    }

    private func identify(on display: Display) {
        for preview in previews { preview.orderOut(nil) }
        pickingOriginal = true
        outline.orderOut(nil)
        companion.orderOut(nil)
        sourceOutline.orderOut(nil)
        hasShadow = false
        let frame = display.visible
        setFrame(frame, display: false)
        let overlay = NSView(frame: CGRect(origin: .zero, size: frame.size))
        overlay.wantsLayer = true
        overlay.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.03).cgColor

        let badge = PaletteBackdropView(frame: CGRect(x: frame.width / 2 - 125, y: frame.height - 58, width: 250, height: 34))
        badge.cornerRadius = 10
        let label = NSTextField(labelWithString: tr("点选原窗口", "Click the original window"))
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = ModaTheme.nsInk
        label.alignment = .center
        label.drawsBackground = false
        label.frame = CGRect(x: 8, y: 7, width: 234, height: 20)
        badge.addSubview(label)
        overlay.addSubview(badge)
        contentView = overlay
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !pickingOriginal { engageFill() }
        if pickingOriginal, event.type == .leftMouseDown, let display = screenInfo {
            let point = convertPoint(toScreen: event.locationInWindow)
            screenInfo = nil
            orderOut(nil)
            let location = CGPoint(x: point.x, y: display.primaryTop - point.y)
            if let picker { onPick?(location, picker) }
            if let boardPicker { onPickZone?(location, boardPicker) }
            if let fillPicker { onPickFill?(location, fillPicker) }
            return
        }
        if event.type == .keyDown {
            if event.keyCode == 53 { onCancel?(); return }
            if pickingOriginal { return }
            if let picker { picker.handle(event.keyCode); return }
            if let boardPicker { boardPicker.handle(event.keyCode); return }
            if let fillPicker { fillPicker.handle(event.keyCode); return }
            if event.keyCode == 37 && adjustment == nil { openBoard(); return }
            if event.keyCode == 48 { beginComparison(); return }
        }
        super.sendEvent(event)
    }

    func preview(_ split: Split, on display: Display) {
        outline.setStyle(.primary)
        companion.setStyle(.companion)
        outline.move(to: display.flipped(split.first), animated: true)
        companion.move(to: display.flipped(split.second), animated: true)
    }

    func ask(_ request: Adjustment) {
        adjustment = request
        let display = request.display
        screenInfo = display
        dragging = false
        ignoresMouseEvents = false
        let box = PaletteBackdropView(frame: CGRect(x: 0, y: 0, width: 372, height: 108))
        box.cornerRadius = 14
        let title = NSTextField(labelWithString: request.title)
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = ModaTheme.nsInk
        title.frame = CGRect(x: 18, y: 67, width: 340, height: 22)
        let cancel = NSButton(title: tr("取消", "Cancel"), target: self, action: #selector(decline))
        let accept = NSButton(title: tr("调整两窗", "Fit both"), target: self, action: #selector(accept))
        cancel.frame = CGRect(x: 166, y: 14, width: 90, height: 32)
        accept.frame = CGRect(x: 252, y: 14, width: 108, height: 32)
        accept.keyEquivalent = "\r"
        let gap = Int(request.gap)
        let spacing = NSTextField(labelWithString: tr("间距 \(gap) 点", "\(gap) pt spacing"))
        spacing.textColor = ModaTheme.nsQuiet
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
        if let index = zoneIndex(at: point) { highlightZone(index) }
        else { highlight(tile(at: point)) }
    }

    private func zoneIndex(at point: CGPoint) -> ZoneIndex? {
        view.zone(at: view.convert(convertPoint(fromScreen: point), from: nil))
    }

    func zone(at point: CGPoint) -> (zone: Zone, boardID: UUID)? {
        guard let index = zoneIndex(at: point) else { return nil }
        return (view.target(index), view.contents.boards[index.board].id)
    }

    private func highlightZone(_ index: ZoneIndex) {
        guard index != view.activeZone else { return }
        let zone = view.target(index)
        view.activeZone = index
        view.selected = nil
        outline.setStyle(.primary)
        outline.move(to: zone.display.flipped(zone.frame), animated: true)
    }

    func tile(at point: CGPoint) -> Tile? {
        view.geometry.hit(view.convert(convertPoint(fromScreen: point), from: nil))
    }

    private func highlight(_ tile: Tile?) {
        guard tile != view.selected || view.activeZone != nil else { return }
        view.activeZone = nil
        view.selected = tile
        guard let tile, let display = screenInfo else { outline.orderOut(nil); return }
        let target = tile.frame(in: display.workArea, gap: gap)
        outline.setStyle(.primary)
        outline.move(to: display.flipped(target), animated: true)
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
        case 36, 76, 49:
            if let tile = view.selected { onSelect?(tile) }
            else if let index = view.activeZone { onZone?(view.target(index), view.contents.boards[index.board]) }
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
        clearBoard()
        picker = nil
        hasShadow = true
        pickingOriginal = false
        loading(false)
        sourceOutline.orderOut(nil)
        companion.orderOut(nil)
        outline.orderOut(nil)
        orderOut(nil)
        contentView = view
    }
}
