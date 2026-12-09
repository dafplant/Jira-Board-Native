import Foundation

nonisolated struct JiraUser: Codable, Hashable, Sendable {
    var accountId: String
    var displayName: String
    var avatarUrls: [String: String]?
    /// "atlassian" for people; apps and customers have other types.
    var accountType: String?

    var avatarURL: URL? { avatarUrls?["48x48"].flatMap(URL.init(string:)) }
}

nonisolated struct Board: Codable, Hashable, Sendable {
    nonisolated struct Location: Codable, Hashable, Sendable {
        var projectKey: String?
        var projectName: String?
        var displayName: String?
    }
    var id: Int
    var name: String
    /// "scrum", "kanban" or "simple".
    var type: String?
    var location: Location?

    /// The board's project, for telling same-named boards apart.
    var place: String? { location?.projectName ?? location?.displayName }
}

nonisolated struct BoardConfiguration: Codable, Sendable {
    nonisolated struct ColumnConfig: Codable, Sendable {
        nonisolated struct Column: Codable, Sendable {
            nonisolated struct StatusRef: Codable, Sendable { var id: String }
            var name: String
            var statuses: [StatusRef]
        }
        var columns: [Column]
    }
    nonisolated struct Estimation: Codable, Sendable {
        nonisolated struct Field: Codable, Sendable {
            var fieldId: String
            var displayName: String?
        }
        var field: Field?
    }
    var columnConfig: ColumnConfig
    var estimation: Estimation?
}

nonisolated struct Sprint: Codable, Hashable, Identifiable, Sendable {
    var id: Int
    var name: String
    var state: String?
}

/// One page of a paged Jira response. Agile endpoints use `values` or `issues`.
nonisolated struct Page<Item: Codable & Sendable>: Codable, Sendable {
    var startAt: Int?
    var maxResults: Int?
    var total: Int?
    var isLast: Bool?
    var values: [Item]?
    var issues: [Item]?

    var items: [Item] { values ?? issues ?? [] }
}

nonisolated struct BoardColumn: Codable, Hashable, Sendable {
    var name: String
    var statusIds: Set<String>
}

nonisolated struct Issue: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var key: String
    var fields: IssueFields
}

nonisolated struct IssueFields: Codable, Hashable, Sendable {
    nonisolated struct Status: Codable, Hashable, Sendable {
        nonisolated struct Category: Codable, Hashable, Sendable { var key: String? }
        var id: String
        var name: String
        var statusCategory: Category?
    }
    nonisolated struct Named: Codable, Hashable, Sendable {
        var id: String?
        var name: String
    }
    nonisolated struct Parent: Codable, Hashable, Sendable {
        nonisolated struct Fields: Codable, Hashable, Sendable { var summary: String? }
        var key: String
        var fields: Fields?
    }

    var summary: String
    var status: Status
    var assignee: JiraUser?
    var issuetype: Named?
    var priority: Named?
    var parent: Parent?
    var labels: [String]
    /// Every field not modelled above (estimate, custom fields), keyed by field id.
    var extra: [String: JSONValue]

    private nonisolated struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
    private static let known: Set<String> = ["summary", "status", "assignee", "issuetype", "priority", "parent", "labels"]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        summary = try c.decodeIfPresent(String.self, forKey: Key(stringValue: "summary")) ?? ""
        status = try c.decode(Status.self, forKey: Key(stringValue: "status"))
        assignee = try c.decodeIfPresent(JiraUser.self, forKey: Key(stringValue: "assignee"))
        issuetype = try c.decodeIfPresent(Named.self, forKey: Key(stringValue: "issuetype"))
        priority = try c.decodeIfPresent(Named.self, forKey: Key(stringValue: "priority"))
        parent = try c.decodeIfPresent(Parent.self, forKey: Key(stringValue: "parent"))
        labels = try c.decodeIfPresent([String].self, forKey: Key(stringValue: "labels")) ?? []
        var extra: [String: JSONValue] = [:]
        for key in c.allKeys where !Self.known.contains(key.stringValue) {
            extra[key.stringValue] = try c.decode(JSONValue.self, forKey: key)
        }
        self.extra = extra
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(summary, forKey: Key(stringValue: "summary"))
        try c.encode(status, forKey: Key(stringValue: "status"))
        try c.encodeIfPresent(assignee, forKey: Key(stringValue: "assignee"))
        try c.encodeIfPresent(issuetype, forKey: Key(stringValue: "issuetype"))
        try c.encodeIfPresent(priority, forKey: Key(stringValue: "priority"))
        try c.encodeIfPresent(parent, forKey: Key(stringValue: "parent"))
        try c.encode(labels, forKey: Key(stringValue: "labels"))
        for (k, v) in extra { try c.encode(v, forKey: Key(stringValue: k)) }
    }

    var isDone: Bool { status.statusCategory?.key == "done" }
    var parentLabel: String? { parent.map { $0.fields?.summary ?? $0.key } }
}
