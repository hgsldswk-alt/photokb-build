import PDFKit
import UIKit
import XCTest

final class PDFTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func testThreePagePDFMeets100KBAndKeepsPageOrder() throws {
        let source = folder.appendingPathComponent("original.pdf")
        let target = folder.appendingPathComponent("compressed.pdf")
        try FixturePDF.write(to: source, scanned: true)
        let input = try Data(contentsOf: source)
        XCTAssertGreaterThan(input.count, 100_000)
        let result = try PDFCompressor.compress(source, to: target, limitKB: 100, hasAdvancedAccess: false)
        XCTAssertTrue(result.fits)
        XCTAssertTrue(result.rasterized)
        XCTAssertEqual(result.inputBytes, input.count)
        XCTAssertEqual(try Data(contentsOf: source), input)
        XCTAssertLessThanOrEqual(result.outputBytes, 100_000)
        XCTAssertEqual(try Data(contentsOf: target).count, result.outputBytes)
        let output = try XCTUnwrap(PDFDocument(url: target))
        XCTAssertEqual(output.pageCount, 3)
        XCTAssertEqual(result.pageCount, 3)
        XCTAssertEqual((0..<3).compactMap { output.page(at: $0)?.bounds(for: .cropBox).width }, [360, 372, 384])
    }

    func testTextPDFKeepsSearchableText() throws {
        let source = folder.appendingPathComponent("text.pdf")
        let target = folder.appendingPathComponent("kept-text.pdf")
        try FixturePDF.write(to: source, scanned: false)
        let result = try PDFCompressor.compress(source, to: target, limitKB: 100, hasAdvancedAccess: true)
        XCTAssertTrue(result.fits)
        XCTAssertFalse(result.rasterized)
        let output = try XCTUnwrap(PDFDocument(url: target))
        XCTAssertEqual(output.pageCount, 3)
        for index in 0..<3 {
            XCTAssertTrue(output.page(at: index)?.string?.contains("Document sample") == true)
        }
    }

    func testTinyPDFBudgetReturnsUsableMeasuredBestEffort() throws {
        let source = folder.appendingPathComponent("oversize.pdf")
        let target = folder.appendingPathComponent("best.pdf")
        try FixturePDF.write(to: source, scanned: true)
        let result = try PDFCompressor.compress(source, to: target, limitKB: 1, hasAdvancedAccess: true)
        XCTAssertFalse(result.fits)
        XCTAssertTrue(result.rasterized)
        XCTAssertLessThan(result.outputBytes, result.inputBytes)
        XCTAssertEqual(try Data(contentsOf: target).count, result.outputBytes)
        XCTAssertEqual(PDFDocument(url: target)?.pageCount, 3)
    }

    func testMixedQueuePDFUsesExactByteLimitInsteadOfRoundedKB() throws {
        let source = folder.appendingPathComponent("form.pdf")
        let target = folder.appendingPathComponent("exact-limit.pdf")
        try FixturePDF.write(to: source, scanned: false)
        let byteLimit = 521
        let result = try PDFCompressor.compress(source, to: target, limitKB: 1, hasAdvancedAccess: true,
                                                policy: .keepText, maximumBytes: byteLimit)
        XCTAssertEqual(result.byteLimit, byteLimit)
        XCTAssertFalse(result.fits)
        XCTAssertEqual(result.excessBytes, result.outputBytes - byteLimit)
        XCTAssertEqual(try PDFCompressor.inspect(target).pages, 3)
    }

    func testFivePageLimitUsesExistingAccessFlag() throws {
        let source = folder.appendingPathComponent("six-pages.pdf")
        let target = folder.appendingPathComponent("result.pdf")
        try FixturePDF.write(to: source, scanned: false, pages: 6)
        XCTAssertThrowsError(try PDFCompressor.compress(source, to: target, limitKB: 100, hasAdvancedAccess: false)) {
            XCTAssertEqual($0 as? Issue, .pdfPageLimit)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertEqual(try PDFCompressor.compress(source, to: target, limitKB: 100, hasAdvancedAccess: true).pageCount, 6)
    }

    func testLongScannedPDFReportsPhasePageAndAttemptAndCanCancel() async throws {
        let source = folder.appendingPathComponent("long-scan.pdf")
        let target = folder.appendingPathComponent("result.pdf")
        try FixturePDF.write(to: source, scanned: true, pages: 12)
        let job = Task {
            var states: [PDFProgress] = []
            do {
                _ = try PDFCompressor.compress(source, to: target, limitKB: 1, hasAdvancedAccess: true) { progress in
                    states.append(progress)
                    if case .rendering = progress { withUnsafeCurrentTask { $0?.cancel() } }
                }
                XCTFail("The render should have been cancelled")
            } catch is CancellationError {}
            return states
        }
        let states = try await job.value
        XCTAssertEqual(states.first, .reading)
        XCTAssertTrue(states.contains(.checking(page: 12, total: 12)))
        XCTAssertTrue(states.contains(.rendering(page: 1, total: 12, attempt: 1, attempts: 18)))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [source.lastPathComponent])
    }

    func testImagesCombineIntoOnePagePerImage() throws {
        var sources: [URL] = []
        for (index, size) in [CGSize(width: 40, height: 30), CGSize(width: 20, height: 50), CGSize(width: 64, height: 64)].enumerated() {
            let format = UIGraphicsImageRendererFormat(); format.scale = 1
            let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                UIColor.systemTeal.setFill(); context.fill(CGRect(origin: .zero, size: size))
            }
            let url = folder.appendingPathComponent("\(index).png")
            try data.write(to: url)
            sources.append(url)
        }
        let output = folder.appendingPathComponent("merged.pdf")
        XCTAssertEqual(try ImagesPDF.write(sources, to: output), 3)
        let document = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(document.pageCount, 3)
        XCTAssertEqual(document.page(at: 1)?.bounds(for: .mediaBox).size, CGSize(width: 20, height: 50))

        let broken = folder.appendingPathComponent("broken.png")
        try Data("not an image".utf8).write(to: broken)
        let empty = folder.appendingPathComponent("empty.pdf")
        XCTAssertThrowsError(try ImagesPDF.write([broken], to: empty))
        XCTAssertFalse(FileManager.default.fileExists(atPath: empty.path))
    }
}
