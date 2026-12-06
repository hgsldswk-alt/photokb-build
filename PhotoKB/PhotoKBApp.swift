import PhotosUI
import StoreKit
import SwiftUI
import UniformTypeIdentifiers

@main
@MainActor
struct PhotoKBApp: App {
    @StateObject private var model = PhotoModel()

    var body: some Scene {
        WindowGroup {
            HomeView(model: model)
                .tint(Theme.blue)
                .preferredColorScheme(.light)
                .environmentObject(model)
        }
    }
}

struct HomeView: View {
    @ObservedObject var model: PhotoModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.requestReview) private var requestReview
    @Environment(\.dynamicTypeSize) private var type
    @FocusState private var limitFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var limitSize = 48.0
    @State private var photoPickerCount: Int?
    @State private var filePicker = false
    @State private var fileKind = PickerKind.files
    @State private var pendingFile: PickerKind?
    @State private var showBatchOptions = false
    @State private var pdfPicker = false
    @State private var pdfExporter = false
    @State private var showPixels = false
    @State private var showResultPixels = false
    @State private var showPDFExportWarning = false
    @State private var focusLimitOnReturn = false

    private var showingResult: Bool { model.results != nil || model.pdfResult != nil || model.uploadBatch != nil }
    private var systemPickerOpen: Bool { photoPickerCount != nil || filePicker || pdfPicker || pdfExporter }
    private var reviewIdle: Bool {
        model.ratingIdle && !model.isolated && !systemPickerOpen && pendingFile == nil &&
            !showBatchOptions && !showPixels && !showResultPixels && !showPDFExportWarning && !limitFocused
    }

    var body: some View {
        GeometryReader { bounds in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    topBar
                    if let batch = model.uploadBatch {
                        UploadBatchView(batch: batch, model: model) {
                            focusLimitOnReturn = true
                            model.adjustUploadBatch()
                        }
                    } else if let pdf = model.pdfResult {
                        PDFResultView(result: pdf, model: model, showExportWarning: $showPDFExportWarning, save: {
                            model.clearNotice()
                            pdfExporter = true
                        }, retry: {
                            focusLimitOnReturn = true
                            model.editPDFLimit()
                        })
                    } else if let group = model.results {
                        ResultView(group: group, model: model, showPixels: $showResultPixels) {
                            focusLimitOnReturn = true
                            model.retryBatch()
                        }
                    } else {
                        inputView
                    }
                    if model.panel == nil {
                        if model.shareRequested { Notice(text: L.t("status.share"), isShare: true) }
                        if let status = model.status { Notice(text: status, issue: model.reportedIssue) }
                    }
                    if !showingResult {
                        Spacer(minLength: 14)
                        Text(L.t("home.footer"))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 13)
                .padding(.bottom, 16)
                .frame(minHeight: bounds.size.height, alignment: .top)
                .frame(maxWidth: 570)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)

        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-screen")
        .foregroundStyle(Theme.ink)
        .background(Theme.paper.ignoresSafeArea())
        .task { await model.open() }
        .reviewAfterCoreAction(when: reviewIdle) { requestReview() }
        .onOpenURL { url in if url.isFileURL { model.importRule(url, saveOnOpen: true) } }
        .onChange(of: phase) { _, phase in
            if phase == .active { model.refreshQueue() }
        }
        .sheet(isPresented: Binding(get: { model.panel != nil }, set: { if !$0 { model.panel = nil } }),
               onDismiss: afterPanel) {
            PanelView(model: model, importRuleFile: {
                model.panel = nil
                pendingFile = .rule
            })
            .shareSheet(model)
            .environmentObject(model)
        }
        .sheet(isPresented: Binding(get: { photoPickerCount != nil }, set: { if !$0 { photoPickerCount = nil } })) {
            if let count = photoPickerCount {
                SystemPhotoPicker(limit: count) { items in
                    photoPickerCount = nil
                    model.receivePhotos(items)
                }
                .ignoresSafeArea()
            }
        }
        .sheet(isPresented: $pdfPicker) {
            SystemPDFPicker(mode: .read) { url in
                pdfPicker = false
                if let url { model.compressPDF(url) }
            }
        }
        .sheet(isPresented: $pdfExporter) {
            if let result = model.pdfResult {
                SystemPDFPicker(mode: .export(result.url)) { url in
                    pdfExporter = false
                    if url != nil { model.savedPDF() }
                }
            }
        }
        .sheet(isPresented: $showPixels) {
            let settings = self.model.compressionSettings
            PixelEditor(initialLimit: self.model.limitText, inheritLimit: settings.pixelUsesLimit ?? true,
                        lastSize: settings.pixelResize) { size, limit in
                self.showPixels = false
                self.model.resizePhoto(size, limitKB: limit)
            }
        }
        .fileImporter(isPresented: $filePicker,
                      allowedContentTypes: fileKind == .rule ? [RulePayload.type] : [.image, PhotoFormat.webp.type, .gif, .heif, .pdf],
                      allowsMultipleSelection: fileKind == .files && Launch.freePeriod) { result in
            switch result {
            case .success(let urls):
                if fileKind == .rule {
                    if let url = urls.first { model.importRule(url) }
                } else {
                    self.model.receiveFiles(urls)
                }
            case .failure: model.report(.unreadable)
            }
        }
        .sheet(item: Binding(get: { model.panel == nil ? model.share : nil }, set: { model.share = $0 })) { request in
            DeliverySheet(request: request) { outcome in model.finishShare(request, outcome: outcome) }
                .interactiveDismissDisabled()
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Text(L.t("app.name")).font(.subheadline.weight(.bold))
            Spacer(minLength: 2)
            if model.pdfResult != nil || model.editingPDFLimit || model.uploadBatch != nil {
                Button(L.t("home.newTask")) { model.newPhoto() }
                    .buttonStyle(ActionStyle.menu)
                    .accessibilityIdentifier("pdf.newTask")
                    .disabled(model.working)
            } else if model.results != nil {
                Button(L.t("home.changePhoto")) { choosePhotos() }
                    .buttonStyle(ActionStyle.menu)
                    .accessibilityIdentifier("home.changePhoto")
                    .disabled(model.working)
            } else {
                Button(L.t("settings.title")) { model.clearNotice(); model.panel = .settings }
                    .buttonStyle(ActionStyle.menu)
                    .accessibilityIdentifier("home.settings")
                    .disabled(!model.ready || model.working)
            }
        }
        .padding(.bottom, 2)
    }

    private var inputView: some View {
        Group {
            PageHeading(title: "home.title", subtitle: "home.subtitle")
            if model.queueCount > 0 && !model.working {
                Button { model.takeQueue() } label: {
                    Label(L.f("upgrade.queueCount", L.integer(model.queueCount)), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(ActionStyle.primary).accessibilityIdentifier("home.queue")
            }
            limitCard
                .onAppear {
                    if focusLimitOnReturn {
                        focusLimitOnReturn = false
                        limitFocused = true
                    }
                }
            if model.loading || model.compressing {
                workProgress
            } else if model.editingPDFLimit {
                Button(L.t("pdf.retryCompression")) {
                    limitFocused = false
                    model.retryPDF()
                }
                .buttonStyle(ActionStyle.primary)
                .accessibilityIdentifier("pdf.retryCompression")
            } else if !model.inputs.isEmpty {
                inputSummary
                if let rejected = model.rejectedPhoto {
                    Card {
                        Label(rejected.issue.message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.amber)
                        if let measured = rejected.measured {
                            Text(L.f("result.bytes", L.integer(measured.bytes))).font(.footnote)
                        }
                        Button(L.t("upgrade.review")) { model.showReview() }.buttonStyle(ActionStyle.secondary)
                            .accessibilityIdentifier("home.review")
                        if rejected.issue == .encoderUnavailable || rejected.issue == .metadataMismatch {
                            Button(L.t("upgrade.useJPEG")) { model.useJPEG() }.buttonStyle(ActionStyle.quiet)
                                .accessibilityIdentifier("home.tryJPEG")
                        }
                    }
                }
                ActionPair {
                    Button(L.t(model.inputs.count > 1 ? "batch.compress" : "home.compress")) {
                        limitFocused = false
                        model.beginCompression()
                    }
                    .buttonStyle(ActionStyle.primary)
                    .accessibilityIdentifier("home.compress")
                    .disabled(model.chosenInputs.isEmpty ||
                              (model.photoLimitConflict != nil && model.chosenInputs.contains { !$0.isPDF }))
                } second: {
                    if model.canResizeSelection {
                        Button(L.t("pixel.title")) {
                            limitFocused = false
                            showPixels = true
                        }
                        .buttonStyle(ActionStyle.secondary)
                        .accessibilityIdentifier("home.pixels")
                    }
                }
                UploadSelectionRows(model: model)
                presetEntry
                sourceButtons(changingPhoto: true)
            } else {
                if !model.ready && !model.opening && model.status != nil {
                    Button(L.t("home.retryStorage")) { Task { await model.open() } }
                        .buttonStyle(ActionStyle.primary)
                        .accessibilityIdentifier("home.retryStorage")
                }
                if model.ready, model.maximumBytes == 200_000, model.taskRecords.isEmpty {
                    Text(L.t("upgrade.firstEmpty")).font(.caption).foregroundStyle(Theme.muted)
                }
                sourceButtons(changingPhoto: false)
                    .disabled(!model.ready)
                    .opacity(model.ready ? 1 : 0.55)
                presetEntry
                homeShortcuts.disabled(!model.ready)
            }
        }
    }

    private var presetEntry: some View {
        Button {
            limitFocused = false
            model.clearNotice()
            model.panel = .presets
        } label: {
            Label(L.t("preset.title"), systemImage: "list.bullet.rectangle.portrait")
        }
        .buttonStyle(ActionStyle.secondary)
        .accessibilityIdentifier("home.presets")
        .disabled(!model.ready || model.working)
    }

    private var workProgress: some View {
        HStack {
            Image(systemName: "square.stack").foregroundStyle(Theme.blue).accessibilityHidden(true)
            ProgressView()
            VStack(alignment: .leading, spacing: 4) {
                switch model.pdfProgress {
                case .some(.reading):
                    Text(L.t("pdf.progressReading"))
                case .some(.checking(let page, let total)):
                    Text(L.t("pdf.progressChecking"))
                    Text(L.f("pdf.progressPages", L.integer(page), L.integer(total)))
                case .some(.optimizing(let total)):
                    Text(L.t("pdf.progressOptimizing"))
                    Text(L.f("pdf.pagesCount", L.integer(total)))
                case .some(.rendering(let page, let total, let attempt, let attempts)):
                    Text(L.f("pdf.progressRendering", L.integer(attempt), L.integer(attempts)))
                    Text(L.f("pdf.progressPages", L.integer(page), L.integer(total)))
                case .none:
                    if let (page, total) = model.batchProgress {
                        Text(L.f("upgrade.progress", L.integer(page), L.integer(total)))
                    } else {
                        Text(L.t(model.loading ? "home.loading" : "home.compressing"))
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home.workProgress")
            Spacer()
            if !model.committing {
                Button(L.t("common.cancel")) { model.cancel() }
                    .buttonStyle(ActionStyle.menu)
                    .accessibilityIdentifier("home.cancel")
            }
        }
    }

    private var homeShortcuts: some View {
        ActionPair {
            Button { model.panel = .library } label: {
                IconTile(title: "upgrade.library", icon: "slider.horizontal.3")
            }
            .buttonStyle(.plain).accessibilityIdentifier("home.library")
        } second: {
            Button { model.showHistory() } label: {
                IconTile(title: "upgrade.history", icon: "clock.arrow.circlepath", color: Theme.teal, fill: Theme.tealSoft)
            }
            .buttonStyle(.plain).accessibilityIdentifier("home.history")
        }
    }

    private func sourceButtons(changingPhoto: Bool) -> some View {
        VStack(spacing: 4) {
            ActionPair {
                Button { choosePhotos() } label: {
                    IconTile(title: changingPhoto ? "home.changePhoto" : "home.photos", icon: "photo.on.rectangle")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(changingPhoto ? "home.changeSelected" : "home.pickPhotos")
            } second: {
                Button(action: chooseFiles) {
                    IconTile(title: "home.files", icon: "folder", color: Theme.teal, fill: Theme.tealSoft)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.pickFiles")
            }
            ActionPair {
                Button(action: choosePDF) {
                    Label {
                        Text(L.t("home.pdf"))
                    } icon: {
                        Image(systemName: "doc.text").accessibilityHidden(true)
                    }
                }
                .buttonStyle(ActionStyle.quiet)
                .accessibilityIdentifier("home.pickPDF")
            } second: {
                if !changingPhoto && Launch.freePeriod {
                    Button(L.t("batch.select")) {
                        self.limitFocused = false
                        if !self.model.selectFixture(batch: true) { self.showBatchOptions = true }
                    }
                    .buttonStyle(ActionStyle.quiet)
                    .accessibilityIdentifier("home.pickBatch")
                    .confirmationDialog(L.t("batch.select"), isPresented: $showBatchOptions, titleVisibility: .visible) {
                        Button(L.t("home.photos")) { self.choosePhotos(batch: true) }
                        Button(L.t("home.files"), action: chooseFiles)
                    }
                }
            }
        }
    }

    private var convertRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L.t("convert.title")).font(.subheadline.weight(.semibold))
            HStack(spacing: 7) {
                ForEach([PhotoFormat.jpeg, .png, .heic], id: \.self) { format in
                    Button {
                        limitFocused = false
                        model.setConvertFormat(model.convertFormat == format ? nil : format)
                    } label: {
                        Text(L.f("convert.to", format == .jpeg ? "JPG" : format.rawValue))
                    }
                    .buttonStyle(model.convertFormat == format ? ActionStyle.selected : ActionStyle.preset)
                    .accessibilityAddTraits(model.convertFormat == format ? .isSelected : [])
                    .accessibilityIdentifier("convert.\(format.rawValue)")
                }
            }
            if model.convertFormat != nil {
                Text(L.t("convert.note")).font(.caption).foregroundStyle(Theme.teal)
                    .accessibilityIdentifier("convert.note")
            }
        }
    }

    private var limitCard: some View {
        Card(highlighted: true, hero: true) {
            HStack {
                Text(L.t("home.limit")).font(.body.weight(.bold))
                Spacer()
                if limitFocused {
                    Button { limitFocused = false } label: {
                        Label(L.t("common.done"), systemImage: "keyboard.chevron.compact.down")
                            .labelStyle(.iconOnly)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(Theme.blue)
                            .frame(width: 44, height: 44)
                            .background(.white, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.limitDone")
                } else {
                    Image(systemName: "slider.horizontal.3")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Theme.blue)
                        .frame(width: 40, height: 40)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("", text: Binding(get: { model.limitText }, set: model.updateLimit),
                          prompt: Text(verbatim: "—").foregroundColor(Theme.muted))
                    .font(.system(size: limitSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity)
                    .keyboardType(.decimalPad)
                    .focused($limitFocused)
                    .accessibilityLabel(Text(L.t("home.limit")))
                    .accessibilityIdentifier("home.limit")
                Menu {
                    Button(L.t("unit.kb")) { model.updateUnit(.kb) }
                    Button("MB") { model.updateUnit(.mb) }
                } label: {
                    Label(model.limitUnit == .kb ? L.t("unit.kb") : "MB", systemImage: "chevron.down")
                        .font(.subheadline.bold()).frame(minHeight: 44)
                }
                .accessibilityIdentifier("home.unit")
            }
            .frame(minHeight: 74)
            .opacity(model.convertFormat == nil ? 1 : 0.45)
            .padding(.horizontal, 11)
            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.border).allowsHitTesting(false) }
            if !model.editingPDFLimit, let conflict = model.photoLimitConflict {
                Text(conflict).font(.footnote).foregroundStyle(Theme.amber)
            }
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 7))
            layout {
                ForEach(Limit.presets, id: \.self) { value in
                    Button {
                        limitFocused = false
                        model.chooseLimit(value)
                    } label: {
                        Text(value.formatted(.number.grouping(.never)))
                            .accessibilityLabel(Text(L.f("size.kb", L.integer(value))))
                    }
                    .buttonStyle(model.limit == value ? ActionStyle.selected : ActionStyle.preset)
                    .accessibilityAddTraits(model.limit == value ? .isSelected : [])
                    .accessibilityIdentifier("limit.\(value)")
                }
            }
            ActionPair {
                Button {
                    limitFocused = false
                    model.startSpecification()
                } label: {
                    Label(L.t("upgrade.spec"), systemImage: "slider.horizontal.3")
                }
                .buttonStyle(ActionStyle.quiet)
                .accessibilityIdentifier("home.spec")
            } second: {
                Button {
                    limitFocused = false
                    model.openPDFSpecification()
                } label: {
                    Label(L.t("upgrade.pdfRule"), systemImage: "doc.text")
                }
                .buttonStyle(ActionStyle.quiet)
                .accessibilityIdentifier("home.pdfSpec")
            }
            convertRow
            if model.convertFormat == nil, let recipe = model.selectedRecipe, recipe.photo?.mode != .automatic ||
                recipe.photo?.format != .jpeg || recipe.photo?.minimumBytes != nil {
                Text(recipe.summary).font(.caption).foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("home.activeSpec")
            }
            if model.choosingPDFRecipe {
                Text(L.t("upgrade.pdfPolicy." + model.pdfSettings.policy.rawValue))
                    .font(.caption).foregroundStyle(Theme.teal)
            }
        }
        .disabled(!model.ready || model.committing || model.processingPDF)
    }

    private var inputSummary: some View {
        Card(highlighted: true) {
            if model.inputs.count > 1 {
                let countKey = model.inputs.contains(where: \.isPDF) ? "selection.count" : "batch.selected"
                Label(L.f(countKey, L.integer(model.chosenInputs.count)), systemImage: "checkmark.square.fill")
                    .font(.headline).foregroundStyle(Theme.blue)
                Menu {
                    Button(L.t("upgrade.all")) { model.setFilter(nil) }
                    ForEach([100_000, 500_000, 1_000_000, 5_000_000], id: \.self) { bytes in
                        Button("≥ " + L.uploadSize(bytes)) { model.setFilter(bytes) }
                    }
                } label: {
                    Label(L.t("upgrade.filterSize"), systemImage: "line.3.horizontal.decrease.circle")
                }
                .accessibilityIdentifier("batch.filter")
                if let bytes = model.minimumInputBytes { Text("≥ " + L.uploadSize(bytes)).font(.caption) }
                Button {
                    model.toggleVisibleInputs()
                } label: {
                    let all = model.chosenInputs.count == model.visibleInputs.count
                    Label(L.t(all ? "selection.clear" : "selection.all"),
                          systemImage: all ? "square" : "checkmark.square")
                }
                .buttonStyle(ActionStyle.menu)
                .accessibilityIdentifier("selection.toggleAll")
                .disabled(model.visibleInputs.isEmpty)
            } else if let name = model.inputs.first?.name {
                Label(name, systemImage: model.inputs.first?.isPDF == true ? "doc.text" : "photo")
                    .font(.headline)
            }
            if model.inputs.contains(where: { $0.info?.animated == true }) {
                Label(L.t("upgrade.staticFrame"), systemImage: "film").font(.caption).foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("home.staticFrame")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.selection")
    }

    private func choosePhotos(batch: Bool = false) {
        limitFocused = false
        if !model.selectFixture(batch: batch) { photoPickerCount = batch ? model.batchCapacity : 1 }
    }

    private func chooseFiles() {
        limitFocused = false
        if model.selectUploadFixture() { return }
        fileKind = .files
        filePicker = true
    }

    private func choosePDF() {
        limitFocused = false
        guard model.limit != nil else { model.report(.invalidLimit); return }
        model.clearNotice()
        if model.usesSeedPDF { model.compressPDF(nil) }
        else { pdfPicker = true }
    }

    private func afterPanel() {
        model.discardAlternate()
        guard let pendingFile else { return }
        fileKind = pendingFile
        self.pendingFile = nil
        filePicker = true
    }
}
