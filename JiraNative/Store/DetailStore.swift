import AppKit
import Foundation
import Observation

/// Loads issue details, rich-text field definitions and attachments.
@Observable
final class DetailStore {
    private static let prefetchTTL: TimeInterval = 30

    private let settings: AppSettings
    private var richFields: [JiraField]?
    /// The site's Sprint custom field (its id differs per site), once fields are looked up.
    private(set) var sprintFieldId: String?
    private var prefetched: [String: (at: Date, task: Task<IssueDetail, Error>)] = [:]
    private var images: [String: NSImage] = [:]

    init(settings: AppSettings) {
        self.settings = settings
    }

    private func client() throws -> JiraClient {
        guard let client = settings.client else { throw JiraError(status: 0, message: "Jira isn't configured") }
        return client
    }

    /// Jira keeps some of what looks like the description in its own rich-text fields (e.g. a
    /// bug's "Expected Results"). Looked up once; a failure leaves them out until the next try.
    func richTextFields() async -> [JiraField] {
        if let richFields { return richFields }
        do {
            let all: [JiraField] = try await client().get("rest/api/3/field")
            let rich = all.filter(\.isRichText)
            richFields = rich
            sprintFieldId = all.first(where: \.isSprint)?.id
            return rich
        } catch {
            return []
        }
    }

    /// The issue's detail. A fresh hover prefetch is used once; `fresh` always refetches.
    func fetch(_ key: String, estField: String?, fresh: Bool = false) async throws -> IssueDetail {
        if !fresh, let hit = prefetched.removeValue(forKey: key), Date.now.timeIntervalSince(hit.at) < Self.prefetchTTL {
            return try await hit.task.value
        }
        prefetched[key] = nil
        return try await load(key, estField: estField)
    }

    /// Drops a hover prefetch made before a change.
    func invalidate(_ key: String) {
        prefetched[key] = nil
    }

    /// Hovering a card starts loading it, so the detail is (nearly) ready on click.
    func prefetch(_ key: String, estField: String?) {
        if let hit = prefetched[key], Date.now.timeIntervalSince(hit.at) < Self.prefetchTTL { return }
        prefetched[key] = (.now, Task { try await load(key, estField: estField) })
    }

    private func load(_ key: String, estField: String?) async throws -> IssueDetail {
        let client = try client()
        let rich = await richTextFields()
        let fields = (["summary", "description", "status", "assignee", "reporter", "priority", "issuetype",
                       "comment", "parent", "labels", "attachment", "timetracking", "components", estField, sprintFieldId] + rich.map(\.id))
            .compactMap { $0 }.joined(separator: ",")
        let encoded = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key
        return try await client.get("rest/api/3/issue/\(encoded)?fields=\(fields)")
    }

    // MARK: Attachments

    func image(for attachment: Attachment) async throws -> NSImage {
        if let cached = images[attachment.id] { return cached }
        let data = try await client().attachmentData(id: attachment.id)
        guard let image = NSImage(data: data) else { throw JiraError(status: 0, message: "Not an image") }
        images[attachment.id] = image
        return image
    }

    /// Downloads to a temporary folder and opens with the default app (Preview, etc.).
    func open(_ attachment: Attachment) async throws {
        let dir = URL.temporaryDirectory.appending(path: "JiraNative/\(attachment.id)", directoryHint: .isDirectory)
        let file = dir.appending(path: attachment.filename.replacingOccurrences(of: "/", with: "_"))
        if !FileManager.default.fileExists(atPath: file.path) {
            let data = try await client().attachmentData(id: attachment.id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        }
        NSWorkspace.shared.open(file)
    }
}
