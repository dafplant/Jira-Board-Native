import Foundation

/// Writes to Jira: transitions, assignment, work log. Board copies are updated in place and
/// cached, so the board reflects a change without a reload.
extension BoardStore {
    enum TransitionTarget {
        case column(Int)
        case transition(id: String)
    }

    /// Asks the user to pick a transition and fill its screen. nil: cancelled.
    typealias TransitionPrompt = (Issue, [Transition]) async -> TransitionChoice?

    private func writer() throws -> JiraClient {
        guard let client else { throw JiraError(status: 0, message: "Jira isn't configured") }
        return client
    }

    private static func issuePath(_ key: String) -> String {
        "rest/api/3/issue/" + (key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key)
    }

    private func updateLocal(_ key: String, _ change: (inout IssueFields) -> Void) {
        guard let i = issues.firstIndex(where: { $0.key == key }) else { return }
        change(&issues[i].fields)
        saveCache()
    }

    // MARK: Transitions

    /// Transitions available from the issue's current status.
    func transitions(for key: String) async throws -> [Transition] {
        let list: TransitionList = try await writer().get("\(Self.issuePath(key))/transitions")
        return list.transitions
    }

    /// Moves the issue. Prompts when there's a choice of transitions or the screen needs input.
    /// Returns the new status, or nil if the user cancelled.
    func transition(_ issue: Issue, to target: TransitionTarget, prompt: TransitionPrompt) async throws -> IssueFields.Status? {
        let client = try writer()
        let path = "\(Self.issuePath(issue.key))/transitions"
        let list: TransitionList = try await client.get("\(path)?expand=transitions.fields")
        let options: [Transition]
        switch target {
        case .transition(let id):
            options = list.transitions.filter { $0.id == id }
        case .column(let col):
            let ids = columns.indices.contains(col) ? columns[col].statusIds : []
            options = list.transitions.filter { ids.contains($0.to.id) }
        }
        guard let first = options.first else {
            let dest = if case .column(let col) = target, columns.indices.contains(col) { columns[col].name } else { "that status" }
            throw JiraError(status: 0, message: "No transition from \"\(issue.fields.status.name)\" to \"\(dest)\"")
        }

        var choice = TransitionChoice(transition: first, fields: [:])
        if options.count > 1 || !first.promptFields(from: issue.fields.status).isEmpty {
            guard let picked = await prompt(issue, options) else { return nil }
            choice = picked
        }
        var body: JSONValue = ["transition": ["id": .string(choice.transition.id)]]
        if !choice.fields.isEmpty, case .object(var o) = body {
            o["fields"] = .object(choice.fields)
            body = .object(o)
        }
        try await client.send(path, method: "POST", json: body)
        let status = choice.transition.to
        updateLocal(issue.key) { $0.status = status }
        return status
    }

    /// Drag and drop: the card shows in the target column while the transition runs, then
    /// settles in its real column (back where it came from if cancelled or refused).
    func move(_ key: String, toColumn col: Int, prompt: TransitionPrompt) async {
        guard let issue = issues.first(where: { $0.key == key }), !busyKeys.contains(key),
              columnIndex(issue) != col else { return }
        pendingMoves[key] = col
        busyKeys.insert(key)
        defer {
            pendingMoves[key] = nil
            busyKeys.remove(key)
        }
        do {
            _ = try await transition(issue, to: .column(col), prompt: prompt)
        } catch {
            self.error = "\(key): \(error.localizedDescription)"
        }
    }

    // MARK: Assignment

    func assign(_ key: String, to user: JiraUser?) async throws {
        busyKeys.insert(key)
        defer { busyKeys.remove(key) }
        let id: JSONValue = user.map { .string($0.accountId) } ?? .null
        if let user, user.accountId == me?.accountId { InboxStore.selfAssigned.insert(key) }
        try await writer().send("\(Self.issuePath(key))/assignee", method: "PUT", json: ["accountId": id])
        updateLocal(key) { $0.assignee = user }
    }

    /// People who can be assigned the issue (no apps or customers).
    func assignableUsers(_ key: String, query: String) async throws -> [JiraUser] {
        var c = URLComponents()
        c.queryItems = [.init(name: "issueKey", value: key), .init(name: "query", value: query), .init(name: "maxResults", value: "20")]
        let users: [JiraUser] = try await writer().get("rest/api/3/user/assignable/search?\(c.percentEncodedQuery ?? "")")
        return users.filter { $0.accountType == nil || $0.accountType == "atlassian" }
    }

    // MARK: Time tracking

    /// Logs work. `remaining` nil reduces the estimate automatically.
    func logWork(_ key: String, seconds: Int, started: Date, remaining: String?, description: String) async throws {
        var c = URLComponents()
        c.queryItems = if let remaining {
            [.init(name: "adjustEstimate", value: "new"), .init(name: "newEstimate", value: remaining)]
        } else {
            [.init(name: "adjustEstimate", value: "auto")]
        }
        var body: [String: JSONValue] = ["timeSpentSeconds": .number(Double(seconds)), "started": .string(JiraDate.format(started))]
        if !description.isEmpty { body["comment"] = ADFBuilder.plain(description) }
        try await writer().send("\(Self.issuePath(key))/worklog?\(c.percentEncodedQuery ?? "")", method: "POST", json: .object(body))
    }

    /// Changes only the remaining estimate. Logs no work.
    func setRemaining(_ key: String, _ remaining: String) async throws {
        try await writer().send(Self.issuePath(key), method: "PUT",
                                json: ["fields": ["timetracking": ["remainingEstimate": .string(remaining)]]])
    }

    // MARK: Comments

    /// Posts a new comment, or replaces `editing`'s body.
    func saveComment(_ key: String, body: JSONValue, editing commentId: String? = nil) async throws {
        let path = "\(Self.issuePath(key))/comment"
        if let commentId {
            try await writer().send("\(path)/\(commentId)", method: "PUT", json: ["body": body])
        } else {
            try await writer().send(path, method: "POST", json: ["body": body])
        }
    }

    func deleteComment(_ key: String, id: String) async throws {
        try await writer().send("\(Self.issuePath(key))/comment/\(id)", method: "DELETE")
    }

    /// Uploads images to the issue and returns ADF nodes that embed them inline.
    func uploadImages(_ key: String, _ images: [PendingImage]) async throws -> [JSONValue] {
        let client = try writer()
        var nodes: [JSONValue] = []
        for image in images {
            let created = try await client.upload(image.data, filename: image.filename, mimeType: image.mimeType, to: Self.issuePath(key))
            guard let att = created.first else { throw JiraError(status: 0, message: "Upload of \(image.filename) returned nothing") }
            let mediaId = try await client.mediaId(attachmentId: att.id)
            nodes.append(ADFBuilder.image(mediaId: mediaId, filename: att.filename))
        }
        return nodes
    }

    /// People who can see the issue, for @mentions (no apps or customers).
    func mentionableUsers(_ key: String, query: String) async throws -> [JiraUser] {
        var c = URLComponents()
        c.queryItems = [.init(name: "issueKey", value: key), .init(name: "query", value: query), .init(name: "maxResults", value: "10")]
        let users: [JiraUser] = try await writer().get("rest/api/3/user/viewissue/search?\(c.percentEncodedQuery ?? "")")
        return users.filter { $0.accountType == "atlassian" }
    }
}
