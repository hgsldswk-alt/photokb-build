import SwiftUI

struct UploadBatchResult {
    let id: UUID
    let inputs: [PhotoInput]
    var photos: ResultGroup?
    var pdfs: [UUID: PDFCompression] = [:]
    var pdfFailures: [UUID: Issue] = [:]

    var successCount: Int { (photos?.results.count ?? 0) + pdfs.values.filter(\.fits).count }
}

struct UploadBatchView: View {
    let batch: UploadBatchResult
    @ObservedObject var model: PhotoModel
    let adjust: () -> Void

    var body: some View {
        PageHeading(title: "selection.completed")
        Card(highlighted: true, hero: true) {
            Text(L.f("selection.outcome", L.integer(batch.successCount), L.integer(batch.inputs.count)))
                .font(.title2.bold())
                .accessibilityIdentifier("uploads.summary")
            if batch.successCount > 0 {
                Button { model.shareUploadBatch() } label: {
                    Label(L.t("selection.share"), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(ActionStyle.primary)
                .accessibilityIdentifier("uploads.share")
            }
            if batch.successCount < batch.inputs.count {
                Button(action: adjust) {
                    Label(L.t("batch.retry"), systemImage: "slider.horizontal.3")
                }.buttonStyle(ActionStyle.secondary)
                    .accessibilityIdentifier("uploads.adjust")
            }
        }
        .disabled(model.working)
        ForEach(batch.inputs) { input in
            Card {
                Label(input.name, systemImage: input.isPDF ? "doc.text" : "photo")
                    .font(.subheadline.bold())
                if let pdf = batch.pdfs[input.id] {
                    Text(L.f("pdf.beforeAfter", L.uploadSize(pdf.inputBytes), L.uploadSize(pdf.outputBytes))
                         + " · " + L.f("pdf.pagesCount", L.integer(pdf.pageCount)))
                        .font(.footnote)
                        .accessibilityIdentifier("uploads.result." + input.name)
                    if !pdf.fits {
                        Text(L.t("pdf.overLimit") + " · " + L.f("pdf.excessBytes", L.integer(pdf.excessBytes)))
                            .font(.footnote).foregroundStyle(Theme.amber)
                    }
                    if pdf.rasterized { Text(L.t("pdf.rasterized")).font(.caption).foregroundStyle(Theme.muted) }
                } else if let photo = batch.photos?.results.first(where: { $0.id == input.id }) {
                    Text([L.uploadSize(photo.outputBytes),
                          L.f("result.pixels", L.integer(photo.width), L.integer(photo.height)),
                          (photo.format ?? .jpeg).rawValue].joined(separator: " · "))
                        .font(.footnote)
                        .accessibilityIdentifier("uploads.result." + input.name)
                } else if let issue = batch.pdfFailures[input.id] ?? batch.photos?.failures.first(where: { $0.id == input.id })?.issue {
                    Label(issue.message, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(Theme.amber)
                }
            }
        }
    }
}

private struct EstimateRequest: Hashable {
    let ids: [UUID]
    let photo: PhotoSpecification?
    let maximumBytes: Int?
    let pdfPolicy: PDFPolicy
}

private struct UploadEstimate {
    var details: String?
    var issue: String?
}

struct UploadSelectionRows: View {
    @ObservedObject var model: PhotoModel
    @State private var estimates: [UUID: UploadEstimate] = [:]
    @State private var loadedRequest: EstimateRequest?

    var body: some View {
        let inputs = model.visibleInputs
        let request = EstimateRequest(ids: inputs.map(\.id), photo: model.specification,
                                      maximumBytes: model.maximumBytes, pdfPolicy: model.pdfSettings.policy)
        VStack(spacing: 8) {
            ForEach(inputs) { input in
                row(input, estimate: request == loadedRequest ? estimates[input.id] : nil)
            }
        }
        .task(id: request) {
            guard !Task.isCancelled else { return }
            estimates = [:]
            loadedRequest = request
            do {
                try await Task.sleep(for: .milliseconds(350))
                for input in inputs.filter({ !$0.isPDF }) + inputs.filter(\.isPDF) {
                    try Task.checkCancellation()
                    guard let url = input.url else { continue }
                    let result = await estimate(input, url: url, request: request)
                    try Task.checkCancellation()
                    estimates[input.id] = result
                }
            } catch {
            }
        }
    }

    private func row(_ input: PhotoInput, estimate: UploadEstimate?) -> some View {
        let multiple = model.inputs.count > 1
        return Card {
            if multiple {
                let selected = !model.excludedInputIDs.contains(input.id)
                Button {
                    model.toggleInput(input.id)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: input.isPDF ? "doc.text" : "photo")
                            .foregroundStyle(input.isPDF ? Theme.teal : Theme.blue)
                            .frame(width: 38, height: 38)
                            .background(input.isPDF ? Theme.tealSoft : Theme.soft, in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityHidden(true)
                        Text(input.name).font(.subheadline.bold())
                        Spacer(minLength: 4)
                        Image(systemName: selected ? "checkmark.square.fill" : "square")
                            .foregroundStyle(Theme.blue).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("selection.item." + input.name)
            }
            if let original = originalDetails(input) {
                Text(L.t("result.original") + " · " + original)
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("selection.original." + input.name)
            }
            if let issue = input.issue {
                Text(issue.message).font(.caption).foregroundStyle(Theme.amber)
            } else {
                let canEstimate = input.isPDF ? model.maximumBytes != nil : model.specification != nil
                let details = estimate?.details
                Text(details ?? L.t(canEstimate && estimate == nil ? "home.estimating" : "home.estimateUnavailable"))
                    .font(.footnote).monospacedDigit()
                    .accessibilityIdentifier(multiple ? "selection.estimate." + input.name :
                                             (details == nil ? "home.estimateStatus" : "home.estimate"))
                if let issue = estimate?.issue {
                    Text(issue).font(.caption).foregroundStyle(Theme.amber)
                }
            }
        }
    }

    private func originalDetails(_ input: PhotoInput) -> String? {
        if let info = input.info {
            return L.uploadSize(info.bytes) + " · " + L.f("result.pixels", L.integer(info.width), L.integer(info.height))
        }
        if let pdf = input.pdf {
            return L.uploadSize(pdf.bytes) + " · " + L.f("pdf.pagesCount", L.integer(pdf.pages))
        }
        return nil
    }

    private func estimate(_ input: PhotoInput, url: URL, request: EstimateRequest) async -> UploadEstimate? {
        do {
            if input.isPDF, let maximumBytes = request.maximumBytes {
                let output = try await model.previewPDF(url, maximumBytes: maximumBytes, policy: request.pdfPolicy)
                let pages = L.f("pdf.pagesCount", L.integer(output.pages))
                return UploadEstimate(details: L.f("home.estimate", pages, L.uploadSize(output.bytes)),
                                      issue: output.bytes > maximumBytes ? L.t("pdf.overLimit") : nil)
            }
            if let info = input.info, let spec = request.photo {
                let output = try await model.preview(url, info: info, specification: spec)
                return UploadEstimate(details: photoEstimate(width: output.width, height: output.height, bytes: output.bytes))
            }
        } catch let rejection as PhotoRejection {
            let measured = rejection.measured.map { photoEstimate(width: $0.width, height: $0.height, bytes: $0.bytes) }
            return UploadEstimate(details: measured, issue: rejection.issue.message)
        } catch {
            return UploadEstimate(issue: (error as? Issue)?.message)
        }
        return nil
    }

    private func photoEstimate(width: Int, height: Int, bytes: Int) -> String {
        L.f("home.estimate", L.f("result.pixels", L.integer(width), L.integer(height)), L.uploadSize(bytes))
    }
}
