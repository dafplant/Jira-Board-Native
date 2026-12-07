import SwiftUI

struct BoardView: View {
    @Environment(BoardStore.self) private var board
    @Environment(StarStore.self) private var stars
    @Environment(DetailStore.self) private var details
    @Environment(\.openWindow) private var openWindow
    @State private var showPeople = false
    @State private var prompter = TransitionPrompter()

    var body: some View {
        @Bindable var board = board
        content
            .searchable(text: $board.query, placement: .toolbar, prompt: "Filter issues")
            .toolbar {
                if let sprints = board.sprints, sprints.count > 1 {
                    ToolbarItem {
                        Picker("Sprint", selection: $board.sprintId) {
                            ForEach(sprints) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .onChange(of: board.sprintId) { Task { await board.refreshIssues() } }
                    }
                }
                ToolbarItem {
                    Toggle(isOn: $board.onlyMine) {
                        Label("Only mine", systemImage: "person.crop.circle")
                    }
                    .help("Only my issues")
                }
                ToolbarItem {
                    Button { showPeople.toggle() } label: {
                        Label(board.peopleLabel, systemImage: board.people.isEmpty ? "person.2" : "person.2.fill")
                            .labelStyle(.titleAndIcon)
                    }
                    .help("Filter by assignee")
                    .popover(isPresented: $showPeople, arrowEdge: .bottom) { PeoplePicker() }
                }
                ToolbarItem {
                    Button { openWindow(id: "starred") } label: {
                        Label("Starred", systemImage: "star")
                    }
                    .badge(stars.stars.count)
                    .help("Starred issues (⇧⌘S)")
                }
                ToolbarItem {
                    Button { Task { await board.refreshIssues() } } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .disabled(board.isLoading)
                    .help(board.lastLoad.map { "Updated \($0.formatted(date: .omitted, time: .shortened))" } ?? "Refresh")
                }
            }
            .inspector(isPresented: Binding(
                get: { board.selectedKey != nil },
                set: { if !$0 { board.selectedKey = nil } }
            )) {
                if let key = board.selectedKey {
                    IssueDetailView(key: key, onOpen: { board.selectedKey = $0 }, onClose: { board.selectedKey = nil })
                        .inspectorColumnWidth(min: 380, ideal: 520, max: 900)
                }
            }
            .transitionSheet(prompter)
            .overlay(alignment: .bottom) {
                if let error = board.error {
                    ErrorBanner(message: error) { board.error = nil }
                }
            }
    }

    @ViewBuilder private var content: some View {
        if board.columns.isEmpty {
            if board.isLoading {
                ProgressView("Loading board…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("Couldn't load board", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(board.error ?? "")
                } actions: {
                    Button("Try Again") { Task { await board.load() } }
                }
            }
        } else if board.sprints?.isEmpty == true {
            ContentUnavailableView("No active sprint on this board.", systemImage: "calendar.badge.exclamationmark")
        } else {
            columnsView
        }
    }

    private var columnsView: some View {
        let groups = board.issuesByColumn
        return ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(board.columns.enumerated()), id: \.offset) { i, column in
                    ColumnView(name: column.name, issues: groups[i]) { key in
                        Task {
                            await board.move(key, toColumn: i, prompt: prompter.ask)
                            details.invalidate(key)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .overlay {
            if !board.isLoading && groups.allSatisfy(\.isEmpty) {
                if board.hasFilters && !board.issues.isEmpty {
                    ContentUnavailableView {
                        Label("No issues match these filters.", systemImage: "line.3.horizontal.decrease.circle")
                    } actions: {
                        Button("Clear Filters") { board.clearFilters() }
                    }
                } else {
                    ContentUnavailableView(board.sprintId != nil ? "No issues in this sprint." : "No issues in this board view.",
                                           systemImage: "tray")
                }
            }
        }
    }
}

struct ColumnView: View {
    let name: String
    let issues: [Issue]
    /// A card (by key) was dropped here.
    let onDrop: (String) -> Void
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(name.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("\(issues.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .padding(.horizontal, 4)
            ScrollView(.vertical) {
                LazyVStack(spacing: 8) {
                    ForEach(issues) { CardView(issue: $0) }
                }
                .padding(.bottom, 8)
            }
            .scrollIndicators(.automatic)
        }
        .padding(8)
        .frame(width: 280)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.tint, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .dropDestination(for: String.self) { keys, _ in
            guard let key = keys.first, !issues.contains(where: { $0.key == key }) else { return false }
            onDrop(key)
            return true
        } isTargeted: { isTargeted = $0 }
        .animation(.snappy(duration: 0.2), value: issues.map(\.key))
    }
}

private struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            Text(message).lineLimit(2)
            Button("Dismiss", action: dismiss).buttonStyle(.borderless)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .padding()
    }
}
