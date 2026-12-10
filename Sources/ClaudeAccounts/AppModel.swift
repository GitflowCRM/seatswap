import SwiftUI
import Observation
import ClaudeAccountsCore

@MainActor
@Observable
final class AppModel {
    let locations = Locations.live()
    let store: AccountStore
    let service: SessionService
    var accounts: [Account] = [Account(id: Account.builtInId, name: "Claude", dataDir: Locations.live().builtInDataDir.path)]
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
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/claude-copy-launcher")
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
        Task {
            do { try await Launcher.open(a, pid: runningPids[a.id]) }
            catch { message = error.localizedDescription }
            await refreshProcesses()
        }
    }

    func restart(_ a: Account) async {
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
