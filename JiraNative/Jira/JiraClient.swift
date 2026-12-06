import Foundation

nonisolated struct JiraError: LocalizedError {
    var status: Int
    var message: String
    var errorDescription: String? { message }
}

/// Talks to Jira Cloud directly with Basic auth (email + API token).
nonisolated struct JiraClient: Sendable {
    let baseURL: URL
    let email: String
    let token: String

    private var authHeader: String {
        "Basic " + Data("\(email):\(token)".utf8).base64EncodedString()
    }

    func get<T: Decodable>(_ path: String, as: T.Type = T.self) async throws -> T {
        try await send(path, method: "GET", body: nil)
    }

    /// Fetches every page of a paged endpoint. Asks for a large page; Jira caps it if needed.
    func pageAll<T: Codable & Sendable>(_ path: String, as: T.Type = T.self) async throws -> [T] {
        var out: [T] = []
        var startAt = 0
        let sep = path.contains("?") ? "&" : "?"
        while true {
            let page: Page<T> = try await get("\(path)\(sep)startAt=\(startAt)&maxResults=1000")
            let items = page.items
            out += items
            startAt += items.count
            if items.isEmpty || page.isLast == true || startAt >= (page.total ?? .max) { return out }
        }
    }

    private func send<T: Decodable>(_ path: String, method: String, body: Data?) async throws -> T {
        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw JiraError(status: 0, message: "Bad URL: \(path)")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, res) = try await URLSession.shared.data(for: req)
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw JiraError(status: status, message: Self.errorMessage(data) ?? "HTTP \(status)")
        }
        return try JSONDecoder().decode(T.self, from: data.isEmpty ? Data("null".utf8) : data)
    }

    private static func errorMessage(_ data: Data) -> String? {
        nonisolated struct Body: Decodable { var errorMessages: [String]?; var errors: [String: String]? }
        guard let b = try? JSONDecoder().decode(Body.self, from: data) else { return nil }
        let msgs = (b.errorMessages ?? []) + (b.errors.map { Array($0.values) } ?? [])
        return msgs.isEmpty ? nil : msgs.joined(separator: "; ")
    }
}
