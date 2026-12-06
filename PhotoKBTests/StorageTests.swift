import XCTest

final class StorageTests: XCTestCase {
    func testFailedStorageSetupCanOpenAfterTheProblemIsRemoved() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let support = folder.appendingPathComponent("support")
        let temp = folder.appendingPathComponent("temp")
        let store = PhotoStore(root: support, temp: temp)
        try Data().write(to: support)
        do {
            _ = try await store.open(reset: false)
            XCTFail("A file cannot be used as the storage directory")
        } catch {
            try FileManager.default.removeItem(at: support)
        }
        let (latest, rules, preferences) = try await store.open(reset: false)
        XCTAssertNil(latest)
        XCTAssertTrue(rules.isEmpty)
        XCTAssertEqual(preferences.lastLimit, Limit.initial)
    }

    func testBatchSerialResultsAndPersistentExportUseVerifiedFiles() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let support = folder.appendingPathComponent("support", isDirectory: true)
        let temporary = folder.appendingPathComponent("temp", isDirectory: true)
        let store = PhotoStore(root: support, temp: temporary)
        _ = try await store.open(reset: false)
        let png = folder.appendingPathComponent("input.png")
        try FixtureImage.write(to: png, format: .png, width: 150, height: 100)
        let info = try Compressor.inspect(png)
        let inputs = [
            PhotoInput(name: "Same.png", url: png, info: info, issue: nil),
            PhotoInput(name: "Bad.png", url: nil, info: nil, issue: .unreadable),
            PhotoInput(name: "Same.png", url: png, info: info, issue: nil)
        ]

        let all = try await store.process([inputs[0], inputs[2]], limit: 200, id: UUID())
        XCTAssertEqual(all.results.count, 2)
        XCTAssertTrue(all.failures.isEmpty)
        try await store.commit(all)

        let partial = try await store.process(inputs, limit: 200, id: UUID())
        XCTAssertEqual(partial.results.map(\.id), [inputs[0].id, inputs[2].id])
        XCTAssertEqual(partial.failures.map(\.issue), [.unreadable])
        XCTAssertEqual(Set(partial.results.map(\.filename)).count, 2)
        try await store.commit(partial)
        let urls = try await store.prepareExport(group: partial, results: partial.results, stage: UUID())
        for (url, result) in zip(urls, partial.results) {
            XCTAssertEqual(url.pathExtension, "jpg")
            XCTAssertEqual(try Data(contentsOf: url).count, result.outputBytes)
            XCTAssertTrue(Limit.fits(result.outputBytes, kb: 200))
        }

        let failed = try await store.process([inputs[1], inputs[1]], limit: 200, id: UUID())
        XCTAssertEqual(failed.failures.count, 2)
        XCTAssertTrue(failed.results.isEmpty)
        try await store.commit(failed)
        let savedRule = CompressionRule(name: "Application", limitKB: 320)
        try await store.save(rules: [savedRule])
        let reopened = PhotoStore(root: support, temp: temporary)
        let (latest, rules, _) = try await reopened.open(reset: false)
        XCTAssertEqual(latest?.id, partial.id)
        XCTAssertEqual(rules, [savedRule])
    }

    func testCancellationCannotReplaceLatestIndexAndWriteFailuresThrow() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let support = folder.appendingPathComponent("support", isDirectory: true)
        let temporary = folder.appendingPathComponent("temp", isDirectory: true)
        let store = PhotoStore(root: support, temp: temporary)
        _ = try await store.open(reset: false)
        let file = folder.appendingPathComponent("picture.jpg")
        try FixtureImage.write(to: file, format: .jpeg, width: 150, height: 100)
        let input = PhotoInput(name: "Photo", url: file, info: try Compressor.inspect(file), issue: nil)
        let group = try await store.process([input], limit: 200, id: UUID())
        try await store.commit(group)
        let pending = try await store.process([input], limit: 100, id: UUID())
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await store.commit(pending)
        }

        do {
            try await cancelled.value
            XCTFail("Cancelled results became the latest index")
        } catch is CancellationError {}
        await store.discard(pending.id)
        let (restored, _, _) = try await store.open(reset: false)
        XCTAssertEqual(restored?.id, group.id)

        let results = support.appendingPathComponent("Results")
        try FileManager.default.removeItem(at: results)
        try Data("unwritable results directory".utf8).write(to: results)
        do {
            _ = try await store.process([input], limit: 200, id: UUID())
            XCTFail("Disk failure produced results")
        } catch {
            XCTAssertTrue(FileManager.default.fileExists(atPath: results.path))
        }
    }

    func testTenLargeInputsPreflightDiskSpaceAndRemovePartialCopyOnCancel() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PhotoStore(root: folder.appendingPathComponent("support"),
                               temp: folder.appendingPathComponent("temp"))
        _ = try await store.open(reset: false)
        let id = UUID()
        let staging = try await store.staging(id: id)
        let source = folder.appendingPathComponent("Large.png")
        try FixtureImage.write(to: source, format: .png, width: 1_600, height: 1_200, noise: true)
        let info = try Compressor.inspect(source)
        XCTAssertGreaterThan(info.bytes, 1_048_576)

        XCTAssertThrowsError(try PhotoStore.stage(source, in: staging, availableBytes: info.bytes - 1)) {
            XCTAssertEqual($0 as? Issue, .diskSpace)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty)

        var checks = 0
        XCTAssertThrowsError(try PhotoStore.stage(source, in: staging, availableBytes: info.bytes) {
            checks += 1
            if checks == 4 { throw CancellationError() }
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty)

        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try PhotoStore.stagePhotos(Array(repeating: source, count: 10), in: staging)
        }
        do {
            _ = try await cancelled.value
            XCTFail("A cancelled batch must not enter staging")
        } catch is CancellationError {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty)

        let staged = try PhotoStore.stagePhotos(Array(repeating: source, count: 10), in: staging)
        XCTAssertEqual(Set(staged.compactMap(\.url)).count, 10)
        XCTAssertTrue(staged.allSatisfy { $0.info?.bytes == info.bytes && $0.issue == nil })
        await store.removeStaging(id: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testPDFRetriesFromStagedSourceAndRemovesTaskFiles() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PhotoStore(root: folder.appendingPathComponent("support"),
                               temp: folder.appendingPathComponent("temp"))
        _ = try await store.open(reset: false)
        let id = UUID()
        let source = folder.appendingPathComponent("Original.pdf")
        try FixturePDF.write(to: source, scanned: true)
        let original = try Data(contentsOf: source)
        let staged = try await store.stagePDF(source, id: id)
        XCTAssertEqual(try Data(contentsOf: staged), original)
        try FileManager.default.removeItem(at: source)

        let oversize = try await store.processPDF(staged, limit: 1, id: id, hasAdvancedAccess: true)
        XCTAssertFalse(oversize.fits)
        XCTAssertEqual(oversize.excessBytes, oversize.outputBytes - 1_000)
        let retry = try await store.processPDF(staged, limit: 100, id: id, hasAdvancedAccess: true)
        XCTAssertTrue(retry.fits)
        XCTAssertEqual(retry.pageCount, oversize.pageCount)
        XCTAssertEqual(try Data(contentsOf: retry.url).count, retry.outputBytes)
        XCTAssertEqual(try Data(contentsOf: staged), original)
        await store.removeStaging(id: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: retry.url.path))
    }
}
