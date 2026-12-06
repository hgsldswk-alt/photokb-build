import CoreGraphics
import Foundation
import ImageIO

struct CompressedJPEG {
    let data: Data
    let width: Int
    let height: Int
    let quality: Double
}

struct PhotoCompressionPreview {
    let width: Int
    let height: Int
    let bytes: Int
}

enum Compressor {
    private enum ImageLayout { case exact, fit, fill }
    static let minimumQuality = 0.45
    static let pixelBudget = 12_000_000
    static let sideBudget = 4_096
    static let inputByteBudget = 160_000_000
    private static let inputPixelBudget = 100_000_000
    private static let inputSideBudget = 32_768
    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    static func inspect(_ url: URL) throws -> ImageInfo {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let bytes = values.fileSize, bytes > 0 else { throw Issue.unreadable }
        guard bytes <= inputByteBudget else { throw Issue.tooLarge }
        let source = try read(url)
        guard let identifier = CGImageSourceGetType(source),
              let format = PhotoFormat.identify(identifier as String) else {
            throw Issue.unsupported
        }
        let index = try representativeIndex(source, format: format)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0 else {
            throw Issue.unreadable
        }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        guard max(width, height) <= inputSideBudget, height <= inputPixelBudget / width else { throw Issue.tooLarge }
        let rotated = (5...8).contains(orientation)
        return ImageInfo(format: format, bytes: bytes, width: rotated ? height : width,
                         height: rotated ? width : height,
                         animated: format.mayAnimate && CGImageSourceGetCount(source) > 1)
    }

    static func boundedSide(width: Int, height: Int) -> Int {
        let longest = max(width, height)
        let pixelsPerRow = Double(min(width, height)) / Double(longest)
        let bounded = min(Double(longest), Double(sideBudget), sqrt(Double(pixelBudget) / pixelsPerRow))
        return max(1, Int(bounded.rounded(.down)))
    }

    static func compress(_ url: URL, info: ImageInfo, limitKB: Int) throws -> CompressedJPEG {
        guard Limit.range.contains(limitKB) else { throw Issue.invalidLimit }
        try Task.checkCancellation()
        let originalSide = max(info.width, info.height)
        let minimumSide = min(originalSide, 320)
        var side = boundedSide(width: info.width, height: info.height)
        let decoded = try decode(url, side: side)
        guard max(decoded.width, decoded.height) >= minimumSide else { throw Issue.unreadable }
        let alreadyFits = info.format == .jpeg && Limit.fits(info.bytes, kb: limitKB)
        let original = alreadyFits ? try cleanJPEG(url, info: info, decoded: decoded) : nil

        for _ in 0..<12 {
            try Task.checkCancellation()
            let candidate: CompressedJPEG? = try autoreleasepool { () throws -> CompressedJPEG? in
                let scale = min(1, Double(side) / Double(max(decoded.width, decoded.height)))
                let width = max(1, Int((Double(decoded.width) * scale).rounded()))
                let height = max(1, Int((Double(decoded.height) * scale).rounded()))
                let image = try whiteImage(decoded, width: width, height: height, layout: .exact)
                if let original {
                    let encoded = try encodeJPEG(image, quality: 0.95)
                    return encoded.data.count < original.data.count ? encoded : original
                }
                if alreadyFits, let smaller = try bestJPEG(image, byteBudget: info.bytes) { return smaller }
                return try bestJPEG(image, byteBudget: limitKB * 1_000)
            }
            if let candidate { return candidate }
            guard side > minimumSide else { break }
            side = max(minimumSide, Int(Double(side) * 0.73))
        }
        throw Issue.impossible
    }

    static func preview(_ url: URL, info: ImageInfo, limitKB: Int) throws -> PhotoCompressionPreview {
        try autoreleasepool {
            let jpeg = try compress(url, info: info, limitKB: limitKB)
            return PhotoCompressionPreview(width: jpeg.width, height: jpeg.height, bytes: jpeg.data.count)
        }
    }

    static func resize(_ url: URL, info: ImageInfo, dimensions: ImageResize, limitKB: Int?) throws -> CompressedJPEG {
        try Task.checkCancellation()
        let decoded = try decode(url, side: boundedSide(width: info.width, height: info.height))
        let scale = Double(max(dimensions.width, dimensions.height)) / Double(max(info.width, info.height))
        let width = dimensions.lockRatio ? max(1, Int((Double(info.width) * scale).rounded())) : dimensions.width
        let height = dimensions.lockRatio ? max(1, Int((Double(info.height) * scale).rounded())) : dimensions.height
        guard width * height <= pixelBudget else { throw Issue.invalidPixels }
        let image = try whiteImage(decoded, width: width, height: height, layout: dimensions.lockRatio ? .fit : .fill)
        guard let limitKB else { return try encodeJPEG(image, quality: 0.95) }
        guard Limit.range.contains(limitKB) else { throw Issue.invalidLimit }
        guard let candidate = try bestJPEG(image, byteBudget: limitKB * 1_000, qualityFloor: 0.16) else { throw Issue.pixelLimit }
        return candidate
    }

    private static func cleanJPEG(_ url: URL, info: ImageInfo, decoded: CGImage) throws -> CompressedJPEG? {
        guard decoded.width == info.width, decoded.height == info.height, decoded.colorSpace?.model == .rgb else { return nil }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count == info.bytes, data.withUnsafeBytes(isPlainJFIF) else { return nil }
        return CompressedJPEG(data: data, width: info.width, height: info.height, quality: 1)
    }

    private static func isPlainJFIF(_ bytes: UnsafeRawBufferPointer) -> Bool {
        guard bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return false }
        var cursor = 2
        var hasJFIF = false
        var hasBaselineFrame = false
        while cursor + 3 < bytes.count, bytes[cursor] == 0xFF {
            let marker = bytes[cursor + 1]
            let start = cursor + 4
            let length = Int(bytes[cursor + 2]) * 256 + Int(bytes[cursor + 3])
            guard length >= 2, length <= bytes.count - cursor - 2 else { return false }
            cursor += length + 2
            switch marker {
            case 0xE0:
                guard !hasJFIF, start == 6, length == 16,
                      bytes[start..<(start + 5)].elementsEqual([0x4A, 0x46, 0x49, 0x46, 0]),
                      bytes[start + 12] == 0, bytes[start + 13] == 0 else { return false }
                hasJFIF = true
            case 0xC0:
                guard !hasBaselineFrame, length == 17, bytes[start] == 8, bytes[start + 5] == 3 else { return false }
                hasBaselineFrame = true
            case 0xC4, 0xDB, 0xDD:
                continue
            case 0xDA:
                guard hasJFIF, hasBaselineFrame, length == 12, bytes[start] == 3 else { return false }
                while cursor + 1 < bytes.count {
                    if bytes[cursor] != 0xFF { cursor += 1; continue }
                    let next = bytes[cursor + 1]
                    if next == 0xD9 { return cursor + 2 == bytes.count }
                    guard next == 0 || (0xD0...0xD7).contains(next) else { return false }
                    cursor += 2
                }
                return false
            default:
                return false
            }
        }
        return false
    }

    static func decode(_ url: URL, side: Int) throws -> CGImage {
        let source = try read(url)
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true
        ] as [CFString: Any]
        let format = CGImageSourceGetType(source).flatMap { PhotoFormat.identify($0 as String) }
        let index = try representativeIndex(source, format: format)
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else {
            throw Issue.unreadable
        }
        return decoded
    }

    static func representativeIndex(_ source: CGImageSource, format: PhotoFormat?) throws -> Int {
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { throw Issue.unreadable }
        let animated = format?.mayAnimate == true && count > 1
        if animated {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                           kCGImageSourceThumbnailMaxPixelSize: 16] as [CFString: Any]
            for index in 0..<min(count, 100) {
                try Task.checkCancellation()
                guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                      let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0, width <= inputSideBudget,
                      let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0, height <= inputSideBudget,
                      height <= inputPixelBudget / width else { continue }
                if CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) != nil { return index }
            }
            throw Issue.unreadable
        }
        return CGImageSourceGetPrimaryImageIndex(source)
    }

    static func read(_ url: URL) throws -> CGImageSource {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { throw Issue.unsupported }
        return source
    }

    static func whiteContext(width: Int, height: Int) throws -> CGContext {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Issue.tooLarge }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    private static func whiteImage(_ image: CGImage, width: Int, height: Int, layout: ImageLayout) throws -> CGImage {
        let context = try whiteContext(width: width, height: height)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.interpolationQuality = .high
        if layout != .exact {
            let xScale = bounds.width / CGFloat(image.width)
            let yScale = bounds.height / CGFloat(image.height)
            let scale = layout == .fill ? max(xScale, yScale) : min(xScale, yScale)
            let drawnWidth = CGFloat(image.width) * scale
            let drawnHeight = CGFloat(image.height) * scale
            context.draw(image, in: CGRect(x: (bounds.width - drawnWidth) / 2, y: (bounds.height - drawnHeight) / 2,
                                           width: drawnWidth, height: drawnHeight))
        } else {
            context.draw(image, in: bounds)
        }
        guard let output = context.makeImage() else { throw Issue.unreadable }
        return output
    }

    static func encodeJPEG(_ image: CGImage, quality: Double) throws -> CompressedJPEG {
        try Task.checkCancellation()
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, PhotoFormat.jpeg.type.identifier as CFString, 1, nil)
        else { throw Issue.writeFailed }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Issue.writeFailed }
        return CompressedJPEG(data: data as Data, width: image.width, height: image.height, quality: quality)
    }

    private static func bestJPEG(_ image: CGImage, byteBudget: Int,
                                 qualityFloor: Double = minimumQuality) throws -> CompressedJPEG? {
        func encode(_ quality: Double) throws -> CompressedJPEG { try encodeJPEG(image, quality: quality) }

        func fits(_ jpeg: CompressedJPEG) -> Bool { jpeg.data.count <= byteBudget }

        let full = try encode(0.95)
        if fits(full) { return full }

        let floor = try encode(qualityFloor)
        var best: CompressedJPEG? = fits(floor) ? floor : nil
        let probes = [0.82, 0.69, 0.57, 0.45, 0.30, 0.22].filter { $0 > qualityFloor }
        var high = full.quality
        for quality in probes {
            let candidate = try encode(quality)
            if fits(candidate) {
                best = candidate
                break
            }
            high = quality
        }
        guard var validated = best else { return nil }
        for _ in 0..<4 {
            let candidate = try encode((validated.quality + high) / 2)
            if fits(candidate) {
                validated = candidate
            } else {
                high = candidate.quality
            }
        }
        return validated
    }
}
