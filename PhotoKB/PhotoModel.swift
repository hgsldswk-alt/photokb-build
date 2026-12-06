import PhotosUI
import SwiftUI

enum Panel: String, Identifiable {
    case settings, ruleShare, milestone, paste, rulePreview, editRule, library, presets, history, album, review, specification
    var id: String { rawValue }
}

enum PickerKind { case files, rule }

@MainActor
final class PhotoModel: ObservableObject {
    private enum Feedback {
        case exportSucceeded(String), notice(String)

        var text: String {
            switch self {
            case .exportSucceeded(let text), .notice(let text): return text
            }
        }
    }

    @Published var panel: Panel?
    @Published private(set) var limitText = String(Limit.initial)
    @Published private(set) var inputs: [PhotoInput] = []
    @Published private(set) var excludedInputIDs: Set<UUID> = []
    @Published private(set) var uploadBatch: UploadBatchResult?
    @Published private(set) var results: ResultGroup?
    @Published private(set) var pdfResult: PDFCompression?
    @Published private(set) var processingPDF = false
    @Published private(set) var pdfProgress: PDFProgress?
    @Published private(set) var latest: ResultGroup?
    @Published private(set) var rules: [CompressionRule] = []
    @Published private(set) var preferences = Preferences()
    @Published private var feedback: Feedback?
    @Published private(set) var ready = false
    @Published private(set) var opening = false
    @Published private(set) var loading = false
    @Published private(set) var compressing = false
    @Published private(set) var committing = false
    @Published private(set) var exporting = false
    @Published private(set) var shareRequested = false
    @Published private var savingRules = false
    @Published var share: ShareRequest?
    @Published private(set) var ruleDraft: RulePayload?
    @Published private(set) var editingRule: CompressionRule?
    @Published private(set) var sharingRecipe = Recipe(photo: PhotoSpecification())
    @Published private(set) var limitUnit: SizeUnit = .kb
    @Published private(set) var photoSettings = PhotoSpecification()
    @Published private(set) var pdfSettings = PDFSpecification()
    @Published private(set) var taskRecords: [TaskRecord] = []
    @Published private(set) var batchProgress: (Int, Int)?
    @Published private(set) var minimumInputBytes: Int?
    @Published private(set) var archiveEnabled = false
    @Published private(set) var albumDenied = false
    @Published private(set) var milestonePrompt = false
    @Published private(set) var alternateResult: ResultGroup?
    @Published private(set) var rejectedPhoto: FailedPhoto?
    @Published private(set) var queueCount = 0
    @Published private(set) var reportedIssue: Issue?
    @Published private(set) var choosingPDFRecipe = false
    var batchCapacity: Int { BatchQueue.capacity(hasPaidAccess: Launch.freePeriod) }
    var visibleInputs: [PhotoInput] { BatchQueue.filter(inputs, minimumBytes: minimumInputBytes) }
    var chosenInputs: [PhotoInput] { visibleInputs.filter { !excludedInputIDs.contains($0.id) } }
    var maximumBytes: Int? { limitUnit.bytes(limitText) }
    var photoLimitConflict: String? {
        guard convertFormat == nil, let maximumBytes, let minimum = photoSettings.minimumBytes, maximumBytes < minimum else { return nil }
        return L.f("upgrade.minimumAboveMaximum", L.f("size.kb", SizeUnit.kb.text(minimum)))
    }
    @Published private(set) var convertFormat: PhotoFormat?
    func setConvertFormat(_ format: PhotoFormat?) {
        guard !working, format.map(PhotoFormat.outputs.contains) ?? true else { return }
        convertFormat = format
        clearNotice()
    }
    var specification: PhotoSpecification? {
        if let convertFormat {
            var spec = PhotoSpecification(maximumBytes: nil, format: convertFormat)
            spec.quality = convertFormat == .jpeg || convertFormat == .heic ? 90 : nil
            spec.keepEXIF = photoSettings.keepEXIF
            spec.keepLocation = photoSettings.keepLocation
            return spec.valid ? spec : nil
        }
        guard let maximumBytes else { return nil }
        var spec = photoSettings
        spec.maximumBytes = maximumBytes
        return spec.valid ? spec : nil
    }
    var selectedRecipe: Recipe? { specification.map { Recipe(photo: $0) } }
    var ruleEditorReturn: Panel = .settings
    private var pendingQueue: IncomingQueue.Packet?
    private var taskSources: [PhotoInput] = []
    private var retainedPDFTask: TaskRecord?
    var currentTask: TaskRecord? {
        let id = results?.id ?? retainedPDFTask?.id
        return taskRecords.first { $0.id == id }
    }

    var singleOriginal: PhotoInput? { photoOriginal ?? (inputs.count == 1 ? inputs.first : nil) }

    func startSpecification() {
        choosingPDFRecipe = false
        rejectedPhoto = nil
        panel = .specification
    }

    func useJPEG() {
        guard var spec = specification else { return }
        spec.format = .jpeg
        rejectedPhoto = nil
        updateSpecification(spec)
        if !chosenInputs.isEmpty { beginCompression() }
    }

    func openPDFSpecification() {
        choosingPDFRecipe = true
        panel = .specification
    }

    func reportCaptionCopied() { status = L.t("upgrade.captionCopied") }

    func reportEmailCopied() { status = L.t("upgrade.emailCopied") }

    func setFilter(_ bytes: Int?) { minimumInputBytes = bytes }

    func toggleInput(_ id: UUID) {
        if excludedInputIDs.remove(id) == nil { excludedInputIDs.insert(id) }
    }

    func toggleVisibleInputs() {
        let ids = Set(visibleInputs.map(\.id))
        if ids.isDisjoint(with: excludedInputIDs) { excludedInputIDs.formUnion(ids) }
        else { excludedInputIDs.subtract(ids) }
    }

    func updateUnit(_ unit: SizeUnit) {
        guard !working, unit != limitUnit else { return }
        let bytes = maximumBytes
        limitUnit = unit
        if let bytes { setLimitText(unit.text(bytes), remember: true) }
    }

    func updateSpecification(_ spec: PhotoSpecification) {
        guard !working, spec.valid, let maximum = spec.maximumBytes else { report(.invalidRange); return }
        let previousInputs = taskSources
        discardAlternate()
        if results != nil, !previousInputs.isEmpty {
            newResult()
            inputs = previousInputs
        }
        photoSettings = spec
        choosingPDFRecipe = false
        setLimitText(limitUnit.text(maximum), remember: true)
        panel = nil
    }

    func configurePDF(_ spec: PDFSpecification) {
        guard !working else { return }
        pdfSettings = spec
        choosingPDFRecipe = true
        limitUnit = .kb
        setLimitText(String(spec.limitKB))
        panel = nil
    }

    func setArchive(_ enabled: Bool) {
        archiveEnabled = enabled
        albumDenied = false
        defaults.set(enabled, forKey: "archive.enabled")
    }

    func showAlbum() {
        clearNotice()
        panel = .album
    }

    func showHistory() {
        clearNotice()
        panel = .history
    }

    func showReview() {
        clearNotice()
        panel = .review
    }

    private var queueRoot: URL? {
        if isolated {
            guard args.contains("-seed-queue") else { return nil }
            return URL.temporaryDirectory.appendingPathComponent("PhotoKB-UITests/Incoming")
        }
        return IncomingQueue.container
    }

    func refreshQueue() {
        queueCount = IncomingQueue.available(in: queueRoot).count
    }

    private func seedQueue() async throws {
        #if DEBUG
        guard isolated, args.contains("-seed-queue"), let queueRoot else { return }
        let id = UUID()
        let folder = try await store.staging(id: id)
        let output = folder.appendingPathComponent("Shared.png")
        try FixtureImage.write(to: output, format: .png, width: 140, height: 90)
        let input = PhotoInput(name: "Shared.png", url: output, info: try Compressor.inspect(output), issue: nil)
        try IncomingQueue.enqueue([input], specification: PhotoSpecification(maximumBytes: 100_000), in: queueRoot)
        await store.removeStaging(id: id)
        #endif
    }

    func takeQueue() {
        guard !working, let packet = IncomingQueue.available(in: queueRoot).first else { return }
        updateSpecification(packet.manifest.specification)
        select { folder in
            let worker = Task.detached { try IncomingQueue.take(packet, into: folder) }
            return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        }
        pendingQueue = packet
    }

    let args: [String]
    let isolated: Bool
    let appStoreID: String
    let appStoreURL: URL?
    var limit: Int? {
        if limitUnit == .kb, let value = Limit.parse(limitText) { return value }
        guard let maximumBytes, maximumBytes % 1_000 == 0 else { return nil }
        return maximumBytes / 1_000
    }
    var showsMilestone: Bool { preferences.exports.count >= 10 && !preferences.exports.milestoneDismissed }
    var working: Bool { loading || compressing || exporting || share != nil }
    var canResizeSelection: Bool { inputs.count == 1 && inputs.first?.info != nil }
    var editingPDFLimit: Bool { pdfSource != nil && pdfResult == nil && !processingPDF }
    private(set) var status: String? {
        get { feedback?.text }
        set {
            reportedIssue = nil
            feedback = newValue.map { .notice($0) }
        }
    }
    var ratingIdle: Bool {
        guard ready, !opening, !working, !committing, !processingPDF, !savingRules,
              panel == nil, !shareRequested else { return false }
        if case .notice? = feedback { return false }
        return true
    }
    private let store: PhotoStore
    private let defaults: UserDefaults
    var compressionSettings: CompressionSettings { CompressionSettings(defaults: defaults) }
    private var selection: UUID?
    private var photoOriginal: PhotoInput?
    private var pdfStage: UUID?
    private var pdfSource: URL?
    private var operation: UUID?
    private var activeShare: UUID?
    private var previousAction: Task<Void, Never>?
    private var ruleSave: Task<Void, Never>?
    private var attemptedOpen = false
    private var awaitedRuleFile: (url: URL, saveOnOpen: Bool)?
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        args = arguments
        #if DEBUG
        isolated = arguments.contains("-ui-testing")
        #else
        isolated = false
        #endif
        defaults = isolated ? (UserDefaults(suiteName: CompressionSettings.testSuite) ?? .standard) : .standard
        let subdirectory = isolated ? "PhotoKB-UITests" : PhotoStore.directoryName
        store = PhotoStore(root: URL.applicationSupportDirectory.appendingPathComponent(subdirectory, isDirectory: true),
                           temp: URL.temporaryDirectory.appendingPathComponent(subdirectory, isDirectory: true))
        appStoreID = Bundle.main.object(forInfoDictionaryKey: "APP_STORE_ID") as? String ?? ""
        appStoreURL = DownloadQR.url(appStoreID: appStoreID)
    }

    func open() async {
        guard !ready, !opening else { return }
        opening = true
        status = nil
        defer { opening = false }
        let firstAttempt = !attemptedOpen
        attemptedOpen = true
        do {
            let freshTest = isolated && !args.contains("-keep-test-state")
            if firstAttempt && freshTest { defaults.removePersistentDomain(forName: CompressionSettings.testSuite) }
            let (stored, savedRules, savedPreferences) = try await store.open(reset: firstAttempt && freshTest)
            if firstAttempt && isolated && args.contains("-fail-open-once") { throw Issue.writeFailed }
            latest = stored
            rules = savedRules
            preferences = savedPreferences
            if !freshTest {
                limitText = String(compressionSettings.lastLimit(legacy: savedPreferences.lastLimit))
                archiveEnabled = defaults.bool(forKey: "archive.enabled")
                if let data = defaults.data(forKey: "compression.lastSpecification"),
                   let remembered = try? JSONDecoder().decode(PhotoSpecification.self, from: data), remembered.valid,
                   let maximum = remembered.maximumBytes {
                    photoSettings = remembered
                    limitUnit = defaults.string(forKey: "compression.lastUnit").flatMap(SizeUnit.init(rawValue:)) ?? .kb
                    limitText = limitUnit.text(maximum)
                }
            }
            if let stored, await store.needsTaskMigration() { try? await store.saveTask(photoRecord(stored)) }
            taskRecords = await store.taskRecords()
            try await seedQueue()
            ready = true
            refreshQueue()
            #if DEBUG
            if isolated && args.contains("-seed-milestone") && preferences.exports.count == 0 {
                preferences.exports.record(group: UUID(), ids: (0..<9).map { _ in UUID() })
            }
            #endif
            if let pending = awaitedRuleFile {
                awaitedRuleFile = nil
                importRule(pending.url, saveOnOpen: pending.saveOnOpen)
            }
        } catch {
            status = Issue.writeFailed.message
        }
    }

    func updateLimit(_ value: String) {
        convertFormat = nil
        setLimitText(value, remember: true)
    }

    func chooseLimit(_ kb: Int) {
        convertFormat = nil
        limitUnit = .kb
        setLimitText(String(kb), remember: true)
    }

    private func rememberSpecification() {
        guard let specification, let data = try? JSONEncoder().encode(specification) else { return }
        defaults.set(data, forKey: "compression.lastSpecification")
        defaults.set(limitUnit.rawValue, forKey: "compression.lastUnit")
    }

    private func setLimitText(_ value: String, remember: Bool = false) {
        guard !committing else { return }
        if value == limitText {
            if remember { rememberSpecification() }
            return
        }
        if compressing { cancel(keepSelection: true) }
        limitText = value
        results = nil
        photoOriginal = nil
        rejectedPhoto = nil
        if remember {
            if let limit { compressionSettings.rememberLimit(limit) }
            rememberSpecification()
        }
        status = nil
    }

    func clearNotice() {
        status = nil
        shareRequested = false
    }

    func cancel(keepSelection: Bool = false) {
        guard !committing else { return }
        previousAction?.cancel()
        previousAction = nil
        operation = nil
        loading = false
        compressing = false
        batchProgress = nil
        if processingPDF { clearPDF() }
        if !keepSelection, let selection {
            self.selection = nil
            inputs = []
            photoOriginal = nil
            results = nil
            Task { await store.removeStaging(id: selection) }
        }
        status = L.t("status.cancelled")
    }

    private func select(_ load: @escaping (URL) async throws -> [PhotoInput]) {
        pendingQueue = nil
        clearUploadBatch()
        clearPDF()
        if let selection { Task { await store.removeStaging(id: selection) } }
        previousAction?.cancel()
        let id = UUID()
        selection = id
        operation = id
        inputs = []
        excludedInputIDs = []
        taskSources = []
        minimumInputBytes = nil
        rejectedPhoto = nil
        choosingPDFRecipe = false
        photoOriginal = nil
        results = nil
        shareRequested = false
        status = nil
        loading = true
        previousAction = Task {
            do {
                let folder = try await store.staging(id: id)
                let items = try await load(folder)
                guard operation == id, !Task.isCancelled else {
                    await store.removeStaging(id: id)
                    return
                }
                inputs = items.enumerated().sorted { left, right in
                    let leftBytes = left.element.bytes ?? 0
                    let rightBytes = right.element.bytes ?? 0
                    return leftBytes == rightBytes ? left.offset < right.offset : leftBytes > rightBytes
                }.map(\.element)
                if let item = items.first, items.count == 1, let issue = item.issue {
                    inputs = []
                    report(issue)
                    selection = nil
                    await store.removeStaging(id: id)
                } else if items.contains(where: { $0.issue == .diskSpace }) {
                    status = Issue.diskSpace.message
                }
            } catch {
                await store.removeStaging(id: id)
                guard operation == id, !Task.isCancelled else { return }
                selection = nil
                report(error as? Issue ?? .unreadable)
            }
            if operation == id { loading = false }
        }
    }

    func receivePhotos(_ items: [PHPickerResult]) {
        guard !items.isEmpty else { return }
        select { folder in try await PhotoAccess.load(items, folder: folder) }
    }

    func receiveFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard urls.count <= batchCapacity else {
            status = L.t("batch.tooMany")
            return
        }
        select { folder in
            let importTask = Task.detached(priority: .userInitiated) {
                try PhotoStore.stageUploads(urls, in: folder)
            }
            return try await withTaskCancellationHandler {
                try await importTask.value
            } onCancel: {
                importTask.cancel()
            }
        }
    }

    func selectUploadFixture() -> Bool {
        #if DEBUG
        guard isolated, args.contains("-fixture-uploads") else { return false }
        select { folder in
            let worker = Task.detached(priority: .userInitiated) {
                let small = folder.appendingPathComponent("Small.png")
                let large = folder.appendingPathComponent("Large.png")
                let pdf = folder.appendingPathComponent("Form.pdf")
                try FixtureImage.write(to: small, format: .png, width: 32, height: 24)
                try FixtureImage.write(to: large, format: .png, width: 900, height: 700, noise: true)
                try FixturePDF.write(to: pdf, scanned: false)
                return try PhotoStore.stageUploads([small, pdf, large], in: folder)
            }
            return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        }
        return true
        #else
        return false
        #endif
    }

    func preview(_ url: URL, info: ImageInfo, specification: PhotoSpecification) async throws -> PhotoCompressionPreview {
        let worker = Task.detached(priority: .utility) {
            let candidate = try Compressor.candidate(url, info: info, specification: specification)
            return PhotoCompressionPreview(width: candidate.info.width, height: candidate.info.height, bytes: candidate.info.bytes)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }
    }

    func selectFixture(batch: Bool) -> Bool {
        guard isolated, let fixture = Launch.value("-fixture", in: args) else { return false }
        select { folder in
            try await Task.detached(priority: .userInitiated) {
                let isHEIC = fixture == "heic"
                let format: PhotoFormat = isHEIC ? .heic : .png
                let name = isHEIC ? "Portrait.HEIC" : "Upload.png"
                let file = folder.appendingPathComponent(name)
                do {
                    let width = fixture == "tiny" ? 32 : 1_600
                    let height = fixture == "tiny" ? 24 : 1_200
                    try FixtureImage.write(to: file, format: format, width: width, height: height,
                                           noise: fixture == "sample" || fixture == "retry-batch",
                                           transparent: !isHEIC, orientation: isHEIC ? 6 : 1)
                    let input = PhotoInput(name: name, url: file, info: try Compressor.inspect(file), issue: nil)
                    if !batch { return [input] }
                    let second = PhotoInput(name: "Listing.png", url: file, info: input.info, issue: nil)
                    let failed = PhotoInput(name: "Unreadable.png", url: nil, info: nil, issue: .unreadable)
                    return [input, second, failed]
                } catch {
                    throw Issue.unavailable
                }
            }.value
        }
        return true
    }

    func beginCompression() {
        let chosen = chosenInputs
        guard ready, !working, !chosen.isEmpty else { return }
        if chosen.contains(where: \.isPDF) {
            guard let maximumBytes else { report(.invalidLimit); return }
            let hasPhotos = chosen.contains { !$0.isPDF }
            guard !hasPhotos || specification != nil else {
                if let conflict = photoLimitConflict { status = conflict }
                else { report(.invalidRange) }
                return
            }
            processUploads(chosen, photo: specification, pdfMaximumBytes: maximumBytes)
            return
        }
        guard let specification else {
            if let conflict = photoLimitConflict { status = conflict }
            else { report(maximumBytes == nil ? .invalidLimit : .invalidRange) }
            return
        }
        processPhotos(chosen, specification: specification)
    }

    private var hasAdvancedPDF: Bool { Launch.freePeriod && !(isolated && args.contains("-pdf-basic")) }

    func previewPDF(_ url: URL, maximumBytes: Int, policy: PDFPolicy) async throws -> PDFInputInfo {
        try await store.previewPDF(url, maximumBytes: maximumBytes, hasAdvancedAccess: hasAdvancedPDF, policy: policy)
    }

    private func processUploads(_ source: [PhotoInput], photo: PhotoSpecification?, pdfMaximumBytes: Int) {
        let id = UUID()
        let policy = pdfSettings.policy
        let advanced = hasAdvancedPDF
        let pdfLimit = (pdfMaximumBytes + 999) / 1_000
        let photoInputs = source.filter { !$0.isPDF }
        operation = id
        clearNotice()
        compressing = true
        batchProgress = (0, source.count)
        previousAction = Task {
            let (updates, progress) = AsyncStream.makeStream(of: Int.self, bufferingPolicy: .bufferingNewest(1))
            let monitor = Task {
                for await count in updates where operation == id {
                    batchProgress = (count, source.count)
                }
            }
            defer {
                progress.finish()
                monitor.cancel()
                if operation == id {
                    compressing = false
                    batchProgress = nil
                    pdfProgress = nil
                }
            }
            do {
                var batch = UploadBatchResult(id: id, inputs: source)
                if let photo, !photoInputs.isEmpty {
                    batch.photos = try await store.process(photoInputs, limit: Recipe(photo: photo).limitKB,
                                                           id: id, specification: photo) { done, _ in
                        progress.yield(done)
                    }
                }
                for (index, input) in source.filter(\.isPDF).enumerated() {
                    try Task.checkCancellation()
                    progress.yield(photoInputs.count + index + 1)
                    guard let url = input.url else {
                        batch.pdfFailures[input.id] = input.issue ?? .pdfUnreadable
                        continue
                    }
                    do {
                        batch.pdfs[input.id] = try await store.processPDF(url, limit: pdfLimit, id: id,
                                                                         hasAdvancedAccess: advanced, policy: policy,
                                                                         maximumBytes: pdfMaximumBytes)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        batch.pdfFailures[input.id] = (error as? Issue) ?? .writeFailed
                    }
                }
                try Task.checkCancellation()
                guard operation == id else { throw CancellationError() }
                uploadBatch = batch
            } catch {
                await discardUploadBatch(id)
                guard operation == id, !Task.isCancelled else { return }
                report((error as? Issue) ?? .writeFailed)
            }
        }
    }

    func adjustUploadBatch() {
        guard !working else { return }
        clearUploadBatch()
        clearNotice()
    }

    private func clearUploadBatch() {
        guard let id = uploadBatch?.id else { return }
        uploadBatch = nil
        Task { await discardUploadBatch(id) }
    }

    private func discardUploadBatch(_ id: UUID) async {
        await store.discard(id)
        await store.removeStaging(id: id)
    }

    func shareUploadBatch() {
        guard !working, let batch = uploadBatch, batch.successCount > 0 else { return }
        exporting = true
        clearNotice()
        Task {
            defer { exporting = false }
            let stage = UUID()
            do {
                var files: [URL] = []
                if let group = batch.photos {
                    files = try await store.prepareExport(group: group, results: group.results, stage: stage)
                }
                for (position, source) in batch.inputs.enumerated() {
                    if let pdf = batch.pdfs[source.id], pdf.fits {
                        files.append(try await store.preparePDFExport(pdf, name: source.name, position: position, stage: stage))
                    }
                }
                submitShare(ShareRequest(id: stage, items: files, group: batch.photos?.id,
                                         resultIDs: batch.photos?.results.map(\.deliveryIdentity) ?? [],
                                         exportsPDF: batch.pdfs.values.contains(where: \.fits)))
            } catch {
                await store.removeStaging(id: stage)
                report((error as? Issue) ?? .saveFailed)
            }
        }
    }

    var canRetryFailures: Bool {
        guard let results, !taskSources.isEmpty else { return false }
        return !results.failures.isEmpty
    }

    func retryFailures() {
        guard let group = results, let specification = group.specification, !working else { return }
        let failedIDs = Set(group.failures.map(\.id))
        let failed = taskSources.filter { failedIDs.contains($0.id) }
        guard !failed.isEmpty else { return }
        processPhotos(failed, specification: specification, previous: group)
    }

    func compareClarity() {
        guard let input = singleOriginal, let spec = results?.specification, !working else { return }
        discardAlternate()
        processPhotos([input], specification: spec, clarity: true)
    }

    func chooseAlternate() {
        guard !working, let alternateResult else { return }
        self.alternateResult = nil
        exporting = true
        Task {
            defer { exporting = false }
            do {
                try await commitPhoto(alternateResult, replacing: results?.id)
                panel = nil
            } catch {
                await store.discard(alternateResult.id)
                report(error as? Issue ?? .writeFailed)
            }
        }
    }

    func discardAlternate() {
        guard let alternateResult else { return }
        self.alternateResult = nil
        Task { await store.discard(alternateResult.id) }
    }

    private func processPhotos(_ source: [PhotoInput], specification: PhotoSpecification,
                               previous: ResultGroup? = nil, clarity: Bool = false) {
        let id = UUID()
        let representedLimit = Recipe(photo: specification).limitKB
        operation = id
        rejectedPhoto = nil
        status = nil
        shareRequested = false
        compressing = true
        batchProgress = (0, source.count)
        previousAction = Task {
            let (updates, continuation) = AsyncStream.makeStream(of: (Int, Int).self, bufferingPolicy: .bufferingNewest(1))
            let monitor = Task {
                for await value in updates where operation == id { batchProgress = value }
            }
            defer {
                continuation.finish()
                monitor.cancel()
                if operation == id {
                    batchProgress = nil
                    compressing = false
                    committing = false
                }
            }
            do {
                while isolated && Launch.value("-hold-compression-at", in: args) == String(representedLimit) {
                    try await Task.sleep(for: .seconds(60))
                }
                let group = try await store.process(source, limit: representedLimit, id: id, specification: specification,
                                                    retrying: previous, clarity: clarity) { done, total in
                    continuation.yield((done, total))
                }
                guard operation == id, !Task.isCancelled else {
                    await store.discard(id)
                    return
                }
                if clarity {
                    if group.results.isEmpty { status = L.t("upgrade.clearUnavailable") }
                    else { alternateResult = group }
                    return
                }
                if previous == nil { taskSources = source }
                guard !group.results.isEmpty else {
                    if group.isBatch { results = group }
                    else {
                        rejectedPhoto = group.failures.first
                        status = group.failures.first?.issue.message
                    }
                    return
                }
                try await commitPhoto(group, replacing: previous?.id)
                if let packet = pendingQueue, group.failures.isEmpty {
                    IncomingQueue.acknowledge(packet)
                    pendingQueue = nil
                    refreshQueue()
                }
                photoOriginal = source.count == 1 && !group.isBatch ? source.first : nil
                inputs = []
                await persistPreferences()
            } catch {
                await store.discard(id)
                guard operation == id, !Task.isCancelled else { return }
                status = (error as? Issue ?? .writeFailed).message
            }
        }
    }

    func retryBatch() {
        guard let results, results.isBatch else { return }
        if !results.results.isEmpty {
            retryFailures()
            return
        }
        if !taskSources.isEmpty { inputs = taskSources }
        self.results = nil
        clearNotice()
    }

    func resizePhoto(_ dimensions: ImageResize, limitKB: Int?) {
        guard ready, !working else { return }
        let group = results
        guard canResizeSelection || group?.isBatch == false else { return }
        let id = UUID()
        let original = photoOriginal ?? inputs.first
        let limit = limitKB ?? self.limit ?? group?.limitKB ?? Limit.initial
        operation = id
        clearNotice()
        compressing = true
        previousAction = Task {
            do {
                let input: PhotoInput
                if let original { input = original }
                else if let group, let item = group.results.first { input = try await store.reopenInput(item, in: group) }
                else { throw Issue.unreadable }
                let resized = try await store.process([input], limit: limit, id: id,
                                                      resize: dimensions, applyLimit: limitKB != nil)
                guard operation == id, !Task.isCancelled else {
                    await store.discard(id)
                    return
                }
                guard !resized.results.isEmpty else { throw resized.failures.first?.issue ?? Issue.writeFailed }
                try await commitPhoto(resized)
                taskSources = [input]
                self.compressionSettings.rememberPixels(dimensions, usesLimit: limitKB != nil)
                photoOriginal = original
                inputs = []
                if let limitKB {
                    limitUnit = .kb
                    limitText = String(limitKB)
                    rememberSpecification()
                }
                await persistPreferences()
            } catch {
                await store.discard(id)
                guard operation == id, !Task.isCancelled else { return }
                committing = false
                status = (error as? Issue ?? .writeFailed).message
                compressing = false
            }
        }
    }

    private func photoRecord(_ group: ResultGroup) -> TaskRecord {
        let spec = group.specification ?? PhotoSpecification(maximumBytes: group.limitKB * 1_000)
        return TaskRecord(id: group.id, name: group.results.first?.name ?? L.t("upgrade.photos"),
                          date: group.date, recipe: Recipe(photo: spec),
                          measuredBytes: group.results.reduce(0) { $0 + $1.outputBytes }, photos: group)
    }

    private func commitPhoto(_ group: ResultGroup, replacing previous: UUID? = nil) async throws {
        committing = true
        try await store.commit(group)
        latest = group
        if group.hasLimit {
            preferences.lastLimit = group.limitKB
            compressionSettings.rememberLimit(group.limitKB)
        }
        results = group
        do {
            try await store.saveTask(photoRecord(group), replacing: previous)
            taskRecords = await store.taskRecords()
        } catch {
            status = Issue.writeFailed.message
        }
        committing = false
        compressing = false
    }

    var usesSeedPDF: Bool { isolated && args.contains("-seedPDF") }

    func compressPDF(_ url: URL?) {
        guard ready, !working, url != nil || usesSeedPDF else { return }
        guard let limit else { report(.invalidLimit); return }
        let selectedPDF = pdfSettings
        newPhoto()
        pdfSettings = selectedPDF
        let stage = UUID()
        pdfStage = stage
        runPDF(importing: url, stage: stage, limit: limit)
    }

    func editPDFLimit() {
        guard pdfResult?.fits == false, pdfSource != nil, !working else { return }
        pdfResult = nil
        clearNotice()
    }

    func retryPDF() {
        guard editingPDFLimit, !working, let stage = pdfStage else { return }
        guard let limit else { report(.invalidLimit); return }
        runPDF(importing: nil, stage: stage, limit: limit)
    }

    private func runPDF(importing url: URL?, stage: UUID, limit: Int) {
        let id = UUID()
        operation = id
        clearNotice()
        pdfProgress = .reading
        processingPDF = true
        compressing = true
        let currentPDF = PDFSpecification(limitKB: limit, policy: pdfSettings.policy, allowOversize: pdfSettings.allowOversize)
        let advanced = hasAdvancedPDF
        previousAction = Task {
            let (updates, progress) = AsyncStream.makeStream(of: PDFProgress.self, bufferingPolicy: .bufferingNewest(1))
            let monitor = Task {
                for await update in updates where operation == id && processingPDF {
                    pdfProgress = update
                }
            }
            defer {
                progress.finish()
                monitor.cancel()
                if operation == id {
                    processingPDF = false
                    compressing = false
                    pdfProgress = nil
                }
            }
            do {
                let source: URL
                if let pdfSource { source = pdfSource }
                else if let url { source = try await store.stagePDF(url, id: stage) }
                else { source = try await store.seedPDF(id: stage) }
                try Task.checkCancellation()
                guard operation == id else { return }
                pdfSource = source
                if isolated && args.contains("-hold-pdf-after-staging") {
                    try await Task.sleep(for: .seconds(60))
                }
                let result = try await store.processPDF(source, limit: limit, id: stage, hasAdvancedAccess: advanced, policy: currentPDF.policy) {
                    progress.yield($0)
                }
                try Task.checkCancellation()
                guard operation == id else { return }
                pdfResult = result
                let task = TaskRecord(id: id, name: source.lastPathComponent, date: Date(),
                                      recipe: Recipe(pdf: currentPDF), measuredBytes: result.outputBytes,
                                      pdfBytes: result.outputBytes, pdfPages: result.pageCount)
                retainedPDFTask = task
                try await store.saveTask(task)
                taskRecords = await store.taskRecords()
                if result.fits {
                    preferences.lastLimit = limit
                    self.compressionSettings.rememberLimit(limit)
                    await persistPreferences()
                }
            } catch {
                guard operation == id, !Task.isCancelled else {
                    await store.removeStaging(id: stage)
                    return
                }
                let issue = error as? Issue ?? .writeFailed
                if pdfSource == nil || (issue != .diskSpace && issue != .writeFailed) { clearPDF() }
                status = issue.message
            }
        }
    }

    func validatePDF(_ result: PDFCompression) -> Bool {
        do {
            try PDFCompressor.verify(result.url, bytes: result.outputBytes, pages: result.pageCount)
            return true
        } catch {
            report(.writeFailed)
            return false
        }
    }

    func sharePDF(_ result: PDFCompression) {
        guard !working, share == nil else { return }
        clearNotice()
        if validatePDF(result) { submitShare(ShareRequest(id: UUID(), items: [result.url], exportsPDF: result.fits)) }
    }

    func savedPDF() {
        if pdfResult?.fits == true { reportExportSuccess(L.t("pdf.saved")) }
        else { status = L.t("pdf.saved") }
    }

    private func clearPDF() {
        if let pdfStage { Task { await store.removeStaging(id: pdfStage) } }
        retainedPDFTask = nil
        pdfStage = nil
        pdfSource = nil
        pdfResult = nil
        processingPDF = false
        pdfProgress = nil
    }

    func reviewLast() {
        guard let latest, !working else { return }
        clearUploadBatch()
        clearPDF()
        if let selection { Task { await store.removeStaging(id: selection) } }
        selection = nil
        photoOriginal = nil
        discardAlternate()
        inputs = []
        limitUnit = .kb
        limitText = String(latest.limitKB)
        taskSources = []
        if let spec = latest.specification {
            photoSettings = spec
            if let bytes = spec.maximumBytes { limitText = limitUnit.text(bytes) }
        }
        results = latest
        panel = nil
        clearNotice()
    }

    func newPhoto() {
        clearUploadBatch()
        clearPDF()
        if let selection { Task { await store.removeStaging(id: selection) } }
        selection = nil
        inputs = []
        taskSources = []
        minimumInputBytes = nil
        rejectedPhoto = nil
        pendingQueue = nil
        discardAlternate()
        choosingPDFRecipe = false
        milestonePrompt = false
        newResult()
        clearNotice()
    }

    private func newResult() {
        photoOriginal = nil
        results = nil
    }

    func returnToSpecification() {
        choosingPDFRecipe = false
        discardAlternate()
        if !taskSources.isEmpty {
            inputs = taskSources
            newResult()
        }
        panel = .specification
    }

    func imagePair(_ item: CompressionResult, group: ResultGroup) async -> (URL?, URL) {
        (singleOriginal?.url ?? taskSources.first(where: { $0.id == item.id })?.url,
         await store.outputURL(item, group: group))
    }

    func retainCurrentTask() {
        guard !working, let task = currentTask, !task.retained else { return }
        let pdfURL = pdfResult?.url
        exporting = true
        Task {
            defer { exporting = false }
            do {
                try await store.saveTask(task, pdf: pdfURL, retain: true)
                taskRecords = await store.taskRecords()
                status = L.t("upgrade.retained")
            } catch { report(error as? Issue ?? .writeFailed) }
        }
    }

    func removeTask(_ task: TaskRecord) {
        guard !working else { return }
        Task {
            do {
                try await store.deleteTask(task)
                taskRecords = await store.taskRecords()
            } catch { report(.writeFailed) }
        }
    }

    func reexport(_ task: TaskRecord) {
        guard !working else { return }
        let stage = UUID()
        exporting = true
        clearNotice()
        Task {
            defer { exporting = false }
            do {
                let urls = try await store.prepareTaskExport(task, stage: stage)
                let group = task.photos
                submitShare(ShareRequest(id: stage, items: urls.map { $0 as Any },
                                         group: group.map { $0.deliveryID ?? $0.id },
                                         resultIDs: group?.results.map(\.deliveryIdentity) ?? [],
                                         exportsPDF: task.recipe.pdf.map { Limit.fits(task.measuredBytes, kb: $0.limitKB) } ?? false))
            } catch {
                await store.removeStaging(id: stage)
                taskRecords = await store.taskRecords()
                status = L.t("upgrade.cleared")
            }
        }
    }

    func useTask(_ task: TaskRecord) {
        newPhoto()
        apply(task.recipe)
    }

    func report(_ issue: Issue) {
        status = issue.message
        reportedIssue = issue
    }

    func didCopy(_ rule: RulePayload) {
        status = L.f("status.copied", rule.code)
    }

    func export(group: ResultGroup, result: CompressionResult? = nil, toPhotos: Bool, toFiles: Bool = false) {
        guard !exporting, share == nil else { return }
        let items = result.map { [$0] } ?? group.results
        guard !items.isEmpty else { return }
        let stage = UUID()
        let ids = items.map(\.deliveryIdentity)
        exporting = true
        clearNotice()
        Task {
            do {
                let urls = try await store.prepareExport(group: group, results: items, stage: stage)
                if toPhotos {
                    if isolated && args.contains("-deny-album") { throw Issue.permission }
                    if !isolated { try await PhotoAccess.save(urls, archive: archiveEnabled) }
                    albumDenied = false
                    if group.hasLimit {
                        reportExportSuccess(L.t("status.saved"))
                        await recordExportHistory(group.deliveryID ?? group.id, ids: ids)
                    } else {
                        status = L.t("status.saved")
                    }
                    await store.removeStaging(id: stage)
                } else {
                    submitShare(ShareRequest(id: stage, items: urls.map { $0 as Any },
                                             group: group.hasLimit ? (group.deliveryID ?? group.id) : nil,
                                             resultIDs: ids, savesFiles: toFiles))
                }
            } catch {
                if error as? Issue == .permission { albumDenied = true }
                status = (error as? Issue ?? .saveFailed).message
                await store.removeStaging(id: stage)
            }
            exporting = false
        }
    }

    func exportMergedPDF(group: ResultGroup) {
        guard !exporting, share == nil, group.results.count > 1 else { return }
        let items = group.results
        let stage = UUID()
        exporting = true
        clearNotice()
        Task {
            do {
                let urls = try await store.prepareExport(group: group, results: items, stage: stage)
                guard let folder = urls.first?.deletingLastPathComponent() else { throw Issue.writeFailed }
                let name = "Photos-" + Date().formatted(.iso8601.year().month().day()) + ".pdf"
                let pdf = folder.appendingPathComponent(name)
                try ImagesPDF.write(urls, to: pdf)
                submitShare(ShareRequest(id: stage, items: [pdf as Any], group: nil, resultIDs: [], exportsPDF: true))
            } catch {
                status = (error as? Issue ?? .saveFailed).message
                await store.removeStaging(id: stage)
            }
            exporting = false
        }
    }

    func finishShare(_ request: ShareRequest, outcome: ShareOutcome) {
        guard activeShare == request.id else { return }
        activeShare = nil
        exporting = true
        share = nil
        switch outcome {
        case .completed:
            if request.group != nil || request.exportsPDF {
                reportExportSuccess(L.t("share.completed"))
            } else {
                status = L.t("share.completed")
            }
        case .cancelled: status = L.t("status.cancelled")
        case .failed: status = L.t("share.failed")
        }
        Task {
            if outcome == .completed, let group = request.group {
                await recordExportHistory(group, ids: request.resultIDs)
            }
            await store.removeStaging(id: request.id)
            exporting = false
        }
    }

    private func recordExportHistory(_ group: UUID, ids: [UUID]) async {
        let count = preferences.exports.count
        preferences.exports.record(group: group, ids: ids)
        if count < 10 && preferences.exports.count >= 10 && preferences.exports.milestoneAnnounced != true {
            preferences.exports.milestoneAnnounced = true
            milestonePrompt = true
        }
        await persistPreferences()
    }

    private func reportExportSuccess(_ message: String) {
        reportedIssue = nil
        feedback = .exportSucceeded(message)
        guard !isolated, preferences.exports.ratedVersion != version else { return }
        CoreReview.shared.recordExportSuccess()
    }

    func dismissMilestone() {
        preferences.exports.milestoneDismissed = true
        Task { await persistPreferences() }
    }

    private func persistPreferences() async {
        do { try await store.save(preferences: preferences) }
        catch { status = Issue.writeFailed.message }
    }

    func shareMilestoneNow() {
        guard let appStoreURL, let qr = DownloadQR.image(for: appStoreURL),
              let data = CardShareView.render(rule: RulePayload(recipe: sharingRecipe), milestone: true, qr: qr) else {
            report(.writeFailed)
            return
        }
        makeShare(rule: RulePayload(recipe: sharingRecipe), image: data, milestone: true)
    }

    func dismissMilestonePrompt() { milestonePrompt = false }

    func shareRecipe(_ recipe: Recipe) {
        sharingRecipe = recipe
        clearNotice()
        panel = .ruleShare
    }

    func shareApp() {
        guard !exporting, share == nil, let appStoreURL else { return }
        clearNotice()
        submitShare(ShareRequest(id: UUID(), items: [appStoreURL]))
    }

    func makeShare(rule: RulePayload, image: Data? = nil, milestone: Bool = false, textOnly: Bool = false) {
        guard !exporting, share == nil else { return }
        exporting = true
        clearNotice()
        let stage = UUID()
        Task {
            defer { exporting = false }
            do {
                let text = shareText(rule, milestone: milestone)
                var items: [Any] = [text]
                if !textOnly {
                    let data = try image ?? rule.data()
                    let filename = image != nil ? (milestone ? "PhotoKB-Milestone.jpg" : "PhotoKB-Recipe.jpg") : "PhotoKB.kbrule"
                    let url = try await store.writeShare(data, filename: filename, id: stage)
                    items.insert(url, at: 0)
                }
                submitShare(ShareRequest(id: stage, items: items))
            } catch {
                await store.removeStaging(id: stage)
                status = Issue.writeFailed.message
            }
        }
    }

    func shareText(_ rule: RulePayload, milestone: Bool = false) -> String {
        let summary = milestone ? L.t("card.milestoneShare") : rule.specification.summary
        let tags = milestone ? L.t("card.tags") : rule.specification.tags
        return [milestone ? "" : rule.code, summary, tags, appStoreURL?.absoluteString ?? ""]
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func submitShare(_ request: ShareRequest) {
        if isolated {
            if let value = Launch.value("-share-outcome", in: args), let outcome = ShareOutcome(rawValue: value) {
                activeShare = request.id
                finishShare(request, outcome: outcome)
                return
            }
            shareRequested = true
            Task { await store.removeStaging(id: request.id) }
        } else {
            activeShare = request.id
            share = request
        }
    }

    func paste(_ text: String) {
        do {
            ruleDraft = try RulePayload.from(code: text)
            clearNotice()
            panel = .rulePreview
        } catch {
            report(.ruleInvalid)
        }
    }

    func importRule(_ url: URL, saveOnOpen: Bool = false) {
        guard ready else { awaitedRuleFile = (url, saveOnOpen); return }
        Task { await openRuleFile(url, saveOnOpen: saveOnOpen) }
    }

    private func openRuleFile(_ url: URL, saveOnOpen: Bool) async {
        do {
            let rule = try await Task.detached { try RulePayload.read(url) }.value
            ruleDraft = rule
            clearNotice()
            panel = .rulePreview
            if saveOnOpen {
                while let pending = ruleSave { await pending.value }
                registerRule(rule.specification.normalized)
            }
        } catch {
            report(.ruleInvalid)
        }
    }

    func importFixtureRule() {
        guard isolated else { return }
        let stage = UUID()
        Task {
            defer { Task { await store.removeStaging(id: stage) } }
            do {
                let payload = args.contains("-fixture-rule-v2")
                    ? RulePayload(recipe: Recipe(photo: PhotoSpecification(maximumBytes: 320_000,
                                                                            format: .png, mode: .exact, width: 120, height: 90)))
                    : RulePayload(limitKB: 320)
                let file = try await store.writeShare(payload.data(), filename: "Fixture.kbrule", id: stage)
                await openRuleFile(file, saveOnOpen: args.contains("-fixture-rule-open"))
            } catch {
                report(.ruleInvalid)
            }
        }
    }

    func apply(_ limit: Int) {
        apply(Recipe(photo: PhotoSpecification(maximumBytes: limit * 1_000)))
    }

    func apply(_ recipe: Recipe) {
        if let photo = recipe.photo { updateSpecification(photo) }
        else if let pdf = recipe.pdf { configurePDF(pdf) }
        clearNotice()
    }

    func addAndApply(_ payload: RulePayload) {
        let recipe = payload.specification.normalized
        registerRule(recipe) { self.apply(recipe) }
    }

    func hasRule(_ recipe: Recipe) -> Bool {
        rules.contains { $0.specification.normalized == recipe.normalized }
    }

    private func registerRule(_ recipe: Recipe, completion: (() -> Void)? = nil) {
        guard !hasRule(recipe) else {
            completion?()
            return
        }
        let base = recipe.isPDF ? L.t("upgrade.pdfRule") : L.t("upgrade.photoRule")
        var name = base
        var suffix = 2
        while rules.contains(where: { $0.name == name }) {
            name = "\(base) \(suffix)"
            suffix += 1
        }
        let added = CompressionRule(name: name, limitKB: recipe.limitKB, recipe: recipe)
        saveRules(rules + [added], completion: completion)
    }

    func edit(_ rule: CompressionRule? = nil, defaultLimit: Int? = nil, pdf: Bool = false,
              from returnPanel: Panel? = nil, recipe: Recipe? = nil) {
        ruleEditorReturn = returnPanel ?? panel ?? .library
        let initial = recipe ?? (pdf ? Recipe(pdf: pdfSettings) : defaultLimit.map {
            Recipe(photo: PhotoSpecification(maximumBytes: $0 * 1_000))
        } ?? selectedRecipe ?? Recipe(photo: PhotoSpecification()))
        editingRule = rule ?? .init(name: "", limitKB: initial.limitKB, recipe: initial)
        clearNotice()
        panel = .editRule
    }

    func storeRule(_ rule: CompressionRule) {
        let name = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(name.count) else { status = Issue.ruleName.message; return }
        guard rule.specification.valid else { status = Issue.invalidRange.message; return }
        var updated = rules
        var clean = rule
        clean.name = name
        if let index = updated.firstIndex(where: { $0.id == clean.id }) { updated[index] = clean }
        else { updated.append(clean) }
        saveRules(updated) { self.panel = self.ruleEditorReturn }
    }

    func delete(_ rule: CompressionRule) {
        saveRules(rules.filter { $0.id != rule.id })
    }

    private func saveRules(_ updated: [CompressionRule], completion: (() -> Void)? = nil) {
        guard !savingRules else { return }
        savingRules = true
        ruleSave = Task {
            defer {
                savingRules = false
                ruleSave = nil
            }
            do {
                try await store.save(rules: updated)
                rules = updated
                clearNotice()
                completion?()
            } catch {
                status = Issue.writeFailed.message
            }
        }
    }
}
