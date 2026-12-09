import SwiftUI

struct BoardView: View {
    @Environment(BoardStore.self) private var board
    @Environment(AppSettings.self) private var settings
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
                if settings.boardIds.count > 1 {
                    ToolbarItem(placement: .navigation) {
                        Picker("Board", selection: Binding(
                            get: { settings.currentBoardId ?? 0 },
                            set: { settings.activeBoardId = $0 })) {
                            ForEach(settings.boardIds, id: \.self) { id in
                                Text(board.boardNames[id] ?? "Board \(id)").tag(id)
                            }
                        }
                        .help("Switch board")
                    }
                }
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
                    .help("Filter by assignee").pointerStyle(.link)
                    .popover(isPresented: $showPeople, arrowEdge: .bottom) {
                        PeoplePicker(people: board.boardPeople, selection: $board.people, meId: board.me?.accountId)
                    }
                }
                ToolbarItem {
                    Button { IssueTabs.openBacklog(with: openWindow) } label: {
                        Label("Backlog", systemImage: "list.bullet.rectangle")
                    }
                    .help("Backlog (⇧⌘B)").pointerStyle(.link)
                }
                ToolbarItem {
                    Button { openWindow(id: "starred") } label: {
                        Label("Starred", systemImage: "star")
                    }
                    .badge(stars.stars.count)
                    .help("Starred issues (⇧⌘S)").pointerStyle(.link)
                }
                ToolbarItem {
                    Button { Task { await board.refreshIssues() } } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .disabled(board.isLoading)
                    .help(board.lastLoad.map { "Updated \($0.formatted(date: .omitted, time: .shortened))" } ?? "Refresh").pointerStyle(.link)
                }
            }
            .overlay {
                if let key = board.selectedKey {
                    IssueModal(key: key, onOpen: { board.selectedKey = $0 }, onClose: { board.selectedKey = nil })
                }
            }
            .animation(.snappy(duration: 0.2), value: board.selectedKey == nil)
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
                    Button("Try Again") { Task { await board.load() } }.pointerStyle(.link)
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
            HStack(alignment: .top, spacing: 10) {
                ForEach(Array(board.columns.enumerated()), id: \.offset) { i, column in
                    ColumnView(name: column.name, issues: groups[i], stage: Theme.stage(i)) { key in
                        Task {
                            await board.move(key, toColumn: i, prompt: prompter.ask)
                            details.invalidate(key)
                        }
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .background(Theme.background)
        .overlay {
            if !board.isLoading && groups.allSatisfy(\.isEmpty) {
                if board.hasFilters && !board.issues.isEmpty {
                    ContentUnavailableView {
                        Label("No issues match these filters.", systemImage: "line.3.horizontal.decrease.circle")
                    } actions: {
                        Button("Clear Filters") { board.clearFilters() }.pointerStyle(.link)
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
    /// The column's accent: top edge and heading.
    let stage: Color
    /// A card (by key) was dropped here.
    let onDrop: (String) -> Void
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(name.uppercased())
                    .font(.system(size: UIScale.pt(12), weight: .bold))
                    .tracking(0.5)
                    .lineLimit(1)
                Text("\(issues.count)")
                    .font(.system(size: UIScale.pt(12)).monospacedDigit())
                Spacer()
            }
            .foregroundStyle(isTargeted ? Theme.accent : stage)
            .padding(.horizontal, 10).padding(.top, 10)
            .accessibilityElement(children: .combine)
            ScrollView(.vertical) {
                LazyVStack(spacing: 6) {
                    ForEach(issues) { CardView(issue: $0) }
                }
                .padding(.horizontal, 6).padding(.bottom, 6)
            }
            .scrollIndicators(.automatic)
        }
        .frame(width: 280)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.panel)
        .overlay(alignment: .top) { stage.frame(height: 3) }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(isTargeted ? Theme.accent : .clear, lineWidth: 2)
        }
        .dropDestination(for: String.self) { keys, _ in
            guard let key = keys.first, !issues.contains(where: { $0.key == key }) else { return false }
            onDrop(key)
            return true
        } isTargeted: { isTargeted = $0 }
        .animation(.snappy(duration: 0.2), value: issues.map(\.key))
    }
}

/// The selected issue as a centred card over a dimmed board. Click outside or Esc closes it.
private struct IssueModal: View {
    let key: String
    let onOpen: (String) -> Void
    let onClose: () -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.4)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                IssueDetailView(key: key, onOpen: onOpen, onClose: onClose)
                    .frame(width: min(900, geo.size.width - 32), height: max(0, geo.size.height - 32))
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
                    .shadow(color: .black.opacity(0.25), radius: 20, y: 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .transition(.opacity)
    }
}

private struct ErrorBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            Text(message).lineLimit(2)
            Button("Dismiss", action: dismiss).buttonStyle(.borderless).pointerStyle(.link)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .padding()
    }
}
