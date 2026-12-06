import AppIntents
import UniformTypeIdentifiers
import XCTest

final class ShortcutTests: XCTestCase {
    func testIntentReturnsTheSameJPEGAsTheAppWithinTheLimit() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("noise.png")
        let second = folder.appendingPathComponent("rotated.jpg")
        try FixtureImage.write(to: first, format: .png, width: 640, height: 480, noise: true)
        try FixtureImage.write(to: second, format: .jpeg, width: 160, height: 96, orientation: 6)
        let original = try Data(contentsOf: first)
        let limit = 30
        var intent = CompressPhotosIntent()
        intent.images = [
            IntentFile(fileURL: first, type: .png),
            IntentFile(data: try Data(contentsOf: second), filename: "rotated.jpg", type: .jpeg)
        ]
        intent.targetKB = limit

        let result = try await intent.perform()
        let outputs = try XCTUnwrap(result.value)
        defer {
            for output in outputs {
                if let url = output.fileURL { try? FileManager.default.removeItem(at: url) }
            }
        }
        XCTAssertEqual(outputs.count, 2)
        for (source, output) in zip([first, second], outputs) {
            let expected = try Compressor.compress(source, info: Compressor.inspect(source), limitKB: limit)
            XCTAssertEqual(output.type, .jpeg)
            XCTAssertLessThanOrEqual(output.data.count, limit * 1_000)
            XCTAssertEqual(output.data, expected.data)
        }
        XCTAssertEqual(try Data(contentsOf: first), original)
    }

    func testAppStorageDefaultsLegacyFallbackAndPersistence() throws {
        let suite = "PhotoKB-Settings-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = CompressionSettings(defaults: defaults)
        XCTAssertEqual(settings.lastLimit(), 200)
        XCTAssertEqual(settings.lastLimit(legacy: 320), 320)
        XCTAssertEqual(settings.lastLimit(legacy: 0), 200)
        XCTAssertEqual(settings.pixelResize, try ImageResize(width: 600, height: 600, lockRatio: false))
        XCTAssertNil(settings.pixelUsesLimit)

        let size = try ImageResize(width: 1_080, height: 720, lockRatio: true)
        settings.rememberLimit(500)
        settings.rememberLimit(0)
        settings.rememberPixels(size, usesLimit: false)

        let reopened = CompressionSettings(defaults: defaults)
        XCTAssertEqual(reopened.lastLimit(legacy: 320), 500)
        XCTAssertEqual(reopened.pixelResize, size)
        XCTAssertEqual(reopened.pixelUsesLimit, false)
    }
}
