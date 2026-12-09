import AppKit
import Foundation
import Observation
import UserNotifications

/// My open issues (for the menu bar) and notifications when I'm assigned an issue or
/// mentioned in a comment. Polls Jira while the app runs, independent of any window.
@Observable
final class InboxStore {
    static let pollInterval: Duration = .seconds(120)

    struct Mention: Codable, Identifiable, Hashable {
        var id: String          // comment id
        var key: String
        var summary: String
        var author: String
        var text: String
        var at: Date
    }

    private(set) var mine: [Issue] = []
    /// Newest first, capped.
    private(set) var mentions: [Mention] = []
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var lastCheck: Date?
    /// Set when a notification is clicked; the menu bar label opens the issue window.
    var openRequest: String?

    /// Keys I assigned to myself from this app: no notification for those.
    static var selfAssigned: Set<String> = []

    private let settings: AppSettings
    private let defaults = UserDefaults.standard
    private var me: JiraUser?
    private var pollTask: Task<Void, Never>?
    private let notifier = NotificationDelegate()
    /// Whether `comment ~ currentUser()` works on this site; falls back to watched issues.
    private var mentionJQLWorks = true

    // Persisted between launches so a restart doesn't re-notify or miss things.
    private var seenAssigned: Set<String>? {
        get { defaults.stringArray(forKey: "inbox.assigned").map(Set.init) }
        set { defaults.set(newValue.map(Array.init), forKey: "inbox.assigned") }
    }
    private var seenComments: [String] {
        get { defaults.stringArray(forKey: "inbox.comments") ?? [] }
        set { defaults.set(Array(newValue.suffix(300)), forKey: "inbox.comments") }
    }
    private var mentionsSince: Date? {
        get { defaults.object(forKey: "inbox.mentionsSince") as? Date }
        set { defaults.set(newValue, forKey: "inbox.mentionsSince") }
    }

    init(settings: AppSettings) {
        self.settings = settings
        if let data = defaults.data(forKey: "inbox.mentions"),
           let saved = try? JSONDecoder().decode([Mention].self, from: data) {
            mentions = saved
        }
        notifier.onOpen = { [weak self] key in self?.openRequest = key }
        UNUserNotificationCenter.current().delegate = notifier
    }

    func start() {
        guard pollTask == nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
    }

    func refresh() async {
        guard let client = settings.client, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            if me == nil || me?.accountId.isEmpty == true {
                me = try await client.get("rest/api/3/myself")
            }
            try await loadMine(client)
            try await checkMentions(client)
            lastCheck = .now
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func clearMentions() {
        mentions = []
        saveMentions()
    }

    // MARK: Assigned

    private func loadMine(_ client: JiraClient) async throws {
        // "For Release" sits in the Done category but is still work in flight.
        let jql = "assignee = currentUser() AND (statusCategory != Done OR status = \"For Release\") ORDER BY updated DESC"
        let page: Page<Issue> = try await client.get(Self.searchPath(jql, fields: "summary,status,issuetype,priority,labels", max: 100))
        let issues = page.items
        let keys = Set(issues.map(\.key))
        if let seen = seenAssigned {
            for issue in issues where !seen.contains(issue.key) && !Self.selfAssigned.contains(issue.key) {
                notify(id: "assigned-\(issue.key)", title: "Assigned to you: \(issue.key)",
                       body: issue.fields.summary, key: issue.key)
            }
        }
        // Remember everything currently assigned; an issue reassigned away and back notifies again.
        seenAssigned = keys
        Self.selfAssigned = []
        mine = issues
    }

    // MARK: Mentions

    private func checkMentions(_ client: JiraClient) async throws {
        guard let myId = me?.accountId else { return }
        let now = Date.now
        guard let since = mentionsSince else {
            mentionsSince = now // first run: start from here, don't flood with old mentions
            return
        }
        // Small overlap so nothing slips between polls; seen comment ids stop duplicates.
        let minutes = max(5, Int(now.timeIntervalSince(since) / 60) + 3)
        let window = "updated >= -\(min(minutes, 60 * 24 * 7))m"
        let issues: [Issue]
        do {
            issues = try await search(client, mentionJQLWorks ? "comment ~ currentUser() AND \(window)" : "watcher = currentUser() AND \(window)")
        } catch let e as JiraError where e.status == 400 && mentionJQLWorks {
            mentionJQLWorks = false
            issues = try await search(client, "watcher = currentUser() AND \(window)")
        }

        var seen = seenComments
        var found: [Mention] = []
        for issue in issues {
            nonisolated struct Comments: Decodable { var comments: [Comment] }
            let page: Comments = try await client.get("rest/api/3/issue/\(issue.key)/comment?orderBy=-created&maxResults=30")
            for c in page.comments where !seen.contains(c.id) && c.author?.accountId != myId {
                guard let body = c.body, Self.mentions(myId, in: body),
                      let at = JiraDate.parse(c.updated ?? c.created), at >= since.addingTimeInterval(-180) else { continue }
                seen.append(c.id)
                found.append(Mention(id: c.id, key: issue.key, summary: issue.fields.summary,
                                     author: c.author?.displayName ?? "Someone", text: Self.plainText(body), at: at))
            }
        }
        seenComments = seen
        mentionsSince = now
        guard !found.isEmpty else { return }
        for m in found.sorted(by: { $0.at < $1.at }) {
            notify(id: "mention-\(m.id)", title: "\(m.author) mentioned you on \(m.key)", body: m.text, key: m.key)
        }
        mentions = Array((found.sorted { $0.at > $1.at } + mentions).prefix(20))
        saveMentions()
    }

    private func search(_ client: JiraClient, _ jql: String) async throws -> [Issue] {
        let page: Page<Issue> = try await client.get(Self.searchPath(jql, fields: "summary,status", max: 50))
        return page.items
    }

    private static func searchPath(_ jql: String, fields: String, max: Int) -> String {
        var c = URLComponents()
        c.queryItems = [.init(name: "jql", value: jql), .init(name: "fields", value: fields), .init(name: "maxResults", value: "\(max)")]
        return "rest/api/3/search/jql?\(c.percentEncodedQuery ?? "")"
    }

    private func saveMentions() {
        if let data = try? JSONEncoder().encode(mentions) { defaults.set(data, forKey: "inbox.mentions") }
    }

    // MARK: ADF helpers

    static func mentions(_ accountId: String, in node: JSONValue) -> Bool {
        if node.nodeType == "mention", node.attrs?["id"]?.string == accountId { return true }
        return node.content.contains { mentions(accountId, in: $0) }
    }

    /// Flattened text of an ADF document, one line per block, for notification bodies.
    static func plainText(_ node: JSONValue) -> String {
        var out = ""
        func walk(_ n: JSONValue) {
            switch n.nodeType {
            case "text": out += n["text"]?.string ?? ""
            case "mention": out += n.attrs?["text"]?.string ?? "@someone"
            case "hardBreak": out += " "
            case "mediaSingle", "mediaGroup", "media": out += "[image] "
            default:
                n.content.forEach(walk)
                if ["paragraph", "heading", "codeBlock", "listItem", "blockquote"].contains(n.nodeType) { out += "\n" }
            }
        }
        walk(node)
        return out.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ").prefix(240).description
    }

    // MARK: Notifications

    private func notify(id: String, title: String, body: String, key: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["key": key]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}

/// Shows banners while the app is frontmost and routes clicks to the issue window.
nonisolated final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    @MainActor var onOpen: ((String) -> Void)?

    // Completion-handler forms: the async forms crash the Swift 6.2 compiler (ObjC thunk).
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let key = response.notification.request.content.userInfo["key"] as? String
        Task { @MainActor in
            if let key { self.onOpen?(key) }
        }
        completionHandler()
    }
}
