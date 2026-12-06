import XCTest

final class FlowUITests: XCTestCase {
    enum Language: String {
        case en, simplified = "zh-Hans", traditional = "zh-Hant", ja

        var locale: String {
            switch self {
            case .en: return "en_US"
            case .simplified: return "zh_CN"
            case .traditional: return "zh_TW"
            case .ja: return "ja_JP"
            }
        }
    }

    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        executionTimeAllowance = 900
    }

    private func launch(_ arguments: [String] = [], language: Language = .simplified, reset: Bool = true,
                        environment: [String: String] = [:]) {
        app.terminate()
        app.launchArguments = ["-ui-testing", "-AppleLanguages", "(\(language.rawValue))", "-AppleLocale", language.locale]
            + (reset ? [] : ["-keep-test-state"]) + arguments
        app.launchEnvironment = environment
        app.launch()
    }

    private func tap(_ id: String, scrollInPanel: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons.matching(identifier: id).firstMatch
        let scrollTarget: XCUIElement
        if scrollInPanel {
            scrollTarget = app.descendants(matching: .any).matching(identifier: "panel-screen").firstMatch
            XCTAssertTrue(scrollTarget.waitForExistence(timeout: 15), "panel-screen", file: file, line: line)
        } else {
            scrollTarget = app
            XCTAssertTrue(button.waitForExistence(timeout: 15), id, file: file, line: line)
        }
        for _ in 0..<6 {
            if button.exists && button.isHittable { break }
            scrollTarget.swipeUp()
        }
        XCTAssertTrue(button.exists && button.isHittable, "\(id) 不可点击", file: file, line: line)
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 12), .completed, "\(id) 未启用", file: file, line: line)
        button.tap()
    }

    private func text(_ id: String, timeout: TimeInterval = 12) -> XCUIElement {
        let element = app.staticTexts.matching(identifier: id).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: timeout), id)
        return element
    }

    private func expectNotice(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let notice = app.staticTexts.matching(identifier: "status.notice")
            .matching(NSPredicate(format: "label == %@", message)).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 12), "status.notice: \(message)", file: file, line: line)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func selected(_ button: String = "home.pickPhotos") {
        tap(button)
        XCTAssertTrue(app.otherElements["home.selection"].waitForExistence(timeout: 30))  // 11-26 #15 云端慢：15 秒没等到
    }

    private func compress() {
        tap("home.compress")
        _ = text("result.pass")
    }

    func testChooseFromFilesOpensTheSystemImporter() {
        launch(language: .en)
        let files = app.buttons.matching(identifier: "home.pickFiles").firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 12))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: files)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 12), .completed)
        XCTAssertEqual(files.label, "Choose from Files")
        XCTAssertTrue(files.isHittable)
        files.tap()

        let dismiss = app.buttons.matching(NSPredicate(
            format: "label IN %@ OR identifier CONTAINS[c] %@", ["Cancel", "Close", "取消", "キャンセル", "閉じる"], "cancel"
        )).firstMatch
        XCTAssertTrue(dismiss.waitForExistence(timeout: 12), "System Files picker did not appear")
        XCTAssertTrue(dismiss.isHittable)
        dismiss.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: dismiss)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 8), .completed)
        XCTAssertTrue(files.waitForExistence(timeout: 8))
    }

    func testSelectedPhotoShowsPixelsAndKBAndRemembersLimitBeforeCompression() {
        launch(["-fixture", "tiny"], language: .en)
        selected()
        let preview = text("home.estimate")
        XCTAssertTrue(preview.label.contains("32 × 24 px"))
        XCTAssertTrue(preview.label.contains("KB"))
        tap("limit.500")
        launch(language: .en, reset: false)
        let limit = app.textFields.matching(identifier: "home.limit").firstMatch
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "500"), object: limit)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 12), .completed)
    }

    func testMixedFilesSortEstimateSelectAndShare() {
        launch(["-fixture-uploads", "-share-outcome", "completed"], language: .en)
        tap("limit.1000")
        selected("home.pickFiles")

        let originals = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "selection.original."))
        XCTAssertEqual(originals.allElementsBoundByIndex.map(\.identifier).first, "selection.original.Large.png")
        XCTAssertTrue(text("selection.original.Large.png").label.contains("900 × 700 px"))
        XCTAssertTrue(text("selection.original.Large.png").label.contains("MB"))
        XCTAssertTrue(text("selection.original.Small.png").label.contains("KB"))
        XCTAssertTrue(text("selection.original.Form.pdf").label.contains("3"))

        let dimensions = [("Large.png", "900 × 700 px"), ("Small.png", "32 × 24 px"), ("Form.pdf", "3")]
        for (filename, value) in dimensions {
            let estimate = app.staticTexts.matching(identifier: "selection.estimate." + filename)
                .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", value, "KB")).firstMatch
            XCTAssertTrue(estimate.waitForExistence(timeout: 45), filename)
        }

        tap("selection.toggleAll")
        XCTAssertFalse(app.buttons["home.compress"].isEnabled)
        tap("selection.toggleAll")
        XCTAssertTrue(app.buttons["home.compress"].isEnabled)
        tap("selection.item.Small.png")
        for _ in 0..<5 {
            if app.buttons["home.compress"].isHittable { break }
            app.swipeDown()
        }
        tap("home.compress")
        XCTAssertTrue(text("uploads.summary", timeout: 45).label.contains("2 of 2"))
        XCTAssertTrue(text("uploads.result.Large.png").label.contains("JPEG"))
        XCTAssertTrue(text("uploads.result.Form.pdf").label.contains("3"))
        XCTAssertFalse(app.staticTexts["uploads.result.Small.png"].exists)
        tap("uploads.share")
        expectNotice("Sharing completed.")
    }

    func testUploadPresetApplySaveShareAndRestoreFormat() {
        launch(language: .en)
        tap("home.presets")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "presets.apply.")).count, 8)
        tap("presets.apply.passport")
        XCTAssertEqual(app.textFields["home.limit"].value as? String, "50")
        XCTAssertTrue(text("home.activeSpec").label.contains("600 × 600"))

        tap("home.spec")
        tap("spec.format")
        tap("PNG")
        tap("spec.apply")
        XCTAssertTrue(text("home.activeSpec").label.contains("PNG"))

        tap("home.presets")
        tap("presets.save")
        let name = app.textFields["rule.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 12))
        name.tap()
        name.typeText("Upload")
        XCTAssertEqual(name.value as? String, "Upload")
        name.typeText("\n")
        waitForKeyboardToDismiss()
        tap("rule.save")
        XCTAssertTrue(app.buttons["rule.apply.Upload"].waitForExistence(timeout: 20))
        tap("rule.export.Upload", scrollInPanel: true)
        _ = text("share.requested")
        tap("rule.code.Upload", scrollInPanel: true)
        _ = text("share.requested")

        launch(language: .en, reset: false)
        XCTAssertEqual(app.textFields["home.limit"].value as? String, "50")
        XCTAssertTrue(text("home.activeSpec").label.contains("PNG"))
        tap("home.library")
        tap("rule.apply.Upload")
        XCTAssertTrue(text("home.activeSpec").label.contains("600 × 600"))

        launch(language: .en)
        waitForLimit("200")
        XCTAssertFalse(app.staticTexts["home.activeSpec"].exists)
        tap("home.library")
        XCTAssertTrue(app.buttons["settings.newRule"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["rule.apply.Upload"].exists)
    }

    func testOpeningSharedPresetFileAddsItBeforeApplyingAndDeduplicates() {
        launch(["-fixture-rule-v2", "-fixture-rule-open"], language: .en)
        for _ in 0..<2 {
            tap("home.library")
            XCTAssertTrue(app.buttons["settings.newRule"].waitForExistence(timeout: 15))
            tap("settings.importFixture", scrollInPanel: true)
            let apply = app.buttons["rule.apply"]
            let imported = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Apply"), object: apply)
            XCTAssertEqual(XCTWaiter.wait(for: [imported], timeout: 12), .completed)
            tap("panel.done")
            XCTAssertEqual(app.textFields["home.limit"].value as? String, "200")
        }
        tap("home.library")
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "rule.apply."))
        XCTAssertEqual(saved.count, 1)
        tap(saved.firstMatch.identifier)
        XCTAssertEqual(app.textFields["home.limit"].value as? String, "320")
        XCTAssertTrue(text("home.activeSpec").label.contains("PNG"))
    }

    func testSinglePhotoSaveShareAndRememberLimit() {
        launch(["-fixture", "sample"])
        XCTAssertTrue(app.buttons["home.pickPhotos"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        tap("limit.100")
        selected()
        compress()
        XCTAssertTrue(text("result.pass").label.contains("100"))
        _ = text("result.bytes")
        tap("result.share")
        _ = text("share.requested")
        tap("result.save")
        XCTAssertTrue(text("status.notice").label.contains("已存到照片"))
        launch(reset: false)
        XCTAssertEqual(app.textFields["home.limit"].value as? String, "100")
    }

    func testConvertOnlyKeepsFormatWithoutLimit() {
        launch(["-fixture", "sample"])
        XCTAssertTrue(app.buttons["home.pickPhotos"].waitForExistence(timeout: 12))
        tap("convert.PNG")
        _ = text("convert.note")
        tap("limit.500")  // 动上限＝回到按 KB 压
        XCTAssertFalse(app.staticTexts["convert.note"].waitForExistence(timeout: 2))
        tap("convert.PNG")
        _ = text("convert.note")
        selected()
        tap("home.compress")
        _ = text("result.noLimit", timeout: 30)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'PNG · '")).firstMatch.waitForExistence(timeout: 10))
        capture("convert-png")
    }

    func testInvalidLimitAndCancelThenChangeLimit() {
        launch(["-fixture", "sample", "-hold-compression-at", "200"])
        selected()
        let field = app.textFields["home.limit"]
        XCTAssertEqual(field.value as? String, "200")
        setLimit("0")
        tap("home.compress")
        expectNotice("请输入 1 到 10,000 之间的整数 KB。")
        XCTAssertFalse(app.buttons["home.cancel"].exists)
        tap("limit.200")
        tap("home.compress")
        tap("home.cancel")
        expectNotice("已取消，可继续操作。")
        XCTAssertFalse(app.staticTexts["result.pass"].exists)
        selected()
        tap("home.compress")
        XCTAssertTrue(app.buttons["home.cancel"].waitForExistence(timeout: 12))
        tap("limit.500")
        XCTAssertEqual(field.value as? String, "500")
        compress()
        XCTAssertTrue(text("result.pass").label.contains("500"))
    }

    func testBatchPartialFailureSharesOnlyPreparedFiles() {
        launch(["-fixture", "batch"])
        selected("home.pickBatch")
        compress()
        let summary = text("batch.summary").label
        XCTAssertTrue(summary.contains("2 张达标"))
        XCTAssertTrue(summary.contains("1 张失败"))
        tap("result.share")
        _ = text("share.requested")
    }

    func testBatchCombinesIntoOnePDF() {
        launch(["-fixture", "batch"])
        selected("home.pickBatch")
        compress()
        tap("batch.mergePDF")
        _ = text("share.requested")
    }

    func testAllFailedBatchRetriesTheSameSelectionAtHigherLimit() {
        launch(["-fixture", "retry-batch"])
        selected("home.pickBatch")
        waitForLimit("200")
        setLimit("1")
        tap("home.compress")
        XCTAssertTrue(text("batch.summary", timeout: 30).label.contains("3 张失败"))
        let attemptedLimit = app.descendants(matching: .any).matching(identifier: "batch.limit").firstMatch
        XCTAssertTrue(attemptedLimit.waitForExistence(timeout: 12))
        XCTAssertTrue(attemptedLimit.label.contains("1 KB"))
        tap("batch.retry")
        XCTAssertTrue(app.otherElements["home.selection"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(app.textFields["home.limit"].value as? String, "1")
        dismissLimitKeyboard()
        tap("limit.500")
        compress()
        let summary = text("batch.summary").label
        XCTAssertTrue(summary.contains("2 张达标"))
        XCTAssertTrue(summary.contains("1 张失败"))
    }

    func testOversizePDFConfirmsBothExportsAndRetriesWithoutPickingAgain() {
        launch(["-seedPDF"])
        waitForLimit("200")
        setLimit("1")
        tap("home.pickPDF")
        _ = text("pdf.best", timeout: 45)
        let measured = byteCount(in: text("pdf.measuredBytes").label)
        let excess = byteCount(in: text("pdf.excessBytes").label)
        XCTAssertGreaterThan(measured, 1_000)
        XCTAssertEqual(excess, measured - 1_000)

        tap("pdf.save")
        let warning = app.alerts["PDF 超出上限"]
        XCTAssertTrue(warning.waitForExistence(timeout: 8))
        warning.buttons["取消"].tap()
        XCTAssertTrue(app.buttons["pdf.save"].isHittable)

        tap("pdf.share")
        XCTAssertTrue(warning.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["share.requested"].exists)
        warning.buttons["仍要导出"].tap()
        _ = text("share.requested")

        tap("pdf.retry")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        dismissLimitKeyboard()
        tap("limit.100")
        tap("pdf.retryCompression")
        XCTAssertTrue(text("pdf.pass", timeout: 45).label.contains("100"))
        XCTAssertFalse(app.buttons["pdf.retry"].exists)
    }

    func testPixelsFromSelectionInheritsLimitAndCanOptOut() {
        launch(["-fixture", "tiny"])
        selected()
        tap("limit.100")
        tap("home.pixels")
        let toggle = app.switches["pixel.useLimit"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertEqual(app.textFields["pixel.limit"].value as? String, "100")
        tap("pixel.apply")
        XCTAssertTrue(text("result.pass").label.contains("100"))
        _ = text("result.byteGrowth")
        tap("result.pixels")
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        XCTAssertEqual(toggle.value as? String, "1")
        if !toggle.isHittable { app.swipeUp() }
        toggle.tap()
        _ = text("pixel.noLimit")
        tap("pixel.apply")
        _ = text("result.bytes")
        XCTAssertFalse(app.staticTexts["result.pass"].exists)
    }

    func testCancelPDFReturnsToNewTaskWithoutAStaleResult() {
        launch(["-seedPDF", "-hold-pdf-after-staging"])
        tap("home.pickPDF")
        let progress = app.descendants(matching: .any)["home.workProgress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 15))
        XCTAssertTrue(progress.label.contains("正在读取 PDF"))
        tap("home.cancel")
        expectNotice("已取消，可继续操作。")
        XCTAssertTrue(app.buttons["home.pickPDF"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["pdf.retryCompression"].exists)
        XCTAssertFalse(app.staticTexts["pdf.pass"].exists)
    }

    func testStorageSetupCanRetryAndShareReportsThreeOutcomes() {
        let outcomes = [
            ("cancelled", "已取消，可继续操作。"),
            ("failed", "分享失败，请重试。"),
            ("completed", "已完成分享。")
        ]
        for (outcome, notice) in outcomes {
            launch(["-fixture", "simple", "-fail-open-once", "-share-outcome", outcome])
            XCTAssertTrue(app.buttons["home.retryStorage"].waitForExistence(timeout: 12))
            XCTAssertFalse(app.buttons["home.pickPhotos"].isEnabled)
            tap("home.retryStorage")
            selected()
            compress()
            tap("result.share")
            expectNotice(notice)
        }
    }

    private func setLimit(_ value: String) {
        let field = app.textFields["home.limit"]
        XCTAssertTrue(field.waitForExistence(timeout: 12))
        for _ in 0..<6 {
            if field.isHittable { break }
            app.swipeDown()
        }
        XCTAssertTrue(field.isHittable, "home.limit 不可点击")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 12))
        var remaining = field.value as? String ?? ""
        if remaining == field.placeholderValue { remaining = "" }
        while !remaining.isEmpty {
            field.typeText(XCUIKeyboardKey.delete.rawValue)
            remaining.removeLast()
            waitForLimit(remaining)
        }
        field.typeText(value)
        waitForLimit(value)
        dismissLimitKeyboard()
    }

    private func waitForLimit(_ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields["home.limit"]
        let matches = NSPredicate { _, _ in
            guard field.exists, field.isEnabled else { return false }
            let value = field.value as? String ?? ""
            return value == expected || (expected.isEmpty && value == field.placeholderValue)
        }
        let updated = XCTNSPredicateExpectation(predicate: matches, object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 12), .completed,
                       "home.limit 应为 ‘\(expected)’，实际为 ‘\(field.value as? String ?? "")’", file: file, line: line)
    }

    private func dismissLimitKeyboard() {
        tap("home.limitDone")
        waitForKeyboardToDismiss()
    }

    private func waitForKeyboardToDismiss(file: StaticString = #filePath, line: UInt = #line) {
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                  object: app.keyboards.firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 12), .completed, "键盘未收起", file: file, line: line)
    }

    private func byteCount(in label: String) -> Int {
        Int(label.filter(\.isNumber)) ?? 0
    }

    func testPDFEntryCompressesAtCurrentLimitAndShares() {
        launch(["-seedPDF"])
        tap("limit.100")
        openSeededPDF()
        XCTAssertTrue(text("pdf.pass").label.contains("100"))
        XCTAssertTrue(app.buttons["pdf.save"].exists)
        tap("pdf.share")
        _ = text("share.requested")
        tap("pdf.newTask")
        XCTAssertEqual(app.textFields["home.limit"].value as? String, "100")
    }

    private func openSeededPDF() {
        tap("home.pickPDF")
        _ = text("pdf.pass", timeout: 45)
        let comparison = app.descendants(matching: .any).matching(identifier: "pdf.comparison").firstMatch
        XCTAssertTrue(comparison.waitForExistence(timeout: 12))
        XCTAssertTrue(comparison.label.contains("→"))
        let pages = app.descendants(matching: .any).matching(identifier: "pdf.pages").firstMatch
        XCTAssertTrue(pages.waitForExistence(timeout: 12))
        XCTAssertTrue(pages.label.contains("3"))
    }

    func testPasteCodeAndImportRuleFile() {
        launch(["-fixture-rule"], environment: ["PHOTOKB_RULE_PASTE": "\nKBPHOTO1:500\n"])
        tap("home.settings")
        tap("settings.paste")
        XCTAssertTrue(text("rule.previewValue").label.contains("500"))
        tap("rule.apply")
        XCTAssertEqual(app.textFields["home.limit"].value as? String, "500")
        tap("home.settings")
        tap("settings.importFixture")
        XCTAssertTrue(text("rule.previewValue").label.contains("320"))
        tap("rule.apply")
        XCTAssertEqual(app.textFields["home.limit"].value as? String, "320")
    }

    func testSavedRulesAndResultsPersistAcrossLaunches() {
        launch(["-fixture", "simple"])
        selected()
        compress()
        tap("result.newTask")
        tap("home.settings")
        tap("settings.newRule")
        let name = app.textFields["rule.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        name.tap()
        name.typeText("Form")
        tap("rule.save")
        XCTAssertTrue(app.buttons["rule.apply.Form"].waitForExistence(timeout: 8))
        tap("rule.edit.Form")
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "Permit")
        tap("rule.save")
        XCTAssertTrue(app.buttons["rule.apply.Permit"].waitForExistence(timeout: 8))

        launch(["-fixture", "simple"], reset: false)
        tap("home.settings")
        tap("rule.apply.Permit")
        tap("home.settings")
        tap("settings.last")
        tap("result.share")
        _ = text("share.requested")
        tap("result.newTask")
        selected()
        compress()
        tap("result.save")
        _ = text("status.notice")
    }

    func testImportV2ShareDirectlyAndSaveExactPNGInHistory() {
        launch(["-fixture", "tiny", "-fixture-rule-v2", "-share-outcome", "completed"])
        tap("home.library")
        tap("settings.importFixture")
        let preview = text("rule.previewValue").label
        XCTAssertTrue(preview.contains("PNG"))
        XCTAssertTrue(preview.contains("120"))
        XCTAssertTrue(preview.contains("90"))
        tap("rule.apply")
        tap("home.library")
        tap("rule.export.我的规格")
        expectNotice("已完成分享。")
        tap("panel.done")

        selected()
        compress()
        let output = app.descendants(matching: .any).matching(identifier: "result.outputDetails").firstMatch
        XCTAssertTrue(output.waitForExistence(timeout: 12))
        XCTAssertTrue(output.label.contains("PNG"))
        XCTAssertTrue(output.label.contains("120 × 90"))
        let bytes = byteCount(in: text("result.bytes").label)
        XCTAssertGreaterThan(bytes, 0)
        XCTAssertLessThanOrEqual(bytes, 320_000)
        tap("result.review")
        XCTAssertTrue(app.switches["review.actual"].waitForExistence(timeout: 12))
        app.switches["review.actual"].tap()
        tap("panel.done")
        tap("result.retain")
        expectNotice("已保留副本，可从最近任务重导出。")
        tap("result.newTask")
        tap("home.history")
        tap("history.reexport")
        expectNotice("已完成分享。")
    }

    func testOnlyFailedItemsRetryAndPermissionsOfferFiles() {
        launch(["-fixture", "batch", "-deny-album"])
        selected("home.pickBatch")
        compress()
        tap("batch.retryFailures")
        XCTAssertTrue(text("batch.summary").label.contains("1 张失败"))
        tap("result.save")
        tap("result.saveFiles")
        _ = text("share.requested")
    }

    func testTenthDistinctDeliveryOffersMilestone() {
        launch(["-fixture", "tiny", "-seed-milestone"])
        selected()
        compress()
        tap("result.save")
        tap("result.milestone")
        _ = text("share.requested")
        tap("result.hideMilestone")
        XCTAssertFalse(app.buttons["result.milestone"].exists)
    }

    func testPDFRecipeCanRequireSelectableTextAndBlockOversizeExport() {
        launch(["-seedPDF"])
        tap("home.library")
        tap("settings.newPDFRule")
        let name = app.textFields["rule.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 12))
        name.tap()
        name.typeText("Forms")
        tap("spec.pdfPolicy")
        tap("必须保留可选文字")
        let toggle = app.switches["spec.oversize"]
        if !toggle.isHittable { app.swipeUp() }
        toggle.tap()
        tap("rule.save")
        tap("rule.apply.Forms")
        setLimit("1")
        tap("home.pickPDF")
        _ = text("pdf.best", timeout: 45)
        XCTAssertFalse(app.buttons["pdf.share"].exists)
        XCTAssertTrue(app.buttons["pdf.retry"].exists)
    }

    func testSharedQueueImportsTheStagedPresetAndClearsAfterSuccess() {
        launch(["-seed-queue"])
        selected("home.queue")
        XCTAssertEqual(app.textFields["home.limit"].value as? String, "100")
        compress()
        tap("result.newTask")
        XCTAssertFalse(app.buttons["home.queue"].exists)
    }

    func testSettingsShowsMoreAppsAndExpandsWithoutListingItself() {
        launch()
        tap("home.settings")
        let title = app.staticTexts["moreApps.title"]
        let toggle = app.buttons["moreApps.toggle"]
        let scrollStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
        let scrollEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52))
        for _ in 0..<10 {
            if title.isHittable && toggle.isHittable { break }
            scrollStart.press(forDuration: 0.05, thenDragTo: scrollEnd)
        }
        XCTAssertTrue(title.isHittable)
        XCTAssertEqual(title.label, "更多好用工具")
        XCTAssertTrue(toggle.isHittable)
        XCTAssertEqual(toggle.label, "查看全部")

        let appRows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "moreApps.get."))
        XCTAssertEqual(appRows.count, 3)
        XCTAssertFalse(app.buttons["moreApps.get.6837237983"].exists)

        toggle.tap()
        XCTAssertEqual(toggle.label, "收起")
        if !appRows.element(boundBy: 3).exists {
            scrollStart.press(forDuration: 0.05, thenDragTo: scrollEnd)
        }
        XCTAssertTrue(appRows.element(boundBy: 3).waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["moreApps.get.6837237983"].exists)
        XCTAssertTrue(toggle.isHittable)
        toggle.tap()
        XCTAssertFalse(appRows.element(boundBy: 3).exists)
    }

    func testStoreScreenshotsEnglish() { storeScreenshots(language: .en) }
    func testStoreScreenshotsSimplified() { storeScreenshots(language: .simplified) }
    func testStoreScreenshotsTraditional() { storeScreenshots(language: .traditional) }
    func testStoreScreenshotsJapanese() { storeScreenshots(language: .ja) }

    private func storeScreenshots(language: Language) {
        let prefix = "store-\(language.rawValue)"
        launch(["-fixture", "sample"], language: language)
        XCTAssertTrue(app.buttons["home.pickPhotos"].waitForExistence(timeout: 12))
        let expectedPhotoLabel: String
        switch language {
        case .en: expectedPhotoLabel = "Choose photo"
        case .simplified: expectedPhotoLabel = "选照片"
        case .traditional: expectedPhotoLabel = "選擇照片"
        case .ja: expectedPhotoLabel = "写真を選択"
        }
        XCTAssertEqual(app.buttons["home.pickPhotos"].label, expectedPhotoLabel)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertEqual(app.textFields["home.limit"].value as? String, "200")
        capture(prefix + "-01-home")
        selected()
        compress()
        _ = text("result.bytes")
        capture(prefix + "-02-result")

        launch(["-fixture", "heic"], language: language)
        selected()
        compress()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "HEIC")).firstMatch.exists)
        capture(prefix + "-03-copy")

        launch(["-fixture", "batch"], language: language)
        selected("home.pickBatch")
        compress()
        _ = text("batch.summary")
        capture(prefix + "-04-batch")

        tap("result.shareRule")
        XCTAssertTrue(app.otherElements["card.preview"].waitForExistence(timeout: 10))
        let loadingQR = app.descendants(matching: .any)["card.qrLoading"]
        if loadingQR.exists || app.buttons["card.share"].isEnabled {
            let qr = app.images.matching(NSPredicate(format: "label CONTAINS %@", "App Store")).firstMatch
            XCTAssertTrue(qr.waitForExistence(timeout: 20))
        } else {
            XCTAssertTrue(app.descendants(matching: .any)["card.qrPlaceholder"].exists)
        }
        capture(prefix + "-05-rule-card")
        if app.buttons["card.share"].isEnabled {
            tap("card.share")
            _ = text("share.requested")
        }
        tap("card.file")
        _ = text("share.requested")

        launch(["-seedPDF"], language: language)
        tap("limit.100")
        openSeededPDF()
        capture(prefix + "-06-pdf-result")

        launch(["-fixture-rule-v2"], language: language)
        tap("home.library")
        tap("settings.importFixture")
        XCTAssertTrue(text("rule.previewValue").label.contains("PNG"))
        capture(prefix + "-07-specification")
    }
}
