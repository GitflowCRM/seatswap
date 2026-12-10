import SwiftUI
import Observation
import SeatswapCore

@MainActor
@Observable
final class AppModel {
    let locations: Locations
    /// Set by `--demo <folder>`: everything lives in that folder and nothing real is started or read.
    let demoRoot: URL?
    /// Set by `--demo-screen <name>` (demo mode only): which screen to open for screenshots.
    let demoScreen: String?
    private var demoStateReported = false
    static let demoScreens = ["accounts", "copy", "progress", "new"]

    static func stop(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(2)
    }
    let store: AccountStore
    let service: SessionService
    var accounts: [Account]
    /// Set when the saved accounts list cannot be read.
    var accountsError: String?
    var runningPids: [String: Int32] = [:]
    /// The account's signed-in session folder with counts. Missing when not signed in.
    var folders: [String: SessionFolder] = [:]
    var loaded: Set<String> = []
    var loading: Set<String> = []
    /// Bumped whenever a cache was rebuilt, so lists reload from it.
    var revision = 0
    var message: String?

    init() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--demo") {
            guard i + 1 < args.count else { Self.stop("--demo needs a folder.") }
            demoRoot = URL(fileURLWithPath: args[i + 1], isDirectory: true)
            locations = Demo.locations(root: demoRoot!)
        } else {
            demoRoot = nil
            locations = .live()
        }
        if let j = args.firstIndex(of: "--demo-screen") {
            guard demoRoot != nil else { Self.stop("--demo-screen needs --demo.") }
            guard j + 1 < args.count, Self.demoScreens.contains(args[j + 1]) else {
                Self.stop("--demo-screen needs one of: \(Self.demoScreens.joined(separator: ", ")).")
            }
            demoScreen = args[j + 1]
        } else {
            demoScreen = nil
        }
        accounts = [Account(id: Account.builtInId, name: "Claude", dataDir: locations.builtInDataDir.path)]
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/seatswap-launcher")
        store = AccountStore(locations: locations, launcherHelper: helper)
        service = SessionService(locations: locations)
    }

    func notSignedIn(_ a: Account) -> Bool { loaded.contains(a.id) && folders[a.id] == nil }
    func isRunning(_ a: Account) -> Bool { runningPids[a.id] != nil }

    func loadAccounts() async {
        let store = self.store
        let result: Result<[Account], Error> = await Task.detached { Result { try store.load() } }.value
        switch result {
        case .success(let list):
            accountsError = nil
            if list != accounts { accounts = list }
        case .failure(let error):
            accountsError = error.localizedDescription
        }
    }

    func refreshProcesses() async {
        if let root = demoRoot {
            do {
                let ids = try Demo.runningAccountIds(root: root)
                var pids: [String: Int32] = [:]
                for id in ids { pids[id] = 1 }
                if pids != runningPids { runningPids = pids }
            } catch {
                if !demoStateReported { demoStateReported = true; message = error.localizedDescription }
            }
            return
        }
        let list = accounts
        let found = await Task.detached { ClaudeProcesses.running(accounts: list) }.value
        var pids: [String: Int32] = [:]
        for (id, pidList) in found { if let first = pidList.min() { pids[id] = first } }
        if pids != runningPids { runningPids = pids }
    }

    /// Reads each account's sign-in and folder off the main thread. `force` rebuilds the cache from disk.
    func reload(_ list: [Account], force: Bool) async {
        for a in list { loading.insert(a.id) }
        let service = self.service
        for a in list {
            let folder: SessionFolder? = await Task.detached {
                force ? try? service.refresh(account: a) : try? service.summary(for: a)
            }.value
            folders[a.id] = folder
            loaded.insert(a.id)
            loading.remove(a.id)
        }
        revision += 1
    }

    func reloadAll(force: Bool) async {
        await loadAccounts()
        await reload(accounts, force: force)
    }

    func open(_ a: Account) {
        if demoRoot != nil { message = "Demo mode: nothing is started."; return }
        Task {
            do { try await Launcher.open(a, pid: runningPids[a.id]) }
            catch { message = error.localizedDescription }
            await refreshProcesses()
        }
    }

    func restart(_ a: Account) async {
        if demoRoot != nil { message = "Demo mode: nothing is restarted."; return }
        guard let pid = runningPids[a.id] else { return }
        do { try await Launcher.restart(a, pid: pid) }
        catch { message = error.localizedDescription }
        await refreshProcesses()
    }

    /// Runs a store change off the main thread, then reloads the list.
    func change(_ work: @escaping @Sendable (AccountStore) throws -> Void) async -> String? {
        let store = self.store
        do {
            try await Task.detached { try work(store) }.value
        } catch { return error.localizedDescription }
        await reloadAll(force: false)
        return nil
    }
}
