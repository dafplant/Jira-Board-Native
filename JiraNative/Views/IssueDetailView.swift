import SwiftUI

/// Read-only issue detail: fields, description, rich-text fields, attachments and comments.
/// Shown in the board's issue modal and in standalone issue windows.
struct IssueDetailView: View {
    let key: String
    /// Navigates to another issue (the parent link) in the same place.
    var onOpen: (String) -> Void
    /// Shown as a close button when set (the board modal).
    var onClose: (() -> Void)?

    @Environment(DetailStore.self) private var details
    @Environment(BoardStore.self) private var board
    @Environment(StarStore.self) private var stars
    @Environment(AppSettings.self) private var settings
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow

    private enum Phase {
        case loading
        case loaded(IssueDetail, [JiraField])
        case failed(String)
    }
    @State private var phase: Phase = .loading

    // Editing
    @State private var prompter = TransitionPrompter()
    @State private var transitions: [Transition] = []
    @State private var working = false
    @State private var showAssign = false
    @State private var showLogWork = false
    @State private var showRemaining = false
    @State private var actionError: String?
    @State private var inlineComposer: InlineComposer?
    @State private var deleting: Comment?
    @State private var linkCopied = false

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView("Loading \(key)…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ContentUnavailableView {
                    Label("Couldn't load \(key)", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") { Task { await load(fresh: true) } }.pointerStyle(.link)
                }
            case .loaded(let detail, let rich):
                content(detail, rich)
            }
        }
        .foregroundStyle(Theme.text)
        .background(Theme.card)
        .task(id: key) { await load(fresh: false) }
        .task(id: "\(key)|\(loadedIssue?.fields.status.id ?? "")") { await loadTransitions() }
        // A change made elsewhere (a drag on the board) shows here too.
        .onChange(of: boardCopy.map(Self.signature)) { _, now in
            if let now, let loaded = loadedIssue, Self.signature(loaded) != now { Task { await load(fresh: true) } }
        }
        .transitionSheet(prompter)
        .confirmationDialog("Delete comment?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { c in
            Button("Delete", role: .destructive) { Task { await deleteComment(c) } }
        } message: { _ in
            Text("This permanently deletes your comment from Jira. It can't be undone.")
        }
        .alert("Couldn't save", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("OK") {}
        } message: {
            Text(actionError ?? "")
        }
    }

    private var loadedIssue: Issue? {
        if case .loaded(let d, _) = phase { d.issue } else { nil }
    }

    private var boardCopy: Issue? { board.issues.first { $0.key == key } }

    private static func signature(_ issue: Issue) -> String {
        "\(issue.fields.status.id)|\(issue.fields.assignee?.accountId ?? "")"
    }

    private func loadTransitions() async {
        guard loadedIssue != nil else { return }
        transitions = (try? await board.transitions(for: key)) ?? []
    }

    /// Patches the shown copy right away, then reloads it from Jira.
    private func applied(_ change: (inout IssueFields) -> Void) async {
        if case .loaded(var d, let rich) = phase {
            change(&d.issue.fields)
            phase = .loaded(d, rich)
        }
        details.invalidate(key)
        await load(fresh: true)
    }

    private func run(_ action: () async throws -> Void) async {
        working = true
        defer { working = false }
        do { try await action() } catch { actionError = error.localizedDescription }
    }

    private func transition(_ issue: Issue, _ t: Transition) async {
        await run {
            if let status = try await board.transition(issue, to: .transition(id: t.id), prompt: prompter.ask) {
                await applied { $0.status = status }
            }
        }
    }

    private func commentsChanged() async {
        inlineComposer = nil
        details.invalidate(key)
        await load(fresh: true)
    }

    private func deleteComment(_ c: Comment) async {
        await run {
            try await board.deleteComment(key, id: c.id)
            await commentsChanged()
        }
    }

    private func assign(_ user: JiraUser?) async {
        showAssign = false
        await run {
            try await board.assign(key, to: user)
            await applied { $0.assignee = user }
        }
    }

    private func load(fresh: Bool) async {
        if case .loaded(let d, _) = phase, d.issue.key == key, fresh {
            // Refresh in place: keep showing the current copy while the new one loads.
        } else {
            phase = .loading
        }
        do {
            let detail = try await details.fetch(key, estField: board.estField, fresh: fresh)
            let rich = await details.richTextFields()
            phase = .loaded(detail, rich)
        } catch {
            if Task.isCancelled { return }
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: Layout

    private func content(_ d: IssueDetail, _ rich: [JiraField]) -> some View {
        let f = d.issue.fields
        let comments = d.comments.sorted { $0.created > $1.created } // newest first
        let richShown = rich.filter { !(f.extra[$0.id]?.content.isEmpty ?? true) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(d)
                Text(f.summary)
                    .font(.ui(.title2).weight(.semibold))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                fieldsGrid(d)

                section("Description") {
                    if let description = f.extra["description"], description != .null {
                        ADFView(doc: description, attachments: d.attachments)
                    } else {
                        Text("No description").foregroundStyle(Theme.muted)
                    }
                }
                ForEach(richShown, id: \.id) { field in
                    section(field.name) { ADFView(doc: f.extra[field.id]!, attachments: d.attachments) }
                }
                if !d.attachments.isEmpty {
                    section("Attachments (\(d.attachments.count))") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(d.attachments) { AttachmentRow(attachment: $0) }
                        }
                    }
                }
                section("Comments (\(comments.count))") {
                    CommentComposer(key: key, mode: .new, onSaved: commentsChanged)
                    ForEach(comments) { c in
                        CommentView(comment: c, attachments: d.attachments, issueKey: key, me: board.me?.accountId,
                                    inline: $inlineComposer, onSaved: commentsChanged, onDelete: { deleting = c })
                    }
                }
            }
            .padding(20)
            // A readable column, centred when the window is wider (issue tabs).
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func copyLink(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        linkCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            linkCopied = false
        }
    }

    private func header(_ d: IssueDetail) -> some View {
        let f = d.issue.fields
        let type = f.issuetype?.name ?? ""
        let starred = stars.isStarred(key)
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3)
                .fill(issueTypeColors[type.lowercased()] ?? .gray)
                .frame(width: UIScale.pt(14), height: UIScale.pt(14))
                .help(type)
                .accessibilityLabel(type)
            if let parent = f.parent {
                Button("\(parent.key) /") { onOpen(parent.key) }
                    .buttonStyle(.link)
                    .help(parent.fields?.summary ?? parent.key)
                    .pointerStyle(.link)
            }
            SelectableLabel(text: key, font: .monospacedSystemFont(ofSize: UIScale.pt(NSFont.systemFontSize + 1), weight: .bold))
                .fixedSize()
            if let url = settings.siteURL?.appending(path: "browse/\(key)") {
                Button { copyLink(url) } label: {
                    Image(systemName: linkCopied ? "checkmark" : "link")
                        .foregroundStyle(linkCopied ? Color.green : Theme.muted)
                }
                .help(linkCopied ? "Copied" : "Copy Jira link")
                .accessibilityLabel("Copy Jira link")
                .pointerStyle(.link)
            }
            Spacer()
            Button { stars.set(d.issue, starred: !starred) } label: {
                Image(systemName: starred ? "star.fill" : "star").foregroundStyle(starred ? Theme.star : Theme.muted)
            }
            .help(starred ? "Unstar" : "Star")
            .accessibilityLabel(starred ? "Unstar" : "Star")
            .pointerStyle(.link)
            Button { Task { await load(fresh: true) } } label: { Image(systemName: "arrow.clockwise") }
                .help("Reload")
                .accessibilityLabel("Reload")
                .pointerStyle(.link)
            if let url = settings.siteURL?.appending(path: "browse/\(key)") {
                Button { openURL(url) } label: { Image(systemName: "arrow.up.right.square") }
                    .help("Open in Jira")
                    .accessibilityLabel("Open in Jira")
                    .pointerStyle(.link)
            }
            if let onClose {
                Button {
                    onClose()
                    IssueTabs.open(key, with: openWindow)
                } label: { Image(systemName: "macwindow.badge.plus") }
                    .help("Open in New Tab")
                    .accessibilityLabel("Open in New Tab")
                    .pointerStyle(.link)
                Button(action: onClose) { Image(systemName: "xmark") }
                    .keyboardShortcut(.cancelAction)
                    .help("Close (Esc)")
                    .accessibilityLabel("Close")
                    .pointerStyle(.link)
            }
        }
        .buttonStyle(.borderless)
    }

    private func fieldsGrid(_ d: IssueDetail) -> some View {
        let f = d.issue.fields
        return Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 10) {
            field("Status") {
                HStack(spacing: 8) {
                    StatusBadge(status: f.status)
                    let moves = transitions.filter { $0.to.id != f.status.id }
                    if !moves.isEmpty {
                        Menu("Move") {
                            ForEach(moves) { t in
                                Button(t.label) { Task { await transition(d.issue, t) } }
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .disabled(working)
                        .help("Change status")
                        .pointerStyle(.link)
                    }
                    if working { ProgressView().controlSize(.small) }
                }
            }
            field("Assignee") {
                Button { showAssign = true } label: {
                    HStack(spacing: 4) {
                        PersonLabel(user: f.assignee, empty: "Unassigned")
                        Image(systemName: "chevron.down").font(.ui(.caption2)).foregroundStyle(Theme.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(working)
                .help("Assign")
                .pointerStyle(.link)
                .popover(isPresented: $showAssign, arrowEdge: .bottom) {
                    AssignPicker(key: key, current: f.assignee, reporter: d.reporter) { user in
                        Task { await assign(user) }
                    }
                }
            }
            field("Reporter") { PersonLabel(user: d.reporter, empty: "—") }
            field("Priority") { Text(f.priority?.name ?? "—") }
            if let estField = board.estField {
                field(JiraDuration.timeFields.contains(estField) ? "Estimate" : board.estLabel) {
                    Text(board.estimate(for: d.issue) ?? "—")
                }
            }
            field("Time tracking") {
                VStack(alignment: .leading, spacing: 6) {
                    if let tt = d.timeTracking { TimeTrackingView(tt: tt) }
                    HStack {
                        Button("Log Time…") { showLogWork = true }.pointerStyle(.link)
                        Button("Set Remaining…") { showRemaining = true }.pointerStyle(.link)
                    }
                    .controlSize(.small)
                }
                .sheet(isPresented: $showLogWork) {
                    LogWorkSheet(key: key, tt: d.timeTracking) { seconds, started, remaining, desc in
                        try await board.logWork(key, seconds: seconds, started: started, remaining: remaining, description: desc)
                        Task { await applied { _ in } }
                    }
                }
                .sheet(isPresented: $showRemaining) {
                    RemainingSheet(key: key, tt: d.timeTracking) { remaining in
                        try await board.setRemaining(key, remaining)
                        Task { await applied { _ in } }
                    }
                }
            }
            field("Components") {
                Text(d.components.isEmpty ? "—" : d.components.joined(separator: ", "))
            }
            if details.sprintFieldId != nil {
                let sprints = d.sprints(field: details.sprintFieldId)
                field("Sprint") {
                    if sprints.isEmpty {
                        Text("—")
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(sprints.reversed()) { sprint in
                                HStack(spacing: 6) {
                                    Text(sprint.name).foregroundStyle(sprint.state == "closed" ? Theme.muted : .primary)
                                    if let state = sprint.state, state != "closed" {
                                        Text(state.uppercased())
                                            .font(.ui(.caption2).weight(.semibold))
                                            .foregroundStyle(Theme.muted)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if !f.labels.isEmpty {
                field("Labels") {
                    HStack(spacing: 4) {
                        ForEach(f.labels, id: \.self) { label in
                            Text(label)
                                .font(.ui(.caption))
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 3))
                        }
                    }
                }
            }
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(Theme.muted)
                .gridColumnAlignment(.trailing)
            content()
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: UIScale.pt(12), weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(Theme.muted)
            content()
        }
    }
}

// MARK: - Pieces

struct StatusBadge: View {
    let status: IssueFields.Status

    var body: some View {
        let color: Color = switch status.statusCategory?.key {
        case "done": .green
        case "indeterminate": .blue
        default: .gray
        }
        Text(status.name.uppercased())
            .font(.ui(.caption).weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
    }
}

struct PersonLabel: View {
    let user: JiraUser?
    let empty: String

    var body: some View {
        HStack(spacing: 6) {
            AvatarView(user: user, size: 20)
            Text(user?.displayName ?? empty)
        }
    }
}

/// Jira's "Time tracking" bar: logged vs remaining.
struct TimeTrackingView: View {
    let tt: TimeTracking

    var body: some View {
        let spent = Double(tt.timeSpentSeconds ?? 0), left = Double(tt.remainingEstimateSeconds ?? 0)
        let over = tt.originalEstimateSeconds.map { spent > Double($0) } ?? false
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: spent, total: max(spent + left, 1))
                .tint(over ? Theme.star : Theme.accent)
                .frame(maxWidth: 260)
            HStack {
                Text(tt.timeSpent.map { "\($0) logged" } ?? "No time logged")
                Spacer()
                Text(tt.remainingEstimate.map { "\($0) remaining" } ?? "No estimate")
            }
            .font(.ui(.caption))
            .foregroundStyle(Theme.muted)
            .frame(maxWidth: 260)
        }
    }
}

/// The reply or edit box open under one comment.
enum InlineComposer: Equatable {
    case reply(commentId: String)
    case edit(commentId: String)
}

struct CommentView: View {
    let comment: Comment
    let attachments: [Attachment]
    let issueKey: String
    /// My account id: only my comments can be edited or deleted.
    let me: String?
    @Binding var inline: InlineComposer?
    let onSaved: () async -> Void
    let onDelete: () -> Void

    @Environment(AppSettings.self) private var settings

    private var isMine: Bool { comment.author?.accountId != nil && comment.author?.accountId == me }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                AvatarView(user: comment.author, size: 20)
                Text(comment.author?.displayName ?? "Unknown").fontWeight(.semibold)
                if let date = JiraDate.parse(comment.created) {
                    Text(date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(Theme.muted)
                }
                if isEdited { Text("· edited").foregroundStyle(Theme.muted) }
                Spacer()
                actions
            }
            .font(.ui(.callout))
            if inline == .edit(commentId: comment.id), let editable = ADFBuilder.editableText(comment.body) {
                CommentComposer(key: issueKey, mode: .edit(comment, text: editable.text, mentions: editable.mentions),
                                onSaved: onSaved, onCancel: { inline = nil })
            } else if let body = comment.body {
                ADFView(doc: body, attachments: attachments)
            }
            if inline == .reply(commentId: comment.id), let author = comment.author {
                CommentComposer(key: issueKey, mode: .reply(author), onSaved: onSaved, onCancel: { inline = nil })
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Theme.border.frame(height: 1) }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 10) {
            if comment.author?.accountId != nil {
                Button("Reply") { inline = .reply(commentId: comment.id) }.pointerStyle(.link)
            }
            if isMine {
                if ADFBuilder.editableText(comment.body) != nil {
                    Button("Edit") { inline = .edit(commentId: comment.id) }.pointerStyle(.link)
                } else if let url = editInJiraURL {
                    Link("Edit in Jira", destination: url)
                        .help("Has formatting this app can't edit").pointerStyle(.link)
                }
                Button("Delete", action: onDelete).pointerStyle(.link)
            }
        }
        .buttonStyle(.link)
        .font(.ui(.caption))
    }

    private var editInJiraURL: URL? {
        settings.siteURL?.appending(path: "browse/\(issueKey)")
            .appending(queryItems: [.init(name: "focusedCommentId", value: comment.id)])
    }

    private var isEdited: Bool {
        guard let c = JiraDate.parse(comment.created), let u = comment.updated.flatMap(JiraDate.parse) else { return false }
        return u.timeIntervalSince(c) > 1
    }
}

/// Jira timestamps: "2024-01-02T10:11:12.345+0000".
enum JiraDate {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        return f
    }()

    static func parse(_ s: String) -> Date? { formatter.date(from: s) }

    /// For writes (e.g. a worklog's `started`). Seconds are dropped, like Jira's own dialog.
    static func format(_ d: Date) -> String {
        let minute = Calendar.current.dateInterval(of: .minute, for: d)?.start ?? d
        return formatter.string(from: minute)
    }
}
