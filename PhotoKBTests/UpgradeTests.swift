import ImageIO
import PDFKit
import XCTest

final class UpgradeTests: XCTestCase {
    func testDecimalUnitsAndJointAcceptance() {
        let us = Locale(identifier: "en_US")
        let fr = Locale(identifier: "fr_FR")
        XCTAssertEqual(SizeUnit.mb.bytes("0.050001", locale: us), 50_001)
        XCTAssertEqual(SizeUnit.mb.bytes("0,05", locale: fr), 50_000)
        XCTAssertEqual(SizeUnit.kb.bytes("200.125", locale: us), 200_125)
        XCTAssertEqual(SizeUnit.kb.bytes("1", locale: us), 1_000)
        XCTAssertNil(SizeUnit.kb.bytes("0", locale: us))
        XCTAssertNil(SizeUnit.mb.bytes("10.000001", locale: us))
        XCTAssertNil(SizeUnit.kb.bytes("0.0001", locale: us))

        let spec = PhotoSpecification(maximumBytes: 50_000, minimumBytes: 20_000,
                                      format: .png, mode: .exact, width: 276, height: 354)
        let input = ImageInfo(format: .jpeg, bytes: 100_000, width: 800, height: 600)
        var output = ImageInfo(format: .png, bytes: 50_000, width: 276, height: 354)
        XCTAssertTrue(spec.accepts(output, input: input))
        output = ImageInfo(format: .png, bytes: 19_999, width: 276, height: 354)
        XCTAssertFalse(spec.accepts(output, input: input))
        output = ImageInfo(format: .jpeg, bytes: 20_000, width: 276, height: 354)
        XCTAssertFalse(spec.accepts(output, input: input))
        output = ImageInfo(format: .png, bytes: 20_000, width: 275, height: 354)
        XCTAssertFalse(spec.accepts(output, input: input))
    }

    func testCanonicalRecipesRoundTripAndLegacyRulesSurvive() throws {
        let photo = PhotoSpecification(maximumBytes: 51_001, minimumBytes: 2_001, format: .png,
                                       mode: .exact, width: 276, height: 354, cropY: 20)
        let payload = RulePayload(recipe: Recipe(photo: photo))
        XCTAssertEqual(try RulePayload.from(code: payload.code + "\n#PhotoUpload"), payload)
        XCTAssertEqual(try RulePayload.from(data: payload.data()), payload)
        XCTAssertFalse(payload.code.contains("51_001"))

        let pdf = Recipe(pdf: PDFSpecification(limitKB: 320, policy: .keepText, allowOversize: false))
        let pdfPayload = RulePayload(recipe: pdf)
        XCTAssertEqual(try RulePayload.from(code: pdfPayload.code.uppercased()), pdfPayload)
        XCTAssertEqual(try RulePayload.from(data: pdfPayload.data()).specification, pdf)
        XCTAssertThrowsError(try RulePayload.from(code: "KB2D.0.keepText.0"))
        XCTAssertThrowsError(try RulePayload.from(code: "KB2P.PNG.exact.zzzzzz.0.1.1.1.0.0.0.0.0"))
        XCTAssertThrowsError(try RulePayload.from(data: Data(repeating: 0, count: RulePayload.maxBytes + 1)))

        let legacy = try RulePayload.from(code: "KBPHOTO1:200")
        XCTAssertEqual(legacy.specification.photo?.maximumBytes, 200_000)
        XCTAssertEqual(try RulePayload.from(data: Data(#"{"version":1,"limitKB":200}"#.utf8)), legacy)
        let old = try JSONDecoder().decode(CompressionRule.self, from: Data(
            #"{"id":"013A41B5-0D43-498F-8CC1-86F71695D457","name":"Form","limitKB":200}"#.utf8
        ))
        XCTAssertEqual(old.specification.normalized, legacy.specification.normalized)
    }

    func testRealPNGAndTIFFDimensionsAndBelowLimitDiagnostic() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("source.png")
        try FixtureImage.write(to: input, format: .png, width: 320, height: 240, transparent: true)
        let info = try Compressor.inspect(input)
        for format in [PhotoFormat.png, .tiff] {
            let spec = PhotoSpecification(maximumBytes: 1_000_000, format: format,
                                          mode: .exact, width: 96, height: 72, cropX: 25, cropY: 75)
            let result = try Compressor.candidate(input, info: info, specification: spec)
            XCTAssertTrue(spec.accepts(result.info, input: info))
            let output = folder.appendingPathComponent("copy.data")
            try result.data.write(to: output)
            XCTAssertEqual(try Compressor.inspect(output).format, format)
            XCTAssertEqual(try Compressor.inspect(output).bytes, result.data.count)
            if format == .png {
                let url = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
                let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(url, 0, nil) as? [CFString: Any])
                XCTAssertEqual(props[kCGImagePropertyHasAlpha] as? Bool, true)
            }
        }
        let tiny = folder.appendingPathComponent("tiny.png")
        try FixtureImage.write(to: tiny, format: .png, width: 32, height: 24, transparent: true)
        let tinyInfo = try Compressor.inspect(tiny)
        var exact = PhotoSpecification(maximumBytes: 320_000, format: .png, mode: .exact, width: 120, height: 90)
        let output = try Compressor.candidate(tiny, info: tinyInfo, specification: exact)
        XCTAssertEqual(output.info.format, .png)
        XCTAssertEqual(output.info.width, 120)
        XCTAssertEqual(output.info.height, 90)
        XCTAssertLessThan(output.info.bytes, 5_000)

        exact.minimumBytes = 5_000
        XCTAssertThrowsError(try Compressor.candidate(tiny, info: tinyInfo, specification: exact)) { error in
            let rejection = error as? PhotoRejection
            XCTAssertEqual(rejection?.issue, .belowMinimum)
            XCTAssertEqual(rejection?.measured?.bytes, output.info.bytes)
            XCTAssertEqual(rejection?.measured?.width, 120)
            XCTAssertEqual(rejection?.measured?.height, 90)
        }
    }

    func testExactFitAndPercentAndOrientationAndLocation() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("camera.jpg")
        try FixtureImage.write(to: source, format: .jpeg, width: 320, height: 240, orientation: 6)
        let info = try Compressor.inspect(source)
        XCTAssertEqual(info.width, 240)
        XCTAssertEqual(info.height, 320)
        var spec = PhotoSpecification(maximumBytes: 500_000, mode: .percent, percent: 50, quality: 83)
        let half = try Compressor.candidate(source, info: info, specification: spec)
        XCTAssertEqual(half.info.width, 120)
        XCTAssertEqual(half.info.height, 160)
        XCTAssertEqual(half.quality, 83)
        spec.mode = .fit
        spec.width = 90
        spec.height = 90
        spec.keepEXIF = true
        let output = try Compressor.candidate(source, info: info, specification: spec)
        XCTAssertEqual(output.info.width, 67)
        XCTAssertEqual(output.info.height, 90)
        let image = try XCTUnwrap(CGImageSourceCreateWithData(output.data as CFData, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any])
        XCTAssertNil(props[kCGImagePropertyGPSDictionary])
        XCTAssertEqual(props[kCGImagePropertyOrientation] as? Int ?? 1, 1)
    }

    func testGIFReadsAnAnimatedFileAsAStill() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("animated.gif")
        let fixture = folder.appendingPathComponent("still.png")
        try FixtureImage.write(to: fixture, format: .png, width: 80, height: 60)
        let image = try Compressor.decode(fixture, side: 80)
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, PhotoFormat.gif.type.identifier as CFString, 2, nil))
        CGImageDestinationAddImage(writer, image, nil)
        CGImageDestinationAddImage(writer, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        let info = try Compressor.inspect(file)
        XCTAssertEqual(info.format, .gif)
        XCTAssertEqual(info.animated, true)
        let result = try Compressor.candidate(file, info: info, specification: PhotoSpecification())
        XCTAssertEqual(result.info.format, .jpeg)
    }

    func testPaidQueueRetriesOnlyFailedIDsAndKeepsOriginalCopyForHistory() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PhotoStore(root: folder.appendingPathComponent("support"), temp: folder.appendingPathComponent("tmp"))
        _ = try await store.open(reset: false)
        XCTAssertEqual(BatchQueue.capacity(hasPaidAccess: true), 50)
        XCTAssertEqual(BatchQueue.capacity(hasPaidAccess: false), 10)
        let input = folder.appendingPathComponent("sample.png")
        try FixtureImage.write(to: input, format: .png, width: 80, height: 60)
        let info = try Compressor.inspect(input)
        let inputs = (0..<49).map { PhotoInput(name: "Sample \($0).png", url: input, info: info, issue: nil) }
        let failed = PhotoInput(name: "Missing.png", url: nil, info: nil, issue: .unreadable)
        let spec = PhotoSpecification()
        let group = try await store.process(inputs + [failed], limit: 200, id: UUID(), specification: spec)
        XCTAssertEqual(group.failures.map(\.id), [failed.id])
        XCTAssertEqual(group.results.count, 49)
        XCTAssertEqual(Set(group.results.map(\.deliveryIdentity)).count, 1)
        XCTAssertEqual(BatchQueue.filter(inputs, minimumBytes: info.bytes + 1).count, 0)
        try await store.commit(group)

        let recovered = PhotoInput(id: failed.id, name: failed.name, url: input, info: info, issue: nil)
        let retried = try await store.process([recovered], limit: 200, id: UUID(), specification: spec, retrying: group)
        XCTAssertEqual(retried.results.count, 50)
        XCTAssertEqual(retried.results.dropLast().map(\.id), group.results.map(\.id))
        XCTAssertEqual(retried.results.last?.id, failed.id)
        XCTAssertTrue(retried.failures.isEmpty)
        try await store.commit(retried)
        let record = TaskRecord(id: retried.id, name: "Application", date: .now, recipe: Recipe(photo: spec),
                                measuredBytes: retried.results.reduce(0) { $0 + $1.outputBytes }, photos: retried)
        try await store.saveTask(record, retain: true)

        let next = try await store.process([inputs[0]], limit: 200, id: UUID(), specification: spec)
        try await store.commit(next)
        let kept = await store.taskRecords()
        XCTAssertTrue(kept[0].retained && kept[0].hasCopy)
        XCTAssertTrue(kept[0].matches("application"))
        let exports = try await store.prepareTaskExport(kept[0], stage: UUID())
        XCTAssertEqual(exports.count, 50)
        try await store.deleteTask(kept[0])
        let remaining = await store.taskRecords()
        XCTAssertTrue(remaining.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: exports[0].path))
    }

    func testQueuedSourcesSurviveUntilAcknowledgedAndPDFCanKeepText() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appendingPathComponent("sample.png")
        try FixtureImage.write(to: photo, format: .png, width: 80, height: 60)
        let group = folder.appendingPathComponent("Incoming")
        let input = PhotoInput(name: "Sample.png", url: photo, info: try Compressor.inspect(photo), issue: nil)
        let spec = PhotoSpecification(maximumBytes: 32_000)
        try IncomingQueue.enqueue([input], specification: spec, in: group)
        let packet = try XCTUnwrap(IncomingQueue.available(in: group).first)
        let next = folder.appendingPathComponent("staging")
        try FileManager.default.createDirectory(at: next, withIntermediateDirectories: true)
        let imported = try IncomingQueue.take(packet, into: next)
        XCTAssertEqual(imported.first?.name, input.name)
        XCTAssertEqual(packet.manifest.specification, spec)
        XCTAssertEqual(IncomingQueue.available(in: group).count, 1)
        IncomingQueue.acknowledge(packet)
        XCTAssertTrue(IncomingQueue.available(in: group).isEmpty)

        let source = folder.appendingPathComponent("source.pdf")
        let output = folder.appendingPathComponent("output.pdf")
        try FixturePDF.write(to: source, scanned: false)
        let result = try PDFCompressor.compress(source, to: output, limitKB: 1, hasAdvancedAccess: true, policy: .keepText)
        XCTAssertFalse(result.rasterized)
        XCTAssertEqual(PDFDocument(url: source)?.string, PDFDocument(url: output)?.string)
        XCTAssertNoThrow(try PDFCompressor.verify(output, bytes: result.outputBytes, pages: result.pageCount))
    }
}
