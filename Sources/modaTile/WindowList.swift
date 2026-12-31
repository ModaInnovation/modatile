import AppKit
import Darwin
import ModaAppCore
import ModaPermissions

enum AXWindowIdentifier {
    typealias Resolver = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    static let defaultResolver: Resolver? = {
        guard let handle = dlopen(nil, RTLD_LAZY),
              let symbol = dlsym(handle, "_AXUIElementGetWindow") else {
            return nil
        }
        return unsafeBitCast(symbol, to: Resolver.self)
    }()

    static func windowID(for element: AXUIElement, resolver: Resolver? = defaultResolver) -> CGWindowID? {
        guard let resolver else { return nil }
        var id: CGWindowID = 0
        guard resolver(element, &id) == .success, id != 0 else { return nil }
        return id
    }
}

struct DesktopWindow {
    let pid: pid_t
    let id: CGWindowID
    let frame: CGRect

    static func current() -> [DesktopWindow] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        let entries = info as? [[String: Any]] ?? []
        return entries.compactMap { entry in
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  entry[kCGWindowLayer as String] as? Int == 0,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty else { return nil }
            return DesktopWindow(pid: pid, id: id, frame: frame)
        }
    }

    // 窗口服务器里的实时位置。App 自己上报的位置在拖动时会晚一两百毫秒。
    static func frame(of id: CGWindowID) -> CGRect? {
        var ids: [UnsafeRawPointer?] = [UnsafeRawPointer(bitPattern: UInt(id))]
        guard let list = CFArrayCreate(nil, &ids, 1, nil),
              let entry = (CGWindowListCreateDescriptionFromArray(list) as? [[String: Any]])?.first,
              let bounds = entry[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bounds)
    }

    func matches(_ window: WindowRef, frame: CGRect) -> Bool {
        pid == window.pid && self.frame.matches(frame, tolerance: 2)
    }
}

enum WindowEnumeration {
    static let scanConcurrencyLimit = 6

    static let scanAttributes = AXAttributeBatch.frameAttributes + AXAttributeBatch.checkAttributes

    static func desktopSnapshot() -> [DesktopWindow] {
        DesktopWindow.current()
    }

    static func visibleWindows(
        from snapshot: [DesktopWindow],
        on screens: [Display],
        display: Display? = nil
    ) -> [DesktopWindow] {
        snapshot.filter { item in
            guard let owner = Display.containing(item.frame, in: screens) else { return false }
            return display == nil || owner == display
        }
    }

    static func indexMap(for visible: [DesktopWindow]) -> [CGWindowID: Int] {
        var visibleByID: [CGWindowID: Int] = [:]
        visibleByID.reserveCapacity(visible.count)
        for (index, item) in visible.enumerated() {
            visibleByID[item.id] = index
        }
        return visibleByID
    }

    static func standardFrame(from values: [String: CFTypeRef]) -> CGRect? {
        guard WindowService.isStandardWindow(
            role: AXAttributeBatch.stringValue(values[kAXRoleAttribute]),
            subrole: AXAttributeBatch.stringValue(values[kAXSubroleAttribute])
        ) else { return nil }
        return AXAttributeBatch.frame(from: values)
    }

    static func validateScanAttributes(
        _ values: [String: CFTypeRef],
        canMove: @autoclosure () -> Bool,
        canResize: @autoclosure () -> Bool
    ) throws {
        try WindowService.validateWindowAttributes(
            fullScreen: AXAttributeBatch.boolValue(values["AXFullScreen"]),
            role: AXAttributeBatch.stringValue(values[kAXRoleAttribute]),
            subrole: AXAttributeBatch.stringValue(values[kAXSubroleAttribute]),
            minimized: AXAttributeBatch.boolValue(values[kAXMinimizedAttribute]),
            modal: AXAttributeBatch.boolValue(values[kAXModalAttribute]),
            canMove: canMove(),
            canResize: canResize()
        )
    }
}

extension Array where Element == DesktopWindow {
    func uniqueID(for snapshot: Snapshot) -> CGWindowID? {
        let matches = filter { $0.matches(snapshot.window, frame: snapshot.frame) }
        return matches.count == 1 ? matches.first?.id : nil
    }

    func resolveID(
        for window: WindowRef,
        frame: CGRect,
        resolver: AXWindowIdentifier.Resolver? = AXWindowIdentifier.defaultResolver
    ) -> CGWindowID? {
        if let exactID = AXWindowIdentifier.windowID(for: window.element, resolver: resolver) {
            // Once a valid non-zero CGWindowID is returned, never fall back to frame matching across Spaces.
            return contains(where: { $0.id == exactID && $0.pid == window.pid }) ? exactID : nil
        }
        return uniqueID(for: Snapshot(window: window, frame: frame))
    }

    func index(
        for window: WindowRef,
        frame: CGRect,
        byID: [CGWindowID: Int]? = nil,
        resolver: AXWindowIdentifier.Resolver? = AXWindowIdentifier.defaultResolver
    ) -> Int? {
        if let exactID = AXWindowIdentifier.windowID(for: window.element, resolver: resolver) {
            if let mapped = byID?[exactID], indices.contains(mapped), self[mapped].pid == window.pid {
                return mapped
            }
            if byID == nil {
                return firstIndex(where: { $0.id == exactID && $0.pid == window.pid })
            }
            return nil
        }
        return firstIndex(where: { $0.matches(window, frame: frame) })
    }
}

struct Candidate: Sendable {
    let snapshot: Snapshot
    let title: String
    let minimum: CGSize
    var requiresClick = false
}

struct WindowList: Sendable {
    let main: Candidate
    let others: [Candidate]

    init(main: Candidate, others: [Candidate]) {
        self.main = main
        let all = [main] + others
        self.others = others.map { item in
            var item = item
            item.requiresClick = item.requiresClick || item.title.isEmpty || all.contains { other in
                other.snapshot.window != item.snapshot.window && other.snapshot.window.pid == item.snapshot.window.pid &&
                    other.title == item.title
            }
            return item
        }
    }
}

extension WindowService {
    private func candidate(_ snapshot: Snapshot) -> Candidate {
        let title = snapshot.window.element.attribute(kAXTitleAttribute) as? String ?? ""
        return Candidate(snapshot: snapshot, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                         minimum: minimum(snapshot))
    }

    nonisolated func scan(pid: pid_t, excluding main: WindowRef?, visible: [DesktopWindow],
                          visibleByID: [CGWindowID: Int], access: AccessibilityAccess,
                          excludedBundleIDs: Set<String>) throws -> [(Int, Snapshot)] {
        try Task.checkCancellation()
        guard pid != getpid(), let running = NSRunningApplication(processIdentifier: pid), !running.isHidden,
              access.permits(running.bundleIdentifier),
              !(running.bundleIdentifier.flatMap(WorkspaceStore.normalizeBundleID).map(excludedBundleIDs.contains) ?? false) else { return [] }
        let app = AXUIElementCreateApplication(pid)
        guard let windows = app.attribute(kAXWindowsAttribute, timeout: AXAttributeBatch.scanMessagingTimeout) as? [AXUIElement] else { return [] }
        return try windows.compactMap { element in
            try Task.checkCancellation()
            let ref = WindowRef(element: element)
            guard main.map({ ref != $0 }) ?? true else { return nil }
            let values = element.copyAttributes(WindowEnumeration.scanAttributes)
            guard let frame = WindowEnumeration.standardFrame(from: values),
                  let index = visible.index(for: ref, frame: frame, byID: visibleByID),
                  (try? WindowEnumeration.validateScanAttributes(
                    values,
                    canMove: element.canWrite(kAXPositionAttribute),
                    canResize: element.canWrite(kAXSizeAttribute)
                  )) != nil else { return nil }
            var snapshot = Snapshot(window: ref, frame: frame)
            snapshot.desktopID = visible[index].pid == ref.pid ? visible[index].id : visible.resolveID(for: ref, frame: frame)
            return (index, snapshot)
        }
    }

    func candidates(for main: Snapshot, on display: Display?, screens: [Display],
                    excludedBundleIDs: Set<String> = []) async throws -> WindowList {
        let normalizedExcluded = Set(excludedBundleIDs.compactMap(WorkspaceStore.normalizeBundleID))
        try await validate(main)
        let desktop = WindowEnumeration.desktopSnapshot()
        let visible = WindowEnumeration.visibleWindows(from: desktop, on: screens, display: display)
        let visibleByID = WindowEnumeration.indexMap(for: visible)
        let access = AccessibilityAccess.current()
        var seen = Set<pid_t>()
        let pids = visible.map(\.pid).filter { seen.insert($0).inserted }
        // 首次连接各应用的辅助功能服务耗时较长。限制并发，只在发起对照后读取。
        var ordered: [(index: Int, candidate: Candidate)] = []
        try await withThrowingTaskGroup(of: [(Int, Snapshot)].self) { group in
            for (offset, pid) in pids.enumerated() {
                try Task.checkCancellation()
                if offset >= WindowEnumeration.scanConcurrencyLimit, let batch = try await group.next() {
                    ordered += batch.map { (index, snapshot) in (index, candidate(snapshot)) }
                }
                group.addTask { [self] in
                    try scan(pid: pid, excluding: main.window, visible: visible, visibleByID: visibleByID,
                             access: access, excludedBundleIDs: normalizedExcluded)
                }
            }
            for try await batch in group {
                ordered += batch.map { (index, snapshot) in (index, candidate(snapshot)) }
            }
        }
        // 同一应用中，另一个桌面的窗口可能恰好具有相同的边界。
        let results = ordered.sorted { $0.index < $1.index }.map { entry in
            var item = entry.candidate
            item.requiresClick = ordered.contains { $0.index == entry.index && $0.candidate.snapshot.window != item.snapshot.window }
                || visible[entry.index].matches(main.window, frame: main.frame)
            return item
        }
        return WindowList(main: candidate(main), others: results)
    }

    func foreground(_ placements: [Placement]) -> Bool {
        guard let main = placements.first else { return false }
        let window = main.before.window
        let app = AXUIElementCreateApplication(window.pid)
        app.applyMessagingTimeout()
        for other in placements.dropFirst().reversed() {
            other.before.window.element.applyMessagingTimeout()
            AXUIElementPerformAction(other.before.window.element, kAXRaiseAction as CFString)
        }
        return focus(window, in: app)
    }

    func focus(_ window: WindowRef, in app: AXUIElement) -> Bool {
        app.applyMessagingTimeout()
        window.element.applyMessagingTimeout()
        let raised = AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        if app.child(kAXFocusedWindowAttribute).map({ CFEqual($0, window.element) }) != true {
            AXUIElementSetAttributeValue(window.element, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(app, kAXFocusedWindowAttribute as CFString, window.element)
        }
        return raised == .success && app.child(kAXFocusedWindowAttribute).map { CFEqual($0, window.element) } == true
    }
}
