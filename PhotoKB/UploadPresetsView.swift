import SwiftUI

struct UploadPreset: Identifiable {
    let id: String
    let icon: String
    let specification: PhotoSpecification

    init(_ id: String, _ icon: String, kb: Int, width: Int, height: Int, mode: ResizeMode = .exact) {
        self.id = id
        self.icon = icon
        specification = PhotoSpecification(maximumBytes: kb * 1_000, mode: mode, width: width, height: height)
    }

    static let defaults: [Self] = [
        .init("passport", "person.text.rectangle", kb: 50, width: 600, height: 600),
        .init("application", "list.clipboard", kb: 100, width: 600, height: 800, mode: .fit),
        .init("email", "envelope", kb: 1_000, width: 1_600, height: 1_200, mode: .fit),
        .init("job", "briefcase", kb: 200, width: 600, height: 600),
        .init("exam", "graduationcap", kb: 50, width: 300, height: 400),
        .init("listing", "tag", kb: 500, width: 1_200, height: 1_200, mode: .fit),
        .init("document", "doc.text.viewfinder", kb: 500, width: 1_600, height: 2_000, mode: .fit),
        .init("profile", "person.crop.circle", kb: 100, width: 400, height: 400)
    ]
}

struct UploadPresetsView: View {
    @ObservedObject var model: PhotoModel

    var body: some View {
        Card(highlighted: true, hero: true) {
            PageHeading(title: "preset.title", subtitle: "preset.hint")
        }
        ActionPair {
            Button { model.edit(from: .library) } label: {
                IconTile(title: "preset.saveCurrent", icon: "plus.square")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("presets.save")
        } second: {
            Button { model.panel = .library } label: {
                IconTile(title: "preset.mine", icon: "tray.full", color: Theme.teal, fill: Theme.tealSoft)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("presets.library")
        }
        Card {
            ForEach(UploadPreset.defaults) { preset in
                presetRow(preset)
                if preset.id != UploadPreset.defaults.last?.id { Divider() }
            }
        }
    }

    private func presetRow(_ preset: UploadPreset) -> some View {
        let spec = preset.specification
        let selected = model.specification?.normalized == spec.normalized
        let color = spec.mode == .exact ? Theme.blue : Theme.teal
        let fill = spec.mode == .exact ? Theme.soft : Theme.tealSoft
        return Button {
            model.apply(Recipe(photo: spec))
        } label: {
            HStack(spacing: 10) {
                Image(systemName: preset.icon)
                    .foregroundStyle(color)
                    .frame(width: 38, height: 38)
                    .background(fill, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L.t("preset.scene." + preset.id)).font(.subheadline.bold())
                    Text(details(spec)).font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.teal).accessibilityHidden(true)
                }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("presets.apply." + preset.id)
    }

    private func details(_ spec: PhotoSpecification) -> String {
        let dimensions = L.f("result.pixels", L.integer(spec.width), L.integer(spec.height))
        let bounds = spec.mode == .fit ? "≤ " + dimensions : dimensions
        return "≤ " + L.uploadSize(spec.maximumBytes ?? 0) + " · " + bounds + " · " + spec.format.rawValue
    }
}
