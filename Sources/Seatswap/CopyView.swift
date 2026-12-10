import SwiftUI
import SeatswapCore

struct CopyView: View {
    @Environment(AppModel.self) private var model
    @State private var fromId = Account.builtInId
    @State private var toId = ""
    @State private var query = ""
    @State private var page = 1
    @State private var result: SessionPage?
    @State private var error: String?
    @State private var moving: SessionItem?
    @State private var demoSheetShown = false
    private let perPage = 20

    var from: Account { model.accounts.first { $0.id == fromId } ?? model.accounts[0] }
    var to: Account {
        model.accounts.first { $0.id == toId && $0.id != from.id } ?? model.accounts.first { $0.id != from.id } ?? from
    }

    struct LoadKey: Hashable { let from: Account; let to: Account; let query: String; let page: Int; let rev: Int }
    @State private var loading = false
    @State private var copied: [String: CopyLogEntry] = [:]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("From", selection: $fromId) {
                    ForEach(model.accounts) { Text($0.name).tag($0.id) }
                }
                .frame(maxWidth: 220)
                Picker("To", selection: Binding(get: { to.id }, set: { toId = $0 })) {
                    ForEach(model.accounts.filter { $0.id != from.id }) { Text($0.name).tag($0.id) }
                }
                .frame(maxWidth: 220)
                Spacer()
                TextField("Search title or folder", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
            }
            .padding(12)
            if model.notSignedIn(to) {
                HStack {
                    Text("\(to.name) is not signed in. Open it and sign in to Claude.")
                    Spacer()
                    Button("Open") { model.open(to) }
                }
                .padding(.horizontal, 12).padding(.bottom, 8)
            }
            Divider()
            content
            Divider()
            pager.padding(10)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .navigationTitle("Copy sessions")
        .toolbar {
            ToolbarItem {
                Button { Task { await model.reload([from, to], force: true) } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refresh")
                .disabled(!model.loading.isEmpty)
            }
        }
        .task(id: LoadKey(from: from, to: to, query: query, page: page, rev: model.revision)) { await load() }
        .onChange(of: fromId) { page = 1 }
        .onChange(of: query) { page = 1 }
        .sheet(item: $moving) { item in
            CopySheet(item: item, from: from, to: to) { Task { await model.reload([to], force: false) } }
        }
    }

    @ViewBuilder var content: some View {
        if model.notSignedIn(from) {
            ContentUnavailableView {
                Label("\(from.name) is not signed in", systemImage: "person.crop.circle.badge.exclamationmark")
            } description: {
                Text("\(from.name) is not signed in. Open it and sign in to Claude.")
            } actions: {
                Button("Open") { model.open(from) }
            }
        } else if let error {
            ContentUnavailableView {
                Label("Cannot list sessions", systemImage: "exclamationmark.triangle")
            } description: { Text(error) }
        } else if let result, result.items.isEmpty {
            ContentUnavailableView("No sessions", systemImage: "tray",
                                   description: Text(query.isEmpty ? "This account has no sessions." : "Nothing matches the search."))
        } else if let result {
            List(result.items) { item in
                SessionRow(item: item, from: from, copiedTo: copied[item.id].map { (to.name, $0.copiedAt) }) { moving = item }
            }
        } else {
            VStack { ProgressView("Loading sessions") }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    var pager: some View {
        let total = result?.total ?? 0
        let start = total == 0 ? 0 : (page - 1) * perPage + 1
        let end = min(page * perPage, total)
        return HStack {
            if loading { ProgressView().controlSize(.small) }
            Text(total == 0 ? "0 of 0" : "\(start)–\(end) of \(total)").foregroundStyle(.secondary)
            Spacer()
            Button { page -= 1 } label: { Image(systemName: "chevron.left") }.disabled(page <= 1)
            Button { page += 1 } label: { Image(systemName: "chevron.right") }.disabled(end >= total)
        }
    }

    func load() async {
        let service = model.service, f = from, q = query, p = page
        loading = true
        defer { loading = false }
        do {
            let r = try await Task.detached { try service.listRootSessions(account: f, query: q, page: p, perPage: 20) }.value
            result = r; error = nil
            if model.demoScreen == "progress", moving == nil, !demoSheetShown,
               let item = r.items.first(where: { $0.title == "Refactor billing module" }) {
                demoSheetShown = true
                moving = item
            }
            let t = to
            copied = (try? await Task.detached { try service.earlierCopies(from: f, to: t) }.value) ?? [:]
        } catch {
            result = nil; self.error = error.localizedDescription
        }
    }
}

struct SessionRow: View {
    @Environment(AppModel.self) private var model
    let item: SessionItem
    let from: Account
    let copiedTo: (String, Date)?
    let onCopy: () -> Void
    @State private var expanded = false
    var autoExpand: Bool { (model.demoScreen == "copy" || model.demoScreen == "progress") && item.title == "Refactor billing module" }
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
                    if let copiedTo {
                        Text("Copied to \(copiedTo.0) on \(copiedTo.1.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Copy…", action: onCopy)
            }
            if expanded, let children {
                SubTree(nodes: children, depth: 1)
            }
        }
        .padding(.vertical, 4)
        .onAppear { if autoExpand, !expanded { expanded = true; loadChildren() } }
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

struct CopySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: SessionItem
    let from: Account
    let to: Account
    let onFinished: () -> Void

    enum Phase: Equatable { case confirm, working, done, failed(String) }
    @State private var phase: Phase = .confirm
    @State private var confirmRestart = false
    @State private var restarting = false
    @State private var earlier: CopyLogEntry?
    @State private var progress: CopyProgress?
    @State private var cancelFlag = CancelFlag()

    var title: String { item.title.isEmpty ? "Untitled session" : item.title }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch phase {
            case .confirm, .working:
                let subs = item.subSessionCount == 1 ? "1 sub session" : "\(item.subSessionCount) sub sessions"
                if let earlier {
                    Label("'\(title)' was already copied to \(to.name) on \(earlier.copiedAt.formatted(date: .abbreviated, time: .omitted)). Copying again makes a second copy; the earlier copy stays.",
                          systemImage: "exclamationmark.triangle")
                }
                Text("Copy '\(title)' and \(subs) to \(to.name)? The original stays in \(from.name).")
                HStack {
                    Spacer()
                    Button("Cancel") {
                        if phase == .working { cancelFlag.cancel() } else { dismiss() }
                    }.keyboardShortcut(.cancelAction)
                    Button(earlier == nil ? "Copy" : "Copy again") { run() }.keyboardShortcut(.defaultAction).disabled(phase == .working)
                }
                if phase == .working {
                    if let p = progress, p.bytesTotal > 0 {
                        ProgressView(value: Double(p.bytesDone), total: Double(p.bytesTotal))
                        Text("Copying session \(p.sessionIndex) of \(p.sessionCount) · \(Self.bytes(p.bytesDone)) of \(Self.bytes(p.bytesTotal))")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
            case .done:
                Text("Copied. Restart \(to.name) to see it.")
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
        .task {
            let service = model.service, f = from, t = to, id = item.id
            do {
                earlier = try await Task.detached { try service.earlierCopies(from: f, to: t)[id] }.value
            } catch { phase = .failed(error.localizedDescription); return }
            if model.demoScreen == "progress" {
                // A fixed state for screenshots. Nothing is copied.
                progress = CopyProgress(sessionIndex: 3, sessionCount: 5, bytesDone: 21_000_000, bytesTotal: 50_000_000)
                phase = .working
            }
        }
        .confirmationDialog("This closes all of \(to.name)'s Claude windows. Running sessions stop.",
                            isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Restart", role: .destructive) {
                restarting = true
                Task { await model.restart(to); dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    func run() {
        phase = .working
        let service = model.service, id = item.id, f = from, t = to, flag = cancelFlag
        Task {
            do {
                try await Task.detached {
                    let plan = try service.planCopy(rootId: id, from: f, to: t)
                    _ = try service.copy(plan, progress: { p in
                        Task { @MainActor in progress = p }
                    }, isCancelled: { flag.isCancelled })
                }.value
                phase = .done
                onFinished()
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}

/// Set from the Cancel button, read by the copy running in the background.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func cancel() { lock.lock(); value = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
}
