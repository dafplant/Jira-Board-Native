import SwiftUI

/// Assignee filter: tick people to show only their issues. No ticks means everyone.
struct PeoplePicker: View {
    let people: [BoardStore.Person]
    @Binding var selection: Set<String>
    var meId: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(people) { person in
                Toggle(isOn: Binding(
                    get: { selection.contains(person.id) },
                    set: { on in
                        if on { selection.insert(person.id) } else { selection.remove(person.id) }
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
            Button("Show Everyone") { selection = [] }
                .disabled(selection.isEmpty).pointerStyle(.link)
        }
        .padding(12)
        .frame(minWidth: 240)
    }
}
