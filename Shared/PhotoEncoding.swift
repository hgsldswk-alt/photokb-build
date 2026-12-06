import CoreGraphics
import Foundation
import ImageIO

struct MeasuredPhoto {
    let data: Data
    let info: ImageInfo
    let quality: Int
}

extension Compressor {
    static func candidate(_ url: URL, info: ImageInfo, specification: PhotoSpecification,
                          clarity: Bool = false) throws -> MeasuredPhoto {
        guard specification.valid else { throw Issue.invalidRange }
        if specification == PhotoSpecification(maximumBytes: specification.maximumBytes),
           let maximum = specification.maximumBytes, maximum % 1_000 == 0, !clarity {
            do {
                let jpeg = try compress(url, info: info, limitKB: maximum / 1_000)
                let measured = try inspectEncoded(jpeg.data)
                guard specification.accepts(measured, input: info) else { throw Issue.writeFailed }
                return MeasuredPhoto(data: jpeg.data, info: measured, quality: Int(jpeg.quality * 100))
            } catch Issue.impossible {
            }
        }

        let decoded = try decode(url, side: boundedSide(width: info.width, height: info.height))
        let metadata = try exportMetadata(url, format: info.format, specification: specification)
        let target = specification.dimensions(for: info)
        guard max(target.width, target.height) <= sideBudget, target.height <= pixelBudget / target.width else {
            throw Issue.invalidPixels
        }

        var measured: ImageInfo?
        var size = target
        let lossy = specification.format == .jpeg || specification.format == .heic
        let floor = specification.mode == .automatic ? 45 : 16
        var qualities = lossy ? [95, 88, 82, 76, 69, 63, 57, 51, 45, 38, 30, 22, 16].filter { $0 >= floor } : [100]
        if let quality = specification.quality, lossy { qualities = [quality] }
        if clarity && specification.quality == nil && lossy { qualities = [96, 92, 88, 82, 76, 69, 57, 45, 30, 16].filter { $0 >= floor } }
        let minimumSide = min(320, max(target.width, target.height))
        for _ in 0..<12 {
            try Task.checkCancellation()
            let attempt: MeasuredPhoto? = try autoreleasepool {
                let raster = try render(decoded, width: size.width, height: size.height, specification: specification)
                for quality in qualities {
                    let candidate = try autoreleasepool {
                        try encode(raster, specification: specification, quality: quality, metadata: metadata)
                    }
                    if specification.accepts(candidate.info, input: info) { return candidate }
                    if let previous = measured {
                        if gap(candidate.info.bytes, specification) < gap(previous.bytes, specification) { measured = candidate.info }
                    } else {
                        measured = candidate.info
                    }
                }
                return nil
            }
            if let attempt { return attempt }
            let edge = max(size.width, size.height)
            guard specification.mode == .automatic, edge > minimumSide else { break }
            let ratio = Double(max(minimumSide, Int(Double(edge) * 0.73))) / Double(edge)
            size = (max(1, Int((Double(size.width) * ratio).rounded())),
                    max(1, Int((Double(size.height) * ratio).rounded())))
        }
        let below = measured.map { $0.bytes < (specification.minimumBytes ?? 1) } ?? false
        throw PhotoRejection(issue: below ? .belowMinimum : (specification.mode == .automatic ? .impossible : .pixelLimit),
                             measured: measured)
    }

    private static func gap(_ bytes: Int, _ spec: PhotoSpecification) -> Int {
        max(0, (spec.minimumBytes ?? 1) - bytes, bytes - (spec.maximumBytes ?? Int.max))
    }

    static func render(_ image: CGImage, width: Int, height: Int, specification: PhotoSpecification) throws -> CGImage {
        let retainsAlpha = specification.format == .png || specification.format == .tiff
        let context: CGContext
        if retainsAlpha {
            guard let transparent = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: colorSpace,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Issue.tooLarge }
            context = transparent
        } else {
            context = try whiteContext(width: width, height: height)
        }
        context.interpolationQuality = .high
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if specification.mode == .exact {
            let scale = max(bounds.width / CGFloat(image.width), bounds.height / CGFloat(image.height))
            let w = scale * CGFloat(image.width)
            let h = scale * CGFloat(image.height)
            context.draw(image, in: CGRect(x: -(w - bounds.width) * CGFloat(specification.cropX) / 100,
                                           y: -(h - bounds.height) * CGFloat(100 - specification.cropY) / 100,
                                           width: w, height: h))
        } else {
            context.draw(image, in: bounds)
        }
        guard let rendered = context.makeImage() else { throw Issue.unreadable }
        return rendered
    }

    private static func exportMetadata(_ url: URL, format: PhotoFormat,
                                       specification: PhotoSpecification) throws -> [CFString: Any] {
        guard specification.keepEXIF else { return [:] }
        let source = try read(url)
        let index = try representativeIndex(source, format: format)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        var result: [CFString: Any] = [:]
        let keys = ["DateTimeOriginal", "DateTimeDigitized", "ExposureTime", "FNumber",
                    "ISOSpeedRatings", "FocalLength", "LensMake", "LensModel"]
        if let exif = properties[kCGImagePropertyExifDictionary] as? [String: Any] {
            let retained = exif.filter { keys.contains($0.key) }
            if !retained.isEmpty { result[kCGImagePropertyExifDictionary] = retained }
        }
        if specification.keepLocation { result[kCGImagePropertyGPSDictionary] = properties[kCGImagePropertyGPSDictionary] }
        return result
    }

    private static func encode(_ image: CGImage, specification: PhotoSpecification, quality: Int,
                               metadata: [CFString: Any]) throws -> MeasuredPhoto {
        try Task.checkCancellation()
        let bytes = NSMutableData()
        let format = specification.format
        guard let destination = CGImageDestinationCreateWithData(bytes as CFMutableData, format.type.identifier as CFString, 1, nil)
        else { throw Issue.encoderUnavailable }
        var options = metadata
        options[kCGImagePropertyOrientation] = 1
        if format == .jpeg || format == .heic { options[kCGImageDestinationLossyCompressionQuality] = Double(quality) / 100 }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Issue.encoderUnavailable }
        let data = bytes as Data
        let (info, properties) = try encodedProperties(data)
        guard info.format == format, info.width == image.width, info.height == image.height,
              (properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1 else { throw Issue.writeFailed }
        let actualEXIF = properties[kCGImagePropertyExifDictionary] as? [String: Any] ?? [:]
        let expectedEXIF = metadata[kCGImagePropertyExifDictionary] as? [String: Any] ?? [:]
        let expectedGPS = metadata[kCGImagePropertyGPSDictionary] as? NSDictionary
        let actualGPS = properties[kCGImagePropertyGPSDictionary] as? NSDictionary
        guard expectedEXIF.allSatisfy({ key, value in
            guard let actual = actualEXIF[key] else { return false }
            return matchesMetadata(value, actual)
        }), actualGPS == nil || specification.keepLocation,
              expectedGPS?.allKeys.allSatisfy({ key in
                  guard let expected = expectedGPS?[key], let actual = actualGPS?[key] else { return false }
                  return matchesMetadata(expected, actual)
              }) ?? true else { throw Issue.metadataMismatch }
        if format == .png {
            let alpha = properties[kCGImagePropertyHasAlpha] as? Bool ?? false
            guard alpha else { throw Issue.writeFailed }
        }
        return MeasuredPhoto(data: data, info: info, quality: quality)
    }

    private static func matchesMetadata(_ expected: Any, _ actual: Any) -> Bool {
        if let a = expected as? NSNumber, let b = actual as? NSNumber {
            return abs(a.doubleValue - b.doubleValue) <= max(0.000001, abs(a.doubleValue) / 10_000)
        }
        return (expected as? NSObject)?.isEqual(actual) == true
    }

    private static func inspectEncoded(_ data: Data) throws -> ImageInfo {
        try encodedProperties(data).0
    }

    private static func encodedProperties(_ data: Data) throws -> (ImageInfo, [CFString: Any]) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let format = PhotoFormat.identify(identifier as String),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { throw Issue.writeFailed }
        return (ImageInfo(format: format, bytes: data.count, width: width, height: height), properties)
    }
}
