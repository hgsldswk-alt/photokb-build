import Foundation
import SwiftUI

struct CompressionSettings {
    private static let limitKey = "compression.lastLimitKB"
    static let testSuite = "PhotoKB-UITests-Compression"

    @AppStorage private var savedLimit: Int?
    @AppStorage private var pixelWidth: Int
    @AppStorage private var pixelHeight: Int
    @AppStorage private var lockRatio: Bool
    @AppStorage var pixelUsesLimit: Bool?

    init(defaults: UserDefaults = .standard) {
        _savedLimit = AppStorage(Self.limitKey, store: defaults)
        _pixelWidth = AppStorage(wrappedValue: 600, "compression.pixelWidth", store: defaults)
        _pixelHeight = AppStorage(wrappedValue: 600, "compression.pixelHeight", store: defaults)
        _lockRatio = AppStorage(wrappedValue: false, "compression.pixelLockRatio", store: defaults)
        _pixelUsesLimit = AppStorage("compression.pixelUsesLimit", store: defaults)
    }

    func lastLimit(legacy: @autoclosure () -> Int = Limit.initial) -> Int {
        if let savedLimit, Limit.range.contains(savedLimit) { return savedLimit }
        let previous = legacy()
        return Limit.range.contains(previous) ? previous : Limit.initial
    }

    func rememberLimit(_ limit: Int) {
        guard Limit.range.contains(limit) else { return }
        savedLimit = limit
    }

    var pixelResize: ImageResize? {
        try? ImageResize(width: pixelWidth, height: pixelHeight, lockRatio: lockRatio)
    }

    func rememberPixels(_ size: ImageResize, usesLimit: Bool) {
        pixelWidth = size.width
        pixelHeight = size.height
        lockRatio = size.lockRatio
        pixelUsesLimit = usesLimit
    }
}
