import CoreImage
import ImageIO
import Photos
import SwiftUI

extension Recipe {
    var isPDF: Bool { pdf != nil }

    var tags: String {
        if isPDF { return L.t("upgrade.tagsPDF") }
        if let photo, photo.mode != .automatic { return L.t("upgrade.tagsPixels") }
        return L.t("upgrade.tagsPhoto")
    }

    var summary: String {
        if let pdf {
            return [L.f("rule.previewValue", L.integer(pdf.limitKB)), L.t("upgrade.pdfPolicy." + pdf.policy.rawValue)]
                .joined(separator: " · ")
        }
        guard let photo else { return "" }
        var values = [photo.format.rawValue]
        if let maximum = photo.maximumBytes {
            let upper = L.f("size.kb", L.kb(maximum))
            values.append(photo.minimumBytes.map { L.kb($0) + "–" + upper } ?? "≤ " + upper)
        }
        switch photo.mode {
        case .automatic: break
        case .exact, .fit:
            let dimensions = L.f("result.pixels", L.integer(photo.width), L.integer(photo.height))
            values.append(photo.mode == .fit ? "≤ " + dimensions : dimensions)
        case .percent: values.append(String(photo.percent) + "%")
        }
        return values.joined(separator: " · ")
    }
}

struct SpecificationFields: View {
    @Binding var specification: PhotoSpecification
    @Binding var maximum: String
    @Binding var minimum: String
    @Binding var unit: SizeUnit
    @Binding var width: String
    @Binding var height: String
    @Binding var percent: String
    let original: PhotoInput?
    var maximumID = "spec.maximum"

    var body: some View {
        Card {
            Picker(L.t("upgrade.unit"), selection: $unit) {
                Text(L.t("unit.kb")).tag(SizeUnit.kb)
                Text("MB").tag(SizeUnit.mb)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("spec.unit")
            .onChange(of: unit) { old, new in
                if let bytes = old.bytes(maximum) { maximum = new.text(bytes) }
                if let bytes = old.bytes(minimum) { minimum = new.text(bytes) }
            }
            number("home.limit", text: $maximum, id: maximumID, decimal: true)
            number("upgrade.minimum", text: $minimum, id: "spec.minimum", decimal: true)
            Text(L.t("upgrade.decimalUnits")).font(.caption).foregroundStyle(Theme.muted)
        }
        Card {
            Picker(L.t("upgrade.format"), selection: $specification.format) {
                ForEach(PhotoFormat.outputs, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .accessibilityIdentifier("spec.format")
            if specification.format == .png || specification.format == .tiff {
                Text(L.t("upgrade.alpha")).font(.caption).foregroundStyle(Theme.muted)
            }
            if specification.format == .heic {
                Text(L.t("upgrade.heicFallback")).font(.caption).foregroundStyle(Theme.muted)
            }
            Picker(L.t("pixel.title"), selection: $specification.mode) {
                ForEach(ResizeMode.allCases, id: \.self) { Text(L.t("upgrade.resize." + $0.rawValue)).tag($0) }
            }
            .accessibilityIdentifier("spec.mode")
            if specification.mode == .exact || specification.mode == .fit {
                ActionPair {
                    number("pixel.width", text: $width, id: "spec.width")
                } second: {
                    number("pixel.height", text: $height, id: "spec.height")
                }
            } else if specification.mode == .percent {
                number("upgrade.percent", text: $percent, id: "spec.percent")
            }
            if specification.mode != .automatic, let original, let info = original.info {
                varPreview(original, info: info)
            }
        }
        quality
        Card {
            Toggle(L.t("upgrade.exif"), isOn: Binding(get: { specification.keepEXIF }, set: { value in
                specification.keepEXIF = value
                if !value { specification.keepLocation = false }
            }))
            .accessibilityIdentifier("spec.exif")
            if specification.keepEXIF {
                Toggle(L.t("upgrade.gps"), isOn: $specification.keepLocation)
                    .accessibilityIdentifier("spec.gps")
            }
        }
    }

    @ViewBuilder private func varPreview(_ item: PhotoInput, info: ImageInfo) -> some View {
        if let spec = parsed, let url = item.url {
            if specification.mode == .exact {
                CropPreview(url: url, info: info, spec: spec, x: $specification.cropX, y: $specification.cropY)
            }
            let dimensions = spec.dimensions(for: info)
            Text(L.f("result.pixels", L.integer(dimensions.width), L.integer(dimensions.height)))
                .font(.caption).foregroundStyle(Theme.muted)
        }
    }

    private var quality: some View {
        Card {
            if specification.format == .jpeg || specification.format == .heic {
                Toggle(L.t("upgrade.manual"), isOn: Binding(get: { specification.quality != nil }, set: {
                    specification.quality = $0 ? 85 : nil
                }))
                .accessibilityIdentifier("spec.manual")
                if specification.quality != nil {
                    let value = Binding(get: { Double(specification.quality ?? 85) }, set: { specification.quality = Int($0) })
                    Slider(value: value, in: 1...100, step: 1) {
                        Text(L.t("upgrade.quality"))
                    }
                    .accessibilityIdentifier("spec.quality")
                    Text(L.integer(specification.quality ?? 85) + "%").font(.caption.monospacedDigit())
                }
            }
            Text(L.t("upgrade.defaultPrivacy")).font(.caption).foregroundStyle(Theme.muted)
        }
    }

    var parsed: PhotoSpecification? {
        var draft = specification
        guard let upper = unit.bytes(maximum) else { return nil }
        draft.maximumBytes = upper
        if minimum.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft.minimumBytes = nil }
        else {
            guard let bytes = unit.bytes(minimum) else { return nil }
            draft.minimumBytes = bytes
        }
        if draft.mode == .exact || draft.mode == .fit {
            guard let w = Int(width), let h = Int(height) else { return nil }
            draft.width = w
            draft.height = h
        } else if draft.mode == .percent {
            guard let value = Int(percent) else { return nil }
            draft.percent = value
        }
        return draft.valid ? draft.normalized : nil
    }

    private func number(_ title: String, text: Binding<String>, id: String, decimal: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L.t(title)).font(.caption).foregroundStyle(Theme.muted)
            TextField(L.t(title), text: text)
                .font(.body.monospacedDigit())
                .keyboardType(decimal ? .decimalPad : .numberPad)
                .frame(minHeight: 38)
                .accessibilityIdentifier(id)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CropPreview: View {
    let url: URL
    let info: ImageInfo
    let spec: PhotoSpecification
    @Binding var x: Int
    @Binding var y: Int
    @State private var image: CGImage?
    @State private var origin: CGPoint?

    var body: some View {
        let ratio = CGFloat(spec.width) / CGFloat(spec.height)
        let height = min(170.0, max(32.0, 260.0 / ratio))
        let width = min(260.0, height * ratio)
        let visibleHeight = min(height, width / ratio)
        let scale = max(width / CGFloat(info.width), visibleHeight / CGFloat(info.height))
        let drawnWidth = scale * CGFloat(info.width)
        let drawnHeight = scale * CGFloat(info.height)
        ZStack(alignment: .topLeading) {
            Theme.soft
            if let image {
                Image(decorative: image, scale: 1).resizable()
                    .frame(width: drawnWidth, height: drawnHeight)
                    .offset(x: (width - drawnWidth) * CGFloat(x) / 100,
                            y: (visibleHeight - drawnHeight) * CGFloat(y) / 100)
            }
        }
        .frame(width: width, height: visibleHeight)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .frame(maxWidth: .infinity)
        .gesture(DragGesture().onChanged { gesture in
            let initial = origin ?? CGPoint(x: CGFloat(x), y: CGFloat(y))
            origin = initial
            if drawnWidth - width >= 1 { x = Int(min(100, max(0, initial.x - gesture.translation.width * 100 / (drawnWidth - width)))) }
            if drawnHeight - visibleHeight >= 1 {
                y = Int(min(100, max(0, initial.y - gesture.translation.height * 100 / (drawnHeight - visibleHeight))))
            }
        }.onEnded { _ in origin = nil })
        .accessibilityLabel(L.t("upgrade.crop"))
        .accessibilityIdentifier("spec.crop")
        .task(id: url) {
            image = await Task.detached { try? Compressor.decode(url, side: 640) }.value
        }
        Text(L.t("upgrade.crop")).font(.caption).foregroundStyle(Theme.muted)
    }
}

struct UpgradeEditor: View {
    @ObservedObject var model: PhotoModel
    let rule: CompressionRule?
    let isPDF: Bool
    @State private var specification: PhotoSpecification
    @State private var maximum: String
    @State private var minimum: String
    @State private var width: String
    @State private var height: String
    @State private var percent: String
    @State private var unit: SizeUnit
    @State private var name: String
    @FocusState private var nameFocused: Bool
    @State private var policy: PDFPolicy
    @State private var oversize: Bool

    init(model: PhotoModel, rule: CompressionRule? = nil, isPDF: Bool = false) {
        self.model = model
        self.rule = rule
        self.isPDF = isPDF
        let recipe = rule?.specification
        let photo = recipe?.photo ?? model.specification ?? model.photoSettings
        let pdf = recipe?.pdf ?? model.pdfSettings
        let unit = rule == nil ? model.limitUnit : .kb
        let initialMaximum = isPDF ? ((recipe?.pdf).map { unit.text($0.limitKB * 1_000) } ?? model.limitText) :
            (rule == nil ? model.limitText : unit.text(photo.maximumBytes ?? 200_000))
        _specification = State(initialValue: photo)
        _unit = State(initialValue: unit)
        _maximum = State(initialValue: initialMaximum)
        _minimum = State(initialValue: photo.minimumBytes.map(unit.text) ?? "")
        _width = State(initialValue: String(photo.width))
        _height = State(initialValue: String(photo.height))
        _percent = State(initialValue: String(photo.percent))
        _name = State(initialValue: rule?.name ?? "")
        _policy = State(initialValue: pdf.policy)
        _oversize = State(initialValue: pdf.allowOversize)
    }

    private var photoFields: SpecificationFields {
        SpecificationFields(specification: $specification, maximum: $maximum, minimum: $minimum, unit: $unit,
                            width: $width, height: $height, percent: $percent, original: model.singleOriginal,
                            maximumID: rule == nil ? "spec.maximum" : "rule.limit")
    }

    var body: some View {
        PageHeading(title: rule != nil ? (name.isEmpty ? "upgrade.make" : "rule.edit") : (isPDF ? "upgrade.pdfRule" : "upgrade.spec"))
        if rule != nil {
            Card {
                TextField(L.t("rule.name"), text: $name)
                    .autocorrectionDisabled()
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .onSubmit { nameFocused = false }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("rule.name")
            }
        }
        if isPDF {
            Card {
                TextField(L.t("home.limit"), text: $maximum)
                    .keyboardType(.numberPad)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier(rule == nil ? "spec.maximum" : "rule.limit")
                Picker(L.t("upgrade.pdfPolicy"), selection: $policy) {
                    ForEach(PDFPolicy.allCases, id: \.self) { Text(L.t("upgrade.pdfPolicy." + $0.rawValue)).tag($0) }
                }
                .accessibilityIdentifier("spec.pdfPolicy")
                Toggle(L.t("upgrade.oversize"), isOn: $oversize).accessibilityIdentifier("spec.oversize")
            }
        } else {
            photoFields
        }
        Button(L.t(rule == nil ? "upgrade.apply" : "common.save"), action: submit)
            .buttonStyle(ActionStyle.primary)
            .accessibilityIdentifier(rule == nil ? "spec.apply" : "rule.save")
        if rule == nil {
            Button(L.t("upgrade.make")) {
                guard let recipe = parsed else { model.report(.invalidRange); return }
                model.edit(pdf: isPDF, from: .library, recipe: recipe)
            }
            .buttonStyle(ActionStyle.secondary)
            .accessibilityIdentifier("spec.make")
        }
        if rule != nil {
            Button(L.t("common.cancel")) { model.panel = model.ruleEditorReturn }
                .buttonStyle(ActionStyle.quiet)
        }
    }

    private var parsed: Recipe? {
        if isPDF {
            guard let bytes = unit.bytes(maximum), bytes >= 1_000, bytes % 1_000 == 0 else { return nil }
            return Recipe(pdf: PDFSpecification(limitKB: bytes / 1_000, policy: policy, allowOversize: oversize))
        }
        return photoFields.parsed.map { Recipe(photo: $0) }
    }

    private func submit() {
        guard let recipe = parsed else { model.report(.invalidRange); return }
        if var rule {
            nameFocused = false
            rule.name = name
            rule.limitKB = recipe.limitKB
            rule.recipe = recipe
            model.storeRule(rule)
        } else {
            model.apply(recipe)
        }
    }
}

struct RecentTasksView: View {
    @ObservedObject var model: PhotoModel
    @State private var search = ""
    @State private var kind = 0
    @State private var deleting: TaskRecord?
    @State private var oversize: TaskRecord?

    private var visible: [TaskRecord] {
        model.taskRecords.filter { task in
            task.matches(search.trimmingCharacters(in: .whitespacesAndNewlines)) &&
                (kind == 0 || (kind == 2 ? task.isPDF : !task.isPDF))
        }
    }

    var body: some View {
        PageHeading(title: "upgrade.history")
        TextField(L.t("upgrade.search"), text: $search)
            .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityIdentifier("history.search")
        Picker(L.t("upgrade.filter"), selection: $kind) {
            Text(L.t("upgrade.all")).tag(0)
            Text(L.t("upgrade.photos")).tag(1)
            Text("PDF").tag(2)
        }
        .pickerStyle(.segmented)
        VStack(spacing: 15) {
            ForEach(visible) { task in
                taskCard(task)
            }
        }
        .alert(L.t("upgrade.removeTitle"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { task in
            Button(L.t("common.delete"), role: .destructive) { model.removeTask(task) }
            Button(L.t("common.cancel"), role: .cancel) {}
        }
        .confirmationDialog(L.t("pdf.overLimit"),
                            isPresented: Binding(get: { oversize != nil }, set: { if !$0 { oversize = nil } }),
                            titleVisibility: .visible, presenting: oversize) { task in
            Button(L.t("pdf.exportAnyway")) { model.reexport(task) }
        }
        if visible.isEmpty {
            UpgradeEmpty(title: "upgrade.emptyHistory", icon: "clock.arrow.circlepath") {
                Button(L.t("home.newTask")) { model.panel = nil }.buttonStyle(ActionStyle.primary)
            }
        }
    }

    private func taskCard(_ task: TaskRecord) -> some View {
        Card {
                Label {
                    Text(task.name).font(.headline)
                } icon: {
                    Image(systemName: task.isPDF ? "doc.text" : "photo").foregroundStyle(Theme.blue)
                        .frame(width: 38, height: 38).background(Theme.soft, in: RoundedRectangle(cornerRadius: 10))
                }
                Text(task.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Theme.muted)
                Text(task.recipe.summary + " · " + L.f("size.kb", L.kb(task.measuredBytes))).font(.caption)
                if !task.hasCopy {
                    Label(L.t("upgrade.cleared"), systemImage: "doc.badge.clock")
                        .font(.caption).foregroundStyle(Theme.muted).accessibilityIdentifier("history.cleared")
                }
                ActionPair {
                    if task.hasCopy {
                        Button(L.t("upgrade.reexport")) {
                            if let pdf = task.recipe.pdf, !Limit.fits(task.measuredBytes, kb: pdf.limitKB) { oversize = task }
                            else { model.reexport(task) }
                        }
                        .buttonStyle(ActionStyle.secondary)
                            .accessibilityIdentifier("history.reexport")
                    }
                } second: {
                    Button(L.t("upgrade.reuse")) { model.useTask(task) }.buttonStyle(ActionStyle.quiet)
                        .accessibilityIdentifier("history.reuse")
                }
            Button(L.t("upgrade.remove"), role: .destructive) { deleting = task }
                .font(.caption).frame(minHeight: 44).accessibilityIdentifier("history.delete")
        }
    }
}

struct UpgradeEmpty<Action: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var action: () -> Action

    var body: some View {
        Card(highlighted: true) {
            HStack(spacing: 7) {
                Image(systemName: "photo").foregroundStyle(Theme.teal).offset(y: 7)
                Image(systemName: icon).font(.system(size: 40, weight: .semibold)).foregroundStyle(Theme.blue)
                Image(systemName: "doc.text").foregroundStyle(Theme.amber).offset(y: -7)
            }
            .frame(maxWidth: .infinity).accessibilityHidden(true)
            Text(L.t(title)).font(.subheadline).frame(maxWidth: .infinity)
            action()
        }
    }
}

struct AlbumView: View {
    @ObservedObject var model: PhotoModel
    @State private var items: [PHAsset] = []
    @State private var denied = false

    var body: some View {
        PageHeading(title: "upgrade.album")
        if denied {
            UpgradeEmpty(title: "upgrade.fileFallback", icon: "folder.badge.person.crop") {
                Button(L.t("common.done")) { model.panel = nil }.buttonStyle(ActionStyle.secondary)
            }
        } else if items.isEmpty {
            UpgradeEmpty(title: "upgrade.albumEmpty", icon: "photo.on.rectangle.angled") {
                Button(L.t("common.done")) { model.panel = nil }.buttonStyle(ActionStyle.secondary)
            }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 8)], spacing: 8) {
                ForEach(items, id: \.localIdentifier) { AlbumThumbnail(asset: $0) }
            }
        }
        Color.clear.frame(height: 0).task {
            guard !model.isolated else { denied = model.args.contains("-deny-album"); return }
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            guard status == .authorized else { denied = true; return }
            guard let album = PhotoAccess.album() else { return }
            let assets = PHAsset.fetchAssets(in: album, options: nil)
            items = (0..<assets.count).map { assets.object(at: assets.count - $0 - 1) }
        }
    }
}

private struct AlbumThumbnail: View {
    let asset: PHAsset
    @State private var image: UIImage?
    @State private var enlarged = false

    var body: some View {
        Button { enlarged = true } label: {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else { Image(systemName: "photo").frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .frame(height: 84)
            .frame(maxWidth: .infinity)
            .clipped().background(Theme.soft).clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L.t("upgrade.albumPhoto"))
        .sheet(isPresented: $enlarged) { AlbumPhoto(asset: asset) }
        .onAppear {
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 240, height: 240),
                                                   contentMode: .aspectFill, options: nil) { photo, _ in
                Task { @MainActor in image = photo }
            }
        }
    }
}

private struct AlbumPhoto: View {
    let asset: PHAsset
    @State private var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            Button(L.t("common.done")) { dismiss() }.buttonStyle(ActionStyle.menu)
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            else { ProgressView() }
        }
        .padding()
        .onAppear {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 1_600, height: 1_600),
                                                   contentMode: .aspectFit, options: options) { photo, _ in
                Task { @MainActor in image = photo }
            }
        }
    }
}

struct PhotoReviewView: View {
    @ObservedObject var model: PhotoModel
    @Environment(\.displayScale) private var displayScale
    @State private var original: CGImage?
    @State private var candidate: CGImage?
    @State private var originalURL: URL?
    @State private var candidateURL: URL?
    @State private var actualSize = false
    @State private var position = CGPoint(x: 0.5, y: 0.5)
    @State private var origin: CGPoint?
    @State private var originalUnavailable = false

    var body: some View {
        PageHeading(title: "upgrade.review")
        if let rejected = model.rejectedPhoto {
            Card {
                Label(rejected.issue.message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.amber)
                Text(rejected.name).font(.subheadline.bold())
                if let info = rejected.measured { measurement(info) }
                if let recipe = model.selectedRecipe { Text(recipe.summary).font(.caption) }
                Text(L.t("upgrade.fixHelp")).font(.caption).foregroundStyle(Theme.muted)
            }
            Button(L.t("upgrade.fix")) { model.returnToSpecification() }
                .buttonStyle(ActionStyle.primary).accessibilityIdentifier("review.fix")
        } else if let group = model.alternateResult ?? model.results, let item = group.results.first {
            Card {
                Text(item.filename).font(.subheadline.bold())
                measurement(ImageInfo(format: item.format ?? .jpeg, bytes: item.outputBytes, width: item.width, height: item.height))
                if let spec = group.specification { Text(Recipe(photo: spec).summary).font(.caption) }
                ActionPair {
                    comparison(original, url: originalURL, pixelWidth: item.input.width, pixelHeight: item.input.height,
                               label: "result.original")
                } second: {
                    comparison(candidate, url: candidateURL, pixelWidth: item.width, pixelHeight: item.height,
                               label: "upgrade.candidate")
                }
                if originalUnavailable { Text(L.t("upgrade.originalCleared")).font(.caption).foregroundStyle(Theme.muted) }
                Toggle(L.t("upgrade.actual"), isOn: $actualSize)
                    .accessibilityIdentifier("review.actual")
                if actualSize { Text(L.t("upgrade.pan")).font(.caption).foregroundStyle(Theme.muted) }
            }
            .task(id: group.id) {
                let (input, output) = await model.imagePair(item, group: group)
                original = nil
                candidate = nil
                originalURL = input
                candidateURL = output
                let pictures = await Task.detached(priority: .utility) {
                    let original = input.flatMap { try? Compressor.decode($0, side: 960) }
                    let candidate = try? Compressor.decode(output, side: 960)
                    return (original, candidate)
                }.value
                guard !Task.isCancelled else { return }
                original = pictures.0
                candidate = pictures.1
                originalUnavailable = original == nil
            }
            if model.compressing {
                HStack {
                    ProgressView()
                    Text(L.t("home.compressing"))
                    Spacer()
                    Button(L.t("common.cancel")) { model.cancel(keepSelection: true) }.buttonStyle(ActionStyle.menu)
                }
            } else if model.alternateResult != nil {
                ActionPair {
                    Button(L.t("upgrade.useCandidate")) { model.chooseAlternate() }.buttonStyle(ActionStyle.primary)
                        .accessibilityIdentifier("review.chooseCandidate")
                } second: {
                    Button(L.t("upgrade.keepCandidate")) { model.discardAlternate() }.buttonStyle(ActionStyle.secondary)
                        .accessibilityIdentifier("review.keepCandidate")
                }
            } else if !group.isBatch, model.singleOriginal != nil {
                Button(L.t("upgrade.clearCandidate")) { model.compareClarity() }
                    .buttonStyle(ActionStyle.secondary).accessibilityIdentifier("review.clarity")
                Button(L.t("upgrade.fix")) { model.returnToSpecification() }
                    .buttonStyle(ActionStyle.quiet).accessibilityIdentifier("review.fix")
            }
        }
    }

    private func measurement(_ info: ImageInfo) -> some View {
        Fact(label: "upgrade.measured", value: [L.f("result.bytes", L.integer(info.bytes)),
                                              L.f("result.pixels", L.integer(info.width), L.integer(info.height)),
                                              info.format.rawValue].joined(separator: " · "))
    }

    private func comparison(_ value: CGImage?, url: URL?, pixelWidth: Int, pixelHeight: Int, label: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L.t(label)).font(.caption.bold())
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    Theme.soft
                    if actualSize, let url {
                        let w = min(pixelWidth, max(1, Int((geo.size.width * displayScale).rounded(.down))))
                        let h = min(pixelHeight, max(1, Int((geo.size.height * displayScale).rounded(.down))))
                        let window = PixelWindow(url: url,
                                                 left: Int(CGFloat(max(0, pixelWidth - w)) * position.x),
                                                 top: Int(CGFloat(max(0, pixelHeight - h)) * position.y),
                                                 width: w, height: h)
                        PixelTile(window: window, scale: displayScale)
                    } else if let value {
                        Image(decorative: value, scale: displayScale).resizable().scaledToFit()
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(DragGesture().onChanged { gesture in
                    guard actualSize else { return }
                    let first = origin ?? position
                    origin = first
                    let x = max(16, CGFloat(pixelWidth) / displayScale - geo.size.width)
                    let y = max(16, CGFloat(pixelHeight) / displayScale - geo.size.height)
                    position = CGPoint(x: min(1, max(0, first.x - gesture.translation.width / x)),
                                       y: min(1, max(0, first.y - gesture.translation.height / y)))
                }.onEnded { _ in origin = nil })
            }
            .frame(height: 170).clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PixelWindow: Hashable {
    let url: URL
    let left: Int
    let top: Int
    let width: Int
    let height: Int

    private static let context = CIContext(options: [.cacheIntermediates: false])

    func render() throws -> CGImage {
        try Task.checkCancellation()
        let source = try Compressor.read(url)
        let format = CGImageSourceGetType(source).flatMap { PhotoFormat.identify($0 as String) }
        let index = try Compressor.representativeIndex(source, format: format)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, index, options) else { throw Issue.unreadable }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let orientation = properties?[kCGImagePropertyOrientation] as? Int ?? 1
        let oriented = CIImage(cgImage: image).oriented(forExifOrientation: Int32(clamping: orientation))
        let region = CGRect(x: oriented.extent.minX + CGFloat(left),
                            y: oriented.extent.maxY - CGFloat(top + height),
                            width: CGFloat(width), height: CGFloat(height)).intersection(oriented.extent)
        guard !region.isEmpty, let tile = Self.context.createCGImage(oriented, from: region) else { throw Issue.unreadable }
        return tile
    }
}

private struct PixelTile: View {
    let window: PixelWindow
    let scale: CGFloat
    @State private var image: CGImage?
    @State private var unreadable = false

    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: scale).interpolation(.none) }
            else if unreadable {
                Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Theme.amber)
                    .accessibilityLabel(Issue.unreadable.message)
            } else { ProgressView().padding(8) }
        }
        .task(id: window) {
            do {
                try await Task.sleep(for: .milliseconds(50))
                let request = window
                let task = Task.detached(priority: .userInitiated) { try request.render() }
                let tile = try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: { task.cancel() }
                if !Task.isCancelled { image = tile; unreadable = false }
            } catch {
                if !Task.isCancelled { image = nil; unreadable = true }
            }
        }
    }
}
