import SwiftUI

@main
struct JiraNativeApp: App {
    @State private var settings: AppSettings
    @State private var board = BoardStore()
    @State private var stars = StarStore()
    @State private var details: DetailStore
    @State private var inbox: InboxStore

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _details = State(initialValue: DetailStore(settings: settings))
        let inbox = InboxStore(settings: settings)
        _inbox = State(initialValue: inbox)
        // Poll from launch, whether or not any window or the menu is open.
        Task { @MainActor in inbox.start() }
    }

    var body: some Scene {
        WindowGroup(id: "board") {
            ContentView()
                .environment(settings)
                .environment(board)
                .environment(stars)
                .environment(details)
                .frame(minWidth: 720, minHeight: 480)
                .uiScaled()
                .tint(Theme.accent)
        }
        .commands {
            TextSizeCommands()
            CommandGroup(after: .toolbar) {
                Button("Refresh") { Task { await board.refreshIssues() } }
                    .keyboardShortcut("r")
            }
            CommandGroup(after: .windowArrangement) {
                OpenStarredButton()
            }
        }

        Window("Starred", id: "starred") {
            StarredView()
                .uiScaled()
                .tint(Theme.accent)
                .environment(settings)
                .environment(board)
                .environment(stars)
                .environment(details)
        }

        // One window per issue, opened from a card's context menu or the Starred list,
        // or as a tab of the board window (`IssueTabs`).
        WindowGroup("Issue", id: "issue", for: String.self) { $key in
            if let current = key {
                IssueDetailView(key: current, onOpen: { key = $0 })
                    .environment(settings)
                    .environment(board)
                    .environment(stars)
                    .environment(details)
                    .frame(minWidth: 480, minHeight: 420)
                    .uiScaled()
                    .tint(Theme.accent)
                    .navigationTitle(current)
                    .background(TabJoiner())
            }
        }
        .defaultSize(width: 640, height: 760)

        Settings {
            SettingsView()
                .uiScaled()
                .environment(settings)
                .environment(board)
        }

        MenuBarExtra {
            MenuBarView()
                .uiScaled()
                .environment(settings)
                .environment(inbox)
        } label: {
            MenuBarLabel()
                .environment(inbox)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct OpenStarredButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Starred") { openWindow(id: "starred") }
            .keyboardShortcut("s", modifiers: [.command, .shift])
    }
}
