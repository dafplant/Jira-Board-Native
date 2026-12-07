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

    func post<T: Decodable>(_ path: String, json: JSONValue, as: T.Type = T.self) async throws -> T {
        try await send(path, method: "POST", body: JSONEncoder().encode(json))
    }

    /// For writes whose response body isn't needed (often 204 No Content).
    func send(_ path: String, method: String, json: JSONValue? = nil) async throws {
        let body = try json.map { try JSONEncoder().encode($0) }
        _ = try await perform(request(path, method: method, body: body), delegate: nil)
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

    /// Raw bytes of an attachment. Jira redirects to a signed media URL; the redirect
    /// drops the Authorization header so the credentials never leave the Jira site.
    func attachmentData(id: String) async throws -> Data {
        let req = try request("rest/api/3/attachment/content/\(id)", method: "GET", body: nil, accept: "*/*")
        return try await perform(req, delegate: StripAuthOnRedirect())
    }

    /// Uploads one file to an issue (multipart). Returns the attachments Jira created.
    func upload(_ file: Data, filename: String, mimeType: String, to issuePath: String) async throws -> [Attachment] {
        let boundary = "JiraNative-\(UUID().uuidString)"
        let safeName = filename.replacingOccurrences(of: "\"", with: "_").replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\nContent-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(file)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var req = try request("\(issuePath)/attachments", method: "POST", body: nil)
        req.httpBody = body
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("no-check", forHTTPHeaderField: "X-Atlassian-Token") // Jira's XSRF check for uploads
        return try await JSONDecoder().decode([Attachment].self, from: perform(req, delegate: nil))
    }

    /// ADF media nodes need the Media Services UUID, not the attachment id. The content endpoint
    /// redirects to …/file/<uuid>/binary, so read the Location header without following it.
    func mediaId(attachmentId: String) async throws -> String {
        let req = try request("rest/api/3/attachment/content/\(attachmentId)", method: "GET", body: nil, accept: "*/*")
        let (_, res) = try await URLSession.shared.data(for: req, delegate: DontFollowRedirects())
        let location = (res as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location") ?? ""
        guard let match = location.firstMatch(of: /\/file\/([^\/]+)\/binary/) else {
            throw JiraError(status: 0, message: "Couldn't resolve the uploaded image's media id")
        }
        return String(match.1)
    }

    private func send<T: Decodable>(_ path: String, method: String, body: Data?) async throws -> T {
        let data = try await perform(request(path, method: method, body: body), delegate: nil)
        return try JSONDecoder().decode(T.self, from: data.isEmpty ? Data("null".utf8) : data)
    }

    private func request(_ path: String, method: String, body: Data?, accept: String = "application/json") throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw JiraError(status: 0, message: "Bad URL: \(path)")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    private func perform(_ req: URLRequest, delegate: URLSessionTaskDelegate?) async throws -> Data {
        let (data, res) = try await URLSession.shared.data(for: req, delegate: delegate)
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw JiraError(status: status, message: Self.errorMessage(data) ?? "HTTP \(status)")
        }
        return data
    }

    private static func errorMessage(_ data: Data) -> String? {
        nonisolated struct Body: Decodable { var errorMessages: [String]?; var errors: [String: String]? }
        guard let b = try? JSONDecoder().decode(Body.self, from: data) else { return nil }
        let msgs = (b.errorMessages ?? []) + (b.errors.map { Array($0.values) } ?? [])
        return msgs.isEmpty ? nil : msgs.joined(separator: "; ")
    }
}

/// Removes the Authorization header when a redirect leaves the original host.
nonisolated final class StripAuthOnRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    // Completion-handler form: the async form crashes the Swift 6.2 compiler (ObjC thunk).
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        var next = request
        if request.url?.host != task.originalRequest?.url?.host {
            next.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        completionHandler(next)
    }
}

/// Stops at the first redirect so its Location header can be read.
nonisolated final class DontFollowRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    // Completion-handler form: the async form crashes the Swift 6.2 compiler (ObjC thunk).
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
