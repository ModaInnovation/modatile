import AppKit
import ModaAppCore
import ModaDesign
import ModaPermissions
import SwiftUI

enum WorkspaceZoneTarget: Codable, Equatable, Sendable {
    case tile(String), normalizedRect(NormalizedZone)

    var label: String {
        switch self {
        case .tile(let slug): Tile.fromSlug(slug)?.name ?? slug
        case .normalizedRect(let r): "\(Int((r.width * 100).rounded()))% × \(Int((r.height * 100).rounded()))%"
        }
    }

    func frame(in display: Display, gap: CGFloat) -> CGRect {
        if case .tile(let slug) = self { return (Tile.fromSlug(slug) ?? .fill).frame(in: display.workArea, gap: gap) }
        guard case .normalizedRect(let r) = self else { return display.workArea }
        let work = display.workArea
        let pad = max(0, min(gap.rounded(), floor(min(work.width, work.height) / 6)))
        let area = work.insetBy(dx: pad, dy: pad)
        guard area.width > 0, area.height > 0, r.isValid() else { return area.integral }
        let w = min(area.width, max(1, (CGFloat(r.width) * area.width).rounded()))
        let h = min(area.height, max(1, (CGFloat(r.height) * area.height).rounded()))
        return CGRect(
            x: max(area.minX, min((area.minX + CGFloat(r.x) * area.width).rounded(), area.maxX - w)),
            y: max(area.minY, min((area.minY + CGFloat(r.y) * area.height).rounded(), area.maxY - h)),
            width: w, height: h
        ).integral
    }
}

struct WorkspaceAppRule: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var bundleIdentifier: String, appName: String, zone: WorkspaceZoneTarget
    var displayKey: String?, displayIndex: Int?
}

struct CapturedWindow: Sendable {
    let snapshot: Snapshot, bundleIdentifier: String, appName: String, display: Display
}

struct WorkspaceApplyPlan: Sendable {
    let assignments: [Assignment], unmatchedRules: [WorkspaceAppRule], skippedExcludedCount: Int
}

struct WorkspaceApplySummary: Equatable, Sendable {
    let placedCount: Int, unmatchedCount: Int, skippedExcludedCount: Int
    var failedCount: Int = 0
    let profileTitle: String

    var message: String {
        var parts = [tr("已应用「\(profileTitle)」：放置 \(placedCount) 扇窗口。",
                        "Applied \"\(profileTitle)\": placed \(placedCount) \(placedCount == 1 ? "window" : "windows").")]
        if unmatchedCount > 0 { parts.append(tr("未匹配 \(unmatchedCount) 条规则。", "Unmatched rules: \(unmatchedCount).")) }
        if skippedExcludedCount > 0 { parts.append(tr("已跳过 \(skippedExcludedCount) 个排除的 App。", "Skipped excluded apps: \(skippedExcludedCount).")) }
        if failedCount > 0 { parts.append(tr("有 \(failedCount) 扇窗口未能放置。", "Failed to place: \(failedCount).")) }
        return parts.joined(separator: " ")
    }
}

struct WorkspaceProfile: Codable, Equatable, Identifiable, Sendable {
    static let maxRules = 24, selfBundleID = "com.modainnovation.modatile"
    private static let snapOrder: [Tile] = [
        .fill, .center, .topLeft, .topRight, .bottomLeft, .bottomRight,
        .firstThird, .centerThird, .lastThird, .wideLeft, .wideRight, .narrowLeft, .narrowRight,
        .left, .right, .top, .bottom,
    ]
    var id = UUID()
    var name: String, rules: [WorkspaceAppRule]
    var title: String {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? tr("未命名工作区", "Untitled Workspace") : t
    }

    static func sortedScreens(_ screens: [Display]) -> [Display] {
        screens.sorted { abs($0.frame.minX - $1.frame.minX) > 1 ? $0.frame.minX < $1.frame.minX : $0.frame.minY < $1.frame.minY }
    }

    static func capture(name: String, windows: [CapturedWindow], screens: [Display], gap: CGFloat, excludedBundleIDs: Set<String>) -> WorkspaceProfile? {
        let excluded = Set(excludedBundleIDs.compactMap(WorkspaceStore.normalizeBundleID)), ordered = sortedScreens(screens)
        var rules: [WorkspaceAppRule] = []
        for win in windows {
            guard let id = WorkspaceStore.normalizeBundleID(win.bundleIdentifier), id != selfBundleID, !excluded.contains(id) else { continue }
            let area = win.display.workArea
            guard area.width > 0, area.height > 0 else { continue }
            let zone: WorkspaceZoneTarget
            if let tile = snapOrder.first(where: { win.snapshot.frame.matches($0.frame(in: area, gap: gap), tolerance: 24) }) {
                zone = .tile(tile.slug)
            } else {
                let pad = max(0, min(gap.rounded(), floor(min(area.width, area.height) / 6)))
                let usable = area.insetBy(dx: pad, dy: pad)
                guard usable.width > 0, usable.height > 0 else { continue }
                let x = min(max(0, Double((win.snapshot.frame.minX - usable.minX) / usable.width)), 0.99)
                let y = min(max(0, Double((win.snapshot.frame.minY - usable.minY) / usable.height)), 0.99)
                zone = .normalizedRect(NormalizedZone(id: "r\(rules.count)", x: x, y: y,
                    width: min(1 - x, max(0.01, Double(win.snapshot.frame.width / usable.width))),
                    height: min(1 - y, max(0.01, Double(win.snapshot.frame.height / usable.height)))))
            }
            rules.append(WorkspaceAppRule(bundleIdentifier: id, appName: win.appName.isEmpty ? id : win.appName, zone: zone,
                displayKey: win.display.key.isEmpty ? nil : win.display.key,
                displayIndex: ordered.firstIndex { $0.hasSameIdentity(as: win.display) }))
            if rules.count >= maxRules { break }
        }
        return rules.isEmpty ? nil : WorkspaceProfile(name: name.trimmingCharacters(in: .whitespacesAndNewlines), rules: rules)
    }

    func planAssignments(windows: [CapturedWindow], screens: [Display], gap: CGFloat, excludedBundleIDs: Set<String>) -> WorkspaceApplyPlan {
        let excluded = Set(excludedBundleIDs.compactMap(WorkspaceStore.normalizeBundleID)), ordered = Self.sortedScreens(screens)
        var used = Set<String>(), assignments: [Assignment] = [], unmatched: [WorkspaceAppRule] = [], skipped = 0
        for rule in rules {
            guard let id = WorkspaceStore.normalizeBundleID(rule.bundleIdentifier) else { unmatched.append(rule); continue }
            if excluded.contains(id) { skipped += 1; continue }
            guard let match = windows.first(where: { !used.contains(PlacementHistory.windowKey(for: $0.snapshot)) && WorkspaceStore.normalizeBundleID($0.bundleIdentifier) == id }),
                  let target = rule.displayKey.flatMap({ dk in ordered.first { $0.key == dk } })
                    ?? rule.displayIndex.flatMap({ ordered.indices.contains($0) ? ordered[$0] : nil })
                    ?? ordered.display(matching: match.display) ?? ordered.first else {
                unmatched.append(rule); continue
            }
            used.insert(PlacementHistory.windowKey(for: match.snapshot))
            assignments.append(Assignment(snapshot: match.snapshot, zone: Zone(display: target, frame: rule.zone.frame(in: target, gap: gap))))
        }
        return WorkspaceApplyPlan(assignments: assignments, unmatchedRules: unmatched, skippedExcludedCount: skipped)
    }
}

extension WindowService {
    func visibleStandardWindows(
        screens: [Display],
        excludedBundleIDs: Set<String> = [],
        accessProvider: @Sendable () -> AccessibilityAccess = { AccessibilityAccess.current() }
    ) async throws -> [CapturedWindow] {
        let access = accessProvider()
        guard access != .basic else { throw WindowProblem.permission }
        let excluded = Set(excludedBundleIDs.compactMap(WorkspaceStore.normalizeBundleID))
        let desktop = WindowEnumeration.desktopSnapshot()
        let visible = WindowEnumeration.visibleWindows(from: desktop, on: screens)
        let visibleByID = WindowEnumeration.indexMap(for: visible)
        var seen = Set<pid_t>()
        let targets: [(pid: pid_t, bundleID: String, appName: String)] = visible.compactMap { item in
            guard seen.insert(item.pid).inserted,
                  let running = NSRunningApplication(processIdentifier: item.pid),
                  let id = running.bundleIdentifier.flatMap(WorkspaceStore.normalizeBundleID),
                  !excluded.contains(id) else { return nil }
            return (item.pid, id, running.localizedName ?? id)
        }
        var collected: [(Int, CapturedWindow)] = []
        try await withThrowingTaskGroup(of: [(Int, CapturedWindow)].self) { group in
            for (offset, target) in targets.enumerated() {
                try Task.checkCancellation()
                if offset >= WindowEnumeration.scanConcurrencyLimit, let batch = try await group.next() {
                    collected.append(contentsOf: batch)
                }
                group.addTask { [self] in
                    let entries = try scan(pid: target.pid, excluding: nil, visible: visible,
                                           visibleByID: visibleByID, access: access, excludedBundleIDs: excluded)
                    return entries.compactMap { index, snapshot in
                        guard let display = Display.containing(snapshot.frame, in: screens) else { return nil }
                        return (index, CapturedWindow(snapshot: snapshot, bundleIdentifier: target.bundleID, appName: target.appName, display: display))
                    }
                }
            }
            for try await batch in group { collected.append(contentsOf: batch) }
        }
        return collected.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

@MainActor final class WorkspaceStore: ObservableObject {
    static let profilesKey = "workspaceProfiles", excludedKey = "excludedApps"
    private let defaults: UserDefaults
    @Published var profiles: [WorkspaceProfile] {
        didSet { if let data = try? JSONEncoder().encode(profiles) { defaults.set(data, forKey: Self.profilesKey) } }
    }
    @Published var excludedBundleIDs: [String] {
        didSet { if let data = try? JSONEncoder().encode(excludedBundleIDs) { defaults.set(data, forKey: Self.excludedKey) } }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        profiles = (try? JSONDecoder().decode([WorkspaceProfile].self, from: defaults.data(forKey: Self.profilesKey) ?? Data())) ?? []
        excludedBundleIDs = (try? JSONDecoder().decode([String].self, from: defaults.data(forKey: Self.excludedKey) ?? Data())) ?? []
    }

    nonisolated static func normalizeBundleID(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty, value.count <= 160,
              value.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.union(.controlCharacters)) == nil else { return nil }
        return value
    }

    var excludedSet: Set<String> { Set(excludedBundleIDs.compactMap(Self.normalizeBundleID)) }
    func isExcluded(_ bundleIdentifier: String?) -> Bool { bundleIdentifier.flatMap(Self.normalizeBundleID).map(excludedSet.contains) ?? false }
    @discardableResult func addExcluded(_ raw: String) -> Bool {
        guard let id = Self.normalizeBundleID(raw), !excludedSet.contains(id) else { return false }
        excludedBundleIDs = (excludedBundleIDs + [id]).sorted(); return true
    }
    func removeExcluded(_ raw: String) {
        guard let id = Self.normalizeBundleID(raw) else { return }
        excludedBundleIDs.removeAll { Self.normalizeBundleID($0) == id }
    }
    func save(_ profile: WorkspaceProfile) {
        if let i = profiles.firstIndex(where: { $0.id == profile.id }) { profiles[i] = profile } else { profiles.append(profile) }
    }
    func delete(id: UUID) { profiles.removeAll { $0.id == id } }
    func resolveProfile(_ query: String) -> WorkspaceProfile? {
        let t = query.trimmingCharacters(in: .whitespacesAndNewlines), l = t.lowercased(), s = DeepLinkRouter.slugify(t)
        guard !t.isEmpty else { return nil }
        if let u = UUID(uuidString: t), let p = profiles.first(where: { $0.id == u }) { return p }
        return profiles.first { $0.title.lowercased() == l || (!s.isEmpty && DeepLinkRouter.slugify($0.title) == s) }
    }
}

struct WorkspaceProfileEditor: View {
    @ObservedObject var store: WorkspaceStore
    let onCapture: () -> Void, onApply: (WorkspaceProfile) -> Void
    @ViewState private var selectedID: UUID?
    private var activeIndex: Int? { selectedID.flatMap { id in store.profiles.firstIndex { $0.id == id } } ?? (store.profiles.isEmpty ? nil : 0) }

    var body: some View {
        if let index = activeIndex {
            let profile = store.profiles[index]
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    NameSwitcher(prompt: tr("工作区名称", "Workspace name"), label: tr("工作区名称", "Workspace name"),
                                 switchLabel: tr("切换工作区", "Switch workspace"), name: $store.profiles[index].name,
                                 canSwitch: store.profiles.count > 1) {
                        ForEach(store.profiles) { item in Button(item.title) { selectedID = item.id } }
                    }
                    IconAction(title: tr("捕获当前窗口", "Capture current windows"), symbol: "plus.rectangle.on.rectangle", action: onCapture)
                    Spacer()
                    Button(tr("应用", "Apply")) { onApply(profile) }.buttonStyle(ActionStyle(prominent: true, size: .small))
                    IconAction(title: tr("删除工作区", "Delete workspace"), symbol: "trash") { store.delete(id: profile.id); selectedID = store.profiles.first?.id }
                }
                Divider()
                ForEach(profile.rules) { rule in
                    HStack(spacing: 8) {
                        Text(verbatim: rule.appName).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        Text(verbatim: rule.bundleIdentifier).font(.system(size: 11)).foregroundStyle(ModaTheme.quiet).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(rule.zone.label).font(.system(size: 12)).foregroundStyle(ModaTheme.tint)
                    }
                }
            }
        } else {
            ModaEmptyState(symbol: "square.stack.3d.up", title: tr("暂无工作区方案", "No workspace profiles"),
                message: tr("把当前可见的标准窗口规则保存为工作区，一键恢复。", "Capture your visible standard windows to restore them in one click."),
                actionTitle: tr("捕获当前窗口", "Capture current windows"), onAction: onCapture).padding(.vertical, 16)
        }
    }
}
