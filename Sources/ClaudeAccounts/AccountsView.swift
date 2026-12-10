import SwiftUI
import ClaudeAccountsCore

struct AccountsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(AccountSlot.allCases) { slot in
                    AccountRow(slot: slot)
                }
            }
            .padding(20)
        }
        .navigationTitle("Accounts")
        .toolbar {
            ToolbarItem {
                Button { Task { await model.reload(AccountSlot.allCases, force: true) } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refresh")
                .disabled(!model.loading.isEmpty)
            }
        }
    }
}

struct AccountRow: View {
    @Environment(AppModel.self) private var model
    let slot: AccountSlot
    @State private var confirmRestart = false
    @State private var busy = false

    var body: some View {
        let running = model.isRunning(slot)
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(slot.name).font(.title3.bold())
                    Spacer()
                    Label(running ? "Running" : "Not running",
                          systemImage: running ? "circle.fill" : "circle")
                        .foregroundStyle(running ? .primary : .secondary)
                    Button("Open") { model.open(slot) }
                    if running {
                        Button("Restart") { confirmRestart = true }
                            .disabled(busy)
                    }
                }
                Divider()
                if let folder = model.folders[slot] {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Signed in · \(folder.sessionCount) sessions")
                            Text(folder.id).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Spacer()
                        if model.loading.contains(slot) { ProgressView().controlSize(.small) }
                    }
                } else if model.notSignedIn(slot) {
                    Text("\(slot.name) is not signed in. Open it and sign in to Claude.").foregroundStyle(.secondary)
                } else {
                    HStack { ProgressView().controlSize(.small); Text("Loading sessions") }
                }
            }
            .padding(6)
        }
        .confirmationDialog("This closes all of \(slot.name)'s Claude windows. Running sessions stop.",
                            isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Restart", role: .destructive) {
                busy = true
                Task { await model.restart(slot); busy = false }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}
