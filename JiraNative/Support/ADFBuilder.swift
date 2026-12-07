import Foundation

/// Builds Atlassian Document Format from plain text.
nonisolated enum ADFBuilder {
    /// Blank lines separate paragraphs; single newlines become hard breaks.
    static func plain(_ text: String) -> JSONValue {
        let paragraphs = text.split(separator: /\n\s*\n/)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { para -> JSONValue in
                var inline: [JSONValue] = []
                for (i, line) in para.components(separatedBy: "\n").enumerated() {
                    if i > 0 { inline.append(["type": "hardBreak"]) }
                    if !line.isEmpty { inline.append(["type": "text", "text": .string(line)]) }
                }
                return ["type": "paragraph", "content": .array(inline)]
            }
        return ["type": "doc", "version": 1, "content": .array(paragraphs)]
    }
}
