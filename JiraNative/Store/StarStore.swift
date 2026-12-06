import Foundation
import Observation

/// Starred tickets and epics, newest first. Each keeps a snapshot (summary, type) so the list
/// draws instantly and survives a failed fetch.
@Observable
final class StarStore {
    struct Star: Codable, Hashable, Identifiable {
        var key: String
        var summary: String
        var type: String
        var at: Date
        var id: String { key }
    }

    private static let defaultsKey = "stars"

    private(set) var stars: [Star] = []

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([Star].self, from: data) {
            stars = saved
        }
    }

    func isStarred(_ key: String) -> Bool { stars.contains { $0.key == key } }

    func set(_ issue: Issue, starred on: Bool) {
        stars.removeAll { $0.key == issue.key }
        if on {
            stars.insert(Star(key: issue.key, summary: issue.fields.summary,
                              type: issue.fields.issuetype?.name ?? "", at: .now), at: 0)
        }
        save()
    }

    func unstar(_ key: String) {
        stars.removeAll { $0.key == key }
        save()
    }

    func toggle(_ issue: Issue) { set(issue, starred: !isStarred(issue.key)) }

    private func save() {
        if let data = try? JSONEncoder().encode(stars) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}
