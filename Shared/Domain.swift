import Foundation
import UniformTypeIdentifiers

enum Limit {
    static let range = 1...10_000
    static let presets = [100, 200, 500, 1_000]
    static let initial = 200

    static func parse(_ text: String, locale: Locale = .current) -> Int? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 8 else { return nil }
        let separator = locale.groupingSeparator ?? ","
        let groups = clean.components(separatedBy: separator)
        if groups.count > 1 {
            guard let first = groups.first, (1...3).contains(first.count),
                  groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        }
        let digits = groups.joined()
        guard digits.count <= 5 else { return nil }
        var value = 0
        for digit in digits {
            guard digit.unicodeScalars.count == 1,
                  digit.unicodeScalars.first?.properties.numericType == .decimal,
                  let number = digit.wholeNumberValue else { return nil }
            value = value * 10 + number
        }
        return range.contains(value) ? value : nil
    }

    static func fits(_ bytes: Int, kb: Int) -> Bool {
        range.contains(kb) && bytes > 0 && bytes <= kb * 1_000
    }
}

enum Issue: String, LocalizedError, Codable, Identifiable {
    case invalidLimit, unsupported, unreadable, cloud, tooLarge, impossible, writeFailed
    case saveFailed, permission, ruleInvalid, ruleName, unavailable
    case pdfUnreadable, pdfLocked, pdfPageLimit, invalidPixels, pixelLimit
    case diskSpace, belowMinimum, invalidRange, encoderUnavailable, metadataMismatch, queueUnavailable

    var id: String { rawValue }
    var message: String { L.t("issue." + rawValue) }
    var errorDescription: String? { message }
}

struct CompressionRule: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var limitKB: Int
    var recipe: Recipe? = nil

    var specification: Recipe { recipe ?? Recipe(photo: PhotoSpecification(maximumBytes: limitKB * 1_000)) }
}

struct RuleBook: Codable {
    private(set) var version = 1
    var rules: [CompressionRule]

    init(rules: [CompressionRule]) { self.rules = rules }
}

struct RulePayload: Codable, Equatable {
    static let type = UTType(exportedAs: "com.hgsldswk.photokb.rule")
    static let maxBytes = 1_024
    private static let prefix = "KBPHOTO1:"

    let version: Int
    let limitKB: Int
    let recipe: Recipe?

    init(limitKB: Int) {
        self.version = 1
        self.limitKB = limitKB
        self.recipe = nil
    }

    init(recipe: Recipe) {
        self.version = 2
        self.limitKB = recipe.limitKB
        self.recipe = recipe.normalized
    }

    var specification: Recipe { recipe ?? Recipe(photo: PhotoSpecification(maximumBytes: limitKB * 1_000)) }

    var code: String {
        guard let recipe else { return Self.prefix + String(limitKB) }
        if let p = recipe.photo {
            let fields = [p.maximumBytes ?? 0, p.minimumBytes ?? 0, p.width, p.height, p.percent,
                          p.cropX, p.cropY, p.quality ?? 0, p.keepEXIF ? 1 : 0, p.keepLocation ? 1 : 0]
            return (["KB2P", p.format.rawValue, p.mode.rawValue] + fields.map { String($0, radix: 36) }).joined(separator: ".")
        }
        guard let pdf = recipe.pdf else { return "" }
        return ["KB2D", String(pdf.limitKB, radix: 36), pdf.policy.rawValue, pdf.allowOversize ? "1" : "0"].joined(separator: ".")
    }

    static func from(code: String) throws -> Self {
        let clean = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.utf8.count <= maxBytes else { throw Issue.ruleInvalid }
        if clean.hasPrefix("KB2") { return try readVersionTwoCode(clean) }
        guard clean.hasPrefix(prefix) else { throw Issue.ruleInvalid }
        let digits = clean.dropFirst(prefix.count)
        guard let limit = Int(digits), String(limit) == digits,
              Limit.range.contains(limit) else { throw Issue.ruleInvalid }
        return Self(limitKB: limit)
    }

    private static func readVersionTwoCode(_ code: String) throws -> Self {
        if let token = code.split(whereSeparator: \.isWhitespace).first {
            let fields = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            if fields.count == 4, fields[0] == "KB2D", let limit = Int(fields[1], radix: 36),
               let policy = PDFPolicy.allCases.first(where: { $0.rawValue.lowercased() == fields[2].lowercased() }), ["0", "1"].contains(fields[3]) {
                return try checked(Recipe(pdf: PDFSpecification(limitKB: limit, policy: policy, allowOversize: fields[3] == "1")))
            }
            if fields.count == 13, fields[0] == "KB2P", let format = PhotoFormat(rawValue: fields[1].uppercased()),
               let mode = ResizeMode(rawValue: fields[2].lowercased()) {
                let values = fields.dropFirst(3).compactMap { Int($0, radix: 36) }
                if values.count == 10, (0...1).contains(values[8]), (0...1).contains(values[9]) {
                    let spec = PhotoSpecification(maximumBytes: values[0], minimumBytes: values[1] == 0 ? nil : values[1],
                                                  format: format, mode: mode, width: values[2], height: values[3],
                                                  percent: values[4], cropX: values[5], cropY: values[6],
                                                  quality: values[7] == 0 ? nil : values[7], keepEXIF: values[8] == 1,
                                                  keepLocation: values[9] == 1)
                    return try checked(Recipe(photo: spec))
                }
            }
        }
        throw Issue.ruleInvalid
    }

    private static func checked(_ recipe: Recipe) throws -> Self {
        guard recipe.valid else { throw Issue.ruleInvalid }
        return Self(recipe: recipe)
    }

    static func from(data: Data) throws -> Self {
        guard data.count <= maxBytes,
              let rule = try? JSONDecoder().decode(Self.self, from: data),
              Limit.range.contains(rule.limitKB) else { throw Issue.ruleInvalid }
        if rule.version == 1, rule.recipe == nil { return rule }
        guard rule.version == 2, let recipe = rule.recipe, recipe.valid, rule.limitKB == recipe.limitKB,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys) == ["version", "limitKB", "recipe"],
              let body = object["recipe"] as? [String: Any], body.count == 1 else { throw Issue.ruleInvalid }
        let photoKeys: Set<String> = ["maximumBytes", "minimumBytes", "format", "mode", "width", "height",
                                      "percent", "cropX", "cropY", "quality", "keepEXIF", "keepLocation"]
        let pdfKeys: Set<String> = ["limitKB", "policy", "allowOversize"]
        if let fields = body["photo"] as? [String: Any] {
            guard Set(fields.keys).isSubset(of: photoKeys) else { throw Issue.ruleInvalid }
        } else if let fields = body["pdf"] as? [String: Any] {
            guard Set(fields.keys) == pdfKeys else { throw Issue.ruleInvalid }
        } else { throw Issue.ruleInvalid }
        return try checked(recipe)
    }

    static func read(_ url: URL) throws -> Self {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try Self.from(data: file.read(upToCount: maxBytes + 1) ?? Data())
    }

    func data() throws -> Data { try JSONEncoder().encode(self) }
}

enum PhotoFormat: String, Codable, CaseIterable {
    case jpeg = "JPEG", heic = "HEIC", png = "PNG", tiff = "TIFF"
    case heif = "HEIF", webp = "WebP", gif = "GIF"

    static let outputs: [Self] = [.jpeg, .png, .heic, .tiff]
    var mayAnimate: Bool { self == .webp || self == .gif || self == .png || self == .heif || self == .heic }

    static func identify(_ identifier: String) -> Self? {
        if let exact = allCases.first(where: { $0.type.identifier == identifier }) { return exact }
        let type = UTType(identifier)
        if type?.conforms(to: .heic) == true { return .heic }
        if type?.conforms(to: .heif) == true { return .heif }
        return nil
    }

    var type: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .png: return .png
        case .tiff: return .tiff
        case .heif: return .heif
        case .webp: return UTType("org.webmproject.webp") ?? .image
        case .gif: return .gif
        }
    }
}

struct ImageInfo: Codable, Equatable {
    let format: PhotoFormat
    let bytes: Int
    let width: Int
    let height: Int
    var animated: Bool? = nil
}

struct PhotoInput: Identifiable {
    var id = UUID()
    let name: String
    let url: URL?
    let info: ImageInfo?
    let issue: Issue?
    var pdf: PDFInputInfo? = nil
    var isPDF = false

    var bytes: Int? { info?.bytes ?? pdf?.bytes }
}

struct CompressionResult: Codable, Identifiable {
    let id: UUID
    let name: String
    let filename: String
    let input: ImageInfo
    let outputBytes: Int
    let width: Int
    let height: Int

    var format: PhotoFormat? = nil
    var position: Int? = nil
    var sourceFingerprint: UUID? = nil

    var deliveryIdentity: UUID { sourceFingerprint ?? id }

    var byteGrowth: Int { max(0, outputBytes - input.bytes) }
}

struct FailedPhoto: Codable, Identifiable {
    var id = UUID()
    let name: String
    let issue: Issue
    var measured: ImageInfo? = nil
}

struct ResultGroup: Codable, Identifiable {
    let id: UUID
    let limitKB: Int
    let date: Date
    var results: [CompressionResult] = []
    var failures: [FailedPhoto] = []
    var withoutLimit: Bool?
    var specification: PhotoSpecification? = nil
    var deliveryID: UUID? = nil
    var hasLimit: Bool { withoutLimit != true }
    func accepts(_ bytes: Int) -> Bool { specification?.accepts(bytes) ?? (bytes > 0 && (!hasLimit || Limit.fits(bytes, kb: limitKB))) }
    var isBatch: Bool { results.count + failures.count > 1 }
}

struct ExportHistory: Codable {
    private(set) var count = 0
    private(set) var group: UUID?
    private(set) var seen: Set<UUID> = []
    private(set) var ratedVersion: String?
    var milestoneDismissed = false
    var knownIDs: Set<UUID>?
    var milestoneAnnounced: Bool?

    mutating func record(group: UUID, ids: [UUID]) {
        if group != self.group {
            self.group = group
            seen.removeAll()
        }
        let past = knownIDs ?? seen
        let newIDs = Set(ids).subtracting(past)
        seen.formUnion(newIDs)
        knownIDs = past.union(newIDs)
        count += newIDs.count
    }
}

struct Preferences: Codable {
    var lastLimit = Limit.initial
    var exports = ExportHistory()
}
