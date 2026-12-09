import Foundation
import Observation

/// Connection settings. Email, site and board live in UserDefaults; the API token lives in the Keychain.
@Observable
final class AppSettings {
    private static let tokenAccount = "api-token"
    private let defaults = UserDefaults.standard

    var email: String { didSet { defaults.set(email, forKey: "email") } }
    var baseURL: String { didSet { defaults.set(baseURL, forKey: "baseURL") } }
    /// One or more board IDs, comma or space separated (e.g. "12, 34").
    var boardId: String { didSet { defaults.set(boardId, forKey: "boardId") } }
    /// The board picked in the toolbar switcher, when there's more than one.
    var activeBoardId: Int { didSet { defaults.set(activeBoardId, forKey: "activeBoardId") } }
    /// Read from the Keychain once per launch; written back only by `saveToken`.
    private(set) var token: String

    init() {
        email = defaults.string(forKey: "email") ?? ""
        baseURL = defaults.string(forKey: "baseURL") ?? ""
        boardId = defaults.string(forKey: "boardId") ?? ""
        activeBoardId = defaults.integer(forKey: "activeBoardId")
        token = Keychain.read(account: Self.tokenAccount) ?? ""
    }

    func saveToken(_ value: String) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.save(v, account: Self.tokenAccount)
        token = v
    }

    var isComplete: Bool { missing.isEmpty }

    /// Settings still needed before the board can load, in form order.
    var missing: [String] {
        var out: [String] = []
        if siteURL == nil { out.append("Jira site") }
        if email.trimmingCharacters(in: .whitespaces).isEmpty { out.append("email") }
        if token.isEmpty { out.append("API token") }
        if boardIds.isEmpty { out.append("a board") }
        return out
    }

    /// Parsed board IDs, in the order entered, without duplicates. Empty if any entry isn't a number.
    var boardIds: [Int] {
        let parts = boardId.split { $0 == "," || $0.isWhitespace }
        var out: [Int] = []
        for p in parts {
            guard let id = Int(p), id > 0 else { return [] }
            if !out.contains(id) { out.append(id) }
        }
        return out
    }

    /// The board shown now: the picked one if it's still listed, else the first.
    var currentBoardId: Int? {
        let ids = boardIds
        return ids.contains(activeBoardId) ? activeBoardId : ids.first
    }

    /// The site root, accepting "your-site.atlassian.net" without a scheme. Always https, with a trailing slash.
    var siteURL: URL? {
        var site = baseURL.trimmingCharacters(in: .whitespaces)
        if site.isEmpty { return nil }
        if !site.contains("://") { site = "https://" + site }
        guard var parts = URLComponents(string: site), parts.scheme == "https",
              let host = parts.host, host.contains(".") else { return nil }
        parts.path = "/"
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    var client: JiraClient? {
        isComplete ? connectionClient : nil
    }

    /// A client from site, email and token alone, for listing boards before any are picked.
    var connectionClient: JiraClient? {
        let email = email.trimmingCharacters(in: .whitespaces)
        guard let siteURL, !email.isEmpty, !token.isEmpty else { return nil }
        return JiraClient(baseURL: siteURL, email: email, token: token)
    }

    /// Ticks or unticks a board, keeping the order boards were picked in.
    func setBoard(_ id: Int, on: Bool) {
        var ids = boardIds
        if on { if !ids.contains(id) { ids.append(id) } } else { ids.removeAll { $0 == id } }
        boardId = ids.map(String.init).joined(separator: ", ")
    }

    /// Fills settings from the web board's `.env` (JIRA_EMAIL, JIRA_API_TOKEN, JIRA_BASE_URL, BOARD_ID).
    func importEnv(from url: URL) throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        var env: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            let value = l[l.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            env[String(l[..<eq])] = value
        }
        if let v = env["JIRA_EMAIL"] { email = v }
        if let v = env["JIRA_BASE_URL"] { baseURL = v }
        if let v = env["BOARD_ID"] { boardId = v }
        if let v = env["JIRA_API_TOKEN"] { saveToken(v) }
    }
}
