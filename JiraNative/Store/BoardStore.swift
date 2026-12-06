import Foundation
import Observation

/// Board state: configuration, sprints, issues and filters. Mirrors `init`/`loadIssues` in the web app.
@Observable
final class BoardStore {
    static let refreshInterval: Duration = .seconds(15 * 60)

    var boardName = ""
    var me: JiraUser?
    var columns: [BoardColumn] = []
    var estField: String?
    var estLabel = "Estimate"
    /// nil: the board has no sprints (Kanban). Empty: a Scrum board with no active sprint.
    var sprints: [Sprint]? = []
    var sprintId: Int?
    var issues: [Issue] = []

    var query = ""
    var onlyMine = UserDefaults.standard.bool(forKey: "filter.mine") {
        didSet { UserDefaults.standard.set(onlyMine, forKey: "filter.mine") }
    }

    var isLoading = false
    var error: String?
    var lastLoad: Date?

    private var client: JiraClient?
    private var boardId = 0

    func configure(_ settings: AppSettings) {
        client = settings.client
        boardId = Int(settings.boardId.trimmingCharacters(in: .whitespaces)) ?? 0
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
            me = m
            estField = c.estimation?.field?.fieldId
            estLabel = c.estimation?.field?.displayName ?? "Estimate"
            columns = c.columnConfig.columns.map { BoardColumn(name: $0.name, statusIds: Set($0.statuses.map(\.id))) }

            do {
                sprints = try await client.pageAll("rest/agile/1.0/board/\(boardId)/sprint?state=active", as: Sprint.self)
            } catch let e as JiraError where e.status == 400 {
                sprints = nil // board doesn't support sprints (Kanban)
            }
            if !(sprints ?? []).contains(where: { $0.id == sprintId }) { sprintId = sprints?.first?.id }
            try await fetchIssues()
            error = nil
        } catch {
            self.error = error.localizedDescription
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
    }

    /// Reloads issues every 15 minutes while the task is alive (tie it to the view with `.task`).
    func autoRefresh() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.refreshInterval)
            if Task.isCancelled { return }
            await refreshIssues()
        }
    }

    // MARK: Filtering

    var hasFilters: Bool { !query.isEmpty || onlyMine }

    func isVisible(_ issue: Issue) -> Bool {
        let f = issue.fields
        if onlyMine && f.assignee?.accountId != me?.accountId { return false }
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace)
        if !terms.isEmpty {
            let hay = "\(issue.key) \(f.summary) \(f.labels.joined(separator: " ")) \(f.parent?.fields?.summary ?? "")".lowercased()
            if !terms.allSatisfy({ hay.contains($0) }) { return false }
        }
        return true
    }

    func columnIndex(_ issue: Issue) -> Int? {
        columns.firstIndex { $0.statusIds.contains(issue.fields.status.id) }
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
}
