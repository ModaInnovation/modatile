import AppKit
import ModaAppCore

@MainActor
final class SnapDockPanel: FloatingPanel {
    private let stripView = PaletteView()
    private let outline = PreviewOverlayPanel()
    var contentsFor: ((Display) -> StripContents)?
    private(set) var screenInfo: Display?
    private var gap: CGFloat = 0

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override init() {
        super.init()
        hasShadow = true
        ignoresMouseEvents = true
        stripView.style = .drag
        contentView = stripView
        outline.setStyle(.primary)
    }

    func refreshLanguage() {
        title = Action.layout.title
        stripView.needsDisplay = true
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
    func present(on display: Display, gap: CGFloat, suggestion: Tile?) -> Bool {
        let contents = contentsFor?(display) ?? StripContents()
        guard contents.count > 0 else { dismiss(); return false }
        screenInfo = display
        self.gap = gap
        stripView.portrait = display.visible.height > display.visible.width
        stripView.contents = contents
        stripView.style = .drag
        stripView.activeZone = nil
        stripView.suggestion = suggestion
        stripView.selected = nil
        let maxWidth = display.visible.width - 12
        let size = contents.geometry(style: .drag, maxWidth: maxWidth, portrait: stripView.portrait).size
        setFrame(display.dragPanelFrame(size: size), display: true)
        outline.orderOut(nil)
        orderFrontRegardless()
        return true
    }

    func track(_ point: CGPoint) {
        if let index = zoneIndex(at: point) {
            highlightZone(index)
        } else {
            highlight(tile(at: point))
        }
    }

    private func zoneIndex(at point: CGPoint) -> ZoneIndex? {
        stripView.zone(at: stripView.convert(convertPoint(fromScreen: point), from: nil))
    }

    func zone(at point: CGPoint) -> (zone: Zone, boardID: UUID)? {
        guard let index = zoneIndex(at: point) else { return nil }
        return (stripView.target(index), stripView.contents.boards[index.board].id)
    }

    func tile(at point: CGPoint) -> Tile? {
        stripView.geometry.hit(stripView.convert(convertPoint(fromScreen: point), from: nil))
    }

    private func highlightZone(_ index: ZoneIndex) {
        guard index != stripView.activeZone else { return }
        let zone = stripView.target(index)
        stripView.activeZone = index
        stripView.selected = nil
        outline.setStyle(.primary)
        outline.move(to: zone.display.flipped(zone.frame), animated: true)
    }

    private func highlight(_ tile: Tile?) {
        guard tile != stripView.selected || stripView.activeZone != nil else { return }
        stripView.activeZone = nil
        stripView.selected = tile
        guard let tile, let display = screenInfo else { outline.orderOut(nil); return }
        let target = tile.frame(in: display.workArea, gap: gap)
        outline.setStyle(.primary)
        outline.move(to: display.flipped(target), animated: true)
    }

    func dismiss() {
        screenInfo = nil
        stripView.activeZone = nil
        stripView.selected = nil
        outline.orderOut(nil)
        orderOut(nil)
    }
}
