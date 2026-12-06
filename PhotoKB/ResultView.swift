import SwiftUI

struct ResultView: View {
    let group: ResultGroup
    @ObservedObject var model: PhotoModel
    @Binding var showPixels: Bool
    let retryBatch: () -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var size = 51.0

    var body: some View {
        if group.isBatch {
            batch
        } else if let item = group.results.first {
            PageHeading(title: "result.title", subtitle: "result.subtitle")
            Card(highlighted: true) {
                if group.hasLimit { achieved }
                else { Text(L.t("pixel.noLimit")).font(.footnote).foregroundStyle(Theme.muted).accessibilityIdentifier("result.noLimit") }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        sizeText(item)
                        Text(L.t("unit.kb")).font(.headline)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        sizeText(item)
                        Text(L.t("unit.kb")).font(.headline)
                    }
                }
                .foregroundStyle(Theme.blue)
                Text(L.f("result.bytes", L.integer(item.outputBytes)))
                    .font(.caption).foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("result.bytes")
                Divider().padding(.vertical, 4)
                Fact(label: "result.original", value: L.f("result.input", item.input.format.rawValue, L.kb(item.input.bytes)))
                Fact(label: "result.copy", value: outputDetails(item))
                    .accessibilityIdentifier("result.outputDetails")
                if item.byteGrowth > 0 { growthNotice(item) }
            }
            actions(item)
            Button { showPixels = true } label: {
                Label(L.t("pixel.title"), systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(ActionStyle.secondary)
            .accessibilityIdentifier("result.pixels")
            .disabled(model.working)
            .sheet(isPresented: $showPixels) {
                PixelEditor(initialLimit: String(group.limitKB), inheritLimit: group.hasLimit,
                            lastSize: model.compressionSettings.pixelResize) { size, limit in
                    showPixels = false
                    model.resizePhoto(size, limitKB: limit)
                }
            }
            if model.compressing {
                HStack {
                    ProgressView()
                    Text(L.t("pixel.resizing"))
                    Spacer()
                    if !model.committing {
                        Button(L.t("common.cancel")) { model.cancel(keepSelection: true) }
                            .buttonStyle(ActionStyle.menu)
                    }
                }
            }
            if group.specification != nil {
                Button { model.showReview() } label: { Label(L.t("upgrade.review"), systemImage: "rectangle.split.2x1") }
                    .buttonStyle(ActionStyle.secondary).accessibilityIdentifier("result.review")
                    .disabled(model.working)
            }
            followup
        }
    }

    private func outputDetails(_ item: CompressionResult) -> String {
        (item.format ?? .jpeg).rawValue + " · " + L.f("result.pixels", L.integer(item.width), L.integer(item.height))
    }

    private func sizeText(_ item: CompressionResult) -> some View {
        Text(L.kb(item.outputBytes))
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .accessibilityLabel(Text(L.f("size.kb", L.kb(item.outputBytes))))
    }

    private var achieved: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
            Text(passTitle).accessibilityIdentifier("result.pass")
        }
            .font(.footnote.weight(.bold))
            .foregroundStyle(Theme.teal)
            .padding(.vertical, 4)
            .padding(.horizontal, 9)
            .background(Theme.tealSoft, in: RoundedRectangle(cornerRadius: 9))
    }

    private var passTitle: String {
        if let spec = group.specification, let maximum = spec.maximumBytes, maximum % 1_000 != 0 {
            return L.f("upgrade.pass", L.f("size.kb", L.kb(maximum)))
        }
        return L.f("result.pass", L.integer(group.limitKB))
    }

    private var batch: some View {
        Group {
            PageHeading(title: group.results.isEmpty ? "batch.failedTitle" : "batch.title")
            Card(highlighted: true) {
                Text(L.f("batch.summary", L.integer(group.results.count), L.integer(group.failures.count)))
                    .font(.headline)
                    .accessibilityIdentifier("batch.summary")
                if group.hasLimit {
                    if group.results.isEmpty {
                        let maximum = group.specification?.maximumBytes ?? group.limitKB * 1_000
                        Fact(label: "home.limit", value: L.f("size.kb", SizeUnit.kb.text(maximum)))
                            .accessibilityIdentifier("batch.limit")
                    } else {
                        achieved
                    }
                }
                ForEach(group.results) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Divider()
                        Text(item.name).font(.subheadline.weight(.semibold))
                        Text(L.f("result.bytes", L.integer(item.outputBytes)) + " · " + outputDetails(item))
                            .font(.footnote).foregroundStyle(Theme.muted)
                        if item.byteGrowth > 0 { growthNotice(item) }
                        Button(L.t("result.share")) { model.export(group: group, result: item, toPhotos: false) }
                            .buttonStyle(ActionStyle.menu)
                            .accessibilityIdentifier("batch.shareItem.\(item.filename)")
                            .disabled(model.working)
                    }
                }
                ForEach(group.failures) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Divider()
                        Text(item.name).font(.subheadline.weight(.semibold))
                        Label(item.issue.message, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(Theme.amber)
                        if let measured = item.measured {
                            Text([L.f("result.bytes", L.integer(measured.bytes)),
                                  L.f("result.pixels", L.integer(measured.width), L.integer(measured.height)),
                                  measured.format.rawValue].joined(separator: " · "))
                                .font(.caption).foregroundStyle(Theme.amber)
                        }
                    }
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.amberSoft, in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("batch.failure")
                }
            }
            if !group.results.isEmpty {
                actions(nil)
                if group.results.count > 1 {
                    Button { model.exportMergedPDF(group: group) } label: {
                        Label(L.t("convert.mergePDF"), systemImage: "doc.richtext")
                    }
                    .buttonStyle(ActionStyle.quiet)
                    .accessibilityIdentifier("batch.mergePDF")
                    .disabled(model.working)
                }
                if !group.failures.isEmpty && model.canRetryFailures {
                    Button(L.t("upgrade.retryFailures")) { model.retryFailures() }.buttonStyle(ActionStyle.secondary)
                        .accessibilityIdentifier("batch.retryFailures").disabled(model.working)
                }
                followup
            } else {
                Button(L.t("batch.retry"), action: retryBatch)
                    .buttonStyle(ActionStyle.primary)
                    .accessibilityIdentifier("batch.retry")
            }
        }
    }

    private func growthNotice(_ item: CompressionResult) -> some View {
        Text(L.f("result.byteGrowth", L.integer(item.byteGrowth)))
            .font(.footnote).foregroundStyle(Theme.amber)
            .accessibilityIdentifier("result.byteGrowth")
    }

    private func actions(_ item: CompressionResult?) -> some View {
        ActionPair {
            Button(L.t(item == nil ? "batch.save" : "result.save")) {
                model.export(group: group, result: item, toPhotos: true)
            }
            .buttonStyle(ActionStyle.primary)
            .accessibilityIdentifier("result.save")
        } second: {
            Button(L.t(item == nil ? "batch.share" : "result.share")) {
                model.export(group: group, result: item, toPhotos: false)
            }
            .buttonStyle(ActionStyle.secondary)
            .accessibilityIdentifier("result.share")
        }
        .disabled(model.working)
        .opacity(model.working ? 0.6 : 1)
    }

    @ViewBuilder private var followup: some View {
        if model.albumDenied {
            Card {
                Label(L.t("upgrade.fileFallback"), systemImage: "folder.badge.person.crop")
                    .font(.subheadline).foregroundStyle(Theme.ink)
                Button(L.t("upgrade.saveFiles")) { model.export(group: group, toPhotos: false, toFiles: true) }
                    .buttonStyle(ActionStyle.secondary).accessibilityIdentifier("result.saveFiles")
            }
        } else if model.archiveEnabled {
            Button { model.showAlbum() } label: { Label(L.t("upgrade.album"), systemImage: "photo.on.rectangle") }
                .buttonStyle(ActionStyle.quiet).accessibilityIdentifier("result.album")
        }
        if model.currentTask?.retained == false {
            Button(L.t("upgrade.retain")) { model.retainCurrentTask() }.buttonStyle(ActionStyle.quiet)
                .accessibilityIdentifier("result.retain").disabled(model.working)
        }
        if model.milestonePrompt {
            Card(highlighted: true, hero: true) {
                Label(L.t("card.milestone"), systemImage: "checkmark.seal.fill").font(.headline).foregroundStyle(Theme.teal)
                ActionPair {
                    Button(L.t("card.shareMilestone")) { model.shareMilestoneNow() }.buttonStyle(ActionStyle.secondary)
                        .accessibilityIdentifier("result.milestone")
                } second: {
                    Button(L.t("common.done")) { model.dismissMilestonePrompt() }.buttonStyle(ActionStyle.quiet)
                        .accessibilityIdentifier("result.hideMilestone")
                }
            }
        }
        ActionPair {
            if group.hasLimit {
                Button(L.t("card.title")) {
                    model.shareRecipe(Recipe(photo: group.specification ?? PhotoSpecification(maximumBytes: group.limitKB * 1_000)))
                }
                    .buttonStyle(ActionStyle.quiet)
                    .accessibilityIdentifier("result.shareRule")
            }
        } second: {
            Button(L.t("home.newTask")) { model.newPhoto() }
                .buttonStyle(ActionStyle.quiet)
                .accessibilityIdentifier("result.newTask")
        }
        .disabled(model.working)
    }
}
