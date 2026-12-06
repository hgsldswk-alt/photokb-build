import SwiftUI

struct PanelView: View {
    @ObservedObject var model: PhotoModel
    let importRuleFile: () -> Void
    @State private var code = ""
    @Environment(\.openURL) private var openURL
    @State private var confirmDelete: CompressionRule?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(L.t("app.name")).font(.subheadline.weight(.bold))
                    Spacer()
                    Button(L.t("common.done")) {
                        if model.panel == .review { model.discardAlternate() }
                        model.panel = nil
                        model.clearNotice()
                    }
                        .buttonStyle(ActionStyle.menu)
                        .accessibilityIdentifier("panel.done")
                }
                content
                if model.shareRequested { Notice(text: L.t("status.share"), isShare: true) }
                if let status = model.status { Notice(text: status, issue: model.reportedIssue) }
            }
            .padding(24)
            .frame(maxWidth: 570)
            .frame(maxWidth: .infinity)
        }
        .id(model.panel)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("panel-screen")
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(Theme.ink)
        .background(Theme.paper.ignoresSafeArea())
        .onChange(of: model.panel, initial: true) { _, panel in
            switch panel {
            case .paste:
                code = model.isolated ? (ProcessInfo.processInfo.environment["PHOTOKB_RULE_CODE"] ?? "") : ""
            default: break
            }
        }
        .alert(L.t("rule.deleteConfirm"), isPresented: Binding(
            get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }
        ), presenting: confirmDelete) { rule in
            Button(L.t("common.delete"), role: .destructive) { model.delete(rule) }
            Button(L.t("common.cancel"), role: .cancel) {}
        }
    }

    @ViewBuilder private var content: some View {
        switch model.panel {
        case .settings: settings
        case .ruleShare: CardShareView(model: model, milestone: false)
        case .milestone: CardShareView(model: model, milestone: true)
        case .paste: paste
        case .rulePreview: preview
        case .editRule:
            if let rule = model.editingRule {
                UpgradeEditor(model: model, rule: rule, isPDF: rule.specification.isPDF).id(rule.id)
            }
        case .library:
            PageHeading(title: "upgrade.library")
            ruleLibrary
        case .presets: UploadPresetsView(model: model)
        case .history: RecentTasksView(model: model)
        case .album: AlbumView(model: model)
        case .review: PhotoReviewView(model: model)
        case .specification: UpgradeEditor(model: model, isPDF: model.choosingPDFRecipe)
        case nil: EmptyView()
        }
    }

    private var settings: some View {
        Group {
            PageHeading(title: "settings.title")
            if model.latest != nil {
                Button(L.t("result.last")) { model.reviewLast() }
                    .buttonStyle(ActionStyle.secondary)
                    .accessibilityIdentifier("settings.last")
            }
            ruleLibrary
            if model.showsMilestone {
                Card(highlighted: true) {
                    Button(L.t("card.milestone")) { model.clearNotice(); model.panel = .milestone }
                        .buttonStyle(ActionStyle.secondary)
                        .accessibilityIdentifier("settings.milestone")
                    Button(L.t("card.hideMilestone")) { model.dismissMilestone() }
                        .buttonStyle(ActionStyle.quiet)
                        .accessibilityIdentifier("settings.hideMilestone")
                }
            }
            moreSettings
        }
    }

    private var ruleLibrary: some View {
        Group {
            Card {
                Label(L.t("upgrade.photoRule"), systemImage: "photo").font(.headline)
                ruleRows(pdf: false)
                Button { model.edit() } label: { Label(L.t("upgrade.make"), systemImage: "plus") }
                    .buttonStyle(ActionStyle.secondary)
                    .accessibilityIdentifier("settings.newRule")
            }
            Card {
                Label(L.t("upgrade.pdfRule"), systemImage: "doc.text").font(.headline)
                ruleRows(pdf: true)
                Button { model.edit(pdf: true) } label: { Label(L.t("upgrade.makePDF"), systemImage: "plus") }
                    .buttonStyle(ActionStyle.secondary)
                    .accessibilityIdentifier("settings.newPDFRule")
            }
            Card {
                Label(L.t("upgrade.importRecipe"), systemImage: "square.and.arrow.down").font(.headline)
                if model.isolated {
                    Button(L.t("rule.paste")) {
                        if let text = ProcessInfo.processInfo.environment["PHOTOKB_RULE_PASTE"] {
                            model.paste(text)
                        } else {
                            model.panel = .paste
                        }
                    }
                    .buttonStyle(ActionStyle.quiet)
                    .accessibilityIdentifier("settings.paste")
                } else {
                    PasteButton(payloadType: String.self) { strings in
                        if let text = strings.first { model.paste(text) }
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("settings.paste")
                }
                Button(L.t("rule.enter")) { model.clearNotice(); model.panel = .paste }
                    .buttonStyle(ActionStyle.quiet)
                    .accessibilityIdentifier("settings.enterCode")
                Button(L.t("rule.importFile"), action: importRuleFile)
                    .buttonStyle(ActionStyle.quiet)
                    .accessibilityIdentifier("settings.import")
                if model.isolated && (model.args.contains("-fixture-rule") || model.args.contains("-fixture-rule-v2")) {
                    Button(L.t("rule.importFixture")) { model.importFixtureRule() }
                        .buttonStyle(ActionStyle.quiet)
                        .accessibilityIdentifier("settings.importFixture")
                }
                if let recipe = model.selectedRecipe {
                    Button(L.t("card.title")) { model.shareRecipe(recipe) }
                        .buttonStyle(ActionStyle.quiet)
                        .accessibilityIdentifier("settings.shareRule")
                }
            }
        }
    }

    @ViewBuilder private func ruleRows(pdf: Bool) -> some View {
        ForEach(model.rules.filter { $0.specification.isPDF == pdf }) { rule in
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    model.apply(rule.specification)
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: pdf ? "doc.text" : "photo")
                            .foregroundStyle(pdf ? Theme.teal : Theme.blue)
                            .frame(width: 38, height: 38)
                            .background(pdf ? Theme.tealSoft : Theme.soft, in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(rule.name).font(.subheadline.bold())
                            Text(rule.specification.summary).font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("rule.apply.\(rule.name)")
                ruleActions(rule)
                Divider()
            }
        }
    }

    @ViewBuilder private func ruleActions(_ rule: CompressionRule) -> some View {
        let payload = RulePayload(recipe: rule.specification)
        ActionPair {
            Button(L.t("upgrade.sendRecipe")) { model.makeShare(rule: payload) }
                .buttonStyle(ActionStyle.quiet)
                .accessibilityIdentifier("rule.export.\(rule.name)")
        } second: {
            Button(L.t("upgrade.sendCode")) { model.makeShare(rule: payload, textOnly: true) }
                .buttonStyle(ActionStyle.quiet)
                .accessibilityIdentifier("rule.code.\(rule.name)")
        }
        HStack {
            Button(L.t("common.edit")) { model.edit(rule) }
                .buttonStyle(ActionStyle.menu)
                .accessibilityIdentifier("rule.edit.\(rule.name)")
            Spacer()
            Menu {
                Button(L.t("card.title")) { model.shareRecipe(rule.specification) }
                Button(L.t("common.delete"), role: .destructive) { confirmDelete = rule }
                    .accessibilityIdentifier("rule.delete.\(rule.name)")
            } label: {
                Label(L.t("upgrade.more"), systemImage: "ellipsis.circle")
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("rule.more.\(rule.name)")
        }
    }

    @ViewBuilder private var moreSettings: some View {
        Card {
            if model.appStoreURL != nil {
                Button(L.t("settings.shareApp")) { model.shareApp() }
                    .buttonStyle(ActionStyle.quiet)
                    .accessibilityIdentifier("settings.shareApp")
                if let url = model.appStoreURL,
                   let writeReview = URL(string: url.absoluteString + "?action=write-review") {
                    Link(L.t("settings.rate"), destination: writeReview)
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("settings.rate")
                }
            } else {
                Text(L.t("settings.storeUnavailable")).font(.footnote).foregroundStyle(Theme.muted)
            }
            Toggle(L.t("upgrade.archive"), isOn: Binding(get: { model.archiveEnabled }, set: model.setArchive))
                .accessibilityIdentifier("settings.archive")
            Button { model.showAlbum() } label: { Label(L.t("upgrade.album"), systemImage: "photo.on.rectangle") }
                .buttonStyle(ActionStyle.quiet).accessibilityIdentifier("settings.album")
        }
        Card {
            LazyVStack(alignment: .leading, spacing: 9) {
                MoreAppsSection(currentID: model.appStoreID, group: .compression)
            }
        }
        .tint(Theme.blue)
        Card {
            if let url = feedbackURL {
                Button {
                    openURL(url) { accepted in
                        if !accepted {
                            UIPasteboard.general.string = "2522855586@qq.com"
                            model.reportEmailCopied()
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.t("settings.feedback")).font(.subheadline.weight(.bold))
                        Text("2522855586@qq.com").font(.caption).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.feedback")
            }
            Divider()
            Text(L.t("settings.privacy")).font(.headline).accessibilityAddTraits(.isHeader)
            Text(L.t("settings.privacyBody")).font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    private var feedbackURL: URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = "2522855586@qq.com"
        components.queryItems = [URLQueryItem(name: "subject", value: "Compress Photo to KB: Uploads \(model.version) Feedback")]
        return components.url
    }

    private var paste: some View {
        Group {
            PageHeading(title: "rule.enter", subtitle: "rule.codeHelp")
            Card {
                TextField(L.t("rule.code"), text: $code)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("rule.code")
            }
            Button(L.t("rule.preview")) { model.paste(code) }
                .buttonStyle(ActionStyle.primary)
                .accessibilityIdentifier("rule.preview")
        }
    }

    private var preview: some View {
        Group {
            PageHeading(title: "rule.preview", subtitle: "rule.previewSubtitle")
            if let rule = model.ruleDraft {
                Card(highlighted: true) {
                    Text(rule.specification.summary)
                        .font(.title2.weight(.bold)).monospacedDigit()
                        .accessibilityIdentifier("rule.previewValue")
                }
                Button(L.t(model.hasRule(rule.specification) ? "rule.apply" : "upgrade.addApply")) { model.addAndApply(rule) }
                    .buttonStyle(ActionStyle.primary)
                    .accessibilityIdentifier("rule.apply")
                    .disabled(model.working)
                Button(L.t("rule.saveNamed")) { model.edit(from: .library, recipe: rule.specification) }
                    .buttonStyle(ActionStyle.quiet)
                    .accessibilityIdentifier("rule.saveNamed")
            }
        }
    }

}

extension View {
    func shareSheet(_ model: PhotoModel) -> some View {
        modifier(PanelShareModifier(model: model))
    }
}

private struct PanelShareModifier: ViewModifier {
    @ObservedObject var model: PhotoModel

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { model.panel != nil ? model.share : nil }, set: { model.share = $0 })) { request in
            DeliverySheet(request: request) { outcome in model.finishShare(request, outcome: outcome) }
                .interactiveDismissDisabled()
        }
    }
}
