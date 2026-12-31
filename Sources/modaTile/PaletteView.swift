import AppKit
import ModaAppCore
import ModaDesign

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

// 子视图总是盖在父视图自己的 draw 之上，所以小格要画在毛玻璃之上的独立图层里。
final class PaletteCanvas: NSView {
    var paint: (() -> Void)?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) { paint?() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class PaletteView: NSView {
    private let backdrop = PaletteBackdropView()
    let canvas = PaletteCanvas()
    // 这里读回 needsDisplay 可能仍是 false，要按写入的值转给画布，否则布局条显示后高亮不更新。
    override var needsDisplay: Bool {
        get { super.needsDisplay }
        set {
            super.needsDisplay = newValue
            if newValue { canvas.needsDisplay = true }
        }
    }
    var selected: Tile? { didSet { needsDisplay = true } }
    var suggestion: Tile? { didSet { needsDisplay = true } }
    var hover: ((Tile?) -> Void)?
    var choose: ((Tile) -> Void)?
    private var tracking: NSTrackingArea?
    override var isFlipped: Bool { true }
    var portrait = false
    var style: PaletteGeometry.Style = .keyboard {
        didSet {
            backdrop.cornerRadius = 16
            // 设置页里的预览用实底，毛玻璃会透出设置窗口背后的内容。
            backdrop.isHidden = style == .demo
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
        backdrop.cornerRadius = 16
        addSubview(backdrop)
        canvas.autoresizingMask = [.width, .height]
        canvas.frame = bounds
        canvas.paint = { [weak self] in self?.drawContents() }
        addSubview(canvas)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        canvas.frame = bounds
    }

    override func accessibilityLabel() -> String? { Action.layout.title }
    override func accessibilityValue() -> Any? {
        if let activeZone, contents.boards.indices.contains(activeZone.board) {
            return "\(contents.boards[activeZone.board].title) · \(tr("区域 \(activeZone.zone + 1)", "Zone \(activeZone.zone + 1)"))"
        }
        return selected?.name
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func projection(for index: Int) -> ZoneProjection {
        contents.boards[index].projection(into: geometry.templateFrame(index), padding: 3, gutter: 2)
    }

    func zoneFrame(for index: ZoneIndex) -> CGRect? {
        guard contents.boards.indices.contains(index.board),
              contents.boards[index.board].zones.indices.contains(index.zone) else { return nil }
        return projection(for: index.board).zone(contents.boards[index.board].zones[index.zone].frame)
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

    private func drawContents() {
        let accent = ModaTheme.nsAccent
        let inactive = TileTheme.nsPaletteTileInactive
        let secondary = ModaTheme.nsQuiet

        if style == .demo {
            let base = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
            ModaTheme.nsCard.setFill()
            base.fill()
            ModaTheme.nsLine.setStroke()
            base.stroke()
        }

        for (boardIndex, board) in contents.boards.enumerated() {
            let projection = projection(for: boardIndex)
            let boardActive = activeZone?.board == boardIndex
            drawPlate(geometry.templateFrame(boardIndex), active: boardActive)
            for (index, zone) in board.zones.enumerated() {
                let frame = projection.zone(zone.frame)
                (ZoneIndex(board: boardIndex, zone: index) == activeZone ? accent : inactive).setFill()
                NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4).fill()
            }
            if style != .keyboard {
                drawTitle(board.title, below: geometry.templateFrame(boardIndex), active: boardActive)
            } else if style == .keyboard {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byTruncatingTail
                let label: String
                if boardActive, let zoneNumber = activeZone?.zone {
                    label = "\(board.title) · \(tr("区域 \(zoneNumber + 1)", "Zone \(zoneNumber + 1)"))"
                } else {
                    label = board.title
                }
                (label as NSString).draw(
                    in: CGRect(x: 178, y: 129, width: max(0, bounds.width - 190), height: 20),
                    withAttributes: [
                        .font: NSFont.systemFont(ofSize: 13, weight: boardActive ? .semibold : .medium),
                        .foregroundColor: boardActive ? accent : ModaTheme.nsInk,
                        .paragraphStyle: paragraph,
                    ]
                )
            }
        }
        for (index, tiles) in geometry.groups.enumerated() {
            let group = geometry.group(index)
            let choice = tiles.first { $0 == selected }
            drawPlate(group, active: choice != nil)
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
            drawTitle(choice?.name ?? tiles[0].groupName, below: group, active: choice != nil, secondary: secondary)
        }
    }

    private func drawPlate(_ frame: CGRect, active: Bool) {
        let plate = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        TileTheme.nsPalettePlate.setFill()
        plate.fill()
        (active ? ModaTheme.nsAccent.withAlphaComponent(0.7) : TileTheme.nsPalettePlateBorder).setStroke()
        plate.lineWidth = 1
        plate.stroke()
    }

    private func drawTitle(_ title: String, below group: CGRect, active: Bool, secondary: NSColor = ModaTheme.nsQuiet) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let demo = style == .demo, overhang = geometry.spacing / 2 - 2
        let bounds = CGRect(x: group.minX - overhang, y: group.maxY + (demo ? 3 : 4), width: group.width + overhang * 2, height: demo ? 15 : 18)
        (title as NSString).draw(in: bounds, withAttributes: [
            .font: NSFont.systemFont(ofSize: demo ? 10.5 : 12, weight: .medium),
            .foregroundColor: active ? ModaTheme.nsAccent : secondary,
            .paragraphStyle: paragraph,
        ])
    }
}
