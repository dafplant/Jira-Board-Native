import SwiftUI

/// Assignee filter: tick people to show only their issues. No ticks means everyone.
struct PeoplePicker: View {
    @Environment(BoardStore.self) private var board

    var body: some View {
        let meId = board.me?.accountId
        VStack(alignment: .leading, spacing: 0) {
            ForEach(board.boardPeople) { person in
                Toggle(isOn: Binding(
                    get: { board.people.contains(person.id) },
                    set: { on in
                        if on { board.people.insert(person.id) } else { board.people.remove(person.id) }
                    }
                )) {
                    HStack(spacing: 8) {
                        AvatarView(user: person.user, size: 22)
                        Text(person.name)
                        if person.id == meId { Text("(me)").foregroundStyle(.secondary) }
                        Spacer(minLength: 12)
                        Text("\(person.count)").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
                .padding(.vertical, 4)
            }
            Divider().padding(.vertical, 6)
            Button("Show Everyone") { board.people = [] }
                .disabled(board.people.isEmpty).pointerStyle(.link)
        }
        .padding(12)
        .frame(minWidth: 240)
    }
}
