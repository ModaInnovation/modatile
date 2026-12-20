import AppKit
import ModaAppCore

enum Trigger: String, CaseIterable {
    case automatic, shift, control, command, off
    var label: String {
        switch self {
        case .automatic: tr("自动显示", "Automatic")
        case .shift: "⇧ Shift"
        case .control: "⌃ Control"
        case .command: "⌘ Command"
        case .off: tr("关闭", "Off")
        }
    }
    var flag: NSEvent.ModifierFlags {
        switch self {
        case .shift: .shift
        case .control: .control
        case .command: .command
        case .automatic, .off: []
        }
    }
    func held(_ flags: NSEvent.ModifierFlags) -> Bool {
        let modifiers = flags.intersection([.control, .option, .shift, .command])
        if self == .automatic { return modifiers.isEmpty || modifiers == .shift }
        return self != .off && modifiers == flag
    }
}

@MainActor
final class PlacementController {
    final class Drag {
        let start: CGPoint
        let original: Snapshot
        let allowPointerDrag: Bool
        var checking = false
        var cancelled = false
        var engaged = false
        var display: Display?
        var startedUnderPanel = false
        var edgeTile: Tile?
        var stripRequestedByHotZone = false
        var cachedStripScreen: Display?
        var cachedStripGap: CGFloat?
        var cachedStripWidth: CGFloat = 588
        var cachedHasStripContents = false

        init(start: CGPoint, original: Snapshot, allowPointerDrag: Bool) {
            self.start = start
            self.original = original
            self.allowPointerDrag = allowPointerDrag
        }

        @discardableResult
        func transition(to screen: Display) -> Bool {
            guard display != screen else { return false }
            display = screen
            edgeTile = nil
            stripRequestedByHotZone = false
            return true
        }
    }

    let templates: Templates
    private let windows = WindowService()
    private let panel = Palette()
    private let feedback = Feedback()
    private var drag: Drag?
    private var mouseMonitor: Any?
    private var escapeMonitor: Any?
    private var timer: Timer?
    private var keyboardTarget: Snapshot?
    private var lookup: Task<Void, Never>?
    var comparing: Bool { history.comparing }
    private var generation = 0
    private var lastCancellationWasDisplayChange = false
    private var applying = false
    private var history = PlacementHistory()
    private var cycleState = TileCycleState()
    private var pendingDirectActions: [(action: Action, app: NSRunningApplication)] = []
    private var last: Placement? { history.last }
    var needsAccess: ((NSRunningApplication?) -> Void)?
    var layoutShortcut: (() -> String?)?
    var undoShortcut: (() -> String?)?
    var gap: CGFloat = 10
    var trigger: Trigger = .automatic
    var edgeSnapEnabled = true
    var alwaysShowStripOnDrag = false
    var confirmMinSizeAdjustment = false
    var fillMode: FillMode = .off
    var canUndo: Bool { !history.undo.isEmpty && !applying }
    var canRecall: Bool { !history.group.isEmpty && !applying }
    func groupStatus() async throws -> [GroupMemberStatus] {
        try await windows.groupStatus(history.group)
    }
    var canContinue: Bool { history.continuation != nil && !applying }
    var needsMain: Bool { history.needsMain && canRecall }

    init(templates: Templates) {
        self.templates = templates
        panel.contentsFor = { [weak self] screen, dragging in
            guard let self else { return StripContents() }
            let screens = Display.current()
            if dragging {
                return templates.strip(on: screen, screens: screens, gap: gap, separateSpaces: NSScreen.screensHaveSeparateSpaces)
            }
            let quick = templates.quickLayout(on: screen, screens: screens, gap: gap)
            return StripContents(boards: [quick].compactMap { $0 })
        }
        panel.onArrange = { [weak self] in self?.arrange() }
        panel.onPickFill = { [weak self] point, picker in self?.identifyFill(at: point, picker: picker) }
        panel.onZone = { [weak self] zone, board in
            guard let self, let target = self.keyboardTarget else { return }
            self.placeZones([Assignment(snapshot: target, zone: zone)], board: board)
        }
        panel.onPickZone = { [weak self] point, model in self?.identifyWindow(at: point, model: model) }
        panel.onCompare = { [weak self] in self?.compare(tile: $0) }
        panel.onPick = { [weak self] point, picker in self?.identify(at: point, picker: picker) }
        panel.onCancel = { [weak self] in self?.cancel() }
        panel.onSelect = { [weak self] tile in self?.confirm(tile) }
    }

    func start() {
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown]) { [weak self] event in
            guard let self else { return }
            switch event.type {
            case .leftMouseDown: self.mouseDown(event)
            case .leftMouseUp: self.mouseUp(at: self.location(of: event), flags: event.modifierFlags)
            default: self.cancel()
            }
        }
    }

    func stop() {
        cancel()
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
    }

    func refreshLanguage() {
        cancel()
        panel.refreshLanguage()
        feedback.orderOut(nil)
    }

    func screenChanged() {
        cancel(forDisplayChange: true)
    }

    func cancel() {
        cancel(forDisplayChange: false)
    }

    private func cancel(forDisplayChange: Bool, clearQueue: Bool = true) {
        lookup?.cancel()
        lookup = nil
        generation += 1
        lastCancellationWasDisplayChange = forDisplayChange
        keyboardTarget = nil
        drag = nil
        if clearQueue { pendingDirectActions.removeAll() }
        timer?.invalidate()
        timer = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        panel.dismiss()
    }

    private func wasCancelledByDisplayChange(_ current: Int) -> Bool {
        current != generation && lastCancellationWasDisplayChange
    }

    func performDirect(_ action: Action, for app: NSRunningApplication?) {
        guard let app, app.processIdentifier != getpid() else { report(WindowProblem.unavailable); return }
        if applying {
            if pendingDirectActions.count < 6 {
                pendingDirectActions.append((action, app))
            }
            return
        }
        runDirect(action, for: app)
    }

    private func drainPendingDirectActions() {
        guard !applying, !pendingDirectActions.isEmpty else { return }
        let next = pendingDirectActions.removeFirst()
        runDirect(next.action, for: next.app)
    }

    private func runDirect(_ action: Action, for app: NSRunningApplication) {
        cancel(forDisplayChange: false, clearQueue: false)
        if action == .restore {
            restoreOriginal(for: app)
            return
        }
        if action == .previousDisplay || action == .nextDisplay {
            moveDisplay(for: app, direction: action == .nextDisplay ? 1 : -1)
            return
        }
        let current = generation
        applying = true
        Task { [self] in
            defer {
                applying = false
                drainPendingDirectActions()
            }
            do {
                let target = try await windows.focused(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
                let screens = Display.current()
                guard current == generation, let screen = Display.containing(target.frame, in: screens) else { return }
                let tile: Tile
                switch action {
                case .leftHalf:
                    tile = cycleState.next(side: .left, windowKey: PlacementHistory.windowKey(for: target))
                case .rightHalf:
                    tile = cycleState.next(side: .right, windowKey: PlacementHistory.windowKey(for: target))
                case .topHalf:
                    cycleState.reset(); tile = .top
                case .bottomHalf:
                    cycleState.reset(); tile = .bottom
                case .fill:
                    cycleState.reset(); tile = .fill
                case .center:
                    cycleState.reset(); tile = .center
                case .topLeft:
                    cycleState.reset(); tile = .topLeft
                case .topRight:
                    cycleState.reset(); tile = .topRight
                case .bottomLeft:
                    cycleState.reset(); tile = .bottomLeft
                case .bottomRight:
                    cycleState.reset(); tile = .bottomRight
                default:
                    return
                }
                var result = try await windows.placeDirect(target, tile: tile, display: screen, gap: gap)
                result.trackSource(in: screens)
                let desired = tile.frame(in: screen.workArea, gap: gap)
                if !result.after.matches(target.frame) {
                    let preset = LayoutPreset.allCases.first { $0.tiles.contains(tile) }
                    let board = preset.map { Board($0, on: screen, gap: gap) }
                    history.record([result], as: .placement, continuing: board, zone: desired)
                }
                if !result.after.matches(desired, tolerance: 3) {
                    showSmartFitHUD(on: screen)
                }
            } catch {
                if current == generation { report(error, app: app) }
            }
        }
    }

    func applyQuickTile(_ tile: Tile, for app: NSRunningApplication?) {
        guard !applying else { return }
        cancel()
        guard let app, app.processIdentifier != getpid() else { report(WindowProblem.unavailable); return }
        let current = generation
        applying = true
        Task { [self] in
            defer {
                applying = false
                drainPendingDirectActions()
            }
            do {
                let target = try await windows.focused(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
                let screens = Display.current()
                guard current == generation, let screen = Display.containing(target.frame, in: screens) else { return }
                cycleState.reset()
                var result = try await windows.placeDirect(target, tile: tile, display: screen, gap: gap)
                result.trackSource(in: screens)
                let desired = tile.frame(in: screen.workArea, gap: gap)
                if !result.after.matches(target.frame) {
                    history.record([result], as: .placement)
                }
                if !result.after.matches(desired, tolerance: 3) {
                    showSmartFitHUD(on: screen)
                }
            } catch {
                if current == generation { report(error, app: app) }
            }
        }
    }

    private func moveDisplay(for app: NSRunningApplication, direction: Int) {
        let current = generation
        applying = true
        Task { [self] in
            defer {
                applying = false
                drainPendingDirectActions()
            }
            do {
                let target = try await windows.focused(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
                let screens = Display.current()
                guard current == generation, let source = Display.containing(target.frame, in: screens) else { return }
                guard let destination = Display.adjacent(to: source, in: screens, direction: direction) else {
                    feedback.show(tr("当前仅连接一个显示器。", "Only one display is connected."), on: source)
                    return
                }
                cycleState.reset()
                var result = try await windows.moveToDisplay(target, from: source, to: destination, gap: gap)
                result.trackSource(in: screens)
                if !result.after.matches(target.frame) {
                    history.record([result], as: .placement)
                }
            } catch {
                if current == generation { report(error, app: app) }
            }
        }
    }

    func restoreOriginal(for app: NSRunningApplication?) {
        guard !applying else { return }
        cancel(forDisplayChange: false, clearQueue: false)
        guard let app, app.processIdentifier != getpid() else { report(WindowProblem.unavailable); return }
        let current = generation
        applying = true
        Task { [self] in
            defer {
                applying = false
                drainPendingDirectActions()
            }
            do {
                let target = try await windows.focused(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
                guard current == generation else { return }
                let key = PlacementHistory.windowKey(for: target)
                guard let original = history.originalFrame(for: key) else {
                    feedback.show(tr("这扇窗口没有已保存的原始尺寸。", "No saved original size for this window."), on: Display.containing(target.frame, in: Display.current()))
                    return
                }
                let restoreSnapshot = Snapshot(window: target.window, frame: original, desktopID: target.desktopID)
                try await windows.restore(restoreSnapshot)
                history.clearOriginalFrame(for: key)
                cycleState.reset()
            } catch {
                if current == generation { report(error, app: app) }
            }
        }
    }

    private func showSmartFitHUD(on screen: Display?) {
        let hint = undoShortcut?().map { " · \($0) " + tr("撤销", "to undo") } ?? ""
        feedback.show(
            tr("已贴合最小宽度\(hint)", "Fitted to minimum size\(hint)"),
            on: screen,
            tone: .info,
            actionTitle: canUndo ? tr("撤销", "Undo") : nil,
            action: canUndo ? { [weak self] in self?.undo() } : nil
        )
    }

    private func report(_ error: Error, on display: Display? = nil, app: NSRunningApplication? = nil, drag: Bool = false) {
        if let problem = error as? WindowProblem, problem == .permission { needsAccess?(app); return }
        var message = error.localizedDescription
        if drag, let combo = layoutShortcut?() { message += tr("可试试 \(combo)。", " Try \(combo).") }
        feedback.show(message, on: display)
    }

    func choose(for app: NSRunningApplication?) {
        guard !applying else { return }
        if panel.fillPicker?.interactive == false { panel.engageFill(); return }
        let showing = panel.isVisible
        cancel()
        guard !showing else { return }
        guard let app, app.processIdentifier != getpid() else { report(WindowProblem.unavailable); return }
        let current = generation
        Task { [self] in
            do {
                let target = try await windows.focused(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
                guard current == generation, let screen = Display.containing(target.frame, in: Display.current()) else { return }
                let suggestion = await windows.suggestion(last, for: target, on: screen, gap: gap)
                guard current == generation else { return }
                keyboardTarget = target
                let mouse = NSEvent.mouseLocation
                let anchor = screen.visible.contains(mouse) ? mouse : CGPoint(x: screen.visible.midX, y: screen.visible.midY)
                panel.present(on: screen, near: anchor, dragging: false, gap: gap, suggestion: suggestion)
            } catch {
                if current == generation { report(error, app: app) }
            }
        }
    }

    private func arrange() {
        guard let target = keyboardTarget, let display = panel.screenInfo, lookup == nil else { return }
        openBoard(for: target, on: display)
    }

    func continueArranging(draft: [Int: Snapshot] = [:]) {
        guard canContinue, let last, last.desktopID != nil, let continuation = history.continuation else { return }
        cancel()
        let screens = Display.current()
        guard continuation.board.displays.allSatisfy({ screens.containsDisplay($0, sameGeometry: true) }),
              continuation.board.gap == gap,
              let display = screens.display(matching: last.display, sameGeometry: true) else {
            report(WindowProblem.changed)
            return
        }
        let target = last.current
        keyboardTarget = target
        openBoard(for: target, on: display, continuing: continuation, draft: draft)
    }

    private func suggestWindows() {
        guard fillMode != .off, let first = last, let continuation = history.continuation else { return }
        let current = generation
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            guard let self, self.panel.fillPicker?.interactive != true else { return }
            self.cancel()
        }
        lookup = Task { [self] in
            defer {
                if generation == current {
                    lookup = nil
                    if panel.fillPicker == nil { cancel() }
                }
            }
            do {
                // 首窗落位后再查找，快速连续拖窗或继续输入时取消建议。
                try await Task.sleep(for: .milliseconds(110))
                let screens = Display.current()
                guard continuation.board.displays.allSatisfy({ screens.containsDisplay($0, sameGeometry: true) }),
                      continuation.board.gap == gap else { return }
                let list = try await windows.candidates(for: first.current, on: nil, screens: screens)
                try Task.checkCancellation()
                try await windows.validate(first.current)
                guard generation == current, !applying, front == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                      let picker = FillPicker(board: continuation.board, initial: continuation.index, first: first,
                                              list: list, screens: screens, desktop: DesktopWindow.current()) else { return }
                picker.shortcut = layoutShortcut?()
                picker.singleClickApply = true
                picker.cancel = { [weak self] in self?.cancel() }
                picker.expand = { [weak self, weak picker] in
                    guard let picker else { return }
                    self?.continueArranging(draft: picker.selected)
                }
                picker.confirm = { [weak self, weak picker] in
                    if let picker { self?.fill(picker) }
                }
                panel.showFill(picker, previewsEnabled: fillMode == .previews)
            } catch {
                // 建议阶段被取消或首窗已改变时，保留单窗操作。
                return
            }
        }
    }

    private func identifyFill(at point: CGPoint, picker: FillPicker) {
        let current = generation
        lookup = Task { [self] in
            defer { if current == generation { lookup = nil } }
            try? await Task.sleep(for: .milliseconds(50))
            guard current == generation else { return }
            let hit = await windows.underPointer(point, titleBarOnly: false)
            guard current == generation else { return }
            picker.identifyOriginal(hit)
            panel.showFill(picker, previewsEnabled: fillMode == .previews)
        }
    }

    private func fill(_ picker: FillPicker) {
        let assignments = picker.assignments
        guard !applying, !assignments.isEmpty, panel.fillPicker === picker else { return }
        let screens = Display.current()
        guard picker.screens == screens, picker.board.gap == gap else { cancel(); report(WindowProblem.changed); return }
        let first = picker.first
        cancel()
        let current = generation
        applying = true
        Task { [self] in
            defer { applying = false }
            do {
                let placed = try await windows.placeZones(assignments, screens: screens, anchoredBy: first)
                // 补位不重写首窗。保留最初拖动前的位置，供整组一次撤销。
                let group = [first] + placed
                if current != generation {
                    guard wasCancelledByDisplayChange(current) else { return }
                    history.record(group, as: .layout)
                    return
                }
                history.record(group, as: .layout)
                if current == generation { _ = await windows.foreground(group) }
            } catch { if current == generation { report(error, on: first.display) } }
        }
    }

    private func openBoard(for target: Snapshot, on display: Display, continuing: (board: Board, index: Int)? = nil,
                           draft: [Int: Snapshot] = [:]) {
        let current = generation
        panel.loading(true)
        lookup = Task { [self] in
            defer {
                if current == generation { lookup = nil; panel.loading(false) }
            }
            do {
                let screens = Display.current()
                let list = try await windows.candidates(for: target, on: nil, screens: screens)
                guard generation == current else { return }
                var boards = templates.boards(on: display, screens: screens, gap: gap, separateSpaces: NSScreen.screensHaveSeparateSpaces)
                if let continuing {
                    boards.removeAll { $0.id == continuing.board.id }
                    boards.insert(continuing.board, at: 0)
                }
                let picker = BoardPicker(boards: boards, list: list, anchor: display, screens: screens, initialZone: continuing?.index)
                let first = continuing == nil ? nil : last
                for (slot, snapshot) in draft.sorted(by: { $0.key < $1.key }) {
                    guard let index = picker.candidates.firstIndex(where: { $0.snapshot == snapshot }) else { continue }
                    picker.select(slot)
                    picker.assign(index, identified: true)
                }
                picker.confirm = { [weak self, weak picker] entries in
                    self?.placeZones(entries, board: picker?.board, extending: first)
                }
                panel.showBoard(picker)
            } catch {
                if generation == current { report(error, on: display) }
            }
        }
    }

    private func identifyWindow(at point: CGPoint, model: BoardPicker) {
        let current = generation
        Task { [self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard current == generation else { return }
            let hit = await windows.underPointer(point, titleBarOnly: false)
            guard current == generation else { return }
            panel.showBoard(model)
            if let hit, let index = model.candidates.firstIndex(where: { $0.snapshot.window == hit.window }) {
                model.assign(index, identified: true)
            } else { report(WindowProblem.unavailable) }
        }
    }

    private func placeZones(_ entries: [Assignment], afterDrag: Bool = false, board: Board? = nil,
                            extending original: Placement? = nil) {
        guard !applying, let first = entries.first else { return }
        let target = keyboardTarget?.window
        cancel()
        let current = generation
        applying = true
        Task { [self] in
            defer { applying = false }
            if afterDrag { try? await Task.sleep(for: .milliseconds(45)) }
            let screens = Display.current()
            guard current == generation,
                  entries.allSatisfy({ $0.zone.screens.allSatisfy { screens.containsDisplay($0, sameGeometry: true) } }) else { return }
            do {
                var placed = try await windows.placeZones(entries, afterDrag: afterDrag, screens: screens)
                if let original { placed = placed.map { $0.extending(original) } }
                if current != generation {
                    // 屏幕在写入期间变化时，保留已完成的落位，供下一次撤销局部恢复。
                    guard wasCancelledByDisplayChange(current) else { return }
                    history.record(placed, as: .layout)
                    return
                }
                history.record(placed, as: .layout, continuing: board, zone: first.zone.frame)
                if current == generation, placed.count == 1 { suggestWindows() }
                if current == generation, target == first.snapshot.window { _ = await windows.foreground(placed) }
            } catch { if current == generation { report(error, on: first.zone.display) } }
        }
    }

    private func compare(tile: Tile) {
        guard let target = keyboardTarget, let display = panel.screenInfo, lookup == nil else { return }
        let current = generation
        panel.loading(true)
        lookup = Task { [self] in
            defer {
                if current == generation { lookup = nil; panel.loading(false) }
            }
            do {
                let list = try await windows.candidates(for: target, on: display, screens: Display.current())
                guard generation == current else { return }
                guard !list.others.isEmpty else {
                    feedback.show(tr("此桌面没有其他可排列的窗口，请检查 App 授权。",
                                     "No other windows available on this desktop. Check app access."), on: display)
                    return
                }
                let picker = PairPicker(list: list, display: display, gap: gap, tile: tile)
                picker.onConfirm = { [weak self] in self?.adjust($0, compare: true) }
                panel.showPicker(picker)
            } catch {
                if generation == current { report(error, on: display) }
            }
        }
    }

    private func identify(at point: CGPoint, picker: PairPicker) {
        let current = generation
        Task { [self] in
            // 等窗口服务器移除点选层，再命中下方的真实窗口。
            try? await Task.sleep(for: .milliseconds(50))
            guard current == generation else { return }
            let hit = await windows.underPointer(point, titleBarOnly: false)
            guard current == generation else { return }
            panel.showPicker(picker)
            if let hit, let index = picker.list.others.firstIndex(where: { $0.snapshot.window == hit.window }) {
                picker.select(index, identified: true)
            } else {
                feedback.show(tr("请点选列表中的另一扇普通窗口。", "Choose another window from the list."), on: picker.display)
            }
        }
    }

    private func confirm(_ tile: Tile) {
        guard let target = keyboardTarget, let display = panel.screenInfo else { return }
        let pair = last?.tile.pair == tile ? last : nil
        cancel()
        apply(target, tile: tile, screen: display, afterDrag: false, pair: pair)
    }

    private func location(of event: NSEvent) -> CGPoint {
        guard let top = NSScreen.screens.first?.frame.maxY, let point = event.cgEvent?.location else {
            return NSEvent.mouseLocation
        }
        return CGPoint(x: point.x, y: top - point.y)
    }

    private func mouseDown(_ event: NSEvent) {
        if panel.isVisible && !panel.dragging && panel.fillPicker == nil { cancel(); return }
        cancel()
        guard trigger != .off, !applying, let top = NSScreen.screens.first?.frame.maxY else { return }
        let start = location(of: event)
        let current = generation
        Task { [self] in
            let point = CGPoint(x: start.x, y: top - start.y)
            guard let target = await windows.underPointer(point), current == generation,
                  NSEvent.pressedMouseButtons & 1 != 0 else { return }
            let allowPointerDrag = await windows.pointerHitUnavailable(at: point)
            guard current == generation else { return }
            drag = Drag(start: point, original: target, allowPointerDrag: allowPointerDrag)
            // 只在按住标题栏时采样。系统拖动跟踪期间，AppKit 可能合并或省略鼠标事件。
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sample() }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
            sample()
        }
    }

    private func sample() {
        guard let drag else { return }
        let point = NSEvent.mouseLocation
        let flags = NSEvent.modifierFlags
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            // 优先采用 mouseUp 事件里的坐标与修饰键。若系统拖动吞掉事件，按最后一次按住时的状态补交。
            timer?.invalidate()
            timer = nil
            let held = drag.engaged ? trigger.flag : flags
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
                guard let self, self.drag === drag else { return }
                self.mouseUp(at: point, flags: held)
            }
            return
        }
        guard !drag.cancelled else { return }
        guard trigger.held(flags) else {
            if drag.engaged { panel.dismiss() }
            drag.engaged = false
            return
        }
        guard !drag.checking else { return }
        let screens = Display.current()
        guard let screen = screens.first(where: { $0.frame.contains(point) }) else { return }
        let useLegacyImmediateStrip = alwaysShowStripOnDrag || trigger != .automatic
        if drag.engaged {
            // 跨屏时同步更新 drag.display 并清理上一屏残留的 Dock/Edge 预览。
            if drag.transition(to: screen) {
                panel.hideEdgePreview()
                if panel.isVisible && panel.screenInfo != screen {
                    panel.dismiss()
                }
            }
            if !useLegacyImmediateStrip {
                if drag.cachedStripScreen != screen || drag.cachedStripGap != gap {
                    let contents = templates.strip(on: screen, screens: screens, gap: gap, separateSpaces: NSScreen.screensHaveSeparateSpaces)
                    let width = contents.geometry(style: .drag, maxWidth: screen.visible.width - 12, portrait: screen.visible.height > screen.visible.width).width
                    drag.cachedStripScreen = screen
                    drag.cachedStripGap = gap
                    drag.cachedStripWidth = width
                    drag.cachedHasStripContents = contents.count > 0
                }
                let hit = EdgeSnapDetector.zone(
                    for: point,
                    in: screen,
                    screens: screens,
                    stripWidth: drag.cachedStripWidth,
                    hasStripContents: drag.cachedHasStripContents
                )
                if panel.isVisible {
                    if drag.startedUnderPanel && panel.frame.contains(point) { return }
                    drag.startedUnderPanel = false
                    if panel.frame.contains(point) {
                        panel.track(point)
                        return
                    }
                    // Dock 展开后横向拖向顶角/翼区时主动收起 Dock 并切入 Edge Snap 预览。
                    if case .tile(let tile) = hit, edgeSnapEnabled {
                        panel.dismiss()
                        drag.stripRequestedByHotZone = false
                        drag.edgeTile = tile
                        panel.showEdgePreview(tile, on: screen, gap: gap)
                        return
                    }
                    if point.y < panel.frame.minY - 48 {
                        panel.dismiss()
                        drag.stripRequestedByHotZone = false
                        drag.edgeTile = nil
                    } else {
                        panel.track(point)
                        return
                    }
                }
                if let hit {
                    switch hit {
                    case .stripDock:
                        drag.edgeTile = nil
                        drag.stripRequestedByHotZone = true
                        if !panel.isVisible || panel.screenInfo != screen {
                            let suggestion = last.flatMap { $0.tile.pair }
                            _ = panel.present(on: screen, near: point, dragging: true, gap: gap, suggestion: suggestion)
                            drag.startedUnderPanel = false
                        }
                        panel.track(point)
                    case .tile(let tile):
                        if edgeSnapEnabled {
                            if panel.isVisible { panel.dismiss() }
                            drag.stripRequestedByHotZone = false
                            drag.edgeTile = tile
                            panel.showEdgePreview(tile, on: screen, gap: gap)
                        } else {
                            drag.edgeTile = nil
                            panel.hideEdgePreview()
                        }
                    }
                } else {
                    drag.edgeTile = nil
                    panel.hideEdgePreview()
                }
                return
            } else if panel.isVisible && panel.screenInfo == screen {
                if drag.startedUnderPanel && panel.frame.contains(point) { return }
                drag.startedUnderPanel = false
                panel.track(point)
                return
            }
        }
        if panel.screenInfo != screen { panel.dismiss() }
        let pointer = CGPoint(x: point.x, y: screen.primaryTop - point.y)
        guard hypot(pointer.x - drag.start.x, pointer.y - drag.start.y) >= 3 else { return }
        drag.checking = true
        Task { [self] in
            defer { drag.checking = false }
            if !drag.engaged {
                do {
                    let origin = DragOrigin(frame: drag.original.frame, point: drag.start)
                    guard try await windows.isMoving(drag.original.window, from: origin, pointer: pointer,
                                                     allowPointerDrag: drag.allowPointerDrag), self.drag === drag else { return }
                } catch {
                    guard self.drag === drag else { return }
                    cancel()
                    report(error, on: screen, drag: true)
                    return
                }
            }
            let suggestion = await windows.suggestion(last, for: drag.original, on: screen, gap: gap)
            guard self.drag === drag, !drag.cancelled, trigger.held(NSEvent.modifierFlags),
                  NSEvent.pressedMouseButtons & 1 != 0, screen.frame.contains(NSEvent.mouseLocation) else { return }
            drag.engaged = true
            drag.display = screen
            if useLegacyImmediateStrip {
                guard panel.present(on: screen, near: point, dragging: true, gap: gap, suggestion: suggestion) else {
                    drag.startedUnderPanel = false
                    return
                }
                // 起拖点本身位于布局条下方时，先离开再进入，避免普通移窗误吸附。
                let start = CGPoint(x: drag.start.x, y: screen.primaryTop - drag.start.y)
                drag.startedUnderPanel = trigger == .automatic && panel.frame.contains(start) && panel.frame.contains(NSEvent.mouseLocation)
                if !drag.startedUnderPanel { panel.track(NSEvent.mouseLocation) }
            }
            if escapeMonitor == nil {
                escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard event.keyCode == 53, let self, self.drag?.engaged == true else { return }
                    self.drag?.cancelled = true
                    self.drag?.edgeTile = nil
                    self.panel.dismiss()
                }
            }
        }
    }

    private func mouseUp(at point: CGPoint, flags: NSEvent.ModifierFlags) {
        guard let drag else { return }
        if drag.cancelled {
            cancel()
            restore(drag.original)
            return
        }
        if let edgeTile = drag.edgeTile, let screen = drag.display, drag.engaged, trigger.held(flags) {
            let pair = last?.tile.pair == edgeTile ? last : nil
            cancel()
            apply(drag.original, tile: edgeTile, screen: screen, afterDrag: true, pair: pair)
            return
        }
        guard drag.engaged, !drag.startedUnderPanel, trigger.held(flags), let screen = panel.screenInfo,
              panel.frame.contains(point) else {
            recordFreeDrag(drag)
            return
        }
        if let hit = panel.zone(at: point) {
            let board = templates.boards(on: hit.zone.display, screens: Display.current(), gap: gap,
                                         separateSpaces: NSScreen.screensHaveSeparateSpaces).first { $0.id == hit.boardID }
            placeZones([Assignment(snapshot: drag.original, zone: hit.zone)], afterDrag: true, board: board)
            return
        }
        let tile = panel.tile(at: point)
        let pair = last?.tile.pair == tile ? last : nil
        if let tile {
            cancel()
            apply(drag.original, tile: tile, screen: screen, afterDrag: true, pair: pair)
        } else {
            recordFreeDrag(drag)
        }
    }

    private func recordFreeDrag(_ drag: Drag) {
        let original = drag.original
        cancel()
        let expectedGeneration = generation
        Task { [self] in
            try? await Task.sleep(for: .milliseconds(45))
            guard let current = await windows.frame(of: original.window),
                  !current.matches(original.frame, tolerance: 1),
                  generation == expectedGeneration else { return }
            // 普通自由拖拽不污染布局撤销栈。
            history.recordFreeDrag(windowKey: PlacementHistory.windowKey(for: original))
        }
    }

    private func apply(_ target: Snapshot, tile: Tile, screen: Display, afterDrag: Bool, pair: Placement?) {
        guard !applying else { return }
        let current = generation
        applying = true
        Task { [self] in
            defer { applying = false }
            // 鼠标松开后先让原 App 结束系统拖移，再写入最终位置。
            if afterDrag { try? await Task.sleep(for: .milliseconds(45)) }
            let screens = Display.current()
            guard generation == current, screens.containsDisplay(screen, sameGeometry: true) else { return }
            do {
                let outcome = try await windows.place(
                    target, tile: tile, display: screen, gap: gap,
                    pairedWith: pair, afterDrag: afterDrag, smartFit: !confirmMinSizeAdjustment
                )
                switch outcome {
                case .smartFitted(let placed):
                    if current != generation {
                        guard wasCancelledByDisplayChange(current) else { return }
                        history.record(placed, as: .placement)
                        return
                    }
                    history.record(placed, as: .placement)
                    showSmartFitHUD(on: screen)
                case .placed(var result):
                    result.trackSource(in: screens)
                    if current != generation {
                        guard wasCancelledByDisplayChange(current) else { return }
                        if !result.after.matches(target.frame) { history.record([result], as: .placement) }
                        return
                    }
                    let desired = tile.frame(in: screen.workArea, gap: gap)
                    if !result.after.matches(target.frame) {
                        let preset = LayoutPreset.allCases.first { $0.tiles.contains(tile) }
                        let board = preset.map { Board($0, on: screen, gap: gap) }
                        history.record([result], as: .placement, continuing: board, zone: desired)
                        if current == generation { suggestWindows() }
                    }
                    if !result.after.matches(desired, tolerance: 3) {
                        showSmartFitHUD(on: screen)
                    }
                }
            } catch let request as Adjustment {
                if current == generation {
                    if confirmMinSizeAdjustment {
                        feedback.orderOut(nil)
                        panel.onAdjust = { [weak self] in self?.adjust($0) }
                        panel.ask(request)
                    } else {
                        do {
                            let placed = try await windows.apply(request)
                            history.record(placed, as: .placement)
                            showSmartFitHUD(on: screen)
                        } catch {
                            report(error, on: screen, drag: afterDrag)
                        }
                    }
                }
            } catch { if current == generation { report(error, on: screen, drag: afterDrag) } }
        }
    }

    private func adjust(_ request: Adjustment, compare: Bool = false) {
        guard !applying, Display.current().containsDisplay(request.display, sameGeometry: true) else { cancel(); return }
        cancel()
        let current = generation
        applying = true
        Task { [self] in
            defer { applying = false }
            do {
                let placed: [Placement]
                do {
                    placed = try await windows.apply(request)
                } catch let revision as Adjustment where compare && request.split.tile == revision.split.tile {
                    guard current == generation else { return }
                    placed = try await windows.apply(revision)
                }
                if current != generation {
                    guard wasCancelledByDisplayChange(current) else { return }
                    history.record(placed, as: compare ? .comparison : .placement)
                    return
                }
                history.record(placed, as: compare ? .comparison : .placement)
                if compare, generation == current {
                    let focused = await windows.foreground(placed)
                    if !focused {
                        feedback.show(tr("窗口已排好，请点按主窗继续输入。", "Windows placed. Click the main window to type."), on: request.display)
                    }
                }
            } catch let revised as Adjustment {
                if generation == current && revised.split.tile.stacked != request.split.tile.stacked {
                    panel.onAdjust = { [weak self] in self?.adjust($0, compare: compare) }
                    panel.ask(revised)
                } else { report(WindowProblem.overlap) }
            } catch { if current == generation { report(error, on: request.display) } }
        }
    }

    func undo() {
        guard !applying else { return }
        cancel()
        guard let latest = history.undo.first else { report(WindowProblem.expired); return }
        let screens = Display.current()
        applying = true
        Task { [self] in
            defer {
                applying = false
                drainPendingDirectActions()
            }
            let failures = await windows.undo(history.undo, screens: screens)
            history.finishUndo(failures: failures)
            if !failures.isEmpty {
                var messages = [String]()
                for (_, failure) in failures.sorted(by: { $0.key < $1.key }) {
                    let message = failure == .unavailable ? tr("已跳过关闭或不可用的窗口。", "Skipped a closed or unavailable window.") : failure.localizedDescription
                    if !messages.contains(message) { messages.append(message) }
                }
                feedback.show(messages.joined(separator: " "), on: screens.display(matching: latest.display))
            }
        }
    }

    func recall(selectingMainFrom app: NSRunningApplication? = nil, member: WindowRef? = nil) {
        guard !applying else { return }
        cancel()
        guard canRecall else { report(WindowProblem.noGroup); return }
        let current = generation
        applying = true
        lookup = Task { [self] in
            defer {
                applying = false
                if current == generation { lookup = nil }
                drainPendingDirectActions()
            }
            do {
                var proposed = history
                var selection = member
                if let app {
                    selection = try await windows.focused(pid: app.processIdentifier, bundleID: app.bundleIdentifier).window
                    guard current == generation else { return }
                }
                if let selection, !proposed.selectMain(selection) {
                    feedback.show(tr("请选择这组里的窗口。", "Select a window in this group."), on: nil)
                    return
                }
                let result = try await windows.recall(proposed.group)
                guard generation == current else { return }
                if result.mainFailure == nil { history = proposed }
                history.needsMain = result.mainFailure != nil
                feedback.show(result.message, on: nil)
            } catch {
                if current == generation { report(error, app: app) }
            }
        }
    }

    private func restore(_ target: Snapshot) {
        guard !applying else { return }
        let current = generation
        applying = true
        Task { [self] in
            defer { applying = false }
            let position = await windows.frame(of: target.window)
            try? await Task.sleep(for: .milliseconds(45))
            guard generation == current, let position else { return }
            do { try await windows.restore(target, ifUnchanged: position) }
            catch { report(error) }
        }
    }
}
