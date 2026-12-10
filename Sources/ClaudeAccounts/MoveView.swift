import SwiftUI
import ClaudeAccountsCore

struct MoveView: View {
    @Environment(AppModel.self) private var model
    @State private var from: AccountSlot = .one
    @State private var query = ""
    @State private var page = 1
    @State private var result: SessionPage?
    @State private var error: String?
    @State private var moving: SessionItem?
    private let perPage = 20

    struct LoadKey: Hashable { let from: AccountSlot; let query: String; let page: Int; let rev: Int }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("From", selection: $from) {
                    ForEach(AccountSlot.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 260)
                Text("To \(from.other.name)").foregroundStyle(.secondary)
                Spacer()
                TextField("Search title or folder", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
            }
            .padding(12)
            Divider()
            content
            Divider()
            pager.padding(10)
        }
        .navigationTitle("Move sessions")
        .task(id: LoadKey(from: from, query: query, page: page, rev: model.folderRevision)) { await load() }
        .onChange(of: from) { page = 1 }
        .onChange(of: query) { page = 1 }
        .sheet(item: $moving) { item in
            MoveSheet(item: item, from: from) { Task { await load() } }
        }
    }

    @ViewBuilder var content: some View {
        if let error {
            ContentUnavailableView {
                Label("Cannot list sessions", systemImage: "exclamationmark.triangle")
            } description: { Text(error) }
        } else if let result, result.items.isEmpty {
            ContentUnavailableView("No sessions", systemImage: "tray",
                                   description: Text(query.isEmpty ? "This account has no sessions." : "Nothing matches the search."))
        } else if let result {
            List(result.items) { item in
                SessionRow(item: item, from: from) { moving = item }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    var pager: some View {
        let total = result?.total ?? 0
        let start = total == 0 ? 0 : (page - 1) * perPage + 1
        let end = min(page * perPage, total)
        return HStack {
            Text(total == 0 ? "0 of 0" : "\(start)–\(end) of \(total)").foregroundStyle(.secondary)
            Spacer()
            Button { page -= 1 } label: { Image(systemName: "chevron.left") }.disabled(page <= 1)
            Button { page += 1 } label: { Image(systemName: "chevron.right") }.disabled(end >= total)
        }
    }

    func load() async {
        let service = model.service, f = from, q = query, p = page
        do {
            let r = try await Task.detached { try service.listRootSessions(account: f, query: q, page: p, perPage: 20) }.value
            result = r; error = nil
        } catch {
            result = nil; self.error = error.localizedDescription
        }
    }
}

struct SessionRow: View {
    @Environment(AppModel.self) private var model
    let item: SessionItem
    let from: AccountSlot
    let onMove: () -> Void
    @State private var expanded = false
    @State private var children: [SessionNode]?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                if item.subSessionCount > 0 {
                    Button { expanded.toggle(); if expanded { loadChildren() } } label: {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").frame(width: 14)
                    }.buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: 14, height: 1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title.isEmpty ? "Untitled session" : item.title).font(.headline)
                    HStack(spacing: 8) {
                        Text(URL(fileURLWithPath: item.cwd).lastPathComponent)
                        if item.subSessionCount > 0 { Text("\(item.subSessionCount) sub sessions") }
                        if let d = item.lastActivityAt { Text(d.formatted(date: .abbreviated, time: .shortened)) }
                        if item.isArchived { Text("Archived") }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Move…", action: onMove)
            }
            if expanded, let children {
                SubTree(nodes: children, depth: 1)
            }
        }
        .padding(.vertical, 4)
    }

    func loadChildren() {
        guard children == nil else { return }
        let service = model.service, id = item.id, f = from
        Task {
            children = try? await Task.detached { try service.subSessions(of: id, account: f) }.value
        }
    }
}

struct SubTree: View {
    let nodes: [SessionNode]
    let depth: Int
    var body: some View {
        ForEach(nodes) { n in
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Image(systemName: "arrow.turn.down.right").foregroundStyle(.secondary)
                    Text(n.item.title.isEmpty ? "Untitled session" : n.item.title)
                    if let d = n.item.lastActivityAt {
                        Text(d.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, CGFloat(depth) * 18 + 20)
                SubTree(nodes: n.children, depth: depth + 1)
            }
        }
    }
}

struct MoveSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: SessionItem
    let from: AccountSlot
    let onFinished: () -> Void

    enum Phase: Equatable { case confirm, working, done, failed(String) }
    @State private var phase: Phase = .confirm
    @State private var confirmRestart = false
    @State private var restarting = false

    var to: AccountSlot { from.other }
    var title: String { item.title.isEmpty ? "Untitled session" : item.title }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch phase {
            case .confirm, .working:
                let subs = item.subSessionCount == 1 ? "1 sub session" : "\(item.subSessionCount) sub sessions"
                Text("Move '\(title)' and \(subs) to \(to.name)? The original stays in \(from.name).")
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(phase == .working)
                    Button("Move") { run() }.keyboardShortcut(.defaultAction).disabled(phase == .working)
                }
                if phase == .working { ProgressView().controlSize(.small) }
            case .done:
                Text("Moved. Restart \(to.name) to see it.")
                HStack {
                    Spacer()
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                    if model.isRunning(to) {
                        Button("Restart") { confirmRestart = true }.disabled(restarting)
                    } else {
                        Button("Open \(to.name)") { model.open(to); dismiss() }
                    }
                }
            case .failed(let message):
                Text(message)
                HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.defaultAction) }
            }
        }
        .padding(20)
        .frame(width: 420)
        .confirmationDialog("This closes all of \(to.name)'s Claude windows. Running sessions stop.",
                            isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Restart", role: .destructive) {
                restarting = true
                Task { await model.restart(to); dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    func run() {
        phase = .working
        let service = model.service, id = item.id, f = from, t = to
        Task {
            do {
                try await Task.detached {
                    let plan = try service.planMove(rootId: id, from: f, to: t)
                    _ = try service.move(plan)
                }.value
                phase = .done
                onFinished()
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}
