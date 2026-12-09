import SwiftUI

/// The board's backlog: future sprints, then the unplanned backlog, as a list.
/// Opened as a tab of the board window (⇧⌘B); fetched fresh each time it opens.
struct BacklogView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(BoardStore.self) private var board
    @Environment(StarStore.self) private var stars
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow

    private struct Bucket: Identifiable {
        var id: String
        var title: String
        var issues: [Issue]
    }

    @State private var groups: [Bucket] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var query = ""
    @State private var collapsed: Set<String> = []
    /// Picked assignees (account ids, or `BoardStore.unassigned`). Empty means everyone.
    @State private var people = Set(UserDefaults.standard.stringArray(forKey: "backlog.people") ?? [])
    @State private var showPeople = false

    private var backlogPeople: [BoardStore.Person] {
        BoardStore.people(in: groups.flatMap(\.issues), meId: board.me?.accountId)
    }

    var body: some View {
        content
            .frame(minWidth: 560, minHeight: 360)
            .navigationTitle("Backlog")
            .navigationSubtitle(board.boardName)
            .searchable(text: $query, placement: .toolbar, prompt: "Filter backlog")
            .toolbar {
                Button { showPeople.toggle() } label: {
                    Label(BoardStore.label(for: people, among: backlogPeople),
                          systemImage: people.isEmpty ? "person.2" : "person.2.fill")
                        .labelStyle(.titleAndIcon)
                }
                .help("Filter by assignee").pointerStyle(.link)
                .popover(isPresented: $showPeople, arrowEdge: .bottom) {
                    PeoplePicker(people: backlogPeople, selection: $people, meId: board.me?.accountId)
                }
                Button { Task { await load() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .disabled(isLoading).help("Refresh").pointerStyle(.link)
            }
            .task(id: settings.boardId) { await load() }
            .onChange(of: people) { UserDefaults.standard.set(Array(people), forKey: "backlog.people") }
    }

    @ViewBuilder private var content: some View {
        if groups.isEmpty {
            if isLoading {
                ProgressView("Loading backlog…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                ContentUnavailableView {
                    Label("Couldn't load backlog", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") { Task { await load() } }.pointerStyle(.link)
                }
            } else {
                ContentUnavailableView("The backlog is empty.", systemImage: "tray")
            }
        } else {
            List {
                if let error {
                    Text(error).font(.ui(.caption)).foregroundStyle(.red)
                }
                ForEach(groups) { group in
                    let shown = group.issues.filter(matches)
                    Section(isExpanded: expanded(group.id)) {
                        ForEach(shown) { row($0) }
                    } header: {
                        Text("\(group.title) (\(shown.count == group.issues.count ? "\(shown.count)" : "\(shown.count) of \(group.issues.count)"))")
                    }
                }
            }
        }
    }

    private func expanded(_ id: String) -> Binding<Bool> {
        Binding { !collapsed.contains(id) } set: { open in
            if open { collapsed.remove(id) } else { collapsed.insert(id) }
        }
    }

    private func matches(_ issue: Issue) -> Bool {
        if !people.isEmpty && !people.contains(issue.fields.assignee?.accountId ?? BoardStore.unassigned) { return false }
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return true }
        let f = issue.fields
        let hay = "\(issue.key) \(f.summary) \(f.labels.joined(separator: " ")) \(f.parent?.fields?.summary ?? "") \(f.assignee?.displayName ?? "")".lowercased()
        return terms.allSatisfy { hay.contains($0) }
    }

    private func row(_ issue: Issue) -> some View {
        let f = issue.fields
        let type = f.issuetype?.name ?? ""
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3)
                .fill(issueTypeColors[type.lowercased()] ?? .gray)
                .frame(width: UIScale.pt(12), height: UIScale.pt(12))
                .help(type)
            Text(issue.key).font(.ui(.callout).monospaced()).foregroundStyle(Theme.muted)
            Text(f.summary).lineLimit(1)
            if stars.isStarred(issue.key) {
                Image(systemName: "star.fill").font(.ui(.caption2)).foregroundStyle(Theme.star).help("Starred")
            }
            Spacer(minLength: 8)
            if let parent = f.parentLabel {
                Text(parent).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
            }
            if let est = board.estimate(for: issue) {
                Text(est)
                    .font(.ui(.caption).monospacedDigit())
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Theme.panel, in: Capsule())
                    .help(board.estLabel)
            }
            Text(f.status.name)
                .font(.ui(.caption))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 3))
            AvatarView(user: f.assignee, size: 20)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture { IssueTabs.open(issue.key, with: openWindow) }
        .pointerStyle(.link)
        .contextMenu {
            Button("Open in New Tab") { IssueTabs.open(issue.key, with: openWindow) }
            Button("Open in New Window") { openWindow(id: "issue", value: issue.key) }
            if let url = jiraURL(issue.key) { Button("Open in Jira") { openURL(url) } }
            Button(stars.isStarred(issue.key) ? "Unstar" : "Star") { stars.toggle(issue) }
            Button("Copy Key") { copy(issue.key) }
            if let url = jiraURL(issue.key) { Button("Copy Link") { copy(url.absoluteString) } }
        }
    }

    private func jiraURL(_ key: String) -> URL? {
        settings.siteURL?.appending(path: "browse/\(key)")
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Loading

    /// Future sprints (in Jira's order), then the backlog proper. Jira's backlog endpoint
    /// leaves out issues already planned into a sprint, so nothing shows twice.
    private func load() async {
        guard let client = settings.client,
              let boardId = Int(settings.boardId.trimmingCharacters(in: .whitespaces)), boardId > 0 else { return }
        isLoading = true
        defer { isLoading = false }
        let fields = ["summary", "status", "assignee", "issuetype", "priority", "parent", "labels", board.estField]
            .compactMap { $0 }.joined(separator: ",")
        do {
            let future: [Sprint]
            do {
                future = try await client.pageAll("rest/agile/1.0/board/\(boardId)/sprint?state=future", as: Sprint.self)
            } catch let e as JiraError where e.status == 400 {
                future = [] // Kanban: no sprints
            }
            var loaded = try await withThrowingTaskGroup(of: (Int, Bucket).self) { group in
                for (i, sprint) in future.enumerated() {
                    group.addTask {
                        let issues = try await client.pageAll(
                            "rest/agile/1.0/board/\(boardId)/sprint/\(sprint.id)/issue?fields=\(fields)", as: Issue.self)
                        return (i, Bucket(id: "sprint-\(sprint.id)", title: sprint.name, issues: issues))
                    }
                }
                var out: [(Int, Bucket)] = []
                for try await item in group { out.append(item) }
                return out.sorted { $0.0 < $1.0 }.map(\.1)
            }
            let backlog = try await client.pageAll("rest/agile/1.0/board/\(boardId)/backlog?fields=\(fields)", as: Issue.self)
            loaded.append(Bucket(id: "backlog", title: "Backlog", issues: backlog))
            groups = loaded
            error = nil
            // Drop picks for people with nothing in the backlog, so it can't get stuck filtered
            // with no checkbox left to untick.
            let present = Set(loaded.flatMap(\.issues).map { $0.fields.assignee?.accountId ?? BoardStore.unassigned })
            if !present.isEmpty { people.formIntersection(present) }
        } catch let e as JiraError where e.status == 400 && groups.isEmpty {
            error = "This board has no backlog. (\(e.message))"
        } catch {
            self.error = groups.isEmpty ? error.localizedDescription : "Refresh failed: \(error.localizedDescription)"
        }
    }
}
