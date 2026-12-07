import SwiftUI

/// Turns the transition sheet into an async call: `await prompter.ask(issue, options)`.
/// Each window owns one and attaches it with `.transitionSheet(prompter)`.
@Observable
final class TransitionPrompter {
    struct Request: Identifiable {
        let id = UUID()
        let issue: Issue
        let options: [Transition]
        fileprivate let resolve: (TransitionChoice?) -> Void
    }

    private(set) var request: Request?

    func ask(_ issue: Issue, _ options: [Transition]) async -> TransitionChoice? {
        finish(nil) // a newer move replaces any sheet still open
        return await withCheckedContinuation { cont in
            var done = false
            request = Request(issue: issue, options: options) { choice in
                guard !done else { return }
                done = true
                cont.resume(returning: choice)
            }
        }
    }

    func finish(_ choice: TransitionChoice?) {
        let r = request
        request = nil
        r?.resolve(choice)
    }
}

extension View {
    func transitionSheet(_ prompter: TransitionPrompter) -> some View {
        sheet(item: Binding(get: { prompter.request }, set: { if $0 == nil { prompter.finish(nil) } })) { req in
            TransitionSheet(issue: req.issue, options: req.options) { prompter.finish($0) }
        }
    }
}

/// Jira's transition screen: pick a transition when there's more than one, and fill the fields it needs.
struct TransitionSheet: View {
    let issue: Issue
    let options: [Transition]
    let done: (TransitionChoice?) -> Void

    @Environment(AppSettings.self) private var settings
    @State private var transitionId: String
    @State private var checks: [String: Set<String>] = [:]
    @State private var picks: [String: String] = [:]
    @State private var texts: [String: String] = [:]

    init(issue: Issue, options: [Transition], done: @escaping (TransitionChoice?) -> Void) {
        self.issue = issue
        self.options = options
        self.done = done
        _transitionId = State(initialValue: options[0].id)
    }

    private var current: Transition { options.first { $0.id == transitionId } ?? options[0] }
    private var fields: [(id: String, field: TransitionField)] { current.promptFields(from: issue.fields.status) }

    private func isSupported(_ f: TransitionField) -> Bool {
        f.isCheckboxes || !f.allowedValues.isEmpty || f.schema?.type == "string" || f.schema?.type == "number"
    }
    private var unsupported: [String] { fields.filter { !isSupported($0.field) }.map(\.field.name) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Move \(issue.key)").font(.ui(.headline))
            Form {
                if options.count > 1 {
                    Picker("Transition", selection: $transitionId) {
                        ForEach(options) { Text("\($0.name) → \($0.to.name)").tag($0.id) }
                    }
                } else {
                    LabeledContent(current.name) { Text(current.to.name).fontWeight(.semibold) }
                }
                ForEach(fields.filter { isSupported($0.field) }, id: \.id) { input($0.id, $0.field) }
            }
            if !unsupported.isEmpty {
                HStack(spacing: 4) {
                    Text("Needs fields this app can't edit (\(unsupported.joined(separator: ", "))).")
                    if let url = settings.siteURL?.appending(path: "browse/\(issue.key)") {
                        Link("Open in Jira", destination: url).pointerStyle(.link)
                    }
                }
                .font(.ui(.callout))
                .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { done(nil) }
                    .keyboardShortcut(.cancelAction).pointerStyle(.link)
                Button("Move") { done(TransitionChoice(transition: current, fields: values)) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid).pointerStyle(.link)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { reset() }
        .onChange(of: transitionId) { reset() }
    }

    @ViewBuilder private func input(_ id: String, _ f: TransitionField) -> some View {
        if f.isCheckboxes {
            LabeledContent(f.name) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(f.allowedValues) { opt in
                        Toggle(opt.label, isOn: Binding(
                            get: { checks[id, default: []].contains(opt.id) },
                            set: { on in
                                if on { checks[id, default: []].insert(opt.id) } else { checks[id, default: []].remove(opt.id) }
                            }
                        ))
                    }
                    if f.required && checks[id, default: []].isEmpty {
                        Text("Tick at least one").font(.ui(.caption)).foregroundStyle(.red)
                    }
                }
            }
        } else if !f.allowedValues.isEmpty {
            Picker(f.name, selection: Binding(get: { picks[id] ?? "" }, set: { picks[id] = $0 })) {
                ForEach(f.allowedValues) { Text($0.label).tag($0.id) }
            }
        } else {
            TextField(f.name, text: Binding(get: { texts[id] ?? "" }, set: { texts[id] = $0 }))
        }
    }

    /// Defaults for the chosen transition: checkboxes as they are on the issue, first option picked.
    private func reset() {
        checks = [:]; picks = [:]; texts = [:]
        for (id, f) in fields {
            if f.isCheckboxes {
                checks[id] = Set((issue.fields.extra[id]?.array ?? []).compactMap { $0["id"]?.string })
            } else if let first = f.allowedValues.first {
                picks[id] = first.id
            }
        }
    }

    private var isValid: Bool {
        guard unsupported.isEmpty else { return false }
        return fields.allSatisfy { id, f in
            if f.isCheckboxes { return !f.required || !checks[id, default: []].isEmpty }
            if !f.allowedValues.isEmpty { return picks[id] != nil }
            let text = texts[id, default: ""].trimmingCharacters(in: .whitespaces)
            if f.schema?.type == "number" { return Double(text) != nil }
            return !text.isEmpty
        }
    }

    private var values: [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        for (id, f) in fields {
            if f.isCheckboxes {
                out[id] = .array(checks[id, default: []].sorted().map { ["id": .string($0)] })
            } else if !f.allowedValues.isEmpty, let pick = picks[id] {
                out[id] = f.schema?.type == "array" ? [["id": .string(pick)]] : ["id": .string(pick)]
            } else {
                let text = texts[id, default: ""].trimmingCharacters(in: .whitespaces)
                out[id] = f.schema?.type == "number" ? .number(Double(text) ?? 0) : .string(text)
            }
        }
        return out
    }
}
