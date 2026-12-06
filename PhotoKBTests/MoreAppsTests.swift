import Foundation
import XCTest

final class MoreAppsTests: XCTestCase {
    func testRecommendationsExcludeCurrentAppAndStartWithThreeSiblings() {
        for currentApp in MoreApp.catalogue {
            let recommendations = MoreApp.recommendations(currentID: currentApp.id, group: currentApp.group)
            XCTAssertEqual(recommendations.count, MoreApp.catalogue.count - 1)
            XCTAssertFalse(recommendations.contains { $0.id == currentApp.id }, currentApp.id)
            let siblingCount = recommendations.filter { $0.group == currentApp.group }.count
            XCTAssertEqual(recommendations.prefix(siblingCount).map(\.group),
                           Array(repeating: currentApp.group, count: siblingCount))
        }

        let photoKB = MoreApp.recommendations(currentID: "6837237983", group: .compression)
        XCTAssertEqual(photoKB.prefix(3).map(\.group), [.compression, .compression, .compression])
    }

    func testCatalogueHasUniqueNumericIDsAndFourLanguages() {
        let apps = MoreApp.catalogue
        XCTAssertFalse(apps.isEmpty)
        XCTAssertEqual(Set(apps.map(\.id)).count, apps.count)
        for app in apps {
            XCTAssertFalse(app.id.isEmpty)
            XCTAssertTrue(app.id.utf8.allSatisfy { (48...57).contains($0) }, app.id)
            for language in MoreAppsLanguage.allCases {
                let copy = app.copy(in: language)
                XCTAssertFalse(copy.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                               "\(app.id) / \(language.rawValue)")
                XCTAssertFalse(copy.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                               "\(app.id) / \(language.rawValue)")
            }
        }
    }
}
