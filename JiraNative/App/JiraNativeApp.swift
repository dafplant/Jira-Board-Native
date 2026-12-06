import SwiftUI

@main
struct JiraNativeApp: App {
    @State private var settings: AppSettings
    @State private var board = BoardStore()
    @State private var stars = StarStore()
    @State private var details: DetailStore

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _details = State(initialValue: DetailStore(settings: settings))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(settings)
                .environment(board)
                .environment(stars)
                .environment(details)
                .frame(minWidth: 720, minHeight: 480)
        }
        .commands {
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
                .environment(settings)
                .environment(board)
                .environment(stars)
                .environment(details)
        }

        // One window per issue, opened from a card's context menu or the Starred list.
        WindowGroup("Issue", id: "issue", for: String.self) { $key in
            if let current = key {
                IssueDetailView(key: current, onOpen: { key = $0 })
                    .environment(settings)
                    .environment(board)
                    .environment(stars)
                    .environment(details)
                    .frame(minWidth: 480, minHeight: 420)
                    .navigationTitle(current)
            }
        }
        .defaultSize(width: 640, height: 760)

        Settings {
            SettingsView()
                .environment(settings)
                .environment(board)
        }
    }
}

private struct OpenStarredButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Starred") { openWindow(id: "starred") }
            .keyboardShortcut("s", modifiers: [.command, .shift])
    }
}
