import SwiftUI

@main
struct JiraNativeApp: App {
    @State private var settings = AppSettings()
    @State private var board = BoardStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(settings)
                .environment(board)
                .frame(minWidth: 720, minHeight: 480)
        }
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Refresh") { Task { await board.refreshIssues() } }
                    .keyboardShortcut("r")
            }
        }

        Settings {
            SettingsView()
                .environment(settings)
                .environment(board)
        }
    }
}
