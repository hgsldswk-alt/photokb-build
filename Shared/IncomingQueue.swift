import Foundation

enum IncomingQueue {
    static let groupIdentifier = "group.com.hgsldswk.photokb"
    static let maximumPending = 10

    struct Manifest: Codable {
        let specification: PhotoSpecification
        let entries: [Entry]
    }

    struct Entry: Codable {
        let name: String
        let filename: String?
        let issue: Issue?
    }

    struct Packet {
        let directory: URL
        let manifest: Manifest
    }

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier)?
            .appendingPathComponent("Incoming", isDirectory: true)
    }

    static func available(in root: URL? = container) -> [Packet] {
        guard let root, let directories = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.creationDateKey],
            options: .skipsHiddenFiles) else { return [] }
        return directories.filter { UUID(uuidString: $0.lastPathComponent) != nil }.compactMap { directory in
            let file = directory.appendingPathComponent("Queue.json")
            guard let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= 64_000,
                  let data = try? Data(contentsOf: file),
                  let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
                  manifest.specification.valid, (1...BatchQueue.paidCapacity).contains(manifest.entries.count),
                  manifest.entries.allSatisfy({ entry in
                      entry.filename.map { filename in
                          (filename as NSString).lastPathComponent == filename &&
                              UUID(uuidString: (filename as NSString).deletingPathExtension) != nil
                      } ?? (entry.issue != nil)
                  }) else { return nil }
            return Packet(directory: directory, manifest: manifest)
        }.sorted {
            let dateA = (try? $0.directory.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let dateB = (try? $1.directory.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return dateA < dateB
        }
    }

    static func enqueue(_ inputs: [PhotoInput], specification: PhotoSpecification, in root: URL? = container) throws {
        guard let root, specification.valid, (1...BatchQueue.paidCapacity).contains(inputs.count),
              inputs.contains(where: { $0.url != nil }) else { throw Issue.queueUnavailable }
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        guard available(in: root).count < maximumPending else { throw Issue.queueUnavailable }
        let id = UUID().uuidString
        let pending = root.appendingPathComponent("." + id, isDirectory: true)
        let committed = root.appendingPathComponent(id, isDirectory: true)
        try files.createDirectory(at: pending, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: pending) }
        let entries = try inputs.map { input in
            try Task.checkCancellation()
            guard let url = input.url else { return Entry(name: input.name, filename: nil, issue: input.issue ?? .unreadable) }
            let file = UUID().uuidString + "." + url.pathExtension
            try files.copyItem(at: url, to: pending.appendingPathComponent(file))
            return Entry(name: input.name, filename: file, issue: nil)
        }
        let manifest = Manifest(specification: specification, entries: entries)
        try JSONEncoder().encode(manifest).write(to: pending.appendingPathComponent("Queue.json"), options: .atomic)
        try Task.checkCancellation()
        try files.moveItem(at: pending, to: committed)
    }

    static func take(_ packet: Packet, into staging: URL) throws -> [PhotoInput] {
        let inputs = try packet.manifest.entries.map { entry in
            try Task.checkCancellation()
            guard let filename = entry.filename else {
                return PhotoInput(name: entry.name, url: nil, info: nil, issue: entry.issue ?? .unreadable)
            }
            return try PhotoStore.stage(packet.directory.appendingPathComponent(filename), in: staging, name: entry.name)
        }
        try Task.checkCancellation()
        return inputs
    }

    static func acknowledge(_ packet: Packet) {
        try? FileManager.default.removeItem(at: packet.directory)
    }
}
