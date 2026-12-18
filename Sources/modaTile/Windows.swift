import AppKit

enum WindowProblem: LocalizedError {
    case permission, unavailable, fullScreen, fixed, failed, expired, changed, restore, overlap

    var errorDescription: String? {
        switch self {
        case .permission: tr("请在系统设置中允许 modaTile 控制这个 App。", "Allow modaTile to control this app in System Settings.")
        case .unavailable: tr("请先选中一个普通窗口。", "Select a standard window first.")
        case .fullScreen: tr("请先退出全屏。", "Exit full screen first.")
        case .fixed: tr("这个窗口不支持移动或调整大小。", "This window cannot be moved or resized.")
        case .failed: tr("窗口未能移到目标位置。", "The window could not be placed.")
        case .expired: tr("没有可以撤销的布局。", "No placement to undo.")
        case .changed: tr("窗口位置已改变，已保留当前位置。", "The window has moved. Its current position was kept.")
        case .overlap: tr("窗口尺寸超过剩余空间，请选另一种布局。", "The window needs more space. Choose a different layout.")
        case .restore: tr("窗口无法恢复到原位。", "The window could not be restored.")
        }
    }
}

// 所有跨进程请求都由 WindowService 串行执行。保留元素身份，避免同一个 App 的多个窗口互相替代。
struct WindowRef: @unchecked Sendable, Equatable {
    fileprivate let element: AXUIElement
    static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.element, rhs.element) }
}

struct Snapshot: Equatable, Sendable {
    let window: WindowRef
    let frame: CGRect
}

struct Placement: Sendable {
    let before: Snapshot
    let after: CGRect
    let display: Display
    let tile: Tile

    func suggestion(for window: WindowRef, on screen: Display, current: CGRect?, gap: CGFloat) -> Tile? {
        guard window != before.window, screen == display,
              let current, current.matches(after), let pair = tile.pair,
              pair.fits(beside: current, in: display.workArea, gap: gap) else { return nil }
        return pair
    }
}

private extension AXUIElement {
    func attribute(_ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, key as CFString, &value) == .success else { return nil }
        return value
    }

    func child(_ key: String) -> AXUIElement? {
        guard let item = attribute(key), CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
        return (item as! AXUIElement)
    }

    func canWrite(_ key: String) -> Bool {
        var result = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(self, key as CFString, &result) == .success && result.boolValue
    }

    func read<T>(_ key: String, type: AXValueType, into result: inout T) -> Bool {
        guard let item = attribute(key), CFGetTypeID(item) == AXValueGetTypeID() else { return false }
        let value = item as! AXValue
        return withUnsafeMutablePointer(to: &result) { AXValueGetValue(value, type, $0) }
    }

    var frame: CGRect? {
        var point = CGPoint.zero
        var size = CGSize.zero
        guard read(kAXPositionAttribute, type: .cgPoint, into: &point),
              read(kAXSizeAttribute, type: .cgSize, into: &size), size.width > 0, size.height > 0,
              point.x.isFinite, point.y.isFinite, size.width.isFinite, size.height.isFinite else { return nil }
        return CGRect(origin: point, size: size)
    }

    func position(_ point: CGPoint) {
        var value = point
        if let data = AXValueCreate(.cgPoint, &value) {
            AXUIElementSetAttributeValue(self, kAXPositionAttribute as CFString, data)
        }
    }

    func resize(_ size: CGSize) {
        var value = size
        if let data = AXValueCreate(.cgSize, &value) {
            AXUIElementSetAttributeValue(self, kAXSizeAttribute as CFString, data)
        }
    }
}

actor WindowService {
    private let system = AXUIElementCreateSystemWide()

    init() { AXUIElementSetMessagingTimeout(system, 0.18) }

    private func check(_ element: AXUIElement) throws {
        AXUIElementSetMessagingTimeout(element, 0.18)
        if element.attribute("AXFullScreen") as? Bool == true { throw WindowProblem.fullScreen }
        guard element.attribute(kAXRoleAttribute) as? String == kAXWindowRole,
              element.attribute(kAXMinimizedAttribute) as? Bool != true,
              element.attribute(kAXModalAttribute) as? Bool != true else { throw WindowProblem.unavailable }
        guard element.canWrite(kAXPositionAttribute), element.canWrite(kAXSizeAttribute) else { throw WindowProblem.fixed }
    }

    func focused(pid: pid_t, bundleID: String?) throws -> Snapshot {
        guard WindowAccess.current().permits(bundleID) else { throw WindowProblem.permission }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.18)
        guard let window = app.child(kAXFocusedWindowAttribute) else {
            throw WindowProblem.unavailable
        }
        try check(window)
        guard let frame = window.frame else { throw WindowProblem.unavailable }
        return Snapshot(window: WindowRef(element: window), frame: frame)
    }

    func underPointer(_ point: CGPoint) -> Snapshot? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return nil }
        let window = hit.child(kAXWindowAttribute) ?? hit
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success, pid != getpid(),
              let frame = window.frame, DragOrigin(frame: frame, point: point).onTitleBar,
              window.attribute(kAXRoleAttribute) as? String == kAXWindowRole else { return nil }
        return Snapshot(window: WindowRef(element: window), frame: frame)
    }

    func isMoving(_ window: WindowRef, from start: DragOrigin, pointer: CGPoint) throws -> Bool {
        guard let frame = window.element.frame, start.moved(to: frame, pointer: pointer) else { return false }
        try check(window.element)
        return true
    }

    func frame(of window: WindowRef) -> CGRect? { window.element.frame }

    func suggestion(_ last: Placement?, for window: WindowRef, on display: Display, gap: CGFloat) -> Tile? {
        guard let last, last.display == display, last.before.window != window,
              last.tile.pair != nil else { return nil }
        return last.suggestion(for: window, on: display, current: last.before.window.element.frame, gap: gap)
    }

    private func write(_ element: AXUIElement, frame: CGRect) -> CGRect? {
        // 跨屏时先缩小以便移入小屏，再按目标屏幕约束重设尺寸。
        element.resize(frame.size)
        element.position(frame.origin)
        element.resize(frame.size)
        if let actual = element.frame, !actual.matches(frame) {
            element.position(frame.origin)
        }
        return element.frame
    }

    func restore(_ original: Snapshot, ifUnchanged expected: CGRect? = nil) throws {
        let element = original.window.element
        try check(element)
        guard let current = element.frame else { throw WindowProblem.unavailable }
        if let expected, !current.matches(expected) { throw WindowProblem.changed }
        if current.matches(original.frame) { return }
        guard let actual = write(element, frame: original.frame), actual.matches(original.frame, tolerance: 2) else {
            throw WindowProblem.restore
        }
    }

    func place(_ snapshot: Snapshot, tile: Tile, display: Display, gap: CGFloat,
               pairedWith previous: Placement?) throws -> Placement {
        let element = snapshot.window.element
        try check(element)
        let target = tile.frame(in: display.workArea, gap: gap)
        guard var actual = write(element, frame: target) else {
            try restore(snapshot)
            throw WindowProblem.failed
        }
        if !actual.matches(target) {
            // 终端常按字符对齐，部分 App 还限制最小宽度。优先保留用户选中的边。
            let origin = Self.alignedOrigin(size: actual.size, target: target, tile: tile, area: display.workArea)
            element.position(origin)
            guard let adjusted = element.frame, abs(adjusted.minX - origin.x) <= 3,
                  abs(adjusted.minY - origin.y) <= 3, display.workArea.intersects(adjusted) else {
                try restore(snapshot)
                throw WindowProblem.failed
            }
            actual = adjusted
        }
        if let previous, previous.before.window != snapshot.window, let occupied = previous.before.window.element.frame,
           occupied.matches(previous.after), actual.overlaps(occupied) {
            try restore(snapshot)
            throw WindowProblem.overlap
        }
        return Placement(before: snapshot, after: actual, display: display, tile: tile)
    }

    static func alignedOrigin(size: CGSize, target: CGRect, tile: Tile, area: CGRect) -> CGPoint {
        let x = tile.rightAligned ? target.maxX - size.width : target.minX
        let y = tile.bottomAligned ? target.maxY - size.height : target.minY
        return CGPoint(x: max(area.minX, min(x, area.maxX - size.width)),
                       y: max(area.minY, min(y, area.maxY - size.height)))
    }
}
