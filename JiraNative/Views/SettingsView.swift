import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(BoardStore.self) private var board
    @State private var choosingBoards = false
    @State private var token = ""
    @State private var importing = false
    @State private var message: String?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                TextField("Jira site", text: $settings.baseURL, prompt: Text("https://your-site.atlassian.net"))
                TextField("Email", text: $settings.email)
                SecureField("API token", text: $token, prompt: Text(settings.token.isEmpty ? "Paste token" : "Saved in Keychain"))
                    .onSubmit(saveToken)
                LabeledContent("Boards") {
                    HStack {
                        Text(boardSummary).foregroundStyle(.secondary).lineLimit(2).truncationMode(.tail)
                        Button("Choose…") { choosingBoards = true }
                            .disabled(settings.connectionClient == nil).pointerStyle(.link)
                    }
                }
            } footer: {
                Link("Create an API token", destination: URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!).pointerStyle(.link)
                    .font(.ui(.caption))
            }
            Section {
                @Bindable var scale = UIScale.shared
                Picker("Text size", selection: $scale.factor) {
                    ForEach(UIScale.steps, id: \.self) { step in
                        Text(step == 1 ? "Default (100%)" : "\(Int((step * 100).rounded()))%").tag(step)
                    }
                }
            } header: {
                Text("Appearance")
            } footer: {
                Text("Also View › Bigger Text (⌘=) and Smaller Text (⌘−).").font(.ui(.caption)).foregroundStyle(.secondary)
            }
            Section {
                if settings.isComplete {
                    Label("Ready. The board loads in the main window.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Label("Still needed: \(settings.missing.formatted(.list(type: .and)))", systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                }
            }
            HStack {
                Button("Import .env…") { importing = true }.pointerStyle(.link)
                Spacer()
                if let message { Text(message).font(.ui(.caption)).foregroundStyle(.secondary) }
                Button("Save Token", action: saveToken).disabled(token.isEmpty)
                    .keyboardShortcut(.defaultAction).pointerStyle(.link)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .text]) { result in
            do {
                try settings.importEnv(from: result.get())
                message = "Imported"
            } catch {
                message = error.localizedDescription
            }
        }
        .fileDialogBrowserOptions(.includeHiddenFiles)
        .sheet(isPresented: $choosingBoards) { BoardPicker() }
    }

    private var boardSummary: String {
        let ids = settings.boardIds
        if ids.isEmpty { return settings.connectionClient == nil ? "Connect first" : "None" }
        return ids.map { board.boardNames[$0] ?? "#\($0)" }.formatted(.list(type: .and))
    }

    private func saveToken() {
        guard !token.isEmpty else { return }
        settings.saveToken(token)
        token = ""
        message = "Token saved"
    }
}
