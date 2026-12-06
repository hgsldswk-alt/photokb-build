import Foundation
import CoreImage
import XCTest

final class CoreTests: XCTestCase {
    func testLimitUsesDecimalByteBoundaryAndLocalizedDigits() {
        XCTAssertTrue(Limit.fits(199_999, kb: 200))
        XCTAssertTrue(Limit.fits(200_000, kb: 200))
        XCTAssertFalse(Limit.fits(200_001, kb: 200))
        for invalid in ["", "0", "-1", "0.5", "199.0", "١٫٥", "+5", "10,001", "10001", "1 00", "²", "①"] {
            XCTAssertNil(Limit.parse(invalid), invalid)
        }
        XCTAssertEqual(Limit.parse("２００"), 200)
        XCTAssertEqual(Limit.parse("٢٣٥"), 235)
        XCTAssertEqual(Limit.parse(" 10000 "), 10_000)
        XCTAssertEqual(Limit.parse("10,000", locale: Locale(identifier: "en_US")), 10_000)
        XCTAssertNil(Limit.parse("1,00", locale: Locale(identifier: "en_US")))
        XCTAssertEqual(Limit.presets, [100, 200, 500, 1_000])
    }

    func testRuleRoundTripAndInvalidInputs() throws {
        let rule = RulePayload(limitKB: 200)
        XCTAssertEqual(rule.code, "KBPHOTO1:200")
        XCTAssertEqual(try RulePayload.from(code: "\n\(rule.code)\n"), rule)
        XCTAssertEqual(try RulePayload.from(data: rule.data()), rule)
        XCTAssertEqual(Set(try XCTUnwrap(JSONSerialization.jsonObject(with: rule.data()) as? [String: Any]).keys),
                       ["version", "limitKB"])
        for invalid in ["KBPHOTO2:200", "KBPHOTO1:-1", "KBPHOTO1:10001", "KBPHOTO1:+20",
                        "KBPHOTO1:1e2", String(repeating: "x", count: 1025)] {
            XCTAssertThrowsError(try RulePayload.from(code: invalid))
        }
        for json in [#"{"version":2,"limitKB":200}"#, #"{"version":1,"limitKB":1.1}"#,
                     #"{"version":1,"limitKB":0}"#, String(repeating: " ", count: 1025)] {
            XCTAssertThrowsError(try RulePayload.from(data: Data(json.utf8)))
        }
    }

    func testQRDecodesAppStoreLinkAndNoQRWithoutID() throws {
        XCTAssertNil(DownloadQR.url(appStoreID: ""))
        XCTAssertNil(DownloadQR.url(appStoreID: "id000"))
        let url = try XCTUnwrap(DownloadQR.url(appStoreID: "1234567890"))
        let image = try XCTUnwrap(DownloadQR.image(for: url))
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                                 options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let features = detector.features(in: CIImage(cgImage: image))
        XCTAssertEqual(features.compactMap { ($0 as? CIQRCodeFeature)?.messageString }, [url.absoluteString])
    }

    func testLocalizationComesFromTheCompiledTestBundle() {
        XCTAssertNotEqual(L.t("home.title"), "home.title")
        XCTAssertTrue(L.f("result.pass", "200").contains("200"))
    }

    func testCoreReviewWaitsForFirstSuccessfulExportAndIdle() {
        let version = String(1)
        var progress = CoreReviewProgress()
        XCTAssertFalse(progress.isEligible)
        XCTAssertFalse(progress.consumeIfReady(isIdle: true, version: version, lastRequestedVersion: nil))

        progress.recordExportSuccess()
        XCTAssertTrue(progress.isEligible)
        XCTAssertFalse(progress.consumeIfReady(isIdle: false, version: version, lastRequestedVersion: nil))
        XCTAssertTrue(progress.isEligible)
        XCTAssertTrue(progress.consumeIfReady(isIdle: true, version: version, lastRequestedVersion: nil))
        XCTAssertFalse(progress.isEligible)
        XCTAssertFalse(progress.consumeIfReady(isIdle: true, version: version, lastRequestedVersion: nil))
    }

    func testCoreReviewCanRequestAgainOnlyAfterAnExportInANewVersion() {
        let firstVersion = String(1)
        let newVersion = String(2)

        var sameVersion = CoreReviewProgress()
        sameVersion.recordExportSuccess()
        XCTAssertFalse(sameVersion.consumeIfReady(isIdle: true, version: firstVersion, lastRequestedVersion: firstVersion))

        var upgraded = CoreReviewProgress()
        XCTAssertFalse(upgraded.consumeIfReady(isIdle: true, version: newVersion, lastRequestedVersion: firstVersion))
        upgraded.recordExportSuccess()
        XCTAssertTrue(upgraded.consumeIfReady(isIdle: true, version: newVersion, lastRequestedVersion: firstVersion))
        upgraded.recordExportSuccess()
        XCTAssertFalse(upgraded.consumeIfReady(isIdle: true, version: newVersion, lastRequestedVersion: newVersion))
    }

    func testCoreReviewIsSuppressedInDemoAndUITestModes() {
        for argument in ["-demo", "-ui-testing", "-uitest"] {
            XCTAssertTrue(CoreReviewProgress.requestsSuppressed(in: [argument]))
        }
        XCTAssertFalse(CoreReviewProgress.requestsSuppressed(in: []))
    }

    func testLegacyPreferencesPreserveRatedVersionAndExportCount() throws {
        let data = Data(#"""
        {
          "coreReviewProgress": {"count": 3, "localDays": ["1-2026-11-29"]},
          "lastLimit": 500,
          "exports": {"count": 10, "days": [0], "seen": [], "ratedVersion": "1.0",
                      "ratedAt": 0, "milestoneDismissed": true}
        }
        """#.utf8)
        let preferences = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(preferences.exports.ratedVersion, "1.0")
        XCTAssertEqual(preferences.exports.count, 10)
        XCTAssertTrue(preferences.exports.milestoneDismissed)
        XCTAssertEqual(preferences.lastLimit, 500)
    }

    func testExportDeduplicationPreservesMilestoneCount() {
        var history = ExportHistory()
        let a = UUID(), b = UUID()
        let first = [UUID(), UUID()]
        history.record(group: a, ids: first)
        history.record(group: a, ids: first)
        XCTAssertEqual(history.count, 2)
        let next = (0..<8).map { _ in UUID() }
        history.record(group: b, ids: next)
        history.record(group: b, ids: next)
        XCTAssertEqual(history.count, 10)
    }
}
