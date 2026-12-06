import Foundation

/// Jira-style durations ("1d 2h 30m"), using Jira's default 8h day / 5d week.
nonisolated enum JiraDuration {
    static let minutes: [(String, Int)] = [("w", 60 * 8 * 5), ("d", 60 * 8), ("h", 60), ("m", 1)]

    /// Fields whose values are seconds rather than points.
    static let timeFields: Set<String> = [
        "timeoriginalestimate", "timeestimate", "timespent",
        "aggregatetimeoriginalestimate", "aggregatetimeestimate",
    ]

    static func format(seconds: Double) -> String {
        var m = Int((seconds / 60).rounded())
        var parts: [String] = []
        for (unit, size) in minutes {
            let n = m / size
            if n > 0 { parts.append("\(n)\(unit)"); m -= n * size }
        }
        return parts.isEmpty ? "0m" : parts.joined(separator: " ")
    }

    /// "1d 2h 30m" / "1.5h" → seconds. nil if not a valid Jira duration.
    static func parse(_ text: String) -> Int? {
        let pattern = /(\d+(?:\.\d+)?)\s*([wdhmWDHM])/
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              trimmed.replacing(pattern, with: "").trimmingCharacters(in: .whitespaces).isEmpty
        else { return nil }
        var total = 0.0
        for match in trimmed.matches(of: pattern) {
            let size = minutes.first { $0.0 == match.2.lowercased() }!.1
            total += (Double(match.1) ?? 0) * Double(size)
        }
        return Int((total * 60).rounded())
    }

    /// Display value for a card's estimate field.
    static func estimate(_ value: JSONValue?, field: String) -> String? {
        guard let value, value != .null else { return nil }
        if timeFields.contains(field) { return value.number.map { format(seconds: $0) } }
        return value.string
    }
}
