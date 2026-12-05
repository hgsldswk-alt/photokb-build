import SwiftUI
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
            .filter {
                $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) ||
                    $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            }
        let screen = IncomingShareView(providers: providers) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
        let host = UIHostingController(rootView: screen)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

private struct IncomingShareView: View {
    let providers: [NSItemProvider]
    let finish: () -> Void
    @State private var kb = Limit.initial
    @State private var busy = false
    @State private var status: String?
    @State private var exported: ShareRequest?
    @State private var worker: Task<Void, Never>?
    @State private var queued = false
    @State private var staging: URL?

    private var canLoad: Bool { (1...BatchQueue.paidCapacity).contains(providers.count) }
    private var canCompressHere: Bool { providers.count == 1 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Card(highlighted: true, hero: true) {
                        Label(L.t("upgrade.incomingTitle"), systemImage: "photo.stack")
                            .font(.title2.bold())
                        Text(L.f("batch.selected", L.integer(providers.count)))
                        HStack {
                            ForEach(Limit.presets, id: \.self) { value in
                                Button(String(value)) { kb = value }.buttonStyle(kb == value ? ActionStyle.selected : ActionStyle.preset)
                            }
                        }
                        .disabled(busy || queued)
                        Text(L.f("size.kb", L.integer(kb))).font(.headline.monospacedDigit())
                    }
                    if let status { Notice(text: status) }
                    if busy { ProgressView().frame(maxWidth: .infinity) }
                    if !canLoad { Notice(text: L.t(providers.isEmpty ? "issue.unreadable" : "batch.tooMany")) }
                    if !busy && !queued && canLoad {
                        if canCompressHere {
                            Button(L.t("upgrade.quickSave")) { run(queue: false) }.buttonStyle(ActionStyle.primary)
                        }
                        if IncomingQueue.container != nil {
                            Button(L.t("upgrade.queueSave")) { run(queue: true) }
                                .buttonStyle(canCompressHere ? ActionStyle.secondary : ActionStyle.primary)
                        } else if !canCompressHere {
                            Notice(text: Issue.queueUnavailable.message)
                        }
                    }
                }
                .padding(20)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("extension-screen")
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle(L.t("app.name"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.t(queued ? "common.done" : "common.cancel")) {
                        worker?.cancel()
                        finish()
                    }
                }
            }
        }
        .sheet(item: $exported) { request in
            DeliverySheet(request: request) { outcome in
                exported = nil
                if outcome == .completed { finish() }
            }
        }
        .onDisappear {
            worker?.cancel()
            if let staging { try? FileManager.default.removeItem(at: staging) }
        }
    }

    private func run(queue: Bool) {
        guard !busy else { return }
        busy = true
        status = nil
        let specification = PhotoSpecification(maximumBytes: kb * 1_000)
        worker = Task {
            defer { busy = false }
            do {
                let folder = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                if let staging { try? FileManager.default.removeItem(at: staging) }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                staging = folder
                let inputs = try await PhotoProviders.load(providers, folder: folder)
                let task = Task.detached(priority: .userInitiated) {
                    if queue {
                        try IncomingQueue.enqueue(inputs, specification: specification)
                        return nil as URL?
                    }
                    guard let input = inputs.first else { throw Issue.unreadable }
                    guard let url = input.url, let info = input.info else { throw input.issue ?? Issue.unreadable }
                    guard info.bytes <= 16_000_000, info.width <= 4_096, info.height <= 4_096,
                          info.height <= 6_000_000 / info.width else { throw Issue.tooLarge }
                    let copy = try Compressor.candidate(url, info: info, specification: specification)
                    let destination = folder.appendingPathComponent("PhotoKB.jpg")
                    try copy.data.write(to: destination, options: .atomic)
                    guard specification.accepts(try Compressor.inspect(destination), input: info) else { throw Issue.writeFailed }
                    return destination
                }
                let output = try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: { task.cancel() }
                try Task.checkCancellation()
                if let output { exported = ShareRequest(id: UUID(), items: [output], savesFiles: true) }
                else {
                    queued = true
                    status = L.t("upgrade.queueReady")
                }
            } catch is CancellationError {
                return
            } catch {
                status = (error as? PhotoRejection)?.issue.message ?? (error as? Issue ?? .writeFailed).message
            }
        }
    }
}
