import SwiftUI

/// Jira issue-type colours, shared by cards and the starred list.
let issueTypeColors: [String: Color] = [
    "bug": .init(hex: 0xE2483D), "story": .init(hex: 0x63BA3C), "task": .init(hex: 0x4BADE8),
    "epic": .init(hex: 0x904EE2), "sub-task": .init(hex: 0x8993A4), "subtask": .init(hex: 0x8993A4),
    "spike": .init(hex: 0xF5A623),
]

struct CardView: View {
    @Environment(BoardStore.self) private var board
    @Environment(AppSettings.self) private var settings
    @Environment(StarStore.self) private var stars
    @Environment(DetailStore.self) private var details
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    let issue: Issue

    private static let priorities: [String: (String, Color)] = [
        "highest": ("⇈", .init(hex: 0xD04437)), "high": ("↑", .init(hex: 0xE2483D)),
        "medium": ("=", .init(hex: 0xE97F33)), "low": ("↓", .init(hex: 0x2A8735)),
        "lowest": ("⇊", .init(hex: 0x57A55A)),
    ]

    private var jiraURL: URL? {
        settings.siteURL?.appending(path: "browse/\(issue.key)")
    }

    var body: some View {
        let f = issue.fields
        let type = f.issuetype?.name ?? ""
        VStack(alignment: .leading, spacing: 6) {
            if let parent = f.parentLabel {
                Text(parent)
                    .font(.ui(.caption))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            Text(f.summary)
                .font(.ui(.callout))
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(issueTypeColors[type.lowercased()] ?? .gray)
                    .frame(width: UIScale.pt(14), height: UIScale.pt(14))
                    .help(type)
                    .accessibilityLabel(type)
                Text(issue.key)
                    .font(.ui(.caption))
                    .strikethrough(f.isDone)
                    .foregroundStyle(Theme.muted)
                if stars.isStarred(issue.key) {
                    Image(systemName: "star.fill")
                        .font(.ui(.caption2))
                        .foregroundStyle(Theme.star)
                        .help("Starred")
                        .accessibilityLabel("Starred")
                }
                ForEach(f.labels.prefix(2), id: \.self) { label in
                    Text(label)
                        .font(.ui(.caption2))
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .foregroundStyle(Theme.muted)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 3))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if let p = f.priority, let (icon, color) = Self.priorities[p.name.lowercased()] {
                    Text(icon).fontWeight(.bold).foregroundStyle(color).help(p.name).accessibilityLabel("\(p.name) priority")
                }
                if let est = board.estimate(for: issue) {
                    Text(est)
                        .font(.ui(.caption).monospacedDigit())
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Theme.panel, in: Capsule())
                        .help(board.estLabel)
                }
                AvatarView(user: f.assignee, size: 24)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            let selected = board.selectedKey == issue.key
            if selected || hovering {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.accent, lineWidth: selected ? 2 : 1)
            }
        }
        .shadow(color: .black.opacity(hovering ? 0.2 : 0.15), radius: hovering ? 6 : 0.5, y: hovering ? 4 : 1)
        .offset(y: hovering && !reduceMotion ? -1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        .contentShape(RoundedRectangle(cornerRadius: 6))
        .opacity(board.busyKeys.contains(issue.key) ? 0.55 : 1)
        .overlay(alignment: .topTrailing) {
            if board.busyKeys.contains(issue.key) { ProgressView().controlSize(.small).padding(6) }
        }
        .onTapGesture {
            // ⌘-click opens a tab, like a link in a browser.
            if NSEvent.modifierFlags.contains(.command) { IssueTabs.open(issue.key, with: openWindow) }
            else { board.selectedKey = issue.key }
        }
        .draggable(issue.key) {
            Text("\(issue.key)  \(f.summary)")
                .lineLimit(1)
                .frame(maxWidth: 260, alignment: .leading)
                .padding(8)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 6))
        }
        .onHover { inside in
            hovering = inside
            if inside { details.prefetch(issue.key, estField: board.estField) }
        }
        .accessibilityAddTraits(.isButton)
        .pointerStyle(.link)
        .contextMenu {
            Button("Open in New Tab") { IssueTabs.open(issue.key, with: openWindow) }
            Button("Open in New Window") { openWindow(id: "issue", value: issue.key) }
            if let jiraURL { Button("Open in Jira") { openURL(jiraURL) } }
            Button(stars.isStarred(issue.key) ? "Unstar" : "Star") { stars.toggle(issue) }
            Button("Copy Key") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(issue.key, forType: .string)
            }
            if let jiraURL {
                Button("Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(jiraURL.absoluteString, forType: .string)
                }
            }
        }
    }
}

struct AvatarView: View {
    let user: JiraUser?
    var size: CGFloat = 24

    var body: some View {
        Group {
            if let user {
                AsyncImage(url: user.avatarURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Text(Self.initials(user.displayName))
                        .font(.system(size: UIScale.pt(size) * 0.4, weight: .semibold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundStyle(Theme.onAvatar)
                        .background(Theme.avatar)
                }
                .clipShape(Circle())
                .help(user.displayName)
                .accessibilityLabel(user.displayName)
            } else {
                Circle()
                    .strokeBorder(Theme.muted, style: StrokeStyle(lineWidth: 1, dash: [2]))
                    .help("Unassigned")
                    .accessibilityLabel("Unassigned")
            }
        }
        .frame(width: UIScale.pt(size), height: UIScale.pt(size))
    }

    static func initials(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
