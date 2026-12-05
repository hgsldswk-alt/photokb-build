import Foundation
import UniformTypeIdentifiers

enum PhotoProviders {
    static func load(_ providers: [NSItemProvider], folder: URL) async throws -> [PhotoInput] {
        var inputs: [PhotoInput] = []
        for (index, provider) in providers.enumerated() {
            try Task.checkCancellation()
            let name = provider.suggestedName ?? L.f("photo.number", L.integer(index + 1))
            guard let identifier = provider.registeredTypeIdentifiers.first(where: {
                candidate in PhotoFormat.identify(candidate) != nil
            }) ?? provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true })
                ?? (provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) ? UTType.fileURL.identifier : nil) else {
                inputs.append(PhotoInput(name: name, url: nil, info: nil, issue: .unsupported))
                continue
            }
            do {
                let item = try await withThrowingTaskGroup(of: PhotoInput.self) { group in
                    group.addTask { try await transfer(provider, identifier: identifier, folder: folder, name: name) }
                    group.addTask {
                        try await Task.sleep(for: .seconds(20))
                        throw Issue.cloud
                    }
                    defer { group.cancelAll() }
                    guard let item = try await group.next() else { throw Issue.unreadable }
                    return item
                }
                inputs.append(item)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                inputs.append(PhotoInput(name: name, url: nil, info: nil, issue: error as? Issue ?? .unreadable))
            }
        }
        return inputs
    }

    private static func transfer(_ provider: NSItemProvider, identifier: String,
                                 folder: URL, name: String) async throws -> PhotoInput {
        let stream = AsyncThrowingStream<PhotoInput, Error> { continuation in
            let copy = Progress(totalUnitCount: 1)
            let receive: @Sendable (URL?) -> Void = { url in
                guard let url, url.isFileURL else {
                    continuation.finish(throwing: Issue.cloud)
                    return
                }
                do {
                    let input = try PhotoStore.stage(url, in: folder, name: name) {
                        if copy.isCancelled { throw CancellationError() }
                    }
                    if case .terminated = continuation.yield(input), let file = input.url {
                        try? FileManager.default.removeItem(at: file)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            let progress: Progress?
            if identifier == UTType.fileURL.identifier {
                provider.loadItem(forTypeIdentifier: identifier, options: nil) { item, _ in
                    if let url = item as? URL { receive(url) }
                    else if let data = item as? Data { receive(URL(dataRepresentation: data, relativeTo: nil)) }
                    else { receive(nil) }
                }
                progress = nil
            } else {
                progress = provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, _ in receive(url) }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination {
                    copy.cancel()
                    progress?.cancel()
                }
            }
        }
        for try await input in stream { return input }
        try Task.checkCancellation()
        throw Issue.unreadable
    }

}
