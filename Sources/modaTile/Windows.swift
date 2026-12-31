import AppKit
import ModaAppCore
import ModaPermissions

struct AppDragQuirk: Sendable {
    let bundleIdentifier: String
    let allowsLeftSidebarFallbackDrag: Bool
    let sidebarMaxWidth: CGFloat
    let sidebarWidthFraction: CGFloat
}

enum AppDragQuirks {
    static let table: [String: AppDragQuirk] = [
        "com.tencent.xinWeChat": AppDragQuirk(
            bundleIdentifier: "com.tencent.xinWeChat",
            allowsLeftSidebarFallbackDrag: true,
            sidebarMaxWidth: 140,
            sidebarWidthFraction: 0.2
        ),
    ]

    static func quirk(for bundleIdentifier: String?) -> AppDragQuirk? {
        guard let bundleIdentifier else { return nil }
        return table[bundleIdentifier]
    }

    static func allowsFallbackDrag(bundleIdentifier: String?, frame: CGRect, point: CGPoint) -> Bool {
        guard let quirk = quirk(for: bundleIdentifier), quirk.allowsLeftSidebarFallbackDrag else { return false }
        return frame.contains(point) && point.x - frame.minX < min(quirk.sidebarMaxWidth, frame.width * quirk.sidebarWidthFraction)
    }
}

enum WindowProblem: LocalizedError {
    case permission, unavailable, fullScreen, fixed, failed, expired, noGroup, changed, restore, overlap, offSpace, displayMissing

    var errorDescription: String? {
        switch self {
        case .permission: tr("请在系统设置中允许 modaTile 控制这个 App。", "Allow modaTile to control this app in System Settings.")
        case .unavailable: tr("请先选中一个普通窗口。", "Select a standard window first.")
        case .fullScreen: tr("请先退出全屏。", "Exit full screen first.")
        case .fixed: tr("这个窗口不支持移动或调整大小。", "This window cannot be moved or resized.")
        case .failed: tr("窗口未能移到目标位置。", "The window could not be placed.")
        case .expired: tr("没有可以撤销的布局。", "No placement to undo.")
        case .noGroup: tr("没有可以回到的窗口组。", "No recent window group to return to.")
        case .changed: tr("窗口位置已改变，已保留当前位置。", "The window has moved. Its current position was kept.")
        case .offSpace: tr("窗口已离开当前桌面或显示器，已跳过。", "Skipped a window that left this desktop or display.")
        case .overlap: tr("窗口尺寸超过剩余空间，请选另一种布局。", "The window needs more space. Choose a different layout.")
        case .restore: tr("窗口无法恢复到原位。", "The window could not be restored.")
        case .displayMissing: tr("显示器暂时未连接，已保留这扇窗口待重试。", "The display is disconnected. This window remains available to retry.")
        }
    }
}

enum AXAttributeBatch {
    static let messagingTimeout: Float = 0.18
    static let scanMessagingTimeout: Float = 0.09

    static let checkAttributes = [
        "AXFullScreen",
        kAXRoleAttribute,
        kAXSubroleAttribute,
        kAXMinimizedAttribute,
        kAXModalAttribute,
    ]

    static let frameAttributes = [
        kAXPositionAttribute,
        kAXSizeAttribute,
    ]

    // CopyMultiple 在 options = 0 时会把失败项写成 AXError 或 CFNull；单属性读取失败则直接视为缺失。
    static func sanitizedValue(_ raw: CFTypeRef?) -> CFTypeRef? {
        guard let raw else { return nil }
        let typeID = CFGetTypeID(raw)
        if typeID == CFNullGetTypeID() { return nil }
        if typeID == AXValueGetTypeID() {
            let boxed = raw as! AXValue
            if AXValueGetType(boxed) == .axError { return nil }
        }
        return raw
    }

    static func values(from array: [AnyObject], keys: [String]) -> [String: CFTypeRef] {
        var result: [String: CFTypeRef] = [:]
        result.reserveCapacity(keys.count)
        for (index, key) in keys.enumerated() where index < array.count {
            if let value = sanitizedValue(array[index] as CFTypeRef) {
                result[key] = value
            }
        }
        return result
    }

    static func axValue<T>(_ raw: CFTypeRef?, type: AXValueType, into result: inout T) -> Bool {
        guard let item = sanitizedValue(raw), CFGetTypeID(item) == AXValueGetTypeID() else { return false }
        let value = item as! AXValue
        guard AXValueGetType(value) == type else { return false }
        return withUnsafeMutablePointer(to: &result) { AXValueGetValue(value, type, $0) }
    }

    static func frame(position: CFTypeRef?, size: CFTypeRef?) -> CGRect? {
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard axValue(position, type: .cgPoint, into: &point),
              axValue(size, type: .cgSize, into: &dimensions),
              dimensions.width > 0, dimensions.height > 0,
              point.x.isFinite, point.y.isFinite, dimensions.width.isFinite, dimensions.height.isFinite else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    static func frame(from values: [String: CFTypeRef]) -> CGRect? {
        frame(position: values[kAXPositionAttribute], size: values[kAXSizeAttribute])
    }

    static func boolValue(_ raw: CFTypeRef?) -> Bool {
        sanitizedValue(raw) as? Bool == true
    }

    static func stringValue(_ raw: CFTypeRef?) -> String? {
        sanitizedValue(raw) as? String
    }
}

// 写入由 WindowService 串行执行。保留元素身份，避免同一个 App 的多个窗口互相替代。
struct WindowRef: @unchecked Sendable, Equatable {
    let element: AXUIElement
    var pid: pid_t { element.processIdentifier }
    static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.element, rhs.element) }
}

struct Snapshot: Equatable, Sendable {
    let window: WindowRef
    let frame: CGRect
    var desktopID: CGWindowID?
}

struct Placement: Sendable {
    let before: Snapshot
    let after: CGRect
    let display: Display
    let tile: Tile
    var desktopID: CGWindowID?
    var requiredDisplays: [Display] = []
}

extension AXUIElement {
    func applyMessagingTimeout(_ timeout: Float = AXAttributeBatch.messagingTimeout) {
        AXUIElementSetMessagingTimeout(self, timeout)
    }

    var processIdentifier: pid_t {
        applyMessagingTimeout()
        var value: pid_t = 0
        AXUIElementGetPid(self, &value)
        return value
    }

    func attribute(_ key: String, timeout: Float = AXAttributeBatch.messagingTimeout) -> CFTypeRef? {
        applyMessagingTimeout(timeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, key as CFString, &value) == .success else { return nil }
        return AXAttributeBatch.sanitizedValue(value)
    }

    func copyAttributes(_ keys: [String], timeout: Float = AXAttributeBatch.messagingTimeout) -> [String: CFTypeRef] {
        applyMessagingTimeout(timeout)
        guard !keys.isEmpty else { return [:] }
        var values: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(
            self,
            keys as CFArray,
            AXCopyMultipleAttributeOptions(rawValue: 0),
            &values
        )
        guard status == .success, let array = values as? [AnyObject], array.count == keys.count else { return [:] }
        return AXAttributeBatch.values(from: array, keys: keys)
    }

    func child(_ key: String, timeout: Float = AXAttributeBatch.messagingTimeout) -> AXUIElement? {
        guard let item = attribute(key, timeout: timeout), CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
        return (item as! AXUIElement)
    }

    func canWrite(_ key: String, timeout: Float = AXAttributeBatch.messagingTimeout) -> Bool {
        applyMessagingTimeout(timeout)
        var result = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(self, key as CFString, &result) == .success && result.boolValue
    }

    func read<T>(_ key: String, type: AXValueType, into result: inout T) -> Bool {
        AXAttributeBatch.axValue(attribute(key), type: type, into: &result)
    }

    var frame: CGRect? {
        AXAttributeBatch.frame(from: copyAttributes(AXAttributeBatch.frameAttributes))
    }

    @discardableResult
    func position(_ point: CGPoint) -> Bool {
        applyMessagingTimeout()
        var value = point
        guard let data = AXValueCreate(.cgPoint, &value) else { return false }
        return AXUIElementSetAttributeValue(self, kAXPositionAttribute as CFString, data) == .success
    }

    @discardableResult
    func resize(_ size: CGSize) -> Bool {
        applyMessagingTimeout()
        var value = size
        guard let data = AXValueCreate(.cgSize, &value) else { return false }
        return AXUIElementSetAttributeValue(self, kAXSizeAttribute as CFString, data) == .success
    }
}

actor WindowService {
    nonisolated static let validateFrameTolerance: CGFloat = 2
    private static let enhancedUIAttribute = "AXEnhancedUserInterface"

    private var measurements: [(window: WindowRef, minimum: CGSize, accepted: CGSize)] = []
    private let system = AXUIElementCreateSystemWide()
    private var isSerialBusy = false
    private var serialWaiters: [CheckedContinuation<Void, Never>] = []
    private var enhancedUIDisableState: [pid_t: (depth: Int, shouldRestore: Bool)] = [:]

    init() { system.applyMessagingTimeout() }

    nonisolated static func matchesValidatedFrame(_ current: CGRect?, expected: CGRect) -> Bool {
        current?.matches(expected, tolerance: validateFrameTolerance) == true
    }

    nonisolated static func isStandardWindow(role: String?, subrole: @autoclosure () -> String?) -> Bool {
        role == kAXWindowRole && subrole() == kAXStandardWindowSubrole
    }

    nonisolated static func validateWindowAttributes(
        fullScreen: @autoclosure () -> Bool,
        role: @autoclosure () -> String?,
        subrole: @autoclosure () -> String?,
        minimized: @autoclosure () -> Bool,
        modal: @autoclosure () -> Bool,
        canMove: @autoclosure () -> Bool,
        canResize: @autoclosure () -> Bool
    ) throws {
        if fullScreen() { throw WindowProblem.fullScreen }
        guard isStandardWindow(role: role(), subrole: subrole()),
              !minimized(),
              !modal() else { throw WindowProblem.unavailable }
        guard canMove(), canResize() else { throw WindowProblem.fixed }
    }

    nonisolated static func resolvePointerWindow<Element>(
        status: AXError,
        hit: Element?,
        windowForHit: (Element) -> Element?,
        fallback: () -> Element?
    ) -> Element? {
        (status == .success ? hit.map { windowForHit($0) ?? $0 } : nil) ?? fallback()
    }

    private static func readEnhancedUI(for pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        let app = AXUIElementCreateApplication(pid)
        app.applyMessagingTimeout()
        return app.attribute(enhancedUIAttribute) as? Bool == true
    }

    private static func writeEnhancedUI(_ enabled: Bool, for pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        let app = AXUIElementCreateApplication(pid)
        app.applyMessagingTimeout()
        return AXUIElementSetAttributeValue(
            app,
            enhancedUIAttribute as CFString,
            enabled ? kCFBooleanTrue : kCFBooleanFalse
        ) == .success
    }

    // Runs inside WindowService's actor isolation with per-PID ref-counting so nested or concurrent scopes cannot clobber AXEnhancedUserInterface.
    func withEnhancedUIDisabled<T>(
        for pid: pid_t,
        read: (pid_t) -> Bool = WindowService.readEnhancedUI,
        write: (Bool, pid_t) -> Bool = WindowService.writeEnhancedUI,
        _ operation: () async throws -> T
    ) async rethrows -> T {
        guard pid > 0 else { return try await operation() }
        if var active = enhancedUIDisableState[pid] {
            active.depth += 1
            enhancedUIDisableState[pid] = active
        } else {
            let wasEnhanced = read(pid)
            let disabled = wasEnhanced && write(false, pid)
            enhancedUIDisableState[pid] = (depth: 1, shouldRestore: disabled)
        }
        defer {
            if var active = enhancedUIDisableState[pid] {
                active.depth -= 1
                if active.depth == 0 {
                    enhancedUIDisableState.removeValue(forKey: pid)
                    if active.shouldRestore { _ = write(true, pid) }
                } else {
                    enhancedUIDisableState[pid] = active
                }
            }
        }
        return try await operation()
    }

    // 严格 FIFO 异步互斥锁，避免跨 await Task.sleep 的 actor 重入交错写入窗口。
    func serialize<T>(_ operation: () async throws -> T) async rethrows -> T {
        if isSerialBusy {
            await withCheckedContinuation { serialWaiters.append($0) }
        } else {
            isSerialBusy = true
        }
        defer {
            if !serialWaiters.isEmpty {
                serialWaiters.removeFirst().resume()
            } else {
                isSerialBusy = false
            }
        }
        return try await operation()
    }

    nonisolated static func validateBatchedWindowAttributes(
        _ values: [String: CFTypeRef],
        canMove: Bool,
        canResize: Bool
    ) throws {
        try validateWindowAttributes(
            fullScreen: AXAttributeBatch.boolValue(values["AXFullScreen"]),
            role: AXAttributeBatch.stringValue(values[kAXRoleAttribute]),
            subrole: AXAttributeBatch.stringValue(values[kAXSubroleAttribute]),
            minimized: AXAttributeBatch.boolValue(values[kAXMinimizedAttribute]),
            modal: AXAttributeBatch.boolValue(values[kAXModalAttribute]),
            canMove: canMove,
            canResize: canResize
        )
    }

    nonisolated func check(_ element: AXUIElement) throws {
        let values = element.copyAttributes(AXAttributeBatch.checkAttributes)
        try Self.validateBatchedWindowAttributes(
            values,
            canMove: element.canWrite(kAXPositionAttribute),
            canResize: element.canWrite(kAXSizeAttribute)
        )
    }

    func focused(pid: pid_t, bundleID: String?) throws -> Snapshot {
        guard AccessibilityAccess.current().permits(bundleID) else { throw WindowProblem.permission }
        let app = AXUIElementCreateApplication(pid)
        app.applyMessagingTimeout()
        guard let window = app.child(kAXFocusedWindowAttribute) ?? app.child(kAXMainWindowAttribute) else {
            throw WindowProblem.unavailable
        }
        try check(window)
        guard let frame = window.frame else { throw WindowProblem.unavailable }
        var snapshot = Snapshot(window: WindowRef(element: window), frame: frame)
        snapshot.desktopID = DesktopWindow.current().resolveID(for: snapshot.window, frame: frame)
        return snapshot
    }

    nonisolated static func frontDesktopWindow(at point: CGPoint, in desktop: [DesktopWindow]) -> DesktopWindow? {
        desktop.first { $0.frame.contains(point) }
    }

    nonisolated static func matchingAXWindow<Window>(
        in windows: [Window],
        desktop: DesktopWindow,
        id: (Window) -> CGWindowID?,
        frame: (Window) -> CGRect?,
        tolerance: CGFloat = 4
    ) -> Window? {
        if let exact = windows.first(where: { id($0) == desktop.id }) {
            return exact
        }
        return windows.first { frame($0)?.matches(desktop.frame, tolerance: tolerance) == true }
    }

    nonisolated static func desktopID(
        for snapshot: Snapshot,
        at point: CGPoint,
        in desktop: [DesktopWindow],
        resolver: AXWindowIdentifier.Resolver? = AXWindowIdentifier.defaultResolver
    ) -> CGWindowID? {
        if let id = desktop.resolveID(for: snapshot.window, frame: snapshot.frame, resolver: resolver) {
            return id
        }
        guard let top = frontDesktopWindow(at: point, in: desktop),
              top.matches(snapshot.window, frame: snapshot.frame) else { return nil }
        return top.id
    }

    nonisolated static func pointerTravelAllowsMovementCheck(
        from start: DragOrigin,
        pointer: CGPoint,
        allowPointerDrag: Bool
    ) -> Bool {
        (start.onTitleBar || allowPointerDrag)
            && hypot(pointer.x - start.point.x, pointer.y - start.point.y) >= 3
    }

    nonisolated static func confirmsMovement(
        from start: DragOrigin,
        currentFrame: CGRect?,
        pointer: CGPoint,
        allowPointerDrag: Bool
    ) -> Bool {
        guard pointerTravelAllowsMovementCheck(from: start, pointer: pointer, allowPointerDrag: allowPointerDrag) else {
            return false
        }
        if let currentFrame, start.moved(to: currentFrame, pointer: pointer) {
            return true
        }
        // 微信等自绘标题栏会延迟更新 AXPosition。起点已经命中标题栏时，按指针移动确认拖动。
        guard allowPointerDrag else { return false }
        return currentFrame != nil
    }

    nonisolated static func shouldSkipRedundantMovementProbe(
        lastFrame: CGRect?,
        currentFrame: CGRect?,
        allowPointerDrag: Bool
    ) -> Bool {
        guard !allowPointerDrag, let lastFrame, let currentFrame else { return false }
        return lastFrame == currentFrame
    }

    // 查找期间窗口可能已被拖走。起拖时的列表里有它，就以那时的位置为起点。
    nonisolated static func dragStartFrame(_ frame: CGRect, id: CGWindowID?, in desktop: [DesktopWindow]) -> CGRect {
        guard let start = desktop.first(where: { $0.id == id })?.frame, start.size.matches(frame.size) else { return frame }
        return start
    }

    // 查找慢时原窗口已经移开，命中的会是后面露出来的窗口或桌面。不在列表里的标准窗口是浮在上层的面板，保留命中结果。
    nonisolated static func dragHitWasBehind(_ id: CGWindowID?, isStandard: Bool, at point: CGPoint, in desktop: [DesktopWindow]) -> Bool {
        guard let front = frontDesktopWindow(at: point, in: desktop), front.id != id else { return false }
        return !isStandard || desktop.contains { $0.id == id }
    }

    // dragStart 是起拖那一刻的窗口列表，只有拖动时传入。
    func underPointer(_ point: CGPoint, titleBarOnly: Bool = true, dragStart: [DesktopWindow]? = nil) -> Snapshot? {
        let desktop = dragStart ?? DesktopWindow.current()
        let root: AXUIElement
        switch AccessibilityAccess.current() {
        case .basic: return nil
        case .full: root = system
        case .limited:
            guard let front = Self.frontDesktopWindow(at: point, in: desktop),
                  let app = NSRunningApplication(processIdentifier: front.pid),
                  AccessibilityAccess.limited.permits(app.bundleIdentifier) else { return nil }
            root = AXUIElementCreateApplication(front.pid)
            root.applyMessagingTimeout()
        }
        var hit: AXUIElement?
        root.applyMessagingTimeout()
        let status = AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit)
        let hitUnavailable = status != .success || hit == nil
        let window = Self.resolvePointerWindow(
            status: status,
            hit: hit,
            windowForHit: { element in
                element.child(kAXWindowAttribute)
            },
            fallback: { windowMatchingDesktopFrame(at: point, desktop: desktop) }
        )
        guard var window else { return nil }
        func isStandard(_ element: AXUIElement) -> Bool {
            Self.isStandardWindow(
                role: element.attribute(kAXRoleAttribute) as? String,
                subrole: element.attribute(kAXSubroleAttribute) as? String
            )
        }
        var standard = isStandard(window)
        if let dragStart,
           Self.dragHitWasBehind(AXWindowIdentifier.windowID(for: window), isStandard: standard, at: point, in: dragStart) {
            // 第一次联系某个 App 可能超时。宁可返回空让调用方再查一次，也不能认错窗口。
            guard let dragged = windowMatchingDesktopFrame(at: point, desktop: dragStart) else { return nil }
            window = dragged
            standard = true
        }
        let pid = window.processIdentifier
        guard pid != getpid(), standard,
              let reported = window.frame else { return nil }
        let ref = WindowRef(element: window)
        let id = Self.desktopID(for: Snapshot(window: ref, frame: reported), at: point, in: desktop)
        let frame = dragStart.map { Self.dragStartFrame(reported, id: id, in: $0) } ?? reported
        guard !titleBarOnly || DragOrigin(frame: frame, point: point).onTitleBar
                  || (hitUnavailable
                      && AppDragQuirks.allowsFallbackDrag(
                          bundleIdentifier: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
                          frame: frame,
                          point: point
                      )) else { return nil }
        return Snapshot(window: ref, frame: frame, desktopID: id)
    }

    private func windowMatchingDesktopFrame(at point: CGPoint, desktop: [DesktopWindow]) -> AXUIElement? {
        guard let target = Self.frontDesktopWindow(at: point, in: desktop),
              let app = NSRunningApplication(processIdentifier: target.pid),
              AccessibilityAccess.current().permits(app.bundleIdentifier) else { return nil }
        let application = AXUIElementCreateApplication(target.pid)
        guard let windows = application.attribute(kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        let axWindows = windows.filter {
            Self.isStandardWindow(
                role: $0.attribute(kAXRoleAttribute) as? String,
                subrole: $0.attribute(kAXSubroleAttribute) as? String
            )
        }
        return Self.matchingAXWindow(
            in: axWindows,
            desktop: target,
            id: { AXWindowIdentifier.windowID(for: $0) },
            frame: { $0.frame }
        )
    }

    struct MovementProbe: Equatable {
        var frame: CGRect?
        var skipped: Bool
        var moving: Bool
    }

    func probeMovement(
        _ target: Snapshot,
        from start: DragOrigin,
        pointer: CGPoint,
        allowPointerDrag: Bool = false,
        lastFrame: CGRect?
    ) -> MovementProbe {
        let frame = target.desktopID.flatMap(DesktopWindow.frame(of:)) ?? target.window.element.frame
        if Self.shouldSkipRedundantMovementProbe(
            lastFrame: lastFrame,
            currentFrame: frame,
            allowPointerDrag: allowPointerDrag
        ) {
            return MovementProbe(frame: frame, skipped: true, moving: false)
        }
        return MovementProbe(
            frame: frame,
            skipped: false,
            moving: Self.confirmsMovement(
                from: start,
                currentFrame: frame,
                pointer: pointer,
                allowPointerDrag: allowPointerDrag
            )
        )
    }

    func isMoving(
        _ window: WindowRef,
        from start: DragOrigin,
        pointer: CGPoint,
        allowPointerDrag: Bool = false
    ) -> Bool {
        Self.confirmsMovement(
            from: start,
            currentFrame: window.element.frame,
            pointer: pointer,
            allowPointerDrag: allowPointerDrag
        )
    }

    func confirmEngage(_ window: WindowRef) throws {
        try check(window.element)
    }

    func pointerHitUnavailable(at point: CGPoint) -> Bool {
        let root: AXUIElement
        switch AccessibilityAccess.current() {
        case .basic: return false
        case .full: root = system
        case .limited:
            guard let front = DesktopWindow.current().first(where: { $0.frame.contains(point) }),
                  let app = NSRunningApplication(processIdentifier: front.pid),
                  AccessibilityAccess.limited.permits(app.bundleIdentifier) else { return false }
            root = AXUIElementCreateApplication(front.pid)
            root.applyMessagingTimeout()
        }
        var hit: AXUIElement?
        root.applyMessagingTimeout()
        return AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) != .success || hit == nil
    }

    func frame(of window: WindowRef) -> CGRect? {
        window.element.frame
    }

    func minimum(_ snapshot: Snapshot) -> CGSize {
        guard let known = measurements.first(where: { $0.window == snapshot.window }) else { return .zero }
        return CGSize(width: min(known.minimum.width, snapshot.frame.width),
                      height: min(known.minimum.height, snapshot.frame.height))
    }

    private func record(_ snapshot: Snapshot, target: CGRect, actual: CGRect) {
        var size = minimum(snapshot)
        size.width = actual.width > target.width ? actual.width : min(size.width, actual.width)
        size.height = actual.height > target.height ? actual.height : min(size.height, actual.height)
        measurements.removeAll { $0.window == snapshot.window }
        if measurements.count >= 64 { measurements.removeFirst() }
        measurements.append((snapshot.window, size, actual.size))
    }

    func suggestion(_ last: Placement?, for target: Snapshot, on display: Display, gap: CGFloat) async -> Tile? {
        guard let last, last.display.hasSameIdentity(as: display), last.before.window != target.window,
              let tile = last.tile.pair else { return nil }
        guard let current = last.before.window.element.frame,
              current.matches(last.after), tile.fits(beside: current, in: display.workArea, gap: gap),
              await isVisible(last.before.window, frame: current) else { return nil }
        let zone = tile.frame(in: display.workArea, gap: gap)
        guard let measured = measurements.first(where: { $0.window == target.window }),
              measured.accepted.width <= zone.width, measured.accepted.height <= zone.height else { return nil }
        return tile
    }

    func isVisible(_ window: WindowRef, frame: CGRect, id: CGWindowID? = nil) async -> Bool {
        // AX 写入响应会早于窗口服务器提交下一帧。仅在两边不同步时复查。
        for attempt in 0...4 {
            if DesktopWindow.current().contains(where: { ($0.id == id || id == nil) && $0.matches(window, frame: frame) }) {
                return true
            }
            guard attempt < 4, window.element.frame?.matches(frame) == true else { break }
            try? await Task.sleep(for: .milliseconds(12))
        }
        return false
    }

    private func write(_ element: AXUIElement, frame: CGRect) async -> CGRect? {
        let pid = element.processIdentifier
        return await withEnhancedUIDisabled(for: pid) {
            await writeUnwrapped(element, frame: frame)
        }
    }

    private func writeUnwrapped(_ element: AXUIElement, frame: CGRect) async -> CGRect? {
        // 跨屏时先缩小以便移入小屏，再按目标屏幕约束重设尺寸。部分 App 会异步提交位置，
        // 位置落地后最多补写一次尺寸，避免反复写入造成窗口二次移动卡顿。
        guard var actual = element.frame else { return nil }
        func waitForFrame() async -> Bool {
            try? await Task.sleep(for: .milliseconds(12))
            guard let next = element.frame else { return false }
            actual = next
            return true
        }
        if !actual.size.matches(frame.size, tolerance: 1) {
            guard element.resize(frame.size), await waitForFrame() else { return actual }
        }
        if !actual.origin.matches(frame.origin, tolerance: 1) {
            guard element.position(frame.origin), await waitForFrame() else { return actual }
        }
        if !actual.size.matches(frame.size, tolerance: 1) {
            guard element.resize(frame.size), await waitForFrame() else { return actual }
        }
        if !actual.origin.matches(frame.origin, tolerance: 1) {
            guard element.position(frame.origin), await waitForFrame() else { return actual }
        }
        if !actual.size.matches(frame.size, tolerance: 1) {
            guard element.resize(frame.size), await waitForFrame() else { return actual }
        }
        return actual
    }

    func restore(_ original: Snapshot, ifUnchanged expected: CGRect? = nil) async throws {
        try await serialize {
            try await restoreUnlocked(original, ifUnchanged: expected)
        }
    }

    private func restoreUnlocked(_ original: Snapshot, ifUnchanged expected: CGRect? = nil) async throws {
        let element = original.window.element
        try check(element)
        guard let current = element.frame else { throw WindowProblem.unavailable }
        if let expected, !Self.matchesValidatedFrame(current, expected: expected) { throw WindowProblem.changed }
        if current.matches(original.frame, tolerance: 0) { return }
        guard let actual = await write(element, frame: original.frame), actual.matches(original.frame, tolerance: 2) else {
            throw WindowProblem.restore
        }
    }

    func moveFrame(
        pid: pid_t,
        target: CGRect,
        tile: Tile,
        workArea: CGRect,
        alignmentArea: CGRect,
        readEnhancedUI: (pid_t) -> Bool = WindowService.readEnhancedUI,
        writeEnhancedUI: (Bool, pid_t) -> Bool = WindowService.writeEnhancedUI,
        writeFrame: (CGRect) async -> CGRect?,
        reposition: (CGPoint) -> Void,
        currentFrame: () -> CGRect?
    ) async throws -> CGRect {
        try await withEnhancedUIDisabled(for: pid, read: readEnhancedUI, write: writeEnhancedUI) {
            guard var actual = await writeFrame(target) else { throw WindowProblem.failed }
            if !actual.matches(target, tolerance: 0) {
                // 终端常按字符对齐，部分 App 还限制最小宽度。优先保留用户选中的边。
                let origin = Self.alignedOrigin(size: actual.size, target: target, tile: tile, area: alignmentArea)
                reposition(origin)
                guard let adjusted = currentFrame(), abs(adjusted.minX - origin.x) <= 3,
                      abs(adjusted.minY - origin.y) <= 3, workArea.intersects(adjusted) else {
                    throw WindowProblem.failed
                }
                actual = adjusted
            }
            return actual
        }
    }

    private func move(_ snapshot: Snapshot, to target: CGRect, tile: Tile, display: Display, within area: CGRect? = nil) async throws -> Placement {
        let element = snapshot.window.element
        let actual = try await moveFrame(
            pid: snapshot.window.pid,
            target: target,
            tile: tile,
            workArea: display.workArea,
            alignmentArea: area ?? display.workArea,
            writeFrame: { await self.writeUnwrapped(element, frame: $0) },
            reposition: { element.position($0) },
            currentFrame: { element.frame }
        )
        record(snapshot, target: target, actual: actual)
        return Placement(before: snapshot, after: actual, display: display, tile: tile, desktopID: snapshot.desktopID)
    }

    func moveToDisplay(_ snapshot: Snapshot, from source: Display, to target: Display, gap: CGFloat) async throws -> Placement {
        try await serialize {
            try check(snapshot.window.element)
            let destination = Display.movedFrame(snapshot.frame, from: source, to: target, gap: gap)
            let result = try await move(snapshot, to: destination, tile: .center, display: target)
            if result.desktopID == nil, let identified = await identify([result]).first { return identified }
            return result
        }
    }

    func adjustment(_ first: Snapshot, _ second: Snapshot, tile: Tile, display: Display, gap: CGFloat) throws -> Adjustment {
        guard let split = Split.plan(tile: tile, area: display.workArea, gap: gap,
                                     first: minimum(first), second: minimum(second)) else { throw WindowProblem.overlap }
        return Adjustment(first: first, second: second, display: display, gap: gap, split: split)
    }

    enum PlaceOutcome: Sendable {
        case placed(Placement)
        case smartFitted([Placement])
    }

    func place(_ snapshot: Snapshot, tile: Tile, display: Display, gap: CGFloat,
               pairedWith previous: Placement?, afterDrag: Bool = false, smartFit: Bool = false) async throws -> PlaceOutcome {
        try await serialize {
            try await placeUnlocked(snapshot, tile: tile, display: display, gap: gap,
                                    pairedWith: previous, afterDrag: afterDrag, smartFit: smartFit)
        }
    }

    private func placeUnlocked(_ snapshot: Snapshot, tile: Tile, display: Display, gap: CGFloat,
                               pairedWith previous: Placement?, afterDrag: Bool = false, smartFit: Bool = false) async throws -> PlaceOutcome {
        try check(snapshot.window.element)
        guard afterDrag || Self.matchesValidatedFrame(snapshot.window.element.frame, expected: snapshot.frame) else { throw WindowProblem.changed }
        if !afterDrag, snapshot.desktopID != nil { try await validate(snapshot) }
        // 若已知最小尺寸会导致与相邻窗口冲突，Smart Fit 模式下直接按可用空间落位，避免先移动再弹回。
        if smartFit, let previous, previous.display.hasSameIdentity(as: display), previous.tile.pair == tile,
           previous.before.window != snapshot.window, let occupied = previous.before.window.element.frame,
           occupied.matches(previous.after),
           await isVisible(previous.before.window, frame: occupied) {
            let knownMin = minimum(snapshot)
            let target = tile.frame(in: display.workArea, gap: gap)
            let projected = CGRect(
                origin: target.origin,
                size: CGSize(width: max(target.width, knownMin.width), height: max(target.height, knownMin.height))
            )
            if !tile.preservesGap(between: projected, and: occupied, gap: gap) {
                let first = Snapshot(window: previous.before.window, frame: occupied)
                let request = try adjustment(first, snapshot, tile: previous.tile, display: display, gap: gap)
                return .smartFitted(try await applyUnlocked(request))
            }
        }
        let target = tile.frame(in: display.workArea, gap: gap)
        do {
            let result = try await move(snapshot, to: target, tile: tile, display: display)
            if let previous, previous.display.hasSameIdentity(as: display), previous.tile.pair == tile,
               previous.before.window != snapshot.window, let occupied = previous.before.window.element.frame,
               occupied.matches(previous.after), !tile.preservesGap(between: result.after, and: occupied, gap: gap),
               await isVisible(previous.before.window, frame: occupied) {
                let first = Snapshot(window: previous.before.window, frame: occupied)
                let request = try adjustment(first, snapshot, tile: previous.tile, display: display, gap: gap)
                if smartFit {
                    // 就地按 Split 计划直接贴合，不再先弹回原位；撤销记录保留 second 初始位置。
                    var a = try await move(first, to: request.split.first, tile: request.split.tile, display: display)
                    a.desktopID = previous.desktopID
                    do {
                        var b = try await move(snapshot, to: request.split.second, tile: tile, display: display)
                        b.desktopID = snapshot.desktopID
                        return .smartFitted(await identify([a, b]))
                    } catch {
                        try? await restoreUnlocked(first, ifUnchanged: a.after)
                        throw error
                    }
                }
                throw request
            }
            if result.desktopID == nil, let identified = await identify([result]).first { return .placed(identified) }
            return .placed(result)
        } catch {
            try await restoreUnlocked(snapshot)
            throw error
        }
    }

    func placeDirect(_ snapshot: Snapshot, tile: Tile, display: Display, gap: CGFloat, afterDrag: Bool = false) async throws -> Placement {
        try await serialize {
            try check(snapshot.window.element)
            guard afterDrag || Self.matchesValidatedFrame(snapshot.window.element.frame, expected: snapshot.frame) else { throw WindowProblem.changed }
            if !afterDrag, snapshot.desktopID != nil { try await validate(snapshot) }
            let target = tile.frame(in: display.workArea, gap: gap)
            let result = try await move(snapshot, to: target, tile: tile, display: display)
            if result.desktopID == nil, let identified = await identify([result]).first { return identified }
            return result
        }
    }

    func validate(_ snapshot: Snapshot, id: CGWindowID? = nil) async throws {
        let app = NSRunningApplication(processIdentifier: snapshot.window.pid)
        guard let app else { throw WindowProblem.unavailable }
        guard AccessibilityAccess.current().permits(app.bundleIdentifier) else { throw WindowProblem.permission }
        try check(snapshot.window.element)
        guard let current = snapshot.window.element.frame, Self.matchesValidatedFrame(current, expected: snapshot.frame) else { throw WindowProblem.changed }
        guard await isVisible(snapshot.window, frame: current, id: snapshot.desktopID ?? id) else { throw WindowProblem.offSpace }
    }

    func apply(_ request: Adjustment) async throws -> [Placement] {
        try await serialize {
            try await applyUnlocked(request)
        }
    }

    private func applyUnlocked(_ request: Adjustment) async throws -> [Placement] {
        let first = request.first, second = request.second, split = request.split
        guard first.window != second.window, let pair = split.tile.pair else { throw WindowProblem.unavailable }
        try await validate(first)
        try await validate(second)
        let desktop = DesktopWindow.current()
        let firstID = first.desktopID ?? desktop.resolveID(for: first.window, frame: first.frame)
        let secondID = second.desktopID ?? desktop.resolveID(for: second.window, frame: second.frame)
        var firstResult: Placement?
        var secondResult: Placement?
        var touchedSecond = false
        do {
            var a = try await move(first, to: split.first, tile: split.tile, display: request.display)
            a.desktopID = firstID
            firstResult = a
            try await validate(second, id: secondID)
            touchedSecond = true
            var b = try await move(second, to: split.second, tile: pair, display: request.display)
            b.desktopID = secondID
            secondResult = b
            guard Self.matchesValidatedFrame(first.window.element.frame, expected: a.after),
                  Self.matchesValidatedFrame(second.window.element.frame, expected: b.after) else { throw WindowProblem.changed }
            guard split.accepts(a.after, b.after, in: request.display.workArea, gap: request.gap) else {
                let revised = try adjustment(first, second, tile: split.tile, display: request.display, gap: request.gap)
                guard revised.split != split else { throw WindowProblem.overlap }
                throw revised
            }
            return await identify([a, b])
        } catch {
            // 一扇窗失效时仍要独立恢复另一扇窗。
            var failure: Error?
            if touchedSecond {
                do { try await restoreUnlocked(second, ifUnchanged: secondResult?.after) } catch { failure = error }
            }
            try await restoreUnlocked(first, ifUnchanged: firstResult?.after)
            if let failure { throw failure }
            throw error
        }
    }

    struct WorkspacePlaceResult: Sendable {
        let placed: [Placement]
        let failedCount: Int
    }

    func placeWorkspaceAssignments(_ entries: [Assignment], screens: [Display]) async -> WorkspacePlaceResult {
        await serialize {
            let desktop = DesktopWindow.current()
            let ids = entries.map { $0.snapshot.desktopID ?? desktop.resolveID(for: $0.snapshot.window, frame: $0.snapshot.frame) }
            let result = await placeWorkspaceAssignmentsUnlocked(
                entries,
                ids: ids,
                screens: screens,
                validateEntry: { snapshot, id in try await self.validate(snapshot, id: id) },
                moveEntry: { snapshot, zone in
                    try await self.move(snapshot, to: zone.frame, tile: .fill, display: zone.display, within: zone.display.workArea)
                }
            )
            return WorkspacePlaceResult(placed: await identify(result.placed), failedCount: result.failedCount)
        }
    }

    func placeWorkspaceAssignmentsForTesting(
        _ entries: [Assignment],
        screens: [Display],
        validateEntry: (Snapshot, CGWindowID?) async throws -> Void,
        moveEntry: (Snapshot, Zone) async throws -> Placement
    ) async -> WorkspacePlaceResult {
        await serialize {
            await placeWorkspaceAssignmentsUnlocked(
                entries,
                ids: entries.map(\.snapshot.desktopID),
                screens: screens,
                validateEntry: validateEntry,
                moveEntry: moveEntry
            )
        }
    }

    private func placeWorkspaceAssignmentsUnlocked(
        _ entries: [Assignment],
        ids: [CGWindowID?],
        screens: [Display],
        validateEntry: (Snapshot, CGWindowID?) async throws -> Void,
        moveEntry: (Snapshot, Zone) async throws -> Placement
    ) async -> WorkspacePlaceResult {
        var usedWindows: [WindowRef] = []
        var completed: [Placement] = []
        var failedCount = 0
        for (index, entry) in entries.enumerated() {
            guard !usedWindows.contains(entry.snapshot.window) else {
                failedCount += 1
                continue
            }
            usedWindows.append(entry.snapshot.window)
            do {
                try await validateEntry(entry.snapshot, ids[index])
                var result = try await moveEntry(entry.snapshot, entry.zone)
                result.desktopID = ids[index]
                result.requiredDisplays = entry.zone.screens
                result.trackSource(in: screens)
                completed.append(result)
            } catch {
                failedCount += 1
            }
        }
        return WorkspacePlaceResult(placed: completed, failedCount: failedCount)
    }

    func placeZones(_ entries: [Assignment], afterDrag: Bool = false, screens: [Display],
                    anchoredBy anchor: Placement? = nil) async throws -> [Placement] {
        try await serialize {
            try await placeZonesUnlocked(entries, afterDrag: afterDrag, screens: screens, anchoredBy: anchor)
        }
    }

    private func placeZonesUnlocked(_ entries: [Assignment], afterDrag: Bool = false, screens: [Display],
                                    anchoredBy anchor: Placement? = nil) async throws -> [Placement] {
        guard !entries.isEmpty, !afterDrag || entries.count == 1 else { throw WindowProblem.unavailable }
        let desktop = DesktopWindow.current()
        if let anchor {
            guard !afterDrag, anchor.desktopID != nil else { throw WindowProblem.unavailable }
            try await validate(anchor.current)
            for (index, entry) in entries.enumerated() {
                guard let id = entry.snapshot.desktopID, id != anchor.desktopID,
                      entry.snapshot.window != anchor.before.window,
                      !entries.prefix(index).contains(where: { $0.snapshot.desktopID == id }) else { throw WindowProblem.unavailable }
                guard !entry.zone.frame.intersects(anchor.after),
                      !desktop.contains(where: { $0.id != id && $0.occupies(entry.zone.frame) }) else { throw WindowProblem.changed }
            }
        }
        let ids = entries.map { $0.snapshot.desktopID ?? desktop.resolveID(for: $0.snapshot.window, frame: $0.snapshot.frame) }
        if !afterDrag {
            for (index, entry) in entries.enumerated() {
                guard !entries.prefix(index).contains(where: { $0.snapshot.window == entry.snapshot.window }) else {
                    throw WindowProblem.unavailable
                }
                try await validate(entry.snapshot, id: ids[index])
            }
        }
        var completed = [Placement]()
        var writing: Snapshot?
        do {
            for (index, entry) in entries.enumerated() {
                if afterDrag { try check(entry.snapshot.window.element) }
                else { try await validate(entry.snapshot, id: ids[index]) }
                writing = entry.snapshot
                var result = try await move(entry.snapshot, to: entry.zone.frame, tile: .fill, display: entry.zone.display, within: entry.zone.frame)
                result.desktopID = ids[index]
                result.requiredDisplays = entry.zone.screens
                result.trackSource(in: screens)
                completed.append(result)
                writing = nil
                let allowedArea: CGRect
                if entry.zone.screens.count >= 2, let span = DisplayGroup.canvasArea(entry.zone.screens) {
                    allowedArea = span.union(entry.zone.frame)
                } else {
                    allowedArea = entry.zone.frame
                }
                guard allowedArea.contains(result.after) else { throw WindowProblem.overlap }
            }
            for item in completed where !Self.matchesValidatedFrame(item.before.window.element.frame, expected: item.after) {
                throw WindowProblem.changed
            }
            if let anchor { try await validate(anchor.current) }
            return await identify(completed)
        } catch {
            var failed = false
            if let writing {
                do { try await restoreUnlocked(writing) } catch { failed = true }
            }
            for item in completed.reversed() {
                do { try await restoreUnlocked(item.before, ifUnchanged: item.after) } catch { failed = true }
            }
            if failed { throw WindowProblem.restore }
            throw error
        }
    }

    // 同一 App 的重叠窗口在分区后才能区分。已有的窗口编号始终优先。
    private func identify(_ placements: [Placement]) async -> [Placement] {
        guard placements.contains(where: { $0.desktopID == nil }) else { return placements }
        // 窗口服务器可能还在报告落位前的边界，等同一帧中各成员都能唯一匹配再保存。
        for attempt in 0...5 {
            let desktop = DesktopWindow.current()
            let identified = placements.map { item in
                var result = item
                if item.desktopID == nil { result.desktopID = desktop.resolveID(for: item.before.window, frame: item.after) }
                return result
            }
            let ids = identified.compactMap(\.desktopID)
            if Set(ids).count == placements.count, identified.allSatisfy({ item in
                desktop.contains { $0.id == item.desktopID && $0.matches(item.before.window, frame: item.after) }
            }) { return identified }
            if attempt < 5 { try? await Task.sleep(for: .milliseconds(12)) }
        }
        return placements
    }

    func undo(_ placements: [Placement], screens: [Display]) async -> [Int: WindowProblem] {
        await serialize {
            var failures = [Int: WindowProblem]()
            for index in placements.indices.reversed() {
                let placement = placements[index]
                do {
                    guard screens.containsDisplay(placement.display),
                          placement.requiredDisplays.allSatisfy({ screens.containsDisplay($0) }) else {
                        throw WindowProblem.displayMissing
                    }
                    let target = Snapshot(window: placement.before.window, frame: placement.after)
                    try await validate(target, id: placement.desktopID)
                    try await restoreUnlocked(placement.before, ifUnchanged: placement.after)
                } catch { failures[index] = error as? WindowProblem ?? .restore }
            }
            return failures
        }
    }

    static func alignedOrigin(size: CGSize, target: CGRect, tile: Tile, area: CGRect) -> CGPoint {
        let x = tile.rightAligned ? target.maxX - size.width : target.minX
        let y = tile.bottomAligned ? target.maxY - size.height : target.minY
        return CGPoint(x: max(area.minX, min(x, area.maxX - size.width)),
                       y: max(area.minY, min(y, area.maxY - size.height)))
    }
}
