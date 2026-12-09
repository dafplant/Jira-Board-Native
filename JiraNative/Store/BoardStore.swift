import Foundation
import Observation

/// Board state: configuration, sprints, issues and filters. Mirrors `init`/`loadIssues` in the web app.
@Observable
final class BoardStore {
    static let refreshInterval: Duration = .seconds(15 * 60)
    /// Account id used for "Unassigned" in the people filter.
    static let unassigned = "none"

    var boardName = ""
    /// Names of every configured board, for the toolbar switcher.
    var boardNames: [Int: String] = [:]
    var me: JiraUser?
    var columns: [BoardColumn] = []
    var estField: String?
    var estLabel = "Estimate"
    /// nil: the board has no sprints (Kanban). Empty: a Scrum board with no active sprint.
    var sprints: [Sprint]? = []
    var sprintId: Int?
    var issues: [Issue] = [] { didSet { pruneStalePeople() } }

    var query = ""
    var onlyMine = UserDefaults.standard.bool(forKey: "filter.mine") {
        didSet { UserDefaults.standard.set(onlyMine, forKey: "filter.mine") }
    }
    /// Picked assignees (account ids, or `unassigned`). Empty means everyone.
    var people = Set(UserDefaults.standard.stringArray(forKey: "filter.people") ?? []) {
        didSet { UserDefaults.standard.set(Array(people), forKey: "filter.people") }
    }

    /// The issue shown in the inspector.
    var selectedKey: String?

    /// Cards dropped on a column while their transition runs: key → column index.
    var pendingMoves: [String: Int] = [:]
    /// Issues with a write in flight (dimmed on the board).
    var busyKeys: Set<String> = []

    var isLoading = false
    var error: String?
    var lastLoad: Date?

    private(set) var client: JiraClient?
    private var boardId = 0
    private var allBoardIds: [Int] = []

    func configure(_ settings: AppSettings) {
        client = settings.client
        allBoardIds = settings.boardIds
        let id = settings.currentBoardId ?? 0
        if id != boardId { boardId = id; restoreCache() }
    }

    // MARK: Loading

    func load() async {
        guard let client, boardId > 0 else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            async let board: Board = client.get("rest/agile/1.0/board/\(boardId)")
            async let conf: BoardConfiguration = client.get("rest/agile/1.0/board/\(boardId)/configuration")
            async let myself: JiraUser = client.get("rest/api/3/myself")
            let (b, c, m) = try await (board, conf, myself)
            boardName = b.name
            boardNames[boardId] = b.name
            await loadBoardNames(client)
            me = m
            estField = c.estimation?.field?.fieldId
            estLabel = c.estimation?.field?.displayName ?? "Estimate"
            columns = c.columnConfig.columns.map { BoardColumn(name: $0.name, statusIds: Set($0.statuses.map(\.id))) }

            do {
                sprints = try await client.pageAll("rest/agile/1.0/board/\(boardId)/sprint?state=active", as: Sprint.self)
            } catch let e as JiraError where e.status == 400 {
                sprints = nil // board doesn't support sprints (Kanban)
            }
            // Keep the sprint picked last time (from cache) if it's still active.
            if !(sprints ?? []).contains(where: { $0.id == sprintId }) { sprintId = sprints?.first?.id }
            try await fetchIssues()
            error = nil
        } catch {
            // With a cached board on screen this shows as a banner, not a blank page.
            self.error = columns.isEmpty ? error.localizedDescription : "Couldn't refresh board: \(error.localizedDescription)"
        }
    }

    /// Names for the other boards in the switcher. A board that fails to load shows by its ID.
    private func loadBoardNames(_ client: JiraClient) async {
        let missing = allBoardIds.filter { boardNames[$0] == nil }
        guard !missing.isEmpty else { return }
        await withTaskGroup(of: Board?.self) { group in
            for id in missing {
                group.addTask { try? await client.get("rest/agile/1.0/board/\(id)") as Board }
            }
            for await b in group { if let b { boardNames[b.id] = b.name } }
        }
    }

    func refreshIssues() async {
        guard !isLoading, !columns.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            try await fetchIssues()
            error = nil
        } catch {
            self.error = "Refresh failed: \(error.localizedDescription)"
        }
    }

    private func fetchIssues() async throws {
        guard let client else { return }
        let fields = ["summary", "status", "assignee", "issuetype", "priority", "parent", "labels", estField]
            .compactMap { $0 }.joined(separator: ",")
        let path: String
        if let sprintId {
            path = "rest/agile/1.0/board/\(boardId)/sprint/\(sprintId)/issue?fields=\(fields)"
        } else if sprints == nil {
            let jql = "statusCategory != Done OR resolved >= -14d"
                .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(["=", "&", "+"]))!
            path = "rest/agile/1.0/board/\(boardId)/issue?fields=\(fields)&jql=\(jql)"
        } else {
            issues = []
            return
        }
        issues = try await client.pageAll(path, as: Issue.self)
        lastLoad = .now
        saveCache()
    }

    /// Reloads issues every 15 minutes while the task is alive (tie it to the view with `.task`).
    func autoRefresh() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.refreshInterval)
            if Task.isCancelled { return }
            await refreshIssues()
        }
    }

    // MARK: Cache
    // The last loaded board, drawn instantly on launch while the fresh copy loads.

    private struct Cache: Codable {
        static let version = 1
        var v: Int
        var boardId: Int
        var boardName: String
        var me: JiraUser?
        var estField: String?
        var estLabel: String
        var sprints: [Sprint]?
        var sprintId: Int?
        var columns: [BoardColumn]
        var issues: [Issue]
        var lastLoad: Date?
    }

    private static var cacheURL: URL {
        URL.applicationSupportDirectory.appending(path: "JiraNative/board-cache.json")
    }

    /// One cache file per board, so switching boards draws instantly too.
    private var cacheURL: URL {
        Self.cacheURL.deletingLastPathComponent().appending(path: "board-cache-\(boardId).json")
    }

    func saveCache() {
        let cache = Cache(v: Cache.version, boardId: boardId, boardName: boardName, me: me, estField: estField,
                          estLabel: estLabel, sprints: sprints, sprintId: sprintId, columns: columns,
                          issues: issues, lastLoad: lastLoad)
        do {
            let url = cacheURL
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(cache).write(to: url, options: .atomic)
        } catch {
            // No cache just means no instant load next launch.
        }
    }

    private func restoreCache() {
        // Falls back to the single-board cache from before multi-board support (checked by boardId below).
        guard let data = (try? Data(contentsOf: cacheURL)) ?? (try? Data(contentsOf: Self.cacheURL)),
              let c = try? JSONDecoder().decode(Cache.self, from: data),
              c.v == Cache.version, c.boardId == boardId else {
            boardName = ""; columns = []; issues = []; sprints = []; sprintId = nil; lastLoad = nil
            return
        }
        boardName = c.boardName
        me = c.me
        estField = c.estField
        estLabel = c.estLabel
        sprints = c.sprints
        sprintId = c.sprintId
        columns = c.columns
        issues = c.issues
        lastLoad = c.lastLoad
    }

    // MARK: Filtering

    var hasFilters: Bool { !query.isEmpty || onlyMine || !people.isEmpty }

    func clearFilters() {
        query = ""
        onlyMine = false
        people = []
    }

    func isVisible(_ issue: Issue) -> Bool {
        let f = issue.fields
        if onlyMine && f.assignee?.accountId != me?.accountId { return false }
        if !people.isEmpty && !people.contains(f.assignee?.accountId ?? Self.unassigned) { return false }
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace)
        if !terms.isEmpty {
            let hay = "\(issue.key) \(f.summary) \(f.labels.joined(separator: " ")) \(f.parent?.fields?.summary ?? "")".lowercased()
            if !terms.allSatisfy({ hay.contains($0) }) { return false }
        }
        return true
    }

    func columnIndex(_ issue: Issue) -> Int? {
        if let pending = pendingMoves[issue.key] { return pending }
        return columns.firstIndex { $0.statusIds.contains(issue.fields.status.id) }
    }

    /// Visible issues grouped by column, keeping Jira's order.
    var issuesByColumn: [[Issue]] {
        var cols = Array(repeating: [Issue](), count: columns.count)
        for issue in issues where isVisible(issue) {
            if let i = columnIndex(issue) { cols[i].append(issue) }
        }
        return cols
    }

    func estimate(for issue: Issue) -> String? {
        guard let estField else { return nil }
        return JiraDuration.estimate(issue.fields.extra[estField], field: estField)
    }

    var currentSprintName: String? {
        sprints?.first { $0.id == sprintId }?.name
    }

    // MARK: People

    struct Person: Identifiable {
        var id: String
        var user: JiraUser?
        var count: Int
        var name: String { user?.displayName ?? "Unassigned" }
    }

    /// Everyone with issues on the board: me first, then A–Z, Unassigned last.
    var boardPeople: [Person] { Self.people(in: issues, meId: me?.accountId) }

    /// Everyone assigned to `issues`, with counts: me first, then A–Z, Unassigned last.
    static func people(in issues: [Issue], meId: String?) -> [Person] {
        var byId: [String: Person] = [:]
        for issue in issues {
            let user = issue.fields.assignee
            let id = user?.accountId ?? Self.unassigned
            byId[id, default: Person(id: id, user: user, count: 0)].count += 1
        }
        return byId.values.sorted { a, b in
            if (a.id == meId) != (b.id == meId) { return a.id == meId }
            if (a.id == Self.unassigned) != (b.id == Self.unassigned) { return b.id == Self.unassigned }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    var peopleLabel: String { Self.label(for: people, among: boardPeople) }

    static func label(for selection: Set<String>, among people: [Person]) -> String {
        let picked = people.filter { selection.contains($0.id) }
        switch picked.count {
        case 0: return "Everyone"
        case 1: return picked[0].name
        default: return "\(picked.count) people"
        }
    }

    /// Drop picks for people with nothing on the board, so the board can't get stuck empty
    /// with no avatar left to un-toggle.
    private func pruneStalePeople() {
        guard !people.isEmpty, !issues.isEmpty else { return }
        let present = Set(issues.map { $0.fields.assignee?.accountId ?? Self.unassigned })
        let kept = people.intersection(present)
        if kept != people { people = kept }
    }
}
