struct CoreReviewProgress {
    private(set) var isEligible = false

    static func requestsSuppressed(in arguments: [String]) -> Bool {
        arguments.contains(where: ["-demo", "-ui-testing", "-uitest"].contains)
    }

    mutating func recordExportSuccess() {
        isEligible = true
    }

    mutating func consumeIfReady(isIdle: Bool, version: String, lastRequestedVersion: String?) -> Bool {
        guard isEligible, isIdle, lastRequestedVersion != version else { return false }
        isEligible = false
        return true
    }
}
