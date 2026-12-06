import Foundation

/// An issue as the detail view needs it: the board fields plus comments, attachments,
/// reporter and time tracking. Description and rich-text fields stay in `issue.fields.extra` as ADF.
nonisolated struct IssueDetail: Decodable, Sendable {
    var issue: Issue
    var comments: [Comment]
    var attachments: [Attachment]
    var reporter: JiraUser?
    var timeTracking: TimeTracking?

    private nonisolated struct Extras: Decodable {
        nonisolated struct Fields: Decodable {
            nonisolated struct CommentPage: Decodable { var comments: [Comment] }
            var comment: CommentPage?
            var attachment: [Attachment]?
            var reporter: JiraUser?
            var timetracking: TimeTracking?
        }
        var fields: Fields
    }

    init(from decoder: Decoder) throws {
        issue = try Issue(from: decoder)
        let x = try Extras(from: decoder).fields
        comments = x.comment?.comments ?? []
        attachments = x.attachment ?? []
        reporter = x.reporter
        // Jira returns an empty object when time tracking has never been used.
        timeTracking = x.timetracking.flatMap { $0.isEmpty ? nil : $0 }
    }
}

nonisolated struct Comment: Codable, Identifiable, Sendable {
    var id: String
    var author: JiraUser?
    var body: JSONValue?
    var created: String
    var updated: String?
}

nonisolated struct Attachment: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var filename: String
    var mimeType: String?
    var size: Int?

    var isImage: Bool { mimeType?.hasPrefix("image/") == true }
}

nonisolated struct TimeTracking: Codable, Sendable {
    var originalEstimateSeconds: Int?
    var remainingEstimateSeconds: Int?
    var timeSpentSeconds: Int?
    var timeSpent: String?
    var remainingEstimate: String?

    var isEmpty: Bool {
        originalEstimateSeconds == nil && remainingEstimateSeconds == nil && timeSpentSeconds == nil
    }
}

/// An entry from /rest/api/3/field.
nonisolated struct JiraField: Decodable, Sendable {
    nonisolated struct Schema: Decodable, Sendable { var custom: String? }
    var id: String
    var name: String
    var schema: Schema?

    var isRichText: Bool { schema?.custom?.hasSuffix(":textarea") == true }
}
