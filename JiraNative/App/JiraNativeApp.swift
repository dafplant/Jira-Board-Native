import SwiftUI

@main
struct JiraNativeApp: App {
    @State private var settings = AppSettings()
    @State private var board = BoardStore()
    @State private var stars = StarStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(settings)
                .environment(board)
                .environment(stars)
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
                .environment(stars)
        }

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
