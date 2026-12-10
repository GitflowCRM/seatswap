import SwiftUI
import SeatswapCore

struct AccountsView: View {
    @Environment(AppModel.self) private var model
    @State private var creating = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error = model.accountsError {
                    Label(error, systemImage: "exclamationmark.triangle")
                } else {
                    ForEach(model.accounts) { AccountRow(account: $0) }
                }
            }
            .padding(20)
        }
        .navigationTitle("Accounts")
        .toolbar {
            ToolbarItem {
                Button { creating = true } label: { Label("New Claude…", systemImage: "plus") }
                    .disabled(model.accountsError != nil)
            }
            ToolbarItem {
                Button { Task { await model.reloadAll(force: true) } } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh")
                    .disabled(!model.loading.isEmpty)
            }
        }
        .sheet(isPresented: $creating) { NewClaudeSheet() }
        .task { if model.demoScreen == "new" { creating = true } }
    }
}

struct AccountRow: View {
    @Environment(AppModel.self) private var model
    let account: Account
    @State private var confirmRestart = false
    @State private var confirmRemove = false
    @State private var renaming = false
    @State private var busy = false

    var body: some View {
        let running = model.isRunning(account)
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    if let path = account.iconPath, let image = NSImage(contentsOfFile: path) {
                        Image(nsImage: image).resizable().frame(width: 28, height: 28)
                    }
                    Text(account.name).font(.title3.bold())
                    Spacer()
                    Label(running ? "Running" : "Not running",
                          systemImage: running ? "circle.fill" : "circle")
                        .foregroundStyle(running ? .primary : .secondary)
                    Button("Open") { model.open(account) }
                    if running {
                        Button("Restart") { confirmRestart = true }.disabled(busy)
                    }
                    if !account.isBuiltIn {
                        Menu {
                            Button("Rename…") { renaming = true }
                            Button("Change icon…") { changeIcon() }
                            Divider()
                            Button("Remove…", role: .destructive) { confirmRemove = true }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).fixedSize()
                    }
                }
                Divider()
                if let folder = model.folders[account.id] {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Signed in · \(folder.sessionCount) sessions")
                            Text(folder.id).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Spacer()
                        if model.loading.contains(account.id) { ProgressView().controlSize(.small) }
                    }
                } else if model.notSignedIn(account) {
                    Text("\(account.name) is not signed in. Open it and sign in to Claude.").foregroundStyle(.secondary)
                } else {
                    HStack { ProgressView().controlSize(.small); Text("Loading sessions") }
                }
            }
            .padding(6)
        }
        .confirmationDialog("This closes all of \(account.name)'s Claude windows. Running sessions stop.",
                            isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Restart", role: .destructive) {
                busy = true
                Task { await model.restart(account); busy = false }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Remove '\(account.name)'? The app is deleted. Its data folder and sessions stay on this Mac.",
                            isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                let a = account, running = model.isRunning(account)
                Task { model.message = await model.change { try $0.remove(a, isRunning: running) } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $renaming) { RenameSheet(account: account) }
    }

    func changeIcon() {
        guard let url = Launcher.pickFile(types: ["png", "jpg", "jpeg", "icns"]) else { return }
        let a = account
        Task { model.message = await model.change { _ = try $0.changeIcon(a, to: url) } }
    }
}

struct RenameSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let account: Account
    @State private var name = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename '\(account.name)'").font(.headline)
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            if let error { Text(error).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Rename") {
                    let a = account, n = name
                    Task {
                        if let e = await model.change({ _ = try $0.rename(a, to: n) }) { error = e } else { dismiss() }
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 380)
        .onAppear { name = account.name }
    }
}

struct NewClaudeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var icon: URL?
    @State private var dataDir: URL?
    @State private var error: String?
    @State private var working = false

    var effectiveDir: URL? { dataDir ?? (name.isEmpty ? nil : model.store.defaultDataDir(for: name)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Claude").font(.headline)
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            HStack {
                Text("Icon").frame(width: 80, alignment: .leading)
                if let icon, let image = NSImage(contentsOf: icon) {
                    Image(nsImage: image).resizable().frame(width: 24, height: 24)
                }
                Text(icon?.lastPathComponent ?? "Claude's icon").foregroundStyle(.secondary)
                Spacer()
                Button("Choose…") { icon = Launcher.pickFile(types: ["png", "jpg", "jpeg", "icns"]) ?? icon }
            }
            HStack {
                Text("Data folder").frame(width: 80, alignment: .leading)
                Text(effectiveDir?.path ?? "").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Choose…") { dataDir = Launcher.pickFolder() ?? dataDir }
            }
            if let error { Text(error).foregroundStyle(.secondary) }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") { create() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || working)
            }
        }
        .padding(20).frame(width: 480)
        .onAppear {
            if model.demoScreen == "new", let root = model.demoRoot {
                name = "Client projects 2"
                icon = root.appendingPathComponent("placeholder-icon.png")
            }
        }
    }

    func create() {
        guard let dir = effectiveDir else { return }
        working = true
        let n = name, i = icon
        Task {
            let e = await model.change { _ = try $0.create(name: n, icon: i, dataDir: dir) }
            working = false
            if let e { error = e } else { dismiss() }
        }
    }
}
