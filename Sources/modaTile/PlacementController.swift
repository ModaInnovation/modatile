import AppKit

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
    private final class Drag {
        let start: CGPoint
        let original: Snapshot
        var checking = false
        var cancelled = false
        var engaged = false
        var display: Display?
        var startedUnderPanel = false

        init(start: CGPoint, original: Snapshot) {
            self.start = start
            self.original = original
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
    private var applying = false
    private var history = PlacementHistory()
    private var last: Placement? { history.last }
    var needsAccess: ((NSRunningApplication?) -> Void)?
    var layoutShortcut: (() -> String?)?
    var gap: CGFloat = 10
    var trigger: Trigger = .automatic
    var canUndo: Bool { !history.undo.isEmpty && !applying }
    var canRecall: Bool { !history.group.isEmpty && !applying }
    var recallTitle: String {
        let title = tr("回到这组", "Return to group")
        return history.group.isEmpty ? title : title + "（" + String(history.group.count) + "）"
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
        panel.onZone = { [weak self] zone in
            guard let self, let target = self.keyboardTarget else { return }
            self.placeZones([Assignment(snapshot: target, zone: zone)])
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
        cancel()
    }

    func cancel() {
        lookup?.cancel()
        lookup = nil
        generation += 1
        keyboardTarget = nil
        drag = nil
        timer?.invalidate()
        timer = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        panel.dismiss()
    }

    private func report(_ error: Error, on display: Display? = nil, app: NSRunningApplication? = nil, drag: Bool = false) {
        if let problem = error as? WindowProblem, problem == .permission { needsAccess?(app); return }
        var message = error.localizedDescription
        if drag, let combo = layoutShortcut?() { message += tr("可试试 \(combo)。", " Try \(combo).") }
        feedback.show(message, on: display)
    }

    func choose(for app: NSRunningApplication?) {
        guard !applying else { return }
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

    func continueArranging() {
        guard canContinue, let last, let id = last.desktopID, let continuation = history.continuation else { return }
        cancel()
        guard continuation.board.displays.allSatisfy(Display.current().contains), continuation.board.gap == gap else {
            report(WindowProblem.changed)
            return
        }
        let target = Snapshot(window: last.before.window, frame: last.after, desktopID: id)
        keyboardTarget = target
        openBoard(for: target, on: last.display, continuing: continuation)
    }

    private func openBoard(for target: Snapshot, on display: Display, continuing: (board: Board, index: Int)? = nil) {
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
                picker.confirm = { [weak self] in self?.placeZones($0) }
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

    private func placeZones(_ entries: [Assignment], afterDrag: Bool = false, boardID: UUID? = nil) {
        guard !applying, let first = entries.first else { return }
        let target = keyboardTarget?.window
        cancel()
        let current = generation
        applying = true
        Task { [self] in
            defer { applying = false }
            if afterDrag { try? await Task.sleep(for: .milliseconds(45)) }
            let screens = Display.current()
            guard current == generation, entries.allSatisfy({ $0.zone.screens.allSatisfy(screens.contains) }) else { return }
            do {
                let placed = try await windows.placeZones(entries, afterDrag: afterDrag, screens: screens)
                let board = boardID.flatMap { id in
                    templates.boards(on: first.zone.display, screens: screens, gap: gap, separateSpaces: NSScreen.screensHaveSeparateSpaces)
                        .first { $0.id == id }
                }
                history.record(placed, as: .layout, continuing: board, zone: first.zone.frame)
                if current == generation, target == first.snapshot.window { _ = await windows.foreground(placed) }
            } catch { report(error, on: first.zone.display) }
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
        if panel.isVisible && !panel.dragging { cancel(); return }
        cancel()
        guard trigger != .off, !applying, let top = NSScreen.screens.first?.frame.maxY else { return }
        let start = location(of: event)
        let current = generation
        Task { [self] in
            let point = CGPoint(x: start.x, y: top - start.y)
            guard let target = await windows.underPointer(point), current == generation,
                  NSEvent.pressedMouseButtons & 1 != 0 else { return }
            drag = Drag(start: point, original: target)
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
        if drag.engaged && drag.display == screen {
            guard panel.isVisible else { return }
            if drag.startedUnderPanel && panel.frame.contains(point) { return }
            drag.startedUnderPanel = false
            panel.track(point)
            return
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
                    guard try await windows.isMoving(drag.original.window, from: origin, pointer: pointer), self.drag === drag else { return }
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
            guard panel.present(on: screen, near: point, dragging: true, gap: gap, suggestion: suggestion) else {
                drag.startedUnderPanel = false
                return
            }
            // 起拖点本身位于布局条下方时，先离开再进入，避免普通移窗误吸附。
            let start = CGPoint(x: drag.start.x, y: screen.primaryTop - drag.start.y)
            drag.startedUnderPanel = trigger == .automatic && panel.frame.contains(start) && panel.frame.contains(NSEvent.mouseLocation)
            if !drag.startedUnderPanel { panel.track(NSEvent.mouseLocation) }
            if escapeMonitor == nil {
                escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard event.keyCode == 53, let self, self.drag?.engaged == true else { return }
                    self.drag?.cancelled = true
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
        guard drag.engaged, !drag.startedUnderPanel, trigger.held(flags), let screen = panel.screenInfo,
              panel.frame.contains(point) else {
            cancel()
            return
        }
        if let hit = panel.zone(at: point) {
            placeZones([Assignment(snapshot: drag.original, zone: hit.zone)], afterDrag: true, boardID: hit.boardID)
            return
        }
        let tile = panel.tile(at: point)
        let pair = last?.tile.pair == tile ? last : nil
        cancel()
        if let tile {
            apply(drag.original, tile: tile, screen: screen, afterDrag: true, pair: pair)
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
            guard generation == current, Display.current().contains(screen) else { return }
            do {
                let result = try await windows.place(target, tile: tile, display: screen, gap: gap, pairedWith: pair, afterDrag: afterDrag)
                let desired = tile.frame(in: screen.workArea, gap: gap)
                if !result.after.matches(target.frame) {
                    let preset = afterDrag ? LayoutPreset.allCases.first { $0.tiles.contains(tile) } : nil
                    let board = preset.map { Board($0, on: screen, gap: gap) }
                    history.record([result], as: .placement, continuing: board, zone: desired)
                }
                if !result.after.matches(desired, tolerance: 3) {
                    feedback.show(tr("已按这个 App 支持的尺寸放置。", "Adjusted to the size allowed by this app."), on: screen)
                }
            } catch let request as Adjustment {
                if current == generation {
                    feedback.orderOut(nil)
                    panel.onAdjust = { [weak self] in self?.adjust($0) }
                    panel.ask(request)
                }
            } catch { report(error, on: screen, drag: afterDrag) }
        }
    }

    private func adjust(_ request: Adjustment, compare: Bool = false) {
        guard !applying, Display.current().contains(request.display) else { cancel(); return }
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
            } catch { report(error, on: request.display) }
        }
    }

    func undo() {
        guard !applying else { return }
        cancel()
        guard let latest = history.undo.first else { report(WindowProblem.expired); return }
        let screens = Display.current()
        applying = true
        Task { [self] in
            defer { applying = false }
            let failures = await windows.undo(history.undo, screens: screens)
            history.finishUndo(failures: failures)
            if !failures.isEmpty {
                var messages = [String]()
                for (_, failure) in failures.sorted(by: { $0.key < $1.key }) {
                    let message = failure == .unavailable ? tr("已跳过关闭或不可用的窗口。", "Skipped a closed or unavailable window.") : failure.localizedDescription
                    if !messages.contains(message) { messages.append(message) }
                }
                feedback.show(messages.joined(separator: " "), on: screens.contains(latest.display) ? latest.display : nil)
            }
        }
    }

    func recall(selectingMainFrom app: NSRunningApplication? = nil) {
        guard !applying else { return }
        cancel()
        guard canRecall else { report(WindowProblem.noGroup); return }
        let current = generation
        lookup = Task { [self] in
            defer { if current == generation { lookup = nil } }
            do {
                if let app {
                    let target = try await windows.focused(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
                    guard current == generation else { return }
                    guard history.selectMain(target.window) else {
                        feedback.show(tr("请选择这组里的窗口。", "Select a window in this group."), on: nil)
                        return
                    }
                }
                let result = try await windows.recall(history.group)
                guard generation == current else { return }
                var messages = [tr("已带回 \(result.returned) 扇窗口。", "Returned \(result.returned) window(s).")]
                if result.offSpace > 0 {
                    messages.append(tr("\(result.offSpace) 扇窗口已离开当前桌面。", "\(result.offSpace) window(s) left this desktop."))
                }
                if result.permission > 0 {
                    messages.append(tr("\(result.permission) 扇窗口需要 App 访问权限。", "\(result.permission) window(s) need app access."))
                }
                if result.unavailable > 0 {
                    messages.append(tr("\(result.unavailable) 扇窗口已关闭或不可用。", "\(result.unavailable) window(s) closed or unavailable."))
                }
                if let mainFailure = result.mainFailure {
                    history.needsMain = true
                    let message: String
                    switch mainFailure {
                    case .offSpace: message = tr("主窗已离开当前桌面。", "The main window left this desktop.")
                    case .permission: message = tr("主窗需要 App 访问权限。", "The main window needs app access.")
                    case .unavailable: message = tr("主窗已关闭或不可用。", "The main window is closed or unavailable.")
                    }
                    messages.append(message)
                    messages.append(tr("选中组内窗口，再从菜单栏点「设为主窗」。",
                                       "Select a group member and choose Set as main window from the menu bar."))
                } else {
                    history.needsMain = false
                }
                if result.mainFailure == nil && !result.focused {
                    messages.append(tr("请点按主窗继续输入。", "Click the main window to continue typing."))
                }
                feedback.show(messages.joined(separator: " "), on: nil)
            } catch {
                if current == generation {
                    if (error as? WindowProblem) == .noGroup {
                        history.needsMain = true
                        feedback.show(tr("主窗不可用。选中组内窗口，再从菜单栏点「设为主窗」。",
                                         "Main window unavailable. Select a group member and choose Set as main window."), on: nil)
                    } else {
                        report(error, app: app)
                    }
                }
            }
        }
    }

    private func restore(_ target: Snapshot) {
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
