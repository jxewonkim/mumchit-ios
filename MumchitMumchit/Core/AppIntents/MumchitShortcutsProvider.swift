import AppIntents

struct MumchitShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartBreakIntent(),
            phrases: [
                "\(.applicationName)에서 멈칫",
                "\(.applicationName) 브레이크 시작"
            ],
            shortTitle: "멈칫 시작",
            systemImageName: "pause.circle.fill"
        )
    }

    static var shortcutTileColor: ShortcutTileColor {
        .red
    }
}
