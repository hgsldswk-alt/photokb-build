import CryptoKit
import Darwin
import Foundation
import UniformTypeIdentifiers

actor PhotoStore {
    static let directoryName = "PhotoKB"
    private let root: URL
    private let temp: URL
    private let files = FileManager.default
    private var latest: ResultGroup?
    private var history: [TaskRecord] = []

    init(root: URL, temp: URL) {
        self.root = root
        self.temp = temp
    }

    static func legacyLimit() -> Int {
        let root = URL.applicationSupportDirectory.appendingPathComponent(directoryName, isDirectory: true)
        return read(Preferences.self, from: root.appendingPathComponent("Preferences.json"))?.lastLimit ?? Limit.initial
    }

    func open(reset: Bool) throws -> (ResultGroup?, [CompressionRule], Preferences) {
        if reset { try? files.removeItem(at: root) }
        try? files.removeItem(at: temp)
        try files.createDirectory(at: temp, withIntermediateDirectories: true)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        var resultsRoot = root.appendingPathComponent("Results", isDirectory: true)
        try files.createDirectory(at: resultsRoot, withIntermediateDirectories: true)
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try resultsRoot.setResourceValues(options)
        var historyRoot = root.appendingPathComponent("History", isDirectory: true)
        try files.createDirectory(at: historyRoot, withIntermediateDirectories: true)
        try historyRoot.setResourceValues(options)
        history = Self.read([TaskRecord].self, from: historyIndex) ?? []
        let group = Self.read(ResultGroup.self, from: resultsRoot.appendingPathComponent("Latest.json"))
        latest = group.flatMap { candidate in
            candidate.results.isEmpty || candidate.results.contains(where: {
                (try? verify(url(for: $0, in: candidate), item: $0, group: candidate)) == nil
            }) ? nil : candidate
        }
        cleanResults(keeping: latest?.id)
        let book = Self.read(RuleBook.self, from: root.appendingPathComponent("Rules.json"))
        let rules = book?.version == 1 ? (book?.rules ?? []).filter { Limit.range.contains($0.limitKB) && $0.specification.valid } : []
        var fallback = Preferences()
        fallback.lastLimit = latest?.limitKB ?? Limit.initial
        return (latest, rules, Self.read(Preferences.self, from: root.appendingPathComponent("Preferences.json")) ?? fallback)
    }

    private static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func save(rules: [CompressionRule]) throws {
        try JSONEncoder().encode(RuleBook(rules: rules)).write(to: root.appendingPathComponent("Rules.json"), options: .atomic)
    }

    func save(preferences: Preferences) throws {
        try JSONEncoder().encode(preferences).write(to: root.appendingPathComponent("Preferences.json"), options: .atomic)
    }

    func staging(id: UUID) throws -> URL {
        let folder = temp.appendingPathComponent(id.uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func removeStaging(id: UUID) {
        try? files.removeItem(at: temp.appendingPathComponent(id.uuidString, isDirectory: true))
    }

    static func stage(_ url: URL, in folder: URL, name: String? = nil, availableBytes: Int? = nil,
                      checkCancellation: () throws -> Void = { try Task.checkCancellation() }) throws -> PhotoInput {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try checkCancellation()
        let info = try Compressor.inspect(url)
        let target = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(info.format.type.preferredFilenameExtension ?? "img")
        try copyToStaging(url, to: target, bytes: info.bytes, availableBytes: availableBytes,
                          checkCancellation: checkCancellation)
        return PhotoInput(name: name ?? url.lastPathComponent, url: target, info: info, issue: nil)
    }

    static func stagePhotos(_ urls: [URL], in folder: URL) throws -> [PhotoInput] {
        try urls.map { url in
            try Task.checkCancellation()
            do {
                return try stage(url, in: folder)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return PhotoInput(name: url.lastPathComponent, url: nil, info: nil,
                                  issue: error as? Issue ?? .unreadable)
            }
        }
    }

    static func stageUploads(_ urls: [URL], in folder: URL) throws -> [PhotoInput] {
        try urls.map { url in
            try Task.checkCancellation()
            return try autoreleasepool {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
                let isPDF = type?.conforms(to: .pdf) == true || url.pathExtension.lowercased() == "pdf"
                do {
                    if !isPDF { return try stage(url, in: folder) }
                    let info = try PDFCompressor.inspect(url)
                    let target = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("pdf")
                    try copyToStaging(url, to: target, bytes: info.bytes)
                    return PhotoInput(name: url.lastPathComponent, url: target, info: nil, issue: nil,
                                      pdf: info, isPDF: true)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    return PhotoInput(name: url.lastPathComponent, url: nil, info: nil,
                                      issue: error as? Issue ?? (isPDF ? .pdfUnreadable : .unreadable), isPDF: isPDF)
                }
            }
        }
    }

    private static func copyToStaging(_ source: URL, to target: URL, bytes: Int, availableBytes: Int? = nil,
                                      checkCancellation: () throws -> Void = { try Task.checkCancellation() }) throws {
        try checkCancellation()
        let folder = target.deletingLastPathComponent()
        let capacity = availableBytes ?? (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity)
        if let capacity, capacity < bytes { throw Issue.diskSpace }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        do {
            guard FileManager.default.createFile(atPath: target.path, contents: nil) else {
                let remaining = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
                if let remaining, remaining < bytes { throw Issue.diskSpace }
                throw Issue.writeFailed
            }
            let output = try FileHandle(forWritingTo: target)
            defer { try? output.close() }
            var remaining = bytes
            while remaining > 0 {
                try checkCancellation()
                guard let chunk = try input.read(upToCount: min(remaining, 1_048_576)), !chunk.isEmpty else {
                    throw Issue.unreadable
                }
                try output.write(contentsOf: chunk)
                remaining -= chunk.count
            }
            guard try input.read(upToCount: 1)?.isEmpty != false else { throw Issue.unreadable }
            try checkCancellation()
            try output.close()
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw isOutOfSpace(error) ? Issue.diskSpace : error
        }
    }

    private static func isOutOfSpace(_ error: Error) -> Bool {
        let failure = error as NSError
        return (failure.domain == NSCocoaErrorDomain && failure.code == NSFileWriteOutOfSpaceError) ||
            (failure.domain == NSPOSIXErrorDomain && failure.code == Int(ENOSPC))
    }

    func process(_ inputs: [PhotoInput], limit: Int, id: UUID,
                 resize: ImageResize? = nil, applyLimit: Bool = true, specification: PhotoSpecification? = nil,
                 retrying previous: ResultGroup? = nil, clarity: Bool = false,
                 progress: @Sendable (Int, Int) -> Void = { _, _ in }) throws -> ResultGroup {
        try Task.checkCancellation()
        let work = directory(for: id)
        var group = ResultGroup(id: id, limitKB: limit, date: Date())
        group.specification = specification
        group.deliveryID = previous?.deliveryID ?? previous?.id
        if !applyLimit || (specification != nil && specification?.maximumBytes == nil) { group.withoutLimit = true }
        do {
            try files.createDirectory(at: work, withIntermediateDirectories: true)
            if let previous {
                group.results = previous.results
                for item in previous.results {
                    try Task.checkCancellation()
                    try files.copyItem(at: url(for: item, in: previous), to: url(for: item, in: group))
                }
            }
            let firstPosition = (group.results.compactMap(\.position).max() ?? group.results.count - 1) + 1
            for (position, input) in inputs.enumerated() {
                progress(position + 1, inputs.count)
                try Task.checkCancellation()
                do {
                    let result = try autoreleasepool {
                        try compress(input, position: firstPosition + position, group: group, resize: resize, clarity: clarity)
                    }
                    group.results.append(result)
                } catch is CancellationError {
                    throw CancellationError()
                } catch let rejection as PhotoRejection {
                    group.failures.append(.init(id: input.id, name: input.name, issue: rejection.issue, measured: rejection.measured))
                } catch let issue as Issue {
                    group.failures.append(.init(id: input.id, name: input.name, issue: issue))
                } catch {
                    group.failures.append(.init(id: input.id, name: input.name, issue: Self.isOutOfSpace(error) ? .diskSpace : .writeFailed))
                }
            }
            try Task.checkCancellation()
            if group.results.isEmpty { try? files.removeItem(at: work) }
            return group
        } catch {
            try? files.removeItem(at: work)
            throw Self.isOutOfSpace(error) ? Issue.diskSpace : error
        }
    }

    func preview(_ url: URL, info: ImageInfo, limit: Int) throws -> PhotoCompressionPreview {
        try Compressor.preview(url, info: info, limitKB: limit)
    }

    func reopenInput(_ item: CompressionResult, in group: ResultGroup) throws -> PhotoInput {
        let source = url(for: item, in: group)
        return PhotoInput(name: item.name, url: source, info: try Compressor.inspect(source), issue: nil)
    }

    func stagePDF(_ source: URL, id: UUID) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let bytes = values.fileSize, bytes > 0 else { throw Issue.pdfUnreadable }
        let target = try staging(id: id).appendingPathComponent(safeStem(source.lastPathComponent) + ".pdf")
        try Self.copyToStaging(source, to: target, bytes: bytes)
        return target
    }

    func processPDF(_ source: URL, limit: Int, id: UUID, hasAdvancedAccess: Bool,
                    policy: PDFPolicy = .automatic, maximumBytes: Int? = nil,
                    progress: @Sendable (PDFProgress) -> Void = { _ in }) throws -> PDFCompression {
        let folder = try staging(id: id)
        let name = safeStem(source.lastPathComponent)
        let output = folder.appendingPathComponent("PDF-\(name).pdf")
        do {
            if files.fileExists(atPath: output.path) { try files.removeItem(at: output) }
            let result = try PDFCompressor.compress(source, to: output, limitKB: limit, hasAdvancedAccess: hasAdvancedAccess,
                                                    policy: policy, maximumBytes: maximumBytes, progress: progress)
            try Task.checkCancellation()
            guard try output.resourceValues(forKeys: [.fileSizeKey]).fileSize == result.outputBytes else {
                throw Issue.writeFailed
            }
            return result
        } catch {
            try? files.removeItem(at: output)
            throw Self.isOutOfSpace(error) ? Issue.diskSpace : error
        }
    }

    func previewPDF(_ source: URL, maximumBytes: Int, hasAdvancedAccess: Bool, policy: PDFPolicy) throws -> PDFInputInfo {
        let stage = UUID()
        defer { removeStaging(id: stage) }
        let output = try processPDF(source, limit: (maximumBytes + 999) / 1_000, id: stage,
                                    hasAdvancedAccess: hasAdvancedAccess, policy: policy, maximumBytes: maximumBytes)
        return PDFInputInfo(bytes: output.outputBytes, pages: output.pageCount)
    }

    func preparePDFExport(_ result: PDFCompression, name: String, position: Int, stage: UUID) throws -> URL {
        guard result.fits else { throw Issue.impossible }
        try PDFCompressor.verify(result.url, bytes: result.outputBytes, pages: result.pageCount)
        let destination = try staging(id: stage).appendingPathComponent("PDF-\(position + 1)-\(safeStem(name)).pdf")
        try files.copyItem(at: result.url, to: destination)
        try PDFCompressor.verify(destination, bytes: result.outputBytes, pages: result.pageCount)
        return destination
    }

    func seedPDF(id: UUID) throws -> URL {
        let file = try staging(id: id).appendingPathComponent("Sample.pdf")
        try FixturePDF.write(to: file, scanned: true)
        return file
    }

    func commit(_ group: ResultGroup) throws {
        try Task.checkCancellation()
        guard !group.results.isEmpty else { return }
        let index = root.appendingPathComponent("Results/Latest.json")
        try JSONEncoder().encode(group).write(to: index, options: .atomic)
        latest = group
        cleanResults(keeping: group.id)
    }

    func needsTaskMigration() -> Bool { !files.fileExists(atPath: historyIndex.path) }

    private var historyIndex: URL { root.appendingPathComponent("History.json") }

    private func savedDirectory(_ id: UUID) -> URL {
        root.appendingPathComponent("History", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func taskRecords() -> [TaskRecord] {
        history.map { record in
            var updated = record
            if let photos = record.photos {
                updated.hasCopy = !photos.results.isEmpty && photos.results.allSatisfy {
                    let source = record.retained ? savedDirectory(record.id).appendingPathComponent($0.filename) : url(for: $0, in: photos)
                    return (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) == $0.outputBytes
                }
            } else {
                let file = savedDirectory(record.id).appendingPathComponent("Result.pdf")
                updated.hasCopy = record.retained && (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) == record.pdfBytes
            }
            return updated
        }
    }

    func saveTask(_ record: TaskRecord, pdf: URL? = nil, retain: Bool = false, replacing: UUID? = nil) throws {
        var updated = record
        let previous = history.first { $0.id == record.id }
        updated.retained = retain || previous?.retained == true
        let originallyRetained = previous?.retained == true
        let folder = savedDirectory(record.id)
        defer {
            if !originallyRetained && !history.contains(where: { $0.id == record.id && $0.retained }) {
                try? files.removeItem(at: folder)
            }
        }
        if retain && !originallyRetained {
            if files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            if let group = record.photos {
                for item in group.results {
                    let source = url(for: item, in: group)
                    try verify(source, item: item, group: group)
                    try files.copyItem(at: source, to: folder.appendingPathComponent(item.filename))
                }
            } else if let pdf, let bytes = record.pdfBytes {
                try PDFCompressor.verify(pdf, bytes: bytes, pages: record.pdfPages)
                try files.copyItem(at: pdf, to: folder.appendingPathComponent("Result.pdf"))
            } else { throw Issue.unreadable }
        }
        let records = ([updated] + history.filter { $0.id != record.id && ($0.id != replacing || $0.retained) }).sorted { $0.date > $1.date }
        try JSONEncoder().encode(records).write(to: historyIndex, options: .atomic)
        history = records
    }

    func deleteTask(_ record: TaskRecord) throws {
        let remaining = history.filter { $0.id != record.id }
        try JSONEncoder().encode(remaining).write(to: historyIndex, options: .atomic)
        history = remaining
        try? files.removeItem(at: savedDirectory(record.id))
    }

    func prepareTaskExport(_ record: TaskRecord, stage: UUID) throws -> [URL] {
        if let group = record.photos {
            return try prepareExport(group: group, results: group.results, stage: stage,
                                     retained: record.retained ? savedDirectory(record.id) : nil)
        }
        guard record.retained, let pdf = record.recipe.pdf, let bytes = record.pdfBytes,
              Limit.fits(bytes, kb: pdf.limitKB) || pdf.allowOversize else { throw Issue.unreadable }
        let source = savedDirectory(record.id).appendingPathComponent("Result.pdf")
        try PDFCompressor.verify(source, bytes: bytes, pages: record.pdfPages)
        let destination = try staging(id: stage).appendingPathComponent("PhotoKB.pdf")
        try files.copyItem(at: source, to: destination)
        try PDFCompressor.verify(destination, bytes: bytes, pages: record.pdfPages)
        return [destination]
    }

    func outputURL(_ item: CompressionResult, group: ResultGroup) -> URL {
        url(for: item, in: group)
    }

    func discard(_ group: UUID) {
        guard group != latest?.id else { return }
        try? files.removeItem(at: directory(for: group))
    }

    func writeShare(_ data: Data, filename: String, id: UUID) throws -> URL {
        let file = try staging(id: id).appendingPathComponent(filename)
        try data.write(to: file, options: .atomic)
        return file
    }

    func prepareExport(group: ResultGroup, results: [CompressionResult], stage: UUID, retained: URL? = nil) throws -> [URL] {
        let folder = try staging(id: stage)
        return try results.map { item in
            let source = retained?.appendingPathComponent(item.filename) ?? url(for: item, in: group)
            let destination = folder.appendingPathComponent(item.filename)
            try files.copyItem(at: source, to: destination)
            try verify(destination, item: item, group: group)
            return destination
        }
    }

    private func verify(_ file: URL, item: CompressionResult, group: ResultGroup) throws {
        let measured = try Compressor.inspect(file)
        guard measured.format == (item.format ?? .jpeg), measured.width == item.width,
              measured.height == item.height, measured.bytes == item.outputBytes,
              group.accepts(measured.bytes),
              group.specification?.accepts(measured, input: item.input) ?? true else { throw Issue.writeFailed }
    }

    private func compress(_ input: PhotoInput, position: Int, group: ResultGroup, resize: ImageResize?,
                          clarity: Bool) throws -> CompressionResult {
        guard let source = input.url, let info = input.info else { throw input.issue ?? .unreadable }
        let data: Data
        let format: PhotoFormat
        let width: Int
        let height: Int
        if let specification = group.specification {
            let candidate = try Compressor.candidate(source, info: info, specification: specification, clarity: clarity)
            (data, format, width, height) = (candidate.data, candidate.info.format, candidate.info.width, candidate.info.height)
        } else {
            let jpeg: CompressedJPEG
            if let resize {
                jpeg = try Compressor.resize(source, info: info, dimensions: resize, limitKB: group.hasLimit ? group.limitKB : nil)
            } else {
                jpeg = try Compressor.compress(source, info: info, limitKB: group.limitKB)
            }
            (data, format, width, height) = (jpeg.data, .jpeg, jpeg.width, jpeg.height)
        }
        try Task.checkCancellation()
        let ext = format == .jpeg ? "jpg" : (format.type.preferredFilenameExtension ?? "img")
        let filename = "\(format.rawValue)-\(position + 1)-\(safeStem(input.name)).\(ext)"
        let output = directory(for: group.id).appendingPathComponent(filename)
        let capacity = try? output.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        if let capacity, capacity < data.count { throw Issue.diskSpace }
        let result = CompressionResult(id: input.id, name: input.name, filename: filename, input: info,
                                       outputBytes: data.count, width: width, height: height, format: format, position: position,
                                       sourceFingerprint: try fingerprint(source))
        do {
            try data.write(to: output, options: .atomic)
            try verify(output, item: result, group: group)
        } catch {
            try? files.removeItem(at: output)
            throw error
        }
        return result
    }

    private func fingerprint(_ source: URL) throws -> UUID {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var hash = SHA256()
        while let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        let bytes = Array(hash.finalize().prefix(16))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    private func safeStem(_ name: String) -> String {
        let stem = (name as NSString).deletingPathExtension
        let safe = stem.replacingOccurrences(of: "[^\\p{L}\\p{N} _-]+", with: "-", options: .regularExpression)
        return String(safe.prefix(40))
    }

    private func directory(for id: UUID) -> URL {
        root.appendingPathComponent("Results", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func url(for result: CompressionResult, in group: ResultGroup) -> URL {
        directory(for: group.id).appendingPathComponent(result.filename)
    }

    private func cleanResults(keeping id: UUID?) {
        let folder = root.appendingPathComponent("Results", isDirectory: true)
        let contents = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for item in contents where UUID(uuidString: item.lastPathComponent) != nil && item.lastPathComponent != id?.uuidString {
            try? files.removeItem(at: item)
        }
    }
}
