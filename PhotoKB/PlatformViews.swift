import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SystemPDFPicker: UIViewControllerRepresentable {
    enum Mode {
        case read
        case export(URL)
    }

    let mode: Mode
    let receive: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(receive: receive) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller: UIDocumentPickerViewController
        switch mode {
        case .read:
            controller = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf], asCopy: true)
            controller.allowsMultipleSelection = false
        case .export(let url):
            controller = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        }
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let receive: (URL?) -> Void

        init(receive: @escaping (URL?) -> Void) { self.receive = receive }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            receive(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            receive(nil)
        }
    }
}

struct SystemPhotoPicker: UIViewControllerRepresentable {
    let limit: Int
    let receive: ([PHPickerResult]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(receive: receive) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.preferredAssetRepresentationMode = .current
        config.selectionLimit = limit
        let controller = PHPickerViewController(configuration: config)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let receive: ([PHPickerResult]) -> Void

        init(receive: @escaping ([PHPickerResult]) -> Void) { self.receive = receive }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            receive(results)
        }
    }
}

enum PhotoAccess {
    static let albumTitle = "PhotoKB"
    private static let albumIdentifier = "archive.albumIdentifier"

    static func load(_ results: [PHPickerResult], folder: URL) async throws -> [PhotoInput] {
        try await PhotoProviders.load(results.map(\.itemProvider), folder: folder)
    }

    static func album() -> PHAssetCollection? {
        if let id = UserDefaults.standard.string(forKey: albumIdentifier),
           let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject {
            return collection
        }
        return nil
    }

    static func save(_ urls: [URL], archive: Bool = false) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: archive ? .readWrite : .addOnly)
        guard status == .authorized || (!archive && status == .limited) else { throw Issue.permission }
        do {
            let existing = archive ? album() : nil
            let albumReference = AlbumReference()
            try await PHPhotoLibrary.shared().performChanges {
                let collection: PHAssetCollectionChangeRequest?
                if let existing { collection = PHAssetCollectionChangeRequest(for: existing) }
                else if archive {
                    let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumTitle)
                    albumReference.id = request.placeholderForCreatedAssetCollection.localIdentifier
                    collection = request
                } else { collection = nil }

                let placeholders = urls.compactMap { url in
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, fileURL: url, options: nil)
                    return request.placeholderForCreatedAsset
                }
                collection?.addAssets(placeholders as NSArray)
            }
            if let id = albumReference.id { UserDefaults.standard.set(id, forKey: albumIdentifier) }
        } catch {
            throw Issue.saveFailed
        }
    }

    private final class AlbumReference: @unchecked Sendable {
        var id: String?
    }

}

struct ShareRequest: Identifiable {
    let id: UUID
    let items: [Any]
    var group: UUID?
    var resultIDs: [UUID] = []
    var exportsPDF = false
    var savesFiles = false
}

enum ShareOutcome: String {
    case completed, cancelled, failed

    init(completed: Bool, failure: Error?) {
        self = failure != nil ? .failed : completed ? .completed : .cancelled
    }
}

struct SystemShare: UIViewControllerRepresentable {
    let request: ShareRequest
    let finished: (ShareOutcome) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: request.items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, failure in
            let outcome = ShareOutcome(completed: completed, failure: failure)
            Task { @MainActor in finished(outcome) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct DeliverySheet: View {
    let request: ShareRequest
    let finished: (ShareOutcome) -> Void

    var body: some View {
        if request.savesFiles {
            FileDeliveryPicker(urls: request.items.compactMap { $0 as? URL }, finished: finished)
        } else {
            SystemShare(request: request, finished: finished)
                .presentationDetents([.medium, .large])
        }
    }
}

private struct FileDeliveryPicker: UIViewControllerRepresentable {
    let urls: [URL]
    let finished: (ShareOutcome) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finished) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finished: (ShareOutcome) -> Void

        init(_ finished: @escaping (ShareOutcome) -> Void) { self.finished = finished }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finished(urls.isEmpty ? .cancelled : .completed)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finished(.cancelled) }
    }
}
