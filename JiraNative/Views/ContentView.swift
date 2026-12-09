import SwiftUI

struct ContentView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(BoardStore.self) private var board
    @State private var lastTyped = ""

    var body: some View {
        Group {
            if settings.isComplete {
                BoardView()
                    // Reload whenever the connection settings change.
                    .task(id: "\(settings.email)|\(settings.baseURL)|\(settings.boardId)|\(settings.currentBoardId ?? 0)|\(settings.token.hashValue)") {
                        // Settings edits arrive per keystroke: wait for typing to pause before reloading.
                        // Picking a board in the switcher reloads straight away.
                        let typed = "\(settings.email)|\(settings.baseURL)|\(settings.boardId)|\(settings.token.hashValue)"
                        defer { lastTyped = typed }
                        if !board.columns.isEmpty && typed != lastTyped {
                            try? await Task.sleep(for: .milliseconds(800))
                            if Task.isCancelled { return }
                        }
                        board.configure(settings)
                        await board.load()
                    }
                    .task { await board.autoRefresh() }
            } else {
                ContentUnavailableView {
                    Label("Connect to Jira", systemImage: "key")
                } description: {
                    Text("Still needed in Settings: \(settings.missing.formatted(.list(type: .and))).")
                } actions: {
                    SettingsLink { Text("Open Settings…") }
                }
            }
        }
        .navigationTitle(board.boardName.isEmpty ? "Nira" : board.boardName)
        .navigationSubtitle(board.currentSprintName ?? "")
    }
}
