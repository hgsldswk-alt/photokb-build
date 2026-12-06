import SwiftUI

struct PDFResultView: View {
    private enum ExportAction { case save, share }

    let result: PDFCompression
    @ObservedObject var model: PhotoModel
    @Binding var showExportWarning: Bool
    let save: () -> Void
    let retry: () -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var size = 52.0
    @State private var pendingExport = ExportAction.save
    private var canDeliver: Bool { result.fits || model.pdfSettings.allowOversize }
    private var before: String { L.f("size.kb", L.kb(result.inputBytes)) }
    private var after: String { L.f("size.kb", L.kb(result.outputBytes)) }

    var body: some View {
        PageHeading(title: "pdf.title")
        Card(highlighted: true) {
            HStack(alignment: .top) {
                Text(result.fits ? L.f("result.pass", L.integer(result.limitKB))
                     : L.t("pdf.overLimit"))
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(result.fits ? Theme.teal : Theme.amber)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 9)
                    .background(result.fits ? Theme.tealSoft : Theme.amberSoft, in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityIdentifier(result.fits ? "pdf.pass" : "pdf.best")
                Spacer(minLength: 6)
                Image(systemName: "doc.text.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Theme.teal)
                    .frame(width: 42, height: 42)
                    .background(Theme.tealSoft, in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(before)
                    Image(systemName: "arrow.down")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.muted)
                Text(after)
                    .font(.system(size: size, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.blue)
                    .lineLimit(1)
                    .minimumScaleFactor(0.45)
            }
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(L.f("pdf.beforeAfter", before, after)))
            .accessibilityIdentifier("pdf.comparison")
            Divider()
            Fact(label: "pdf.pages", value: L.integer(result.pageCount))
                .accessibilityIdentifier("pdf.pages")
            if !result.fits {
                Fact(label: "home.limit", value: L.f("size.kb", L.integer(result.limitKB)))
                Text(L.f("result.bytes", L.integer(result.outputBytes)))
                    .font(.footnote).accessibilityIdentifier("pdf.measuredBytes")
                Text(L.f("pdf.excessBytes", L.integer(result.excessBytes)))
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.amber)
                    .accessibilityIdentifier("pdf.excessBytes")
            }
            if result.rasterized {
                Text(L.t("pdf.rasterized")).font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        VStack(spacing: 8) {
            if !result.fits {
                Button(L.t("batch.retry"), action: retry)
                    .buttonStyle(ActionStyle.primary)
                    .accessibilityIdentifier("pdf.retry")
            }
            if canDeliver {
                exportActions
            }
            pdfFollowup
        }
        .disabled(model.working)
        .alert(L.t("pdf.overLimit"), isPresented: $showExportWarning) {
            Button(L.t("common.cancel"), role: .cancel) {}
            Button(L.t("pdf.exportAnyway")) { performExport(pendingExport) }
        } message: {
            Text(L.f("pdf.exportWarning", L.integer(result.outputBytes), L.integer(result.excessBytes)))
        }
    }

    private var exportActions: some View {
        ActionPair {
            Button { requestExport(.save) } label: { Label(L.t("pdf.save"), systemImage: "folder") }
                .buttonStyle(result.fits ? ActionStyle.primary : ActionStyle.secondary)
                .accessibilityIdentifier("pdf.save")
        } second: {
            Button { requestExport(.share) } label: { Label(L.t("pdf.share"), systemImage: "square.and.arrow.up") }
                .buttonStyle(ActionStyle.secondary)
                .accessibilityIdentifier("pdf.share")
        }
    }

    @ViewBuilder private var pdfFollowup: some View {
        if canDeliver && model.currentTask?.retained == false {
            Button(L.t("upgrade.retain")) { model.retainCurrentTask() }
                .buttonStyle(ActionStyle.quiet).accessibilityIdentifier("result.retain")
        }
        Button(L.t("card.title")) {
            model.shareRecipe(Recipe(pdf: PDFSpecification(limitKB: result.limitKB, policy: model.pdfSettings.policy,
                                                           allowOversize: model.pdfSettings.allowOversize)))
        }
        .buttonStyle(ActionStyle.quiet).accessibilityIdentifier("pdf.shareRule")
    }

    private func requestExport(_ action: ExportAction) {
        guard canDeliver else { return }
        if result.fits {
            performExport(action)
        } else {
            pendingExport = action
            showExportWarning = true
        }
    }

    private func performExport(_ action: ExportAction) {
        switch action {
        case .save:
            if model.validatePDF(result) { save() }
        case .share: model.sharePDF(result)
        }
    }
}
