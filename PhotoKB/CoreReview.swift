import SwiftUI

@MainActor
final class CoreReview: ObservableObject {
    static let shared = CoreReview()

    @Published private var progress = CoreReviewProgress()
    private let defaults = UserDefaults.standard
    private let versionKey = "review.automaticVersion"
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    private let requestsSuppressed = CoreReviewProgress.requestsSuppressed(in: ProcessInfo.processInfo.arguments)

    var pending: Bool { progress.isEligible }

    func recordExportSuccess() {
        guard !requestsSuppressed, defaults.string(forKey: versionKey) != version else { return }
        progress.recordExportSuccess()
    }

    func attempt(_ request: () -> Void) {
        guard !requestsSuppressed,
              progress.consumeIfReady(isIdle: UIApplication.shared.applicationState == .active,
                                      version: version, lastRequestedVersion: defaults.string(forKey: versionKey))
        else { return }
        defaults.set(version, forKey: versionKey)
        request()
    }
}

@MainActor
private struct CoreReviewModifier: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var review = CoreReview.shared
    let eligible: Bool
    let request: () -> Void

    private var ready: Bool { eligible && phase == .active && review.pending }

    func body(content: Content) -> some View {
        content.task(id: ready) {
            guard ready else { return }
            do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
            guard !Task.isCancelled, ready else { return }
            review.attempt(request)
        }
    }
}

extension View {
    @MainActor
    func reviewAfterCoreAction(when eligible: Bool, _ request: @escaping () -> Void) -> some View {
        modifier(CoreReviewModifier(eligible: eligible, request: request))
    }
}
