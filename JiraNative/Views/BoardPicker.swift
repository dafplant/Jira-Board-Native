import SwiftUI

/// Every board the account can see, with checkboxes. Ticked boards show in the board switcher.
struct BoardPicker: View {
    @Environment(AppSettings.self) private var settings
    @Environment(BoardStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var boards: [Board] = []
    @State private var query = ""
    @State private var isLoading = false
    @State private var error: String?

    private var shown: [Board] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return boards }
        return boards.filter { b in
            let hay = "\(b.name) \(b.place ?? "") \(b.location?.projectKey ?? "") \(b.id)".lowercased()
            return terms.allSatisfy { hay.contains($0) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Search boards", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(12)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text(settings.boardIds.count == 1 ? "1 board picked" : "\(settings.boardIds.count) boards picked")
                    .font(.ui(.caption)).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction).pointerStyle(.link)
            }
            .padding(12)
        }
        .frame(width: 440, height: 480)
        .task { await load() }
    }

    @ViewBuilder private var content: some View {
        if boards.isEmpty {
            if isLoading {
                ProgressView("Loading boards…")
            } else if let error {
                ContentUnavailableView {
                    Label("Couldn't load boards", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") { Task { await load() } }.pointerStyle(.link)
                }
            } else {
                ContentUnavailableView("No boards found.", systemImage: "rectangle.split.3x1")
            }
        } else if shown.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            List(shown, id: \.id) { board in
                Toggle(isOn: Binding(
                    get: { settings.boardIds.contains(board.id) },
                    set: { settings.setBoard(board.id, on: $0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(board.name)
                        Text([board.place, board.type?.capitalized, "#\(board.id)"].compactMap { $0 }.joined(separator: " · "))
                            .font(.ui(.caption)).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
                .padding(.vertical, 2)
            }
        }
    }

    /// Ticked boards first (in pick order), then the rest A–Z.
    private func load() async {
        guard let client = settings.connectionClient else {
            error = "Fill in the Jira site, email and API token first."
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let all = try await client.pageAll("rest/agile/1.0/board", as: Board.self)
            for b in all { store.boardNames[b.id] = b.name } // names for the switcher and Settings
            let picked = settings.boardIds
            boards = all.sorted { a, b in
                let ia = picked.firstIndex(of: a.id), ib = picked.firstIndex(of: b.id)
                if let ia, let ib { return ia < ib }
                if (ia == nil) != (ib == nil) { return ia != nil }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
