import SwiftUI

/// Jira's "Log time" dialog.
struct LogWorkSheet: View {
    let key: String
    let tt: TimeTracking?
    /// Seconds spent, started, new remaining estimate (nil: reduce automatically), description.
    let save: (Int, Date, String?, String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var spent = ""
    @State private var remaining = ""
    @State private var started = Date.now
    @State private var desc = ""
    @State private var saving = false
    @State private var error: String?

    private var spentSeconds: Int? { JiraDuration.parse(spent).flatMap { $0 > 0 ? $0 : nil } }
    private var remainingValue: String { remaining.trimmingCharacters(in: .whitespaces) }
    private var isValid: Bool { spentSeconds != nil && (remainingValue.isEmpty || JiraDuration.parse(remainingValue) != nil) }

    private var remainingPrompt: String {
        guard let left = tt?.remainingEstimateSeconds else { return "Unchanged" }
        return "Auto: " + JiraDuration.format(seconds: Double(max(0, left - (spentSeconds ?? 0))))
    }

    var body: some View {
        TimeSheetLayout(title: "Log time on \(key)", error: error, saving: saving, canSave: isValid, save: submit) {
            TextField("Time spent", text: $spent, prompt: Text("e.g. 1h 30m"))
            TextField("Time remaining", text: $remaining, prompt: Text(remainingPrompt))
            DatePicker("Date started", selection: $started)
            TextField("Work description", text: $desc, prompt: Text("Optional"), axis: .vertical)
                .lineLimit(3...8)
            Text("Use w, d, h, m, e.g. 2d 4h 30m. Leave remaining blank to reduce it automatically.")
                .font(.ui(.caption))
                .foregroundStyle(.secondary)
        }
    }

    private func submit() async {
        guard let seconds = spentSeconds else { return }
        saving = true
        defer { saving = false }
        do {
            try await save(seconds, started, remainingValue.isEmpty ? nil : remainingValue,
                           desc.trimmingCharacters(in: .whitespacesAndNewlines))
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Changes only the remaining estimate. Logs no work.
struct RemainingSheet: View {
    let key: String
    let tt: TimeTracking?
    let save: (String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var remaining = ""
    @State private var saving = false
    @State private var error: String?

    private var value: String { remaining.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        TimeSheetLayout(title: "Set time remaining on \(key)", error: error, saving: saving,
                        canSave: JiraDuration.parse(value) != nil, save: submit) {
            TextField("Time remaining", text: $remaining, prompt: Text("e.g. 1h 30m"))
            Text("Use w, d, h, m, e.g. 2d 4h 30m. This changes the estimate only; no time is logged.")
                .font(.ui(.caption))
                .foregroundStyle(.secondary)
        }
        .onAppear {
            remaining = tt?.remainingEstimateSeconds.map { JiraDuration.format(seconds: Double($0)) } ?? ""
        }
    }

    private func submit() async {
        saving = true
        defer { saving = false }
        do {
            try await save(value)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Title, form, error and Cancel/Save. The sheet stays open until Jira accepts the change.
private struct TimeSheetLayout<Fields: View>: View {
    let title: String
    let error: String?
    let saving: Bool
    let canSave: Bool
    let save: () async -> Void
    @ViewBuilder let fields: Fields

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.ui(.headline))
            Form { fields }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.ui(.callout))
            }
            HStack {
                if saving { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction).pointerStyle(.link)
                Button("Save") { Task { await save() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave || saving).pointerStyle(.link)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
