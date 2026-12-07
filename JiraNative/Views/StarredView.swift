import SwiftUI

/// Starred epics and tickets, each fetched fresh from Jira.
struct StarredView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(StarStore.self) private var stars
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow

    private enum Loaded { case issue(Issue), failed(String) }
    @State private var loaded: [String: Loaded] = [:]
    @State private var isLoading = false

    private static let fields = "summary,status,assignee,issuetype,priority,parent"

    var body: some View {
        Group {
            if stars.stars.isEmpty {
                ContentUnavailableView("Nothing starred yet", systemImage: "star",
                                       description: Text("Right-click a card on the board and choose Star."))
            } else {
                List {
                    section("Epics", stars.stars.filter { typeName($0) == "epic" })
                    section("Tickets", stars.stars.filter { typeName($0) != "epic" })
                }
            }
        }
        .frame(minWidth: 520, minHeight: 320)
        .navigationTitle("Starred")
        .toolbar {
            Button { Task { await load() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                .disabled(isLoading).pointerStyle(.link)
        }
        .task(id: stars.stars.map(\.key)) { await load() }
    }

    @ViewBuilder
    private func section(_ title: String, _ list: [StarStore.Star]) -> some View {
        if !list.isEmpty {
            Section("\(title) (\(list.count))") {
                ForEach(list) { row($0) }
            }
        }
    }

    private func row(_ star: StarStore.Star) -> some View {
        let issue: Issue? = if case .issue(let i) = loaded[star.key] { i } else { nil }
        let f = issue?.fields
        let type = f?.issuetype?.name ?? star.type
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3)
                .fill(issueTypeColors[type.lowercased()] ?? .gray)
                .frame(width: UIScale.pt(12), height: UIScale.pt(12))
                .help(type)
            Text(star.key).font(.ui(.callout).monospaced()).foregroundStyle(Theme.muted)
            Text(f?.summary ?? star.summary)
                .lineLimit(1)
                .strikethrough(f?.isDone == true, color: .secondary)
            Spacer(minLength: 8)
            switch loaded[star.key] {
            case .failed(let message):
                Text(message).font(.ui(.caption)).foregroundStyle(.red)
            case .issue(let i):
                if let parent = i.fields.parentLabel {
                    Text(parent).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(i.fields.status.name)
                    .font(.ui(.caption))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 3))
                AvatarView(user: i.fields.assignee, size: 20)
            case nil:
                ProgressView().controlSize(.small)
            }
            Button { stars.unstar(star.key) } label: {
                Image(systemName: "star.fill").foregroundStyle(Theme.star)
            }
            .buttonStyle(.borderless)
            .help("Unstar").pointerStyle(.link)
            .accessibilityLabel("Unstar \(star.key)")
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture { openWindow(id: "issue", value: star.key) }
        .pointerStyle(.link)
        .contextMenu {
            Button("Open") { openWindow(id: "issue", value: star.key) }
            Button("Open in Jira") { open(star.key) }
            Button("Unstar") { stars.unstar(star.key) }
        }
    }

    private func typeName(_ star: StarStore.Star) -> String {
        if case .issue(let i) = loaded[star.key], let name = i.fields.issuetype?.name { return name.lowercased() }
        return star.type.lowercased()
    }

    private func open(_ key: String) {
        if let url = settings.siteURL?.appending(path: "browse/\(key)") { openURL(url) }
    }

    /// One request per issue, so a deleted or moved ticket doesn't fail the whole list.
    private func load() async {
        guard let client = settings.client else { return }
        isLoading = true
        defer { isLoading = false }
        let keys = stars.stars.map(\.key)
        let fields = Self.fields
        await withTaskGroup(of: (String, Loaded).self) { group in
            for key in keys {
                group.addTask {
                    let encoded = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key
                    do {
                        let issue: Issue = try await client.get("rest/api/3/issue/\(encoded)?fields=\(fields)")
                        return (key, .issue(issue))
                    } catch let e as JiraError where e.status == 404 {
                        return (key, .failed("Not found (deleted or no access)"))
                    } catch {
                        return (key, .failed(error.localizedDescription))
                    }
                }
            }
            for await (key, result) in group { loaded[key] = result }
        }
    }
}
