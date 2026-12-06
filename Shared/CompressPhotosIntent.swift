import AppIntents
import Foundation
import UniformTypeIdentifiers

struct CompressPhotosIntent: AppIntent {
    static var title: LocalizedStringResource = "压缩到指定 KB"
    static var description = IntentDescription("将最多 10 张图片压缩成指定大小内的 JPEG 文件。")
    static var openAppWhenRun: Bool { false }

    @Parameter(title: "图片文件", supportedTypeIdentifiers: ["public.image"])
    var images: [IntentFile]

    @Parameter(title: "目标大小（KB）", description: "留空时使用 App 上次设置的目标大小。")
    var targetKB: Int?

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        guard !images.isEmpty else { throw ShortcutInputError(message: L.t("shortcut.noImages")) }
        guard images.count <= (Launch.freePeriod ? 10 : 1) else {
            throw ShortcutInputError(message: L.t("batch.tooMany"))
        }
        let limit = targetKB ?? CompressionSettings().lastLimit(legacy: PhotoStore.legacyLimit())
        guard Limit.range.contains(limit) else { throw Issue.invalidLimit }

        var outputs: [IntentFile] = []
        do {
            for (index, image) in images.enumerated() {
                try Task.checkCancellation()
                let output = try autoreleasepool { try self.compress(image, index: index, limit: limit) }
                outputs.append(output)
            }
            try Task.checkCancellation()
            return .result(value: outputs)
        } catch {
            for output in outputs {
                if let url = output.fileURL { try? FileManager.default.removeItem(at: url) }
            }
            throw error
        }
    }

    private func compress(_ file: IntentFile, index: Int, limit: Int) throws -> IntentFile {
        let temporary = URL.temporaryDirectory
        let original = file.fileURL
        let input = original ?? temporary.appendingPathComponent(UUID().uuidString)
        let scoped = original != nil && input.startAccessingSecurityScopedResource()
        defer {
            if scoped { input.stopAccessingSecurityScopedResource() }
            if original == nil { try? FileManager.default.removeItem(at: input) }
        }
        if original == nil {
            let data = file.data
            guard data.count <= Compressor.inputByteBudget else { throw Issue.tooLarge }
            try data.write(to: input, options: .atomic)
        }
        let jpeg = try Compressor.compress(input, info: Compressor.inspect(input), limitKB: limit)
        guard Limit.fits(jpeg.data.count, kb: limit) else { throw Issue.writeFailed }
        try Task.checkCancellation()
        let output = temporary.appendingPathComponent("PhotoKB-\(UUID().uuidString).jpg")
        try jpeg.data.write(to: output, options: .atomic)
        var result = IntentFile(fileURL: output, filename: "JPEG-\(index + 1).jpg", type: .jpeg)
        result.removedOnCompletion = true
        return result
    }
}

private struct ShortcutInputError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
