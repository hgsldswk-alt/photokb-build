import SwiftUI
import UIKit

struct ShareCardView: View {
    let rule: RulePayload
    let milestone: Bool
    let qr: CGImage?
    let export: Bool
    var expectsQR = false

    private var recipe: Recipe { rule.specification }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Image(systemName: milestone ? "checkmark.seal.fill" : (recipe.isPDF ? "doc.text.fill" : "photo.on.rectangle.angled"))
                    .font(.system(size: 28, weight: .semibold))
                    .frame(width: 52, height: 52)
                    .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
                Spacer()
                Text(L.t("app.name")).font(.caption.bold())
            }
            VStack(alignment: .leading, spacing: 8) {
                if milestone {
                    Text("10").font(.system(size: 69, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(L.t("card.milestone")).font(.headline)
                } else {
                    Text(L.t(recipe.isPDF ? "upgrade.pdfRule" : "upgrade.photoRule")).font(.title2.bold())
                    Text(recipe.summary).font(.subheadline.monospacedDigit())
                    Text(rule.code).font(.system(size: export ? 13 : 12, weight: .semibold, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.black.opacity(0.17), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            Spacer(minLength: 2)
            Rectangle().fill(.white.opacity(0.35)).frame(height: 1)
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(milestone ? L.t("card.tags") : recipe.tags)
                        .font(.caption.bold()).fixedSize(horizontal: false, vertical: true)
                    Text(L.t("card.downloadQR")).font(.caption2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                qrArea
            }
        }
        .padding(export ? 27 : 19)
        .frame(maxWidth: export ? 360 : 300)
        .frame(minHeight: export ? 450 : 320)
        .foregroundStyle(.white)
        .background {
            RoundedRectangle(cornerRadius: export ? 0 : 20)
                .fill(LinearGradient(colors: [Theme.blue, Color(red: 0.09, green: 0.19, blue: 0.50)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay {
            RoundedRectangle(cornerRadius: export ? 0 : 20)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.55), Theme.blue],
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2)
                .allowsHitTesting(false)
        }
    }

    private var qrArea: some View {
        Group {
            if let qr {
                Image(qr, scale: 1, label: Text(L.t("card.downloadQR")))
                    .interpolation(.none).resizable().scaledToFit().padding(9)
                    .background(.white, in: RoundedRectangle(cornerRadius: 5))
            } else {
                VStack(spacing: 3) {
                    Image(systemName: "qrcode").font(.title2).accessibilityHidden(true)
                    Text(L.t("card.qrPlaceholder")).font(.caption2).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 5))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(expectsQR ? "card.qrLoading" : "card.qrPlaceholder")
            }
        }
        .frame(width: export ? 110 : 84, height: export ? 110 : 84)
    }
}

struct CardShareView: View {
    @ObservedObject var model: PhotoModel
    let milestone: Bool
    @State private var qr: CGImage?

    var body: some View {
        let rule = RulePayload(recipe: model.sharingRecipe)
        PageHeading(title: milestone ? "card.milestone" : "card.title")
        ShareCardView(rule: rule, milestone: milestone, qr: qr, export: false, expectsQR: model.appStoreURL != nil)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("card.preview")
            .task(id: model.appStoreURL) {
                if let url = model.appStoreURL {
                    qr = await Task.detached { DownloadQR.image(for: url) }.value
                }
            }
        Button(L.t(milestone ? "card.shareMilestone" : "card.share")) {
            guard let qr, let image = Self.render(rule: rule, milestone: milestone, qr: qr) else {
                model.report(.writeFailed)
                return
            }
            model.makeShare(rule: rule, image: image, milestone: milestone)
        }
        .buttonStyle(ActionStyle.primary)
        .accessibilityIdentifier("card.share")
        .disabled(qr == nil || model.working)
        if !milestone {
            ActionPair {
                Button(L.t("card.copy")) {
                    UIPasteboard.general.string = rule.code
                    model.didCopy(rule)
                }
                .buttonStyle(ActionStyle.quiet)
                .accessibilityIdentifier("card.copy")
            } second: {
                Button(L.t("card.file")) { model.makeShare(rule: rule) }
                    .buttonStyle(ActionStyle.quiet)
                    .accessibilityIdentifier("card.file")
            }
            ActionPair {
                Button(L.t("upgrade.copyCaption")) {
                    UIPasteboard.general.string = model.shareText(rule)
                    model.reportCaptionCopied()
                }
                .buttonStyle(ActionStyle.quiet)
                .accessibilityIdentifier("card.copyCaption")
            } second: {
                Button(L.t("upgrade.sendCode")) { model.makeShare(rule: rule, textOnly: true) }
                    .buttonStyle(ActionStyle.quiet)
                    .accessibilityIdentifier("card.sendCode")
            }
        }
    }

    @MainActor static func render(rule: RulePayload, milestone: Bool, qr: CGImage) -> Data? {
        let card = ShareCardView(rule: rule, milestone: milestone, qr: qr, export: true)
            .environment(\.dynamicTypeSize, .large)
            .frame(width: 360, height: 450)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.uiImage, let pixels = image.cgImage,
              pixels.width == 1_080, pixels.height == 1_350 else { return nil }
        return image.jpegData(compressionQuality: 0.95)
    }
}
