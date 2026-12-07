import Foundation

/// /rest/api/3/issue/{key}/transitions
nonisolated struct TransitionList: Decodable, Sendable {
    var transitions: [Transition]
}

nonisolated struct Transition: Decodable, Identifiable, Sendable {
    var id: String
    var name: String
    var to: IssueFields.Status
    /// Only with `expand=transitions.fields`: the fields on the transition screen, keyed by field id.
    var fields: [String: TransitionField]?

    /// "In Review" or "In Review (Send to review)" when the transition's name differs.
    var label: String { name == to.name ? to.name : "\(to.name) (\(name))" }
}

nonisolated struct TransitionField: Decodable, Sendable {
    nonisolated struct Schema: Decodable, Sendable {
        var type: String?
        var custom: String?
    }
    nonisolated struct Option: Hashable, Identifiable, Sendable {
        var id: String
        var label: String
    }

    var required: Bool
    var hasDefaultValue: Bool
    var name: String
    var schema: Schema?
    var allowedValues: [Option]

    private enum CodingKeys: String, CodingKey { case required, hasDefaultValue, name, schema, allowedValues }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? false
        hasDefaultValue = try c.decodeIfPresent(Bool.self, forKey: .hasDefaultValue) ?? false
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Field"
        schema = try? c.decodeIfPresent(Schema.self, forKey: .schema)
        // Allowed values vary by field type (options, versions, users…): keep those with an id.
        let raw = (try? c.decodeIfPresent([JSONValue].self, forKey: .allowedValues)) ?? []
        allowedValues = raw.compactMap { v in
            guard let id = v["id"]?.string else { return nil }
            return Option(id: id, label: v["name"]?.string ?? v["value"]?.string ?? id)
        }
    }

    /// Checkbox fields (e.g. "Developer Confirmation").
    var isCheckboxes: Bool {
        schema?.custom?.hasSuffix(":multicheckboxes") == true && !allowedValues.isEmpty
    }

    /// Worth asking about on the transition screen. Checkbox fields are often enforced by workflow
    /// validators rather than marked required, so they're asked for on the hand-off into review.
    func isPromptable(checklist: Bool) -> Bool {
        (required && !hasDefaultValue) || (checklist && isCheckboxes)
    }
}

/// What the transition sheet returns: the transition picked and the screen's field values.
struct TransitionChoice {
    var transition: Transition
    var fields: [String: JSONValue]
}

nonisolated extension Transition {
    /// Compares Jira's status names, not board columns: "In Review" is a status inside the board's
    /// "Development Done" column, so matching on columns never sees the hand-off into review.
    func wantsChecklist(from status: IssueFields.Status) -> Bool {
        let norm = { (s: String) in s.trimmingCharacters(in: .whitespaces).lowercased() }
        return norm(status.name) == "in progress" && norm(to.name) == "in review"
    }

    /// Fields to ask for when moving from `status`, sorted by name for a stable form.
    func promptFields(from status: IssueFields.Status) -> [(id: String, field: TransitionField)] {
        let checklist = wantsChecklist(from: status)
        return (fields ?? [:])
            .filter { $0.value.isPromptable(checklist: checklist) }
            .map { (id: $0.key, field: $0.value) }
            .sorted { $0.field.name.localizedCaseInsensitiveCompare($1.field.name) == .orderedAscending }
    }
}
