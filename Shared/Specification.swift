import Foundation

enum SizeUnit: String, CaseIterable, Hashable {
    case kb, mb

    var multiplier: Int { self == .kb ? 1_000 : 1_000_000 }

    func bytes(_ input: String, locale: Locale = .current) -> Int? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if self == .kb, let kb = Limit.parse(text, locale: locale) { return kb * multiplier }
        guard text.count <= 16 else { return nil }
        let parts = text.components(separatedBy: locale.decimalSeparator ?? ".")
        guard (1...2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty }),
              parts.count == 1 || parts[1].count <= (self == .kb ? 3 : 6) else { return nil }
        var normalized: [String] = []
        for part in parts {
            var digits = ""
            for character in part {
                guard character.unicodeScalars.count == 1,
                      character.unicodeScalars.first?.properties.numericType == .decimal,
                      let digit = character.wholeNumberValue else { return nil }
                digits.append(String(digit))
            }
            normalized.append(digits)
        }
        guard let number = Decimal(string: normalized.joined(separator: "."), locale: Locale(identifier: "en_US_POSIX")) else {
            return nil
        }
        let bytes = number * Decimal(multiplier)
        guard bytes >= 1 && bytes <= 10_000_000 else { return nil }
        return NSDecimalNumber(decimal: bytes).intValue
    }

    func text(_ bytes: Int) -> String {
        (Double(bytes) / Double(multiplier)).formatted(.number.grouping(.never).precision(.fractionLength(0...6)))
    }
}

enum ResizeMode: String, Codable, CaseIterable {
    case automatic, exact, percent, fit
}

struct PhotoSpecification: Codable, Hashable {
    var maximumBytes: Int? = 200_000
    var minimumBytes: Int?
    var format: PhotoFormat = .jpeg
    var mode: ResizeMode = .automatic
    var width = 600
    var height = 600
    var percent = 100
    var cropX = 50
    var cropY = 50
    var quality: Int?
    var keepEXIF = false
    var keepLocation = false

    var valid: Bool {
        (maximumBytes.map { (1...10_000_000).contains($0) } ?? (minimumBytes == nil)) &&
        (minimumBytes.map { (1...(max(1, maximumBytes ?? 1))).contains($0) } ?? true) &&
        PhotoFormat.outputs.contains(format) &&
        (1...Compressor.sideBudget).contains(width) && (1...Compressor.sideBudget).contains(height) &&
        (mode != .exact || width * height <= Compressor.pixelBudget) &&
        (1...100).contains(percent) && (0...100).contains(cropX) && (0...100).contains(cropY) &&
        (quality.map { (1...100).contains($0) } ?? true) &&
        (!keepLocation || keepEXIF)
    }

    var normalized: Self {
        var copy = self
        if mode != .exact && mode != .fit { copy.width = 600; copy.height = 600 }
        if mode != .percent { copy.percent = 100 }
        if mode != .exact { copy.cropX = 50; copy.cropY = 50 }
        if format == .png || format == .tiff { copy.quality = nil }
        return copy
    }

    func accepts(_ bytes: Int) -> Bool {
        bytes > 0 && bytes >= (minimumBytes ?? 1) && bytes <= (maximumBytes ?? Int.max)
    }

    func accepts(_ measured: ImageInfo, input: ImageInfo) -> Bool {
        guard valid, accepts(measured.bytes), measured.format == format else { return false }
        let dimensions = dimensions(for: input)
        if mode != .automatic { return measured.width == dimensions.width && measured.height == dimensions.height }
        return max(measured.width, measured.height) <= max(dimensions.width, dimensions.height)
    }

    func dimensions(for info: ImageInfo) -> (width: Int, height: Int) {
        func scaled(_ scale: Double) -> (width: Int, height: Int) {
            (max(1, Int((Double(info.width) * scale).rounded(.down))),
             max(1, Int((Double(info.height) * scale).rounded(.down))))
        }

        switch mode {
        case .exact: return (width, height)
        case .fit: return scaled(min(Double(width) / Double(info.width), Double(height) / Double(info.height)))
        case .percent: return scaled(Double(percent) / 100)
        case .automatic:
            let edge = Compressor.boundedSide(width: info.width, height: info.height)
            return scaled(Double(edge) / Double(max(info.width, info.height)))
        }
    }
}

enum PDFPolicy: String, Codable, CaseIterable {
    case automatic, keepText, allowRasterization
}

struct PDFSpecification: Codable, Hashable {
    var limitKB = Limit.initial
    var policy: PDFPolicy = .automatic
    var allowOversize = true

    var valid: Bool { Limit.range.contains(limitKB) }
}

struct Recipe: Codable, Hashable {
    var photo: PhotoSpecification?
    var pdf: PDFSpecification?

    init(photo: PhotoSpecification) { self.photo = photo }
    init(pdf: PDFSpecification) { self.pdf = pdf }

    var valid: Bool {
        if let photo { return photo.valid && pdf == nil && photo.maximumBytes != nil }
        return pdf?.valid == true
    }

    var normalized: Self {
        photo.map { Self(photo: $0.normalized) } ?? self
    }

    var limitKB: Int { pdf?.limitKB ?? max(1, ((photo?.maximumBytes ?? 200_000) + 999) / 1_000) }
}

struct PhotoRejection: Error {
    let issue: Issue
    let measured: ImageInfo?
}
