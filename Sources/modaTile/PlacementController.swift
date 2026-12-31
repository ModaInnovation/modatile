import AppKit
import ModaAppCore
import ModaDiagnostics
import ModaPermissions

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

    // 按住修饰键才显示布局条时，不检测屏幕边缘。设置页与拖动逻辑共用这一条件。
    var snapsToEdges: Bool { self == .automatic }
}

@MainActor
final class PlacementController {
    typealias Drag = DragSession

    final class DragSession {
        static let dragThreshold: CGFloat = 4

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
        var screens: [Display] = []
        var lastSampledFrame: CGRect?
        var trace: DiagnosticSession?
        var outcome = Outcome.notEngaged
        var probes = 0

        // 写进诊断日志，用来判断拖动停在了哪一步。
        enum Outcome: String {
            case notEngaged = "not_engaged", interrupted, cancelled, free, edge, zone, tile
        }

        init(start: CGPoint, original: Snapshot, allowPointerDrag: Bool, screens: [Display] = []) {
            self.start = start
            self.original = original
            self.allowPointerDrag = allowPointerDrag
            self.screens = screens
        }

        func cacheDisplays(_ screens: [Display]) {
            self.screens = screens
        }

        func refreshDisplays(_ screens: [Display]) {
            self.screens = screens
            cachedStripScreen = nil
            cachedStripGap = nil
        }

        func screen(holding point: CGPoint) -> Display? {
            screens.first { $0.holds(point) }
        }

        static func shouldStartDragTracking(from start: CGPoint, to current: CGPoint, threshold: CGFloat = dragThreshold) -> Bool {
            hypot(current.x - start.x, current.y - start.y) >= threshold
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

    struct PickerSession {
        let target: Snapshot
        var display: Display?
    }

    enum SessionState {
        case idle
        case dragging(DragSession)
        case picking(PickerSession)
        case applying
    }

    private struct PendingMouseDown {
        let start: CGPoint
        let top: CGFloat
    }

    let templates: Templates
    private let diagnostics: DiagnosticCenter
    private let windows = WindowService()
    private let dockPanel = SnapDockPanel()
    private let pickerPanel = QuickPickerPanel()
    private let feedback = Feedback()
    private var mouseMonitor: Any?
    private var escapeMonitor: Any?
    private var timer: Timer?
    private var lookup: Task<Void, Never>?
    private var pendingMouseDown: PendingMouseDown?
    private(set) var sessionState: SessionState = .idle
    private var sessionToken: UInt64 = 0
    private var lastCancellationWasDisplayChange = false
    private var history = PlacementHistory()
    private var cycleState = TileCycleState()
    private var pendingDirectActions: [(action: Action, app: NSRunningApplication)] = []
    private var last: Placement? { history.last }

    var comparing: Bool { history.comparing }
    var isTrackingDragTimer: Bool { timer != nil }
    var isApplying: Bool {
        if case .applying = sessionState { return true }
        return false
    }
    private var activeDrag: DragSession? {
        if case .dragging(let drag) = sessionState { return drag }
        return nil
    }
    private var activePicker: PickerSession? {
        if case .picking(let picker) = sessionState { return picker }
        return nil
    }

    var needsAccess: ((NSRunningApplication?) -> Void)?
    var layoutShortcut: (() -> String?)?
    var undoShortcut: (() -> String?)?
    var gap: CGFloat = 10
    var trigger: Trigger = .automatic
    var edgeSnapEnabled = true
    var alwaysShowStripOnDrag = true
    var confirmMinSizeAdjustment = false
    var fillMode: FillMode = .off
    var excludedBundleIDs: Set<String> = []
    var canUndo: Bool { !history.undo.isEmpty && !isApplying }

    func isExcluded(_ bundleID: String?) -> Bool {
        guard let normalized = bundleID.flatMap(WorkspaceStore.normalizeBundleID) else { return false }
        return excludedBundleIDs.contains(normalized)
    }

    private var excludedMessage: String { tr("此 App 已在排除列表中。", "This app is excluded from tiling.") }
    private var busyResult: TileActionResult {
        TileActionResult(succeeded: false, message: tr("正在执行其他布局操作，请稍候再试。", "Another layout action is in progress. Try again in a moment."))
    }
    private var cancelledResult: TileActionResult {
        TileActionResult(succeeded: false, message: tr("布局操作已取消。", "Layout action was cancelled."))
    }

    func showFeedback(_ message: String, on display: Display? = nil) {
        feedback.show(message, on: display)
    }
    var canRecall: Bool { !history.group.isEmpty && !isApplying }
    func groupStatus() async throws -> [GroupMemberStatus] {
        try await windows.groupStatus(history.group)
    }
    var canContinue: Bool { history.continuation != nil && !isApplying }
    var needsMain: Bool { history.needsMain && canRecall }

    init(templates: Templates, diagnostics: DiagnosticCenter = .shared) {
        self.templates = templates
        self.diagnostics = diagnostics
        dockPanel.contentsFor = { [weak self] screen in
            guard let self else { return StripContents() }
            return templates.strip(on: screen, screens: Display.current(), gap: gap, separateSpaces: NSScreen.screensHaveSeparateSpaces)
        }
        pickerPanel.contentsFor = { [weak self] screen in
            guard let self else { return StripContents() }
            let quick = templates.quickLayout(on: screen, screens: Display.current(), gap: gap)
            return StripContents(boards: [quick].compactMap { $0 })
        }
        pickerPanel.onArrange = { [weak self] in self?.arrange() }
        pickerPanel.onPickFill = { [weak self] point, picker in self?.identifyFill(at: point, picker: picker) }
        pickerPanel.onZone = { [weak self] zone, board in
            guard let self, let target = self.activePicker?.target else { return }
            self.placeZones([Assignment(snapshot: target, zone: zone)], board: board)
        }
        pickerPanel.onPickZone = { [weak self] point, model in self?.identifyWindow(at: point, model: model) }
        pickerPanel.onCompare = { [weak self] in self?.compare(tile: $0) }
        pickerPanel.onPick = { [weak self] point, picker in self?.identify(at: point, picker: picker) }
        pickerPanel.onCancel = { [weak self] in self?.cancel() }
        pickerPanel.onSelect = { [weak self] tile in self?.confirm(tile) }
    }

    @discardableResult
    private func transition(to next: SessionState, forDisplayChange: Bool = false, clearQueue: Bool = false) -> UInt64 {
        lookup?.cancel()
        lookup = nil
        pendingMouseDown = nil
        timer?.invalidate()
        timer = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        sessionToken &+= 1
        lastCancellationWasDisplayChange = forDisplayChange
        if clearQueue { pendingDirectActions.removeAll() }
        if let drag = activeDrag {
            drag.trace?.record("finished", fields: ["outcome": drag.outcome.rawValue, "probes": String(drag.probes)])
            drag.trace?.stop()
        }
        sessionState = next
        switch next {
        case .idle:
            dockPanel.dismiss()
            pickerPanel.dismiss()
        case .dragging:
            pickerPanel.dismiss()
        case .picking:
            dockPanel.dismiss()
        case .applying:
            dockPanel.dismiss()
            pickerPanel.dismiss()
        }
        return sessionToken
    }

    private func finishApplying(token: UInt64) {
        guard sessionToken == token, isApplying else { return }
        sessionState = .idle
        drainPendingDirectActions()
    }

    func start() {
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown]) { [weak self] event in
            guard let self else { return }
            switch event.type {
            case .leftMouseDown: self.mouseDown(event)
            case .leftMouseDragged: self.mouseDragged(event)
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
        dockPanel.refreshLanguage()
        pickerPanel.refreshLanguage()
        feedback.orderOut(nil)
    }

    static func shouldAllowPointerDrag(
        bundleIdentifier: String?,
        pointerHitUnavailable: () async -> Bool
    ) async -> Bool {
        guard AppDragQuirks.quirk(for: bundleIdentifier) != nil else { return false }
        return await pointerHitUnavailable()
    }

    func screenChanged() {
        Display.invalidateMetadataCache()
        if let drag = activeDrag {
            drag.refreshDisplays(Display.current())
            return
        }
        cancel(forDisplayChange: true)
    }

    func beginDragForTesting(
        start: CGPoint,
        original: Snapshot,
        allowPointerDrag: Bool = false,
        screens: [Display]
    ) {
        cancel()
        let drag = DragSession(start: start, original: original, allowPointerDrag: allowPointerDrag, screens: screens)
        beginDrag(drag)
    }

    // 只记开关、数量和结果，不记窗口标题和 App 名称。
    private func beginDrag(_ drag: DragSession, lookedUpFrom lookupStart: DispatchTime? = nil) {
        let trace = DiagnosticSession(center: diagnostics, category: "drag")
        trace.record("started", fields: [
            "trigger": trigger.rawValue, "alwaysStrip": String(alwaysShowStripOnDrag),
            "edgeSnap": String(edgeSnapEnabled), "displays": String(drag.screens.count),
        ], since: lookupStart)
        drag.trace = trace
        sessionState = .dragging(drag)
    }

    var activeDragScreensForTesting: [Display] {
        activeDrag?.screens ?? []
    }

    var isDraggingForTesting: Bool { activeDrag != nil }

    func cancel() {
        cancel(forDisplayChange: false)
    }

    private func cancel(forDisplayChange: Bool, clearQueue: Bool = true) {
        _ = transition(to: .idle, forDisplayChange: forDisplayChange, clearQueue: clearQueue)
    }

    private func wasCancelledByDisplayChange(_ token: UInt64) -> Bool {
        token != sessionToken && lastCancellationWasDisplayChange
    }

    // Internal test hooks for drag-threshold gating & state-machine checks.
    func recordDragAnchorForTesting(at point: CGPoint, top: CGFloat = 900) {
        cancel()
        pendingMouseDown = PendingMouseDown(start: point, top: top)
    }

    func enterApplyingForTesting() {
        _ = transition(to: .applying)
    }

    func handleMouseDown(at point: CGPoint, top: CGFloat) {
        guard !isApplying else { return }
        if pickerPanel.isVisible && pickerPanel.fillPicker == nil { cancel(); return }
        cancel()
        guard trigger != .off else { return }
        // 仅记录起拖锚点；避免点击浏览器/IDE 标题栏就启动 60Hz Timer 或查询 AX。
        pendingMouseDown = PendingMouseDown(start: point, top: top)
    }

    func shouldStartTrackingForTesting(at current: CGPoint) -> Bool {
        guard let pending = pendingMouseDown else { return false }
        return DragSession.shouldStartDragTracking(from: pending.start, to: current)
    }

    func performDirect(_ action: Action, for app: NSRunningApplication?) {
        guard let app, app.processIdentifier != getpid() else { report(WindowProblem.unavailable); return }
        if isApplying {
            if pendingDirectActions.count < 6 {
                pendingDirectActions.append((action, app))
            }
            return
        }
        runDirect(action, for: app)
    }

    private func drainPendingDirectActions() {
        guard !isApplying, !pendingDirectActions.isEmpty else { return }
        let next = pendingDirectActions.removeFirst()
        runDirect(next.action, for: next.app)
    }

    private func runDirect(_ action: Action, for app: NSRunningApplication) {
        cancel(forDisplayChange: false, clearQueue: false)
        if isExcluded(app.bundleIdentifier) { feedback.show(excludedMessage, on: nil); return }
        if action == .restore {
            restoreOriginal(for: app)
            return
        }
        if action == .previousDisplay || action == .nextDisplay {
            moveDisplay(for: app, direction: action == .nextDisplay ? 1 : -1)
            return
        }
        let token = transition(to: .applying)
        Task { [self] in
            defer { finishApplying(token: token) }
            do {
                let target = try await windows.focused(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
                let screens = Display.current()
                guard token == sessionToken, let screen = Display.containing(target.frame, in: screens) else { return }
                let tile: Tile
                switch action {
                case .leftHalf:
                    tile = cycleState.next(side: .left, windowKey: PlacementHistory.windowKey(for: target))
                case .rightHalf:
                    tile = cycleState.next(side: .right, windowKey: PlacementHistory.windowKey(for: target))
                case .topHalf: cycleState.reset(); tile = .top
                case .bottomHalf: cycleState.reset(); tile = .bottom
                case .fill: cycleState.reset(); tile = .fill
                case .center: cycleState.reset(); tile = .center
                case .firstThird: cycleState.reset(); tile = .firstThird
                case .centerThird: cycleState.reset(); tile = .centerThird
                case .lastThird: cycleState.reset(); tile = .lastThird
                case .leftTwoThirds: cycleState.reset(); tile = .wideLeft
                case .rightTwoThirds: cycleState.reset(); tile = .wideRight
                case .topLeft: cycleState.reset(); tile = .topLeft
                case .topRight: cycleState.reset(); tile = .topRight
                case .bottomLeft: cycleState.reset(); tile = .bottomLeft
                case .bottomRight: cycleState.reset(); tile = .bottomRight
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
                if result.after.size.exceeds(desired.size) { showSmartFitHUD(on: screen) }
            } catch {
                if token == sessionToken { report(error, app: app) }
            }
        }
    }

    func applyQuickTile(_ tile: Tile, for app: NSRunningApplication?) {
        guard !isApplying else { return }
        cancel()
        guard let app, app.processIdentifier != getpid() else { report(WindowProblem.unavailable); return }
        guard !isExcluded(app.bundleIdentifier) else { feedback.show(excludedMessage, on: nil); return }
        Task { [self] in _ = await snapActiveWindow(tile, for: app) }
    }

    func snapActiveWindow(_ tile: Tile, for app: NSRunningApplication?) async -> TileActionResult {
        guard !isApplying else { return busyResult }
        guard let app, app.processIdentifier != getpid() else {
            report(WindowProblem.unavailable); return TileActionResult(succeeded: false, message: WindowProblem.unavailable.localizedDescription)
        }
        guard !isExcluded(app.bundleIdentifier) else { feedback.show(excludedMessage, on: nil); return TileActionResult(succeeded: false, message: excludedMessage) }
        let token = transition(to: .applying); defer { finishApplying(token: token) }
        do {
            let target = try await windows.focused(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
            let screens = Display.current()
            guard token == sessionToken, let screen = Display.containing(target.frame, in: screens) else {
                return TileActionResult(succeeded: false, message: WindowProblem.displayMissing.localizedDescription)
            }
            cycleState.reset()
            var result = try await windows.placeDirect(target, tile: tile, display: screen, gap: gap)
            result.trackSource(in: screens)
            if !result.after.matches(target.frame) { history.record([result], as: .placement) }
            if result.after.size.exceeds(tile.frame(in: screen.workArea, gap: gap).size) { showSmartFitHUD(on: screen) }
            return TileActionResult(succeeded: true, message: tr("已将窗口放到「\(tile.name)」。", "Snapped active window to \(tile.name)."))
        } catch {
            if token == sessionToken { report(error, app: app) }
            return TileActionResult(succeeded: false, message: error.localizedDescription)
        }
    }

    func applyTemplate(_ template: Template, preferredApp: NSRunningApplication?) async -> TileActionResult {
        guard !isApplying else { return busyResult }
        let token = transition(to: .applying); defer { finishApplying(token: token) }
        let screens = Display.current()
        var display = screens.first
        if let preferredApp, preferredApp.processIdentifier != getpid(),
           let focused = try? await windows.focused(pid: preferredApp.processIdentifier, bundleID: preferredApp.bundleIdentifier),
           let owner = Display.containing(focused.frame, in: screens) { display = owner }
        guard token == sessionToken else { return cancelledResult }
        guard let display else { return TileActionResult(succeeded: false, message: WindowProblem.displayMissing.localizedDescription) }
        let board = Board(template, on: display, gap: gap)
        guard board.problem == nil, !board.zones.isEmpty else {
            let msg = board.problem ?? WindowProblem.unavailable.localizedDescription
            feedback.show(msg, on: display); return TileActionResult(succeeded: false, message: msg)
        }
        do {
            let list = try await windows.visibleStandardWindows(screens: [display], excludedBundleIDs: excludedBundleIDs)
            guard token == sessionToken else { return cancelledResult }
            let assignments = zip(list, board.zones).map { Assignment(snapshot: $0.0.snapshot, zone: $0.1) }
            guard !assignments.isEmpty else {
                feedback.show(WindowProblem.unavailable.localizedDescription, on: display)
                return TileActionResult(succeeded: false, message: WindowProblem.unavailable.localizedDescription)
            }
            let placed = try await windows.placeZones(assignments, screens: screens)
            guard token == sessionToken else {
                if wasCancelledByDisplayChange(token), !placed.isEmpty { history.record(placed, as: .layout) }
                return cancelledResult
            }
            history.record(placed, as: .layout); _ = await windows.foreground(placed)
            let msg = tr("已应用模板「\(template.title)」：放置 \(placed.count) 扇窗口。",
                         "Applied template \"\(template.title)\": placed \(placed.count) \(placed.count == 1 ? "window" : "windows").")
            feedback.show(msg, on: display, tone: .info); return TileActionResult(succeeded: true, message: msg)
        } catch {
            if token == sessionToken { report(error, on: display) }
            return TileActionResult(succeeded: false, message: error.localizedDescription)
        }
    }

    func applyProfile(_ profile: WorkspaceProfile) async -> TileActionResult {
        guard !isApplying else { return busyResult }
        let screens = Display.current()
        guard !screens.isEmpty else { return TileActionResult(succeeded: false, message: WindowProblem.displayMissing.localizedDescription) }
        let token = transition(to: .applying); defer { finishApplying(token: token) }
        do {
            let list = try await windows.visibleStandardWindows(screens: screens, excludedBundleIDs: excludedBundleIDs)
            guard token == sessionToken else { return cancelledResult }
            let plan = profile.planAssignments(windows: list, screens: screens, gap: gap, excludedBundleIDs: excludedBundleIDs)
            let result = await windows.placeWorkspaceAssignments(plan.assignments, screens: screens)
            guard token == sessionToken else {
                if wasCancelledByDisplayChange(token), !result.placed.isEmpty { history.record(result.placed, as: .layout) }
                return cancelledResult
            }
            if !result.placed.isEmpty {
                history.record(result.placed, as: .layout); _ = await windows.foreground(result.placed)
            }
            let summary = WorkspaceApplySummary(
                placedCount: result.placed.count,
                unmatchedCount: plan.unmatchedRules.count,
                skippedExcludedCount: plan.skippedExcludedCount,
                failedCount: result.failedCount,
                profileTitle: profile.title
            )
            feedback.show(summary.message, on: screens.first, tone: .info)
            return TileActionResult(succeeded: !result.placed.isEmpty, message: summary.message)
        } catch {
            if token == sessionToken { report(error, on: screens.first) }
            return TileActionResult(succeeded: false, message: error.localizedDescription)
        }
    }

    func captureProfile(named name: String) async -> (profile: WorkspaceProfile?, message: String) {
        let screens = Display.current()
        guard !screens.isEmpty else { return (nil, WindowProblem.displayMissing.localizedDescription) }
        do {
            let list = try await windows.visibleStandardWindows(screens: screens, excludedBundleIDs: excludedBundleIDs)
            guard let profile = WorkspaceProfile.capture(name: name, windows: list, screens: screens, gap: gap, excludedBundleIDs: excludedBundleIDs) else {
                let msg = tr("没有可捕获的标准窗口。", "No eligible standard windows to capture.")
                feedback.show(msg, on: screens.first); return (nil, msg)
            }
            let msg = tr("已捕获「\(profile.title)」（\(profile.rules.count) 条规则）。", "Captured \"\(profile.title)\" (\(profile.rules.count) rules).")
            feedback.show(msg, on: screens.first, tone: .info); return (profile, msg)
        } catch { report(error, on: screens.first); return (nil, error.localizedDescription) }
    }

    private func moveDisplay(for app: NSRunningApplication, direction: Int) {
        let token = transition(to: .applying)
        Task { [self] in
            defer { finishApplying(token: token) }
            do {
                let target = try await windows.focused(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
                let screens = Display.current()
                guard token == sessionToken, let source = Display.containing(target.frame, in: screens) else { return }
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
                if token == sessionToken { report(error, app: app) }
            }
        }
    }

    func restoreOriginal(for app: NSRunningApplication?) {
        guard !isApplying else { return }
        cancel(forDisplayChange: false, clearQueue: false)
        guard let app, app.processIdentifier != getpid() else { report(WindowProblem.unavailable); return }
        guard !isExcluded(app.bundleIdentifier) else { feedback.show(excludedMessage, on: nil); return }
        let token = transition(to: .applying)
        Task { [self] in
            defer { finishApplying(token: token) }
            do {
                let target = try await windows.focused(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
                guard token == sessionToken else { return }
                let key = PlacementHistory.windowKey(for: target)
                let screens = Display.current()
                guard let original = history.originalFrame(for: key) else {
                    feedback.show(tr("这扇窗口没有已保存的原始尺寸。", "No saved original size for this window."), on: Display.containing(target.frame, in: screens))
                    return
                }
                let frame = Display.reachable(original, near: target.frame, in: screens, gap: gap)
                let restoreSnapshot = Snapshot(window: target.window, frame: frame, desktopID: target.desktopID)
                try await windows.restore(restoreSnapshot)
                history.clearOriginalFrame(for: key)
                cycleState.reset()
            } catch {
                if token == sessionToken { report(error, app: app) }
            }
        }
    }

    private func showSmartFitHUD(on screen: Display?) {
        let hint = undoShortcut?().map { " · \($0) " + tr("撤销", "to undo") } ?? ""
        feedback.show(
            tr("已按窗口最小尺寸放置\(hint)", "Fitted to minimum size\(hint)"),
            on: screen,
            tone: .info,
            actionTitle: canUndo ? tr("撤销", "Undo") : nil,
            action: canUndo ? { [weak self] in self?.undo() } : nil
        )
    }

    private func report(_ error: Error, on display: Display? = nil, app: NSRunningApplication? = nil, drag: Bool = false) {
        diagnostics.warning(category: "placement", event: "failed", fields: [
            "reason": (error as? WindowProblem).map { String(describing: $0) } ?? "other", "drag": String(drag),
        ])
        if let problem = error as? WindowProblem, problem == .permission { needsAccess?(app); return }
        var message = error.localizedDescription
        if drag, let combo = layoutShortcut?() { message += tr("可试试 \(combo)。", " Try \(combo).") }
        feedback.show(message, on: display)
    }

    func choose(for app: NSRunningApplication?) {
        guard !isApplying else { return }
        if pickerPanel.fillPicker?.interactive == false { pickerPanel.engageFill(); return }
        let showing = pickerPanel.isVisible
        cancel()
        guard !showing else { return }
        guard let app, app.processIdentifier != getpid() else { report(WindowProblem.unavailable); return }
        guard !isExcluded(app.bundleIdentifier) else { feedback.show(excludedMessage, on: nil); return }
        let token = sessionToken
        Task { [self] in
            do {
                let target = try await windows.focused(pid: app.processIdentifier, bundleID: app.bundleIdentifier)
                guard token == sessionToken, let screen = Display.containing(target.frame, in: Display.current()) else { return }
                let suggestion = await windows.suggestion(last, for: target, on: screen, gap: gap)
                guard token == sessionToken else { return }
                sessionState = .picking(PickerSession(target: target, display: screen))
                let mouse = NSEvent.mouseLocation
                let anchor = screen.visible.contains(mouse) ? mouse : CGPoint(x: screen.visible.midX, y: screen.visible.midY)
                pickerPanel.present(on: screen, near: anchor, gap: gap, suggestion: suggestion)
            } catch {
                if token == sessionToken { report(error, app: app) }
            }
        }
    }

    private func arrange() {
        guard let target = activePicker?.target, let display = pickerPanel.screenInfo, lookup == nil else { return }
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
        _ = transition(to: .picking(PickerSession(target: target, display: display)))
        openBoard(for: target, on: display, continuing: continuation, draft: draft)
    }

    private func suggestWindows() {
        guard fillMode != .off, let first = last, let continuation = history.continuation else { return }
        let token = sessionToken
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            guard let self, self.pickerPanel.fillPicker?.interactive != true else { return }
            self.cancel()
        }
        lookup = Task { [self] in
            defer {
                if sessionToken == token {
                    lookup = nil
                    if pickerPanel.fillPicker == nil { cancel() }
                }
            }
            do {
                // 首窗落位后再查找，快速连续拖窗或继续输入时取消建议。
                try await Task.sleep(for: .milliseconds(110))
                let screens = Display.current()
                guard continuation.board.displays.allSatisfy({ screens.containsDisplay($0, sameGeometry: true) }),
                      continuation.board.gap == gap else { return }
                let list = try await windows.candidates(for: first.current, on: nil, screens: screens, excludedBundleIDs: excludedBundleIDs)
                try Task.checkCancellation()
                try await windows.validate(first.current)
                guard sessionToken == token, !isApplying, front == NSWorkspace.shared.frontmostApplication?.processIdentifier,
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
                sessionState = .picking(PickerSession(target: first.current, display: picker.zone.display))
                pickerPanel.showFill(picker, previewsEnabled: fillMode == .previews)
            } catch {
                // 建议阶段被取消或首窗已改变时，保留单窗操作。
                return
            }
        }
    }

    private func identifyFill(at point: CGPoint, picker: FillPicker) {
        let token = sessionToken
        lookup = Task { [self] in
            defer { if token == sessionToken { lookup = nil } }
            try? await Task.sleep(for: .milliseconds(50))
            guard token == sessionToken else { return }
            let hit = await windows.underPointer(point, titleBarOnly: false)
            guard token == sessionToken else { return }
            picker.identifyOriginal(hit)
            pickerPanel.showFill(picker, previewsEnabled: fillMode == .previews)
        }
    }

    private func fill(_ picker: FillPicker) {
        let assignments = picker.assignments
        guard !isApplying, !assignments.isEmpty, pickerPanel.fillPicker === picker else { return }
        let screens = Display.current()
        guard picker.screens == screens, picker.board.gap == gap else { cancel(); report(WindowProblem.changed); return }
        let first = picker.first
        let token = transition(to: .applying)
        Task { [self] in
            defer { finishApplying(token: token) }
            do {
                let placed = try await windows.placeZones(assignments, screens: screens, anchoredBy: first)
                // 补位不重写首窗。保留最初拖动前的位置，供整组一次撤销。
                let group = [first] + placed
                if token != sessionToken {
                    guard wasCancelledByDisplayChange(token) else { return }
                    history.record(group, as: .layout)
                    return
                }
                history.record(group, as: .layout)
                if token == sessionToken { _ = await windows.foreground(group) }
            } catch { if token == sessionToken { report(error, on: first.display) } }
        }
    }

    private func openBoard(for target: Snapshot, on display: Display, continuing: (board: Board, index: Int)? = nil,
                           draft: [Int: Snapshot] = [:]) {
        let token = sessionToken
        pickerPanel.loading(true)
        lookup = Task { [self] in
            defer {
                if token == sessionToken { lookup = nil; pickerPanel.loading(false) }
            }
            do {
                let screens = Display.current()
                let list = try await windows.candidates(for: target, on: nil, screens: screens, excludedBundleIDs: excludedBundleIDs)
                guard sessionToken == token else { return }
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
                sessionState = .picking(PickerSession(target: target, display: display))
                pickerPanel.showBoard(picker)
            } catch {
                if sessionToken == token { report(error, on: display) }
            }
        }
    }

    private func identifyWindow(at point: CGPoint, model: BoardPicker) {
        let token = sessionToken
        Task { [self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard token == sessionToken else { return }
            let hit = await windows.underPointer(point, titleBarOnly: false)
            guard token == sessionToken else { return }
            pickerPanel.showBoard(model)
            if let hit, let index = model.candidates.firstIndex(where: { $0.snapshot.window == hit.window }) {
                model.assign(index, identified: true)
            } else { report(WindowProblem.unavailable) }
        }
    }

    private func placeZones(_ entries: [Assignment], afterDrag: Bool = false, board: Board? = nil,
                            extending original: Placement? = nil) {
        guard !isApplying, let first = entries.first else { return }
        let target = activePicker?.target.window
        let token = transition(to: .applying)
        Task { [self] in
            var shouldSuggest = false
            defer {
                finishApplying(token: token)
                if shouldSuggest { suggestWindows() }
            }
            if afterDrag { try? await Task.sleep(for: .milliseconds(45)) }
            let screens = Display.current()
            guard token == sessionToken,
                  entries.allSatisfy({ $0.zone.screens.allSatisfy { screens.containsDisplay($0, sameGeometry: true) } }) else { return }
            do {
                var placed = try await windows.placeZones(entries, afterDrag: afterDrag, screens: screens)
                if let original { placed = placed.map { $0.extending(original) } }
                if token != sessionToken {
                    // 屏幕在写入期间变化时，保留已完成的落位，供下一次撤销局部恢复。
                    guard wasCancelledByDisplayChange(token) else { return }
                    history.record(placed, as: .layout)
                    return
                }
                history.record(placed, as: .layout, continuing: board, zone: first.zone.frame)
                if token == sessionToken, placed.count == 1 { shouldSuggest = true }
                if token == sessionToken, target == first.snapshot.window { _ = await windows.foreground(placed) }
            } catch { if token == sessionToken { report(error, on: first.zone.display) } }
        }
    }

    private func compare(tile: Tile) {
        guard let target = activePicker?.target, let display = pickerPanel.screenInfo, lookup == nil else { return }
        let token = sessionToken
        pickerPanel.loading(true)
        lookup = Task { [self] in
            defer {
                if token == sessionToken { lookup = nil; pickerPanel.loading(false) }
            }
            do {
                let list = try await windows.candidates(for: target, on: display, screens: Display.current(), excludedBundleIDs: excludedBundleIDs)
                guard sessionToken == token else { return }
                guard !list.others.isEmpty else {
                    feedback.show(tr("此桌面没有其他可排列的窗口，请检查 App 授权。",
                                     "No other windows available on this desktop. Check app access."), on: display)
                    return
                }
                let picker = PairPicker(list: list, display: display, gap: gap, tile: tile)
                picker.onConfirm = { [weak self] in self?.adjust($0, compare: true) }
                pickerPanel.showPicker(picker)
            } catch {
                if sessionToken == token { report(error, on: display) }
            }
        }
    }

    private func identify(at point: CGPoint, picker: PairPicker) {
        let token = sessionToken
        Task { [self] in
            // 等窗口服务器移除点选层，再命中下方的真实窗口。
            try? await Task.sleep(for: .milliseconds(50))
            guard token == sessionToken else { return }
            let hit = await windows.underPointer(point, titleBarOnly: false)
            guard token == sessionToken else { return }
            pickerPanel.showPicker(picker)
            if let hit, let index = picker.list.others.firstIndex(where: { $0.snapshot.window == hit.window }) {
                picker.select(index, identified: true)
            } else {
                feedback.show(tr("请点选列表中的另一扇普通窗口。", "Choose another window from the list."), on: picker.display)
            }
        }
    }

    private func confirm(_ tile: Tile) {
        guard let target = activePicker?.target, let display = pickerPanel.screenInfo else { return }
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
        guard !isApplying, let top = NSScreen.screens.first?.frame.maxY else { return }
        handleMouseDown(at: location(of: event), top: top)
    }

    private func mouseDragged(_ event: NSEvent) {
        guard let pending = pendingMouseDown, !isApplying, activeDrag == nil else { return }
        let current = location(of: event)
        guard DragSession.shouldStartDragTracking(from: pending.start, to: current) else { return }
        pendingMouseDown = nil
        let axCurrent = CGPoint(x: current.x, y: pending.top - current.y)
        let axStart = CGPoint(x: pending.start.x, y: pending.top - pending.start.y)
        let token = sessionToken, lookupStart = DispatchTime.now(), desktop = DesktopWindow.current()
        Task { [self] in
            // 越过阈值后优先按当前指针坐标查窗，仅在未命中时回退至起拖锚点。
            let resolved: (point: CGPoint, target: Snapshot)?
            if let hit = await windows.underPointer(axCurrent, dragStart: desktop) {
                resolved = (axCurrent, hit)
            } else if let fallback = await windows.underPointer(axStart, dragStart: desktop) {
                resolved = (axStart, fallback)
            } else {
                resolved = nil
            }
            guard let resolved else {
                // 只记起点像标题栏却认不出窗口的情况，选文字、拖文件不算。
                if let front = WindowService.frontDesktopWindow(at: axStart, in: desktop),
                   DragOrigin(frame: front.frame, point: axStart).onTitleBar {
                    diagnostics.info(category: "drag", event: "window_missed",
                                     fields: ["access": AccessibilityAccess.current().diagnosticValue])
                }
                return
            }
            guard token == sessionToken, NSEvent.pressedMouseButtons & 1 != 0 else { return }
            let bundleID = NSRunningApplication(processIdentifier: resolved.target.window.pid)?.bundleIdentifier
            guard !isExcluded(bundleID) else {
                diagnostics.info(category: "drag", event: "skipped_excluded")
                return
            }
            let allowPointerDrag = await Self.shouldAllowPointerDrag(bundleIdentifier: bundleID) {
                await self.windows.pointerHitUnavailable(at: resolved.point)
            }
            guard token == sessionToken, NSEvent.pressedMouseButtons & 1 != 0 else { return }
            let drag = DragSession(
                start: resolved.point,
                original: resolved.target,
                allowPointerDrag: allowPointerDrag,
                screens: Display.current()
            )
            beginDrag(drag, lookedUpFrom: lookupStart)
            // 仅在位移超过拖拽阈值并确认起拖后才启动 60Hz 采样 Timer。
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sample() }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
            sample()
        }
    }

    private func sample() {
        guard let drag = activeDrag else { return }
        let point = NSEvent.mouseLocation
        let flags = NSEvent.modifierFlags
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            // 优先采用 mouseUp 事件里的坐标与修饰键。若系统拖动吞掉事件，按最后一次按住时的状态补交。
            timer?.invalidate()
            timer = nil
            let held = drag.engaged ? trigger.flag : flags
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
                guard let self, self.activeDrag === drag else { return }
                self.mouseUp(at: point, flags: held)
            }
            return
        }
        guard !drag.cancelled else { return }
        guard trigger.held(flags) else {
            if drag.engaged { dockPanel.dismiss() }
            drag.engaged = false
            return
        }
        guard !drag.checking else { return }
        if drag.screens.isEmpty { drag.cacheDisplays(Display.current()) }
        let screens = drag.screens
        guard let screen = drag.screen(holding: point) else { return }
        let showsStripImmediately = !trigger.snapsToEdges || alwaysShowStripOnDrag
        if drag.engaged {
            // 跨屏时同步更新 drag.display 并清理上一屏残留的 Dock/Edge 预览。
            if drag.transition(to: screen) {
                dockPanel.hideEdgePreview()
                if dockPanel.isVisible && dockPanel.screenInfo != screen {
                    dockPanel.dismiss()
                }
            }
            if trigger.snapsToEdges {
                if drag.cachedStripScreen != screen || drag.cachedStripGap != gap {
                    let contents = templates.strip(on: screen, screens: screens, gap: gap, separateSpaces: NSScreen.screensHaveSeparateSpaces)
                    let width = contents.geometry(style: .drag, maxWidth: screen.visible.width - 12, portrait: screen.visible.height > screen.visible.width).width
                    drag.cachedStripScreen = screen
                    drag.cachedStripGap = gap
                    drag.cachedStripWidth = width
                    drag.cachedHasStripContents = contents.count > 0
                }
            }
            let awaitsStrip = showsStripImmediately && !dockPanel.isVisible && (!trigger.snapsToEdges || drag.cachedHasStripContents)
            if trigger.snapsToEdges && !awaitsStrip {
                let hit = EdgeSnapDetector.zone(
                    for: point,
                    in: screen,
                    screens: screens,
                    stripWidth: drag.cachedStripWidth,
                    hasStripContents: drag.cachedHasStripContents
                )
                if dockPanel.isVisible {
                    if drag.startedUnderPanel && dockPanel.frame.contains(point) { return }
                    drag.startedUnderPanel = false
                    if dockPanel.frame.contains(point) {
                        // 从屏幕边缘移进布局条，指针落在空隙时也要收起边缘预览。
                        if drag.edgeTile != nil { dockPanel.hideEdgePreview() }
                        drag.edgeTile = nil
                        dockPanel.track(point)
                        return
                    }
                    if edgeSnapEnabled, let tile = EdgeSnapDetector.edgeTile(hit, at: point, besideStrip: dockPanel.frame) {
                        // 一直显示布局条时只取消小格高亮，否则收起布局条，再预览边缘落位。
                        if showsStripImmediately { dockPanel.track(point) } else { dockPanel.dismiss() }
                        drag.stripRequestedByHotZone = false
                        drag.edgeTile = tile
                        dockPanel.showEdgePreview(tile, on: screen, gap: gap)
                        return
                    }
                    if showsStripImmediately {
                        drag.edgeTile = nil
                        dockPanel.track(point)
                        dockPanel.hideEdgePreview()
                        return
                    }
                    if point.y < dockPanel.frame.minY - 48 {
                        dockPanel.dismiss()
                        drag.stripRequestedByHotZone = false
                        drag.edgeTile = nil
                    } else {
                        dockPanel.track(point)
                        return
                    }
                }
                if let hit {
                    switch hit {
                    case .stripDock:
                        drag.edgeTile = nil
                        drag.stripRequestedByHotZone = true
                        if !dockPanel.isVisible || dockPanel.screenInfo != screen {
                            let suggestion = last.flatMap { $0.tile.pair }
                            _ = dockPanel.present(on: screen, gap: gap, suggestion: suggestion)
                            drag.startedUnderPanel = false
                            drag.trace?.record("strip_shown")
                        }
                        dockPanel.track(point)
                    case .tile(let tile):
                        if edgeSnapEnabled {
                            if dockPanel.isVisible { dockPanel.dismiss() }
                            drag.stripRequestedByHotZone = false
                            drag.edgeTile = tile
                            dockPanel.showEdgePreview(tile, on: screen, gap: gap)
                        } else {
                            drag.edgeTile = nil
                            dockPanel.hideEdgePreview()
                        }
                    }
                } else {
                    drag.edgeTile = nil
                    dockPanel.hideEdgePreview()
                }
                return
            } else if dockPanel.isVisible && dockPanel.screenInfo == screen {
                if drag.startedUnderPanel && dockPanel.frame.contains(point) { return }
                drag.startedUnderPanel = false
                dockPanel.track(point)
                return
            }
        }
        if dockPanel.screenInfo != screen { dockPanel.dismiss() }
        let pointer = CGPoint(x: point.x, y: screen.primaryTop - point.y)
        guard hypot(pointer.x - drag.start.x, pointer.y - drag.start.y) >= 3 else { return }
        drag.checking = true
        Task { [self] in
            defer { drag.checking = false }
            if !drag.engaged {
                drag.probes += 1
                do {
                    let origin = DragOrigin(frame: drag.original.frame, point: drag.start)
                    let probe = await windows.probeMovement(
                        drag.original,
                        from: origin,
                        pointer: pointer,
                        allowPointerDrag: drag.allowPointerDrag,
                        lastFrame: drag.lastSampledFrame
                    )
                    drag.lastSampledFrame = probe.frame
                    guard !probe.skipped, probe.moving, self.activeDrag === drag else { return }
                    try await windows.confirmEngage(drag.original.window)
                    guard self.activeDrag === drag else { return }
                } catch {
                    guard self.activeDrag === drag else { return }
                    cancel()
                    report(error, on: screen, drag: true)
                    return
                }
            }
            let suggestion = await windows.suggestion(last, for: drag.original, on: screen, gap: gap)
            guard self.activeDrag === drag, !drag.cancelled, trigger.held(NSEvent.modifierFlags),
                  NSEvent.pressedMouseButtons & 1 != 0, screen.holds(NSEvent.mouseLocation) else { return }
            if drag.screens.isEmpty { drag.cacheDisplays(screens) }
            drag.engaged = true
            drag.display = screen
            let firstEngage = drag.outcome == .notEngaged
            drag.outcome = .interrupted
            defer {
                if firstEngage { drag.trace?.record("engaged", fields: ["strip": dockPanel.isVisible ? "visible" : "hidden"]) }
            }
            if showsStripImmediately {
                guard dockPanel.present(on: screen, gap: gap, suggestion: suggestion) else {
                    drag.startedUnderPanel = false
                    return
                }
                // 起拖点本身位于布局条下方时，先离开再进入，避免普通移窗误吸附。
                let start = CGPoint(x: drag.start.x, y: screen.primaryTop - drag.start.y)
                drag.startedUnderPanel = trigger == .automatic && dockPanel.frame.contains(start) && dockPanel.frame.contains(NSEvent.mouseLocation)
                if !drag.startedUnderPanel { dockPanel.track(NSEvent.mouseLocation) }
            }
            if escapeMonitor == nil {
                escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard event.keyCode == 53, let self, self.activeDrag?.engaged == true else { return }
                    self.activeDrag?.cancelled = true
                    self.activeDrag?.edgeTile = nil
                    self.dockPanel.dismiss()
                }
            }
        }
    }

    private func mouseUp(at point: CGPoint, flags: NSEvent.ModifierFlags) {
        if pendingMouseDown != nil && activeDrag == nil {
            pendingMouseDown = nil
            return
        }
        guard let drag = activeDrag else {
            // If an async drag lookup was in flight after passing threshold, abort it cleanly.
            if !isApplying && activePicker == nil { cancel() }
            return
        }
        if drag.cancelled {
            drag.outcome = .cancelled
            cancel()
            restore(drag.original)
            return
        }
        if let edgeTile = drag.edgeTile, let screen = drag.display, drag.engaged, trigger.held(flags),
           !(dockPanel.isVisible && dockPanel.frame.contains(point)) {
            let pair = last?.tile.pair == edgeTile ? last : nil
            drag.outcome = .edge
            cancel()
            apply(drag.original, tile: edgeTile, screen: screen, afterDrag: true, pair: pair)
            return
        }
        guard drag.engaged, !drag.startedUnderPanel, trigger.held(flags), let screen = dockPanel.screenInfo,
              dockPanel.frame.contains(point) else {
            recordFreeDrag(drag)
            return
        }
        if let hit = dockPanel.zone(at: point) {
            drag.outcome = .zone
            let board = templates.boards(on: hit.zone.display, screens: Display.current(), gap: gap,
                                         separateSpaces: NSScreen.screensHaveSeparateSpaces).first { $0.id == hit.boardID }
            placeZones([Assignment(snapshot: drag.original, zone: hit.zone)], afterDrag: true, board: board)
            return
        }
        let tile = dockPanel.tile(at: point)
        let pair = last?.tile.pair == tile ? last : nil
        if let tile {
            drag.outcome = .tile
            cancel()
            apply(drag.original, tile: tile, screen: screen, afterDrag: true, pair: pair)
        } else {
            recordFreeDrag(drag)
        }
    }

    private func recordFreeDrag(_ drag: DragSession) {
        let original = drag.original
        if drag.engaged { drag.outcome = .free }
        cancel()
        let expectedToken = sessionToken
        Task { [self] in
            try? await Task.sleep(for: .milliseconds(45))
            guard let current = await windows.frame(of: original.window),
                  !current.matches(original.frame, tolerance: 1),
                  sessionToken == expectedToken else { return }
            // 普通自由拖拽不污染布局撤销栈。
            history.recordFreeDrag(windowKey: PlacementHistory.windowKey(for: original))
        }
    }

    private func apply(_ target: Snapshot, tile: Tile, screen: Display, afterDrag: Bool, pair: Placement?) {
        guard !isApplying else { return }
        let token = transition(to: .applying)
        Task { [self] in
            var shouldSuggest = false
            defer {
                finishApplying(token: token)
                if shouldSuggest { suggestWindows() }
            }
            // 鼠标松开后先让原 App 结束系统拖移，再写入最终位置。
            if afterDrag { try? await Task.sleep(for: .milliseconds(45)) }
            let screens = Display.current()
            guard sessionToken == token, screens.containsDisplay(screen, sameGeometry: true) else { return }
            do {
                let outcome = try await windows.place(
                    target, tile: tile, display: screen, gap: gap,
                    pairedWith: pair, afterDrag: afterDrag, smartFit: !confirmMinSizeAdjustment
                )
                switch outcome {
                case .smartFitted(let placed):
                    if token != sessionToken {
                        guard wasCancelledByDisplayChange(token) else { return }
                        history.record(placed, as: .placement)
                        return
                    }
                    history.record(placed, as: .placement)
                    showSmartFitHUD(on: screen)
                case .placed(var result):
                    result.trackSource(in: screens)
                    if token != sessionToken {
                        guard wasCancelledByDisplayChange(token) else { return }
                        if !result.after.matches(target.frame) { history.record([result], as: .placement) }
                        return
                    }
                    let desired = tile.frame(in: screen.workArea, gap: gap)
                    if !result.after.matches(target.frame) {
                        let preset = LayoutPreset.allCases.first { $0.tiles.contains(tile) }
                        let board = preset.map { Board($0, on: screen, gap: gap) }
                        history.record([result], as: .placement, continuing: board, zone: desired)
                        if token == sessionToken { shouldSuggest = true }
                    }
                    if result.after.size.exceeds(desired.size) { showSmartFitHUD(on: screen) }
                }
            } catch let request as Adjustment {
                if token == sessionToken {
                    if confirmMinSizeAdjustment {
                        feedback.orderOut(nil)
                        pickerPanel.onAdjust = { [weak self] in self?.adjust($0) }
                        sessionState = .picking(PickerSession(target: target, display: screen))
                        pickerPanel.ask(request)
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
            } catch { if token == sessionToken { report(error, on: screen, drag: afterDrag) } }
        }
    }

    private func adjust(_ request: Adjustment, compare: Bool = false) {
        guard !isApplying, Display.current().containsDisplay(request.display, sameGeometry: true) else { cancel(); return }
        let token = transition(to: .applying)
        Task { [self] in
            defer { finishApplying(token: token) }
            do {
                let placed: [Placement]
                do {
                    placed = try await windows.apply(request)
                } catch let revision as Adjustment where compare && request.split.tile == revision.split.tile {
                    guard token == sessionToken else { return }
                    placed = try await windows.apply(revision)
                }
                if token != sessionToken {
                    guard wasCancelledByDisplayChange(token) else { return }
                    history.record(placed, as: compare ? .comparison : .placement)
                    return
                }
                history.record(placed, as: compare ? .comparison : .placement)
                if compare, sessionToken == token {
                    let focused = await windows.foreground(placed)
                    if !focused {
                        feedback.show(tr("窗口已排好，请点按主窗继续输入。", "Windows placed. Click the main window to type."), on: request.display)
                    }
                }
            } catch let revised as Adjustment {
                if sessionToken == token && revised.split.tile.stacked != request.split.tile.stacked {
                    pickerPanel.onAdjust = { [weak self] in self?.adjust($0, compare: compare) }
                    sessionState = .picking(PickerSession(target: request.first, display: request.display))
                    pickerPanel.ask(revised)
                } else { report(WindowProblem.overlap) }
            } catch { if token == sessionToken { report(error, on: request.display) } }
        }
    }

    func undo() {
        Task { [self] in _ = await undoAsync() }
    }

    func undoAsync() async -> TileActionResult {
        guard !isApplying else { return busyResult }
        guard let latest = history.undo.first else {
            cancel(); report(WindowProblem.expired); return TileActionResult(succeeded: false, message: WindowProblem.expired.localizedDescription)
        }
        cycleState.reset()
        let screens = Display.current()
        let token = transition(to: .applying)
        defer { finishApplying(token: token) }
        let failures = await windows.undo(history.undo, screens: screens)
        history.finishUndo(failures: failures)
        if !failures.isEmpty {
            var messages = [String]()
            for (_, failure) in failures.sorted(by: { $0.key < $1.key }) {
                let message = failure == .unavailable ? tr("已跳过关闭或不可用的窗口。", "Skipped a closed or unavailable window.") : failure.localizedDescription
                if !messages.contains(message) { messages.append(message) }
            }
            let joined = messages.joined(separator: " ")
            feedback.show(joined, on: screens.display(matching: latest.display))
            return TileActionResult(succeeded: false, message: joined)
        }
        return TileActionResult(succeeded: true, message: tr("已撤销上次布局。", "Undid the last placement."))
    }

    func recall(selectingMainFrom app: NSRunningApplication? = nil, member: WindowRef? = nil) {
        guard !isApplying else { return }
        guard canRecall else { cancel(); report(WindowProblem.noGroup); return }
        let token = transition(to: .applying)
        lookup = Task { [self] in
            defer {
                if token == sessionToken { lookup = nil }
                finishApplying(token: token)
            }
            do {
                var proposed = history
                var selection = member
                if let app {
                    selection = try await windows.focused(pid: app.processIdentifier, bundleID: app.bundleIdentifier).window
                    guard token == sessionToken else { return }
                }
                if let selection, !proposed.selectMain(selection) {
                    feedback.show(tr("请选择这组里的窗口。", "Select a window in this group."), on: nil)
                    return
                }
                let result = try await windows.recall(proposed.group)
                guard sessionToken == token else { return }
                if result.mainFailure == nil { history = proposed }
                history.needsMain = result.mainFailure != nil
                feedback.show(result.message, on: nil)
            } catch {
                if token == sessionToken { report(error, app: app) }
            }
        }
    }

    private func restore(_ target: Snapshot) {
        guard !isApplying else { return }
        let token = transition(to: .applying)
        Task { [self] in
            defer { finishApplying(token: token) }
            let position = await windows.frame(of: target.window)
            try? await Task.sleep(for: .milliseconds(45))
            guard sessionToken == token, let position else { return }
            do { try await windows.restore(target, ifUnchanged: position) }
            catch { report(error) }
        }
    }
}
