import AppKit
import ModaAppCore
import SwiftUI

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
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.preferredMaxLayoutWidth = max(1, min(500, area.width - 64))
        let size = label.intrinsicContentSize
        let box = NSView(frame: CGRect(x: 0, y: 0, width: ceil(size.width) + 40, height: max(46, ceil(size.height) + 24)))
        box.wantsLayer = true
        box.layer?.cornerRadius = 15
        box.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.97).cgColor
        label.frame = box.bounds.insetBy(dx: 18, dy: (box.frame.height - ceil(size.height)) / 2)
        box.addSubview(label)
        contentView = box
        setFrame(CGRect(x: area.midX - box.frame.width / 2, y: area.minY + 44,
                        width: box.frame.width, height: box.frame.height).integral, display: true)
        orderFrontRegardless()
        expiration = Timer.scheduledTimer(withTimeInterval: size.height > 24 ? 5 : 2.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.orderOut(nil) }
        }
    }
}

struct ZoneIndex: Equatable {
    let board: Int
    let zone: Int
}

final class PaletteView: NSView {
    var selected: Tile? { didSet { needsDisplay = true } }
    var suggestion: Tile? { didSet { needsDisplay = true } }
    var hover: ((Tile?) -> Void)?
    var choose: ((Tile) -> Void)?
    private var tracking: NSTrackingArea?
    override var isFlipped: Bool { true }
    var portrait = false
    var style: PaletteGeometry.Style = .keyboard
    var contents = StripContents() { didSet { needsDisplay = true } }
    var activeZone: ZoneIndex? { didSet { needsDisplay = true } }
    var selectZone: ((Zone) -> Void)?
    var hoverZone: ((ZoneIndex?) -> Void)?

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
        let radius: CGFloat = style == .demo ? 12 : 17
        let shell = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        NSColor(srgbRed: 0.975, green: 0.98, blue: 1, alpha: 0.98).setFill()
        shell.fill()
        NSColor.black.withAlphaComponent(0.1).setStroke()
        shell.stroke()
        for (boardIndex, board) in contents.boards.enumerated() {
            let projection = projection(for: boardIndex)
            for (index, zone) in board.zones.enumerated() {
                let frame = projection.zone(zone.frame)
                (ZoneIndex(board: boardIndex, zone: index) == activeZone ? accent : accent.withAlphaComponent(0.23)).setFill()
                NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4).fill()
            }
            if style == .drag {
                drawTitle(board.title, below: geometry.templateFrame(boardIndex), active: activeZone?.board == boardIndex)
            } else if style == .keyboard {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byTruncatingTail
                (board.title as NSString).draw(in: CGRect(x: 178, y: 130, width: max(0, bounds.width - 190), height: 19),
                    withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
            }
        }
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
            if style != .demo { drawTitle(choice?.name ?? tiles[0].groupName, below: group, active: choice != nil) }
        }
    }

    private func drawTitle(_ title: String, below group: CGRect, active: Bool) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let bounds = CGRect(x: group.minX - 2, y: group.maxY + 4, width: group.width + 4, height: 18)
        (title as NSString).draw(in: bounds, withAttributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: active ? accent : NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ])
    }
}

@MainActor
final class Palette: FloatingPanel {
    private let view = PaletteView()
    private let outline = FloatingPanel()
    private let companion = FloatingPanel()
    private let sourceOutline = FloatingPanel()
    private let compare = NSButton()
    private let arrange = NSButton()
    private var boardPicker: BoardPicker?
    private(set) var fillPicker: FillPicker?
    private var hideSuggestion: Timer?
    private var previews: [FloatingPanel] = []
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
        compare.contentTintColor = accent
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
        configure(outline, color: accent)
        configure(companion, color: NSColor(srgbRed: 0.04, green: 0.49, blue: 0.49, alpha: 1))
        configure(sourceOutline, color: .labelColor)
        sourceOutline.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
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
        arrange.title = tr("多窗布局…", "Arrange windows…")
        arrange.toolTip = tr("多窗布局（L）", "Arrange windows (L)")
        compare.title = tr("  与窗口并排　⇥", "  Pair with window　⇥")
        view.needsDisplay = true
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
        if busy { compare.title = tr("  正在查找窗口…", "  Finding windows…") }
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
            self.sourceOutline.setFrame(display.flipped(frame), display: false)
            self.sourceOutline.orderFrontRegardless()
        }
        picker.onIdentify = { [weak self] in self?.identify(on: display) }
        picker.onBack = { [weak self] in
            guard let self else { return }
            self.present(on: display, near: NSEvent.mouseLocation, dragging: false, gap: self.gap, suggestion: nil)
        }
        let height = CGFloat(173 + min(5, picker.list.others.count) * 42)
        let size = CGSize(width: min(478, display.visible.width - 12), height: min(height, display.visible.height - 12))
        let host = NSHostingView(rootView: PairPickerView(picker: picker))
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
        let host = NSHostingView(rootView: FillView(picker: model, showPreviews: previewsEnabled))
        host.sizingOptions = []
        contentView = host
        model.outline = { [weak self] frame in
            guard let self else { return }
            guard let frame, let display = screenInfo else { sourceOutline.orderOut(nil); return }
            sourceOutline.setFrame(display.flipped(frame), display: false)
            sourceOutline.orderFrontRegardless()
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
                outline.setFrame(display.flipped(zone.frame), display: false)
                outline.orderFrontRegardless()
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
                if position == self.previews.count { self.previews.append(FloatingPanel()) }
                let preview = self.previews[position]
                self.configure(preview, color: index == model.slot ? accent : .systemTeal)
                preview.setFrame(zone.display.flipped(zone.frame), display: false)
                preview.orderFrontRegardless()
            }
        }
        model.outline = { [weak self] frame in
            guard let self else { return }
            guard let frame, let display = self.screenInfo else { self.sourceOutline.orderOut(nil); return }
            self.sourceOutline.setFrame(display.flipped(frame), display: false)
            self.sourceOutline.orderFrontRegardless()
        }
        model.identify = { [weak self] display in self?.identify(on: display) }
        model.back = { [weak self, weak model] in
            guard let self, let model else { return }
            self.present(on: model.anchor, near: NSEvent.mouseLocation, dragging: false, gap: self.gap, suggestion: nil)
        }
        let host = NSHostingView(rootView: BoardView(picker: model))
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
        let label = NSTextField(labelWithString: tr("点选原窗口", "Click the original window"))
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.alignment = .center
        label.backgroundColor = .white
        label.drawsBackground = true
        label.frame = CGRect(x: frame.width / 2 - 125, y: frame.height - 56, width: 250, height: 26)
        overlay.addSubview(label)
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
        outline.setFrame(zone.display.flipped(zone.frame), display: false)
        outline.orderFrontRegardless()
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
