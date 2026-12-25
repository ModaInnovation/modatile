import Foundation
import ModaAppCore

struct NormalizedZone: Codable, Equatable, Sendable {
    var id: String, x: Double, y: Double, width: Double, height: Double

    func isValid() -> Bool {
        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              x.isFinite, y.isFinite, width.isFinite, height.isFinite else { return false }
        return x >= 0 && y >= 0 && x <= 1 && y <= 1 &&
            width > 0 && height > 0 && width <= 1 && height <= 1 &&
            x + width <= 1 && y + height <= 1
    }

    func overlaps(_ other: NormalizedZone) -> Bool {
        let w = min(x + width, other.x + other.width) - max(x, other.x)
        let h = min(y + height, other.y + other.height) - max(y, other.y)
        return w > 0 && h > 0 && w * h > 1e-5
    }
}

struct ExportedTemplate: Codable, Equatable, Sendable {
    let id: String, name: String, cuts: [String: Partition], zones: [NormalizedZone]
}

struct TemplateExportBundle: Codable, Equatable, Sendable {
    let schemaVersion: Int, templates: [ExportedTemplate]
}

enum TemplateTransferError: LocalizedError, Equatable, Sendable {
    case payloadTooLarge, invalidJSON, unsupportedVersion(Int), emptyPayload, tooManyTemplates
    case invalidTemplateID, duplicateID(String), invalidTemplateName, invalidCuts, invalidZones, duplicateName(String), builtInConflict

    var errorDescription: String? {
        switch self {
        case .payloadTooLarge: tr("模板文件过大（最大 256 KB）。", "Template file is too large (max 256 KB).")
        case .invalidJSON: tr("模板文件格式无效。", "Invalid template JSON format.")
        case .unsupportedVersion(let v): tr("不支持的模板版本：\(v)。", "Unsupported template schema version: \(v).")
        case .emptyPayload: tr("文件中没有模板。", "The file contains no templates.")
        case .tooManyTemplates: tr("模板数量超出上限（最多 64 个）。", "Too many templates (max 64).")
        case .invalidTemplateID: tr("模板 ID 无效。", "Invalid template ID.")
        case .duplicateID(let id): tr("存在重复模板 ID：\(id)。", "Duplicate template ID: \(id).")
        case .invalidTemplateName: tr("模板名称为空、过长或包含无效字符。", "Template name is empty, too long, or contains invalid characters.")
        case .invalidCuts: tr("模板分割规则无效。", "Template partition rules are invalid.")
        case .invalidZones: tr("模板归一化区域无效或存在重叠。", "Template normalized zones are invalid or overlap.")
        case .duplicateName(let name): tr("存在重复模板名称：\(name)。", "Duplicate template name: \(name).")
        case .builtInConflict: tr("不能覆盖内置模板。", "Cannot overwrite built-in templates.")
        }
    }
}

enum TemplateDuplicatePolicy: Sendable { case rename, reject }

struct TemplateImportResult: Equatable, Sendable {
    let imported: [Template], renamedCount: Int, remappedIDCount: Int
}

extension Template {
    func normalizedZones() -> [NormalizedZone] {
        var result: [NormalizedZone] = []
        func visit(_ path: String, minX: Double, minY: Double, maxX: Double, maxY: Double) {
            guard let cut = cuts[path] else {
                var w = maxX - minX, h = maxY - minY
                while minX + w > 1 { w = w.nextDown }
                while minY + h > 1 { h = h.nextDown }
                result.append(NormalizedZone(id: path.isEmpty ? "root" : path, x: minX, y: minY, width: w, height: h))
                return
            }
            let raw = switch cut.unit {
            case .percent: Double(cut.value) / 100.0
            case .first: Double(cut.value) / 1000.0
            case .second: 1.0 - Double(cut.value) / 1000.0
            }
            let ratio = min(0.99, max(0.01, raw))
            if cut.axis == .columns {
                let splitX = minX + (maxX - minX) * ratio
                visit(path + "0", minX: minX, minY: minY, maxX: splitX, maxY: maxY)
                visit(path + "1", minX: splitX, minY: minY, maxX: maxX, maxY: maxY)
            } else {
                let splitY = minY + (maxY - minY) * ratio
                visit(path + "0", minX: minX, minY: minY, maxX: maxX, maxY: splitY)
                visit(path + "1", minX: minX, minY: splitY, maxX: maxX, maxY: maxY)
            }
        }
        visit("", minX: 0, minY: 0, maxX: 1, maxY: 1)
        return result
    }
}

enum TemplateTransfer {
    static let currentSchemaVersion = 1
    static let maxPayloadBytes = 256 * 1024
    static let maxTemplateCount = 64, maxCutCount = 31, maxCutDepth = 6
    static let maxZoneCount = 32, maxNameLength = 80, maxFixedPoints = 16_384

    static func exportJSON(_ templates: [Template]) throws -> Data {
        guard !templates.isEmpty else { throw TemplateTransferError.emptyPayload }
        guard templates.count <= maxTemplateCount else { throw TemplateTransferError.tooManyTemplates }
        let items = templates.map { ExportedTemplate(id: $0.id.uuidString, name: $0.title, cuts: $0.cuts, zones: $0.normalizedZones()) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(TemplateExportBundle(schemaVersion: currentSchemaVersion, templates: items))
    }

    static func loadImportData(from url: URL) throws -> Data {
        let resolved = url.resolvingSymlinksInPath()
        let values = try resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw TemplateTransferError.invalidJSON }
        guard (values.fileSize ?? 0) <= maxPayloadBytes else { throw TemplateTransferError.payloadTooLarge }
        let data = try Data(contentsOf: resolved)
        guard data.count <= maxPayloadBytes else { throw TemplateTransferError.payloadTooLarge }
        return data
    }

    static func decodeAndValidate(_ data: Data) throws -> [Template] {
        guard data.count <= maxPayloadBytes else { throw TemplateTransferError.payloadTooLarge }
        guard let bundle = try? JSONDecoder().decode(TemplateExportBundle.self, from: data) else {
            throw TemplateTransferError.invalidJSON
        }
        guard bundle.schemaVersion == currentSchemaVersion else { throw TemplateTransferError.unsupportedVersion(bundle.schemaVersion) }
        guard !bundle.templates.isEmpty else { throw TemplateTransferError.emptyPayload }
        guard bundle.templates.count <= maxTemplateCount else { throw TemplateTransferError.tooManyTemplates }
        var seenIDsInBundle = Set<UUID>(), seenNames = Set<String>(), decoded: [Template] = []
        let forbidden = CharacterSet.controlCharacters.union(.newlines)
        for item in bundle.templates {
            guard let uuid = UUID(uuidString: item.id.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw TemplateTransferError.invalidTemplateID
            }
            guard seenIDsInBundle.insert(uuid).inserted else { throw TemplateTransferError.duplicateID(uuid.uuidString) }
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= maxNameLength, name.rangeOfCharacter(from: forbidden) == nil else {
                throw TemplateTransferError.invalidTemplateName
            }
            guard seenNames.insert(name.lowercased()).inserted else { throw TemplateTransferError.duplicateName(name) }
            guard item.cuts.count <= maxCutCount, item.cuts.allSatisfy({ path, cut in
                path.count <= maxCutDepth && path.allSatisfy({ $0 == "0" || $0 == "1" }) &&
                    (path.isEmpty || item.cuts[String(path.dropLast())] != nil) &&
                    (cut.unit == .percent ? (1...99).contains(cut.value) : (1...maxFixedPoints).contains(cut.value))
            }) else { throw TemplateTransferError.invalidCuts }
            var seenIDs = Set<String>()
            guard !item.zones.isEmpty, item.zones.count <= maxZoneCount, item.zones.count == item.cuts.count + 1,
                  item.zones.enumerated().allSatisfy({ idx, z in
                      z.isValid() && seenIDs.insert(z.id.trimmingCharacters(in: .whitespacesAndNewlines)).inserted &&
                          !item.zones.prefix(idx).contains(where: { z.overlaps($0) })
                  }) else { throw TemplateTransferError.invalidZones }
            decoded.append(Template(id: uuid, name: name, cuts: item.cuts))
        }
        return decoded
    }
}

@MainActor extension Templates {
    func exportJSON(templates: [Template]? = nil) throws -> Data { try TemplateTransfer.exportJSON(templates ?? saved) }

    @discardableResult
    func importJSON(_ data: Data, duplicatePolicy: TemplateDuplicatePolicy = .rename) throws -> TemplateImportResult {
        let candidates = try TemplateTransfer.decodeAndValidate(data)
        var existingIDs = Set(saved.map(\.id)).union([Template.development.id])
        var existingNames = Set(saved.map { $0.title.lowercased() }).union([Template.development.title.lowercased()])
        if duplicatePolicy == .reject {
            for item in candidates {
                if item.id == Template.development.id { throw TemplateTransferError.builtInConflict }
                if existingIDs.contains(item.id) { throw TemplateTransferError.duplicateID(item.id.uuidString) }
                if existingNames.contains(item.title.lowercased()) { throw TemplateTransferError.duplicateName(item.title) }
            }
        }
        var imported: [Template] = [], renamed = 0, remapped = 0
        for var item in candidates {
            if existingIDs.contains(item.id) { item.id = UUID(); remapped += 1 }
            existingIDs.insert(item.id)
            if existingNames.contains(item.title.lowercased()) {
                var n = 2
                while existingNames.contains("\(item.title) (\(n))".lowercased()) { n += 1 }
                item.name = "\(item.title) (\(n))"; renamed += 1
            }
            existingNames.insert(item.title.lowercased())
            imported.append(item)
        }
        saved.append(contentsOf: imported)
        if let first = imported.first { selection = first.id }
        return TemplateImportResult(imported: imported, renamedCount: renamed, remappedIDCount: remapped)
    }

    func resolveTemplate(_ query: String) -> Template? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines), lowered = trimmed.lowercased()
        guard !trimmed.isEmpty else { return nil }
        if let uuid = UUID(uuidString: trimmed), let byID = saved.first(where: { $0.id == uuid }) { return byID }
        if lowered == "development", let dev = saved.first(where: { $0.id == Template.development.id }) { return dev }
        let slug = DeepLinkRouter.slugify(trimmed)
        return saved.first { $0.title.lowercased() == lowered || (!slug.isEmpty && DeepLinkRouter.slugify($0.title) == slug) }
    }
}
