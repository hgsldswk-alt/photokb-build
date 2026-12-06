import AppIntents

struct PhotoKBShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CompressPhotosIntent(),
            phrases: ["用\(.applicationName)压缩到指定 KB"],
            shortTitle: "压缩到指定 KB",
            systemImageName: "arrow.down.right.and.arrow.up.left"
        )
    }
}
