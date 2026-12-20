import AppKit
import ModaAppCore
import ModaDesign
import SwiftUI

@MainActor
private final class QuickPickerFooterState: ObservableObject {
    @Published var busy = false
    @Published var compareTitle = ""
    @Published var arrangeTitle = ""

    init() {
        refreshLanguage()
    }

    func refreshLanguage() {
        compareTitle = busy ? tr("正在查找窗口…", "Finding windows…") : tr("与窗口并排", "Pair with window")
        arrangeTitle = tr("多窗布局…", "Arrange windows…")
    }
}

private struct QuickPickerFooterView: View {
    @ObservedObject var state: QuickPickerFooterState
    let onCompare: () -> Void
    let onArrange: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onCompare) {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.system(size: 12, weight: .medium))
                        .accessibilityHidden(true)
                    Text(state.compareTitle)
                    KeyCap(text: "⇥", compact: true)
                }
            }
            .buttonStyle(ModaButtonStyle())
            .disabled(state.busy)
            .help(tr("与另一扇窗口并排对照（Tab）", "Pair with another window (Tab)"))

            Button(action: onArrange) {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.3.group")
                        .font(.system(size: 12, weight: .medium))
                        .accessibilityHidden(true)
                    Text(state.arrangeTitle)
                    KeyCap(text: "L", compact: true)
                }
            }
            .buttonStyle(ModaButtonStyle())
            .disabled(state.busy)
            .help(tr("多窗布局（L）", "Arrange windows (L)"))
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .modaAppearance()
    }
}

private struct AdjustmentPromptView: View {
    let request: Adjustment
    let onCancel: () -> Void
    let onAccept: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(ModaTheme.ink)
                .lineLimit(2)

            HStack(spacing: 8) {
                let gap = Int(request.gap)
                Text(tr("间距 \(gap) 点", "\(gap) pt spacing"))
                    .font(.system(size: 12))
                    .foregroundStyle(ModaTheme.quiet)
                    .monospacedDigit()
                Spacer()
                Button(tr("取消", "Cancel"), action: onCancel)
                    .buttonStyle(ModaButtonStyle())
                Button(tr("调整两窗", "Fit both"), action: onAccept)
                    .buttonStyle(ModaButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            ModaVisualEffectView(material: .popover, blendingMode: .behindWindow, state: .active, cornerRadius: 14)
        }
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ModaTheme.line, lineWidth: 0.75))
        .modaAppearance()
    }
}

@MainActor
final class QuickPickerPanel: FloatingPanel {
    private enum Flow {
        case none
        case palette
        case pair(PairPicker)
        case fill(FillPicker)
        case board(BoardPicker)
        case ask(Adjustment)
    }

    private let paletteView = PaletteView()
    private let footerState = QuickPickerFooterState()
    private lazy var footerHost: NSHostingView<QuickPickerFooterView> = {
        let host = NSHostingView(
            rootView: QuickPickerFooterView(
                state: footerState,
                onCompare: { [weak self] in self?.beginComparison() },
                onArrange: { [weak self] in self?.openBoard() }
            )
        )
        host.sizingOptions = []
        return host
    }()
    private let outline = PreviewOverlayPanel()
    private let companion = PreviewOverlayPanel()
    private let sourceOutline = PreviewOverlayPanel()
    private var previews: [PreviewOverlayPanel] = []
    private var hideSuggestion: Timer?
    private var flow: Flow = .none
    private var pickingOriginal = false
    private var lastBuiltInTile: Tile?

    var contentsFor: ((Display) -> StripContents)?
    var onArrange: (() -> Void)?
    var onZone: ((Zone, Board) -> Void)?
    var onPickFill: ((CGPoint, FillPicker) -> Void)?
    var onPickZone: ((CGPoint, BoardPicker) -> Void)?
    var onCompare: ((Tile) -> Void)?
    var onPick: ((CGPoint, PairPicker) -> Void)?
    var onAdjust: ((Adjustment) -> Void)?
    var onSelect: ((Tile) -> Void)?
    var onCancel: (() -> Void)?

    private(set) var screenInfo: Display?
    private var gap: CGFloat = 0

    var fillPicker: FillPicker? {
        if case .fill(let model) = flow { return model }
        return nil
    }

    var selectedTile: Tile? { paletteView.selected }
    var activeZone: ZoneIndex? { paletteView.activeZone }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override init() {
        super.init()
        hasShadow = true
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        paletteView.style = .keyboard
        paletteView.addSubview(footerHost)
        paletteView.selectZone = { [weak self] zone in
            guard let self, let index = paletteView.activeZone else { return }
            onZone?(zone, paletteView.contents.boards[index.board])
        }
        paletteView.hoverZone = { [weak self] index in
            guard let self, let index else { return }
            self.highlightZone(index)
        }
        paletteView.hover = { [weak self] tile in
            guard let self, let tile else { return }
            self.highlight(tile)
        }
        paletteView.choose = { [weak self] tile in
            self?.onSelect?(tile)
        }
        contentView = paletteView
        refreshLanguage()
        outline.setStyle(.primary)
        companion.setStyle(.companion)
        sourceOutline.setStyle(.source)
    }

    func refreshLanguage() {
        title = Action.layout.title
        footerState.refreshLanguage()
        paletteView.needsDisplay = true
    }

    @discardableResult
    func present(on display: Display, near point: CGPoint, gap: CGFloat, suggestion: Tile?) -> Bool {
        let contents = contentsFor?(display) ?? StripContents()
        guard contents.count > 0 else { dismiss(); return false }
        clearOverlays()
        flow = .palette
        pickingOriginal = false
        hasShadow = true
        screenInfo = display
        self.gap = gap
        ignoresMouseEvents = false
        contentView = paletteView
        paletteView.portrait = display.visible.height > display.visible.width
        paletteView.contents = contents
        paletteView.style = .keyboard
        paletteView.activeZone = nil
        let maxWidth = display.visible.width - 12
        let size = CGSize(width: min(588, maxWidth), height: contents.boards.isEmpty ? 148 : 226)
        let frame = display.panelFrame(near: point, size: size)
        setFrame(frame, display: true)
        footerHost.isHidden = false
        footerHost.frame = CGRect(x: 0, y: size.height - 46, width: size.width, height: 46)
        paletteView.suggestion = suggestion
        paletteView.selected = nil
        outline.orderOut(nil)
        makeKeyAndOrderFront(nil)
        let initial = suggestion ?? (paletteView.portrait ? .top : .left)
        lastBuiltInTile = initial
        highlight(initial)
        return true
    }

    func loading(_ busy: Bool) {
        footerState.busy = busy
        footerState.refreshLanguage()
    }

    private func beginComparison() {
        guard case .palette = flow else { return }
        onCompare?(paletteView.selected ?? lastBuiltInTile ?? (paletteView.portrait ? .top : .left))
    }

    private func openBoard() {
        onArrange?()
    }

    private func clearOverlays() {
        hideSuggestion?.invalidate()
        hideSuggestion = nil
        for preview in previews { preview.orderOut(nil) }
        previews.removeAll()
        companion.orderOut(nil)
        sourceOutline.orderOut(nil)
        outline.orderOut(nil)
    }

    func showPicker(_ picker: PairPicker) {
        clearOverlays()
        flow = .pair(picker)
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
            self.present(on: display, near: NSEvent.mouseLocation, gap: self.gap, suggestion: nil)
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

    func showFill(_ model: FillPicker, previewsEnabled: Bool) {
        clearOverlays()
        flow = .fill(model)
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
        if model.interactive {
            makeKeyAndOrderFront(nil)
        } else {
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
        clearOverlays()
        flow = .board(model)
        ignoresMouseEvents = false
        gap = model.board.gap
        screenInfo = model.anchor
        pickingOriginal = false
        hasShadow = true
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
            self.present(on: model.anchor, near: NSEvent.mouseLocation, gap: self.gap, suggestion: nil)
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
        clearOverlays()
        pickingOriginal = true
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

    func preview(_ split: Split, on display: Display) {
        outline.setStyle(.primary)
        companion.setStyle(.companion)
        outline.move(to: display.flipped(split.first), animated: true)
        companion.move(to: display.flipped(split.second), animated: true)
    }

    func ask(_ request: Adjustment) {
        clearOverlays()
        flow = .ask(request)
        let display = request.display
        screenInfo = display
        ignoresMouseEvents = false
        hasShadow = true
        let size = CGSize(width: 392, height: 112)
        let host = NSHostingView(
            rootView: AdjustmentPromptView(
                request: request,
                onCancel: { [weak self] in self?.decline() },
                onAccept: { [weak self] in self?.accept() }
            )
        )
        host.sizingOptions = []
        setFrame(display.panelFrame(near: NSEvent.mouseLocation, size: size), display: false)
        contentView = host
        preview(request.split, on: display)
        makeKeyAndOrderFront(nil)
    }

    private func decline() {
        onCancel?()
    }

    private func accept() {
        if case .ask(let adjustment) = flow {
            onAdjust?(adjustment)
        }
    }

    private func highlightZone(_ index: ZoneIndex) {
        guard index != paletteView.activeZone else { return }
        let zone = paletteView.target(index)
        paletteView.activeZone = index
        paletteView.selected = nil
        outline.setStyle(.primary)
        outline.move(to: zone.display.flipped(zone.frame), animated: true)
    }

    private func highlight(_ tile: Tile?) {
        guard tile != paletteView.selected || paletteView.activeZone != nil else { return }
        paletteView.activeZone = nil
        paletteView.selected = tile
        if let tile { lastBuiltInTile = tile }
        guard let tile, let display = screenInfo else { outline.orderOut(nil); return }
        let target = tile.frame(in: display.workArea, gap: gap)
        outline.setStyle(.primary)
        outline.move(to: display.flipped(target), animated: true)
    }

    private func flattenedZones() -> [ZoneIndex] {
        var list: [ZoneIndex] = []
        for (boardIndex, board) in paletteView.contents.boards.enumerated() {
            for zoneIndex in board.zones.indices {
                list.append(ZoneIndex(board: boardIndex, zone: zoneIndex))
            }
        }
        return list
    }

    private func preferredEntryZone(from tile: Tile) -> ZoneIndex? {
        let zones = flattenedZones()
        guard !zones.isEmpty else { return nil }
        guard let groupIndex = paletteView.geometry.groups.firstIndex(where: { $0.contains(tile) }) else {
            return zones[0]
        }
        let tileFrame = tile.frame(in: paletteView.geometry.group(groupIndex), gap: 3)
        return zones.min { lhs, rhs in
            let a = paletteView.zoneFrame(for: lhs) ?? .zero
            let b = paletteView.zoneFrame(for: rhs) ?? .zero
            let da = abs(a.midX - tileFrame.midX) + a.minY * 0.25
            let db = abs(b.midX - tileFrame.midX) + b.minY * 0.25
            return da < db
        }
    }

    private func neighborZone(from current: ZoneIndex, direction: Direction) -> ZoneIndex? {
        let zones = flattenedZones()
        guard let position = zones.firstIndex(of: current) else { return nil }
        switch direction {
        case .left:
            return zones[(position - 1 + zones.count) % zones.count]
        case .right:
            return zones[(position + 1) % zones.count]
        case .up, .down:
            guard let currentRect = paletteView.zoneFrame(for: current) else { return current }
            let candidates = zones.compactMap { index -> (ZoneIndex, CGRect)? in
                guard index != current, let rect = paletteView.zoneFrame(for: index) else { return nil }
                let overlapsHorizontally = rect.maxX > currentRect.minX + 1 && rect.minX < currentRect.maxX - 1
                let matchesDirection: Bool
                if direction == .up {
                    matchesDirection = overlapsHorizontally && rect.maxY <= currentRect.minY + 2
                } else {
                    matchesDirection = overlapsHorizontally && rect.minY >= currentRect.maxY - 2
                }
                return matchesDirection ? (index, rect) : nil
            }
            let best = candidates.min { lhs, rhs in
                let dyA = abs(lhs.1.midY - currentRect.midY)
                let dyB = abs(rhs.1.midY - currentRect.midY)
                let dxA = abs(lhs.1.midX - currentRect.midX)
                let dxB = abs(rhs.1.midX - currentRect.midX)
                return (dyA + dxA * 0.5) < (dyB + dxB * 0.5)
            }
            return best?.0
        }
    }

    func navigate(_ direction: Direction) {
        if let currentZone = paletteView.activeZone {
            if let next = neighborZone(from: currentZone, direction: direction) {
                highlightZone(next)
            } else if direction == .up {
                highlight(lastBuiltInTile ?? paletteView.suggestion ?? (paletteView.portrait ? .top : .left))
            }
            return
        }
        let current = paletteView.selected ?? paletteView.suggestion ?? (paletteView.portrait ? .top : .left)
        switch direction {
        case .left, .right:
            highlight(current.neighbor(direction, portrait: paletteView.portrait))
        case .up:
            highlight(current.neighbor(.up, portrait: paletteView.portrait))
        case .down:
            let hasBottomPair = current == .top || current == .topLeft || current == .topRight
            if hasBottomPair {
                highlight(current.neighbor(.down, portrait: paletteView.portrait))
            } else if let entryZone = preferredEntryZone(from: current) {
                highlightZone(entryZone)
            } else {
                highlight(current.neighbor(.down, portrait: paletteView.portrait))
            }
        }
    }

    @discardableResult
    func handleKeyCode(_ keyCode: UInt16) -> Bool {
        if keyCode == 53 {
            onCancel?()
            return true
        }
        if pickingOriginal { return true }
        switch flow {
        case .pair(let picker):
            picker.handle(keyCode)
            return true
        case .board(let model):
            model.handle(keyCode)
            return true
        case .fill(let model):
            model.handle(keyCode)
            return true
        case .ask:
            switch keyCode {
            case 36, 76: accept(); return true
            default: return false
            }
        case .palette:
            switch keyCode {
            case 37: openBoard(); return true
            case 48: beginComparison(); return true
            case 123: navigate(.left); return true
            case 124: navigate(.right); return true
            case 125: navigate(.down); return true
            case 126: navigate(.up); return true
            case 36, 76, 49:
                if let tile = paletteView.selected { onSelect?(tile) }
                else if let index = paletteView.activeZone { onZone?(paletteView.target(index), paletteView.contents.boards[index.board]) }
                return true
            default:
                return false
            }
        case .none:
            return false
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !pickingOriginal {
            engageFill()
        }
        if pickingOriginal, event.type == .leftMouseDown, let display = screenInfo {
            let point = convertPoint(toScreen: event.locationInWindow)
            let location = CGPoint(x: point.x, y: display.primaryTop - point.y)
            let currentFlow = flow
            pickingOriginal = false
            screenInfo = nil
            orderOut(nil)
            switch currentFlow {
            case .pair(let picker): onPick?(location, picker)
            case .board(let model): onPickZone?(location, model)
            case .fill(let model): onPickFill?(location, model)
            default: break
            }
            return
        }
        if event.type == .keyDown, handleKeyCode(event.keyCode) {
            return
        }
        super.sendEvent(event)
    }

    override func keyDown(with event: NSEvent) {
        if !handleKeyCode(event.keyCode) {
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func resignKey() {
        super.resignKey()
        if screenInfo != nil { onCancel?() }
    }

    func dismiss() {
        clearOverlays()
        flow = .none
        screenInfo = nil
        pickingOriginal = false
        hasShadow = true
        lastBuiltInTile = nil
        paletteView.activeZone = nil
        paletteView.selected = nil
        loading(false)
        orderOut(nil)
        contentView = paletteView
    }
}
