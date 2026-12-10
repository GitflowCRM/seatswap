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
    @State private var changing = false
    @State private var busy = false

    var body: some View {
        let running = model.isRunning(slot)
        let chosen = model.chosen[slot]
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
                if model.loading.contains(slot) && chosen == nil {
                    HStack { ProgressView().controlSize(.small); Text("Loading sessions") }
                } else if let chosen, !changing {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Session folder").font(.caption).foregroundStyle(.secondary)
                            Text(chosen.id).font(.callout.monospaced()).textSelection(.enabled)
                            Text(summary(chosen)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.loading.contains(slot) { ProgressView().controlSize(.small) }
                        Button("Change") { changing = true }
                    }
                } else {
                    FolderPicker(slot: slot, onDone: { changing = false })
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

    func summary(_ f: SessionFolder) -> String {
        let latest = f.latestActivity.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "no activity"
        return "\(f.sessionCount) sessions, latest \(latest)"
    }
}

struct FolderPicker: View {
    @Environment(AppModel.self) private var model
    let slot: AccountSlot
    let onDone: () -> Void

    var body: some View {
        let folders = model.found[slot] ?? []
        VStack(alignment: .leading, spacing: 8) {
            Text("Choose which sign-in this account uses").font(.headline)
            if folders.isEmpty && !model.loading.contains(slot) {
                Text("No session folders were found for \(slot.name). Open it and sign in first.")
                    .foregroundStyle(.secondary)
            }
            ForEach(folders) { f in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.id).font(.callout.monospaced())
                        let latest = f.latestActivity.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "no activity"
                        Text("\(f.sessionCount) sessions, latest \(latest)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Use this") { Task { await model.choose(f, for: slot); onDone() } }
                }
                Divider()
            }
            if model.chosen[slot] != nil {
                Button("Cancel", action: onDone)
            }
        }
    }
}
