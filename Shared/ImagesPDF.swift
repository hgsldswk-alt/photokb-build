import UIKit

enum ImagesPDF {
    @discardableResult
    static func write(_ images: [URL], to url: URL) throws -> Int {
        var pages = 0
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        try renderer.writePDF(to: url) { context in
            for source in images {
                guard let image = UIImage(contentsOfFile: source.path), image.size.width > 0, image.size.height > 0 else { continue }
                let bounds = CGRect(origin: .zero, size: image.size)
                context.beginPage(withBounds: bounds, pageInfo: [:])
                image.draw(in: bounds)
                pages += 1
            }
        }
        guard pages > 0 else {
            try? FileManager.default.removeItem(at: url)
            throw Issue.unreadable
        }
        return pages
    }
}
