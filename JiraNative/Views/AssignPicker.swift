import SwiftUI

/// Assignee popover. Empty search shows quick picks (me, the reporter, people on the board);
/// typing searches Jira for people who can be assigned the issue.
struct AssignPicker: View {
    let key: String
    let current: JiraUser?
    let reporter: JiraUser?
    let pick: (JiraUser?) -> Void

    @Environment(BoardStore.self) private var board
    @State private var query = ""
    @State private var results: [JiraUser]?
    @State private var searchError: String?

    private var suggested: [JiraUser] {
        let onBoard = board.boardPeople.compactMap(\.user)
        return ([board.me, reporter].compactMap { $0 } + onBoard)
    }

    private var shown: [JiraUser] {
        var seen: Set<String> = [current?.accountId ?? ""]
        return (results ?? suggested).filter { seen.insert($0.accountId).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Search people…", text: $query)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if let first = shown.first { pick(first) } }
            Text(searchError ?? (results == nil ? "Suggested" : "Search results"))
                .font(.ui(.caption))
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if shown.isEmpty {
                        Text("No matches").foregroundStyle(.secondary).padding(6)
                    }
                    ForEach(shown, id: \.accountId) { user in
                        row(user) {
                            Text(user.displayName)
                            if user.accountId == board.me?.accountId { Text("(me)").foregroundStyle(.secondary) }
                        }
                    }
                    if current != nil {
                        Divider().padding(.vertical, 4)
                        row(nil) { Text("Unassign") }
                    }
                }
            }
            .frame(maxHeight: 280)
        }
        .padding(10)
        .frame(width: 280)
        .task(id: query) { await search() }
    }

    private func row<Label: View>(_ user: JiraUser?, @ViewBuilder label: () -> Label) -> some View {
        Button { pick(user) } label: {
            HStack(spacing: 8) {
                AvatarView(user: user, size: 22)
                label()
                Spacer()
            }
            .contentShape(Rectangle())
            .padding(.vertical, 4).padding(.horizontal, 6)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { results = nil; searchError = nil; return }
        try? await Task.sleep(for: .milliseconds(200)) // wait for typing to pause
        if Task.isCancelled { return }
        do {
            let found = try await board.assignableUsers(key, query: q)
            if Task.isCancelled { return }
            results = found
            searchError = nil
        } catch {
            if Task.isCancelled { return }
            results = []
            searchError = "Search failed: \(error.localizedDescription)"
        }
    }
}
