import SwiftUI
import Observation
import ClaudeAccountsCore

@MainActor
@Observable
final class AppModel {
    let service = SessionService()
    var runningPids: [AccountSlot: Int32] = [:]
    /// The account's signed-in session folder with counts. Missing when not signed in.
    var folders: [AccountSlot: SessionFolder] = [:]
    /// Accounts whose sign-in has been checked at least once.
    var loaded: Set<AccountSlot> = []
    var loading: Set<AccountSlot> = []
    /// Bumped whenever a cache was rebuilt, so lists reload from it.
    var revision = 0
    var message: String?

    func notSignedIn(_ slot: AccountSlot) -> Bool { loaded.contains(slot) && folders[slot] == nil }

    func refreshProcesses() async {
        let alt = service.locations.altSupport
        let found = await Task.detached { ClaudeProcesses.running(altDataDir: alt) }.value
        var pids: [AccountSlot: Int32] = [:]
        for (slot, list) in found { if let first = list.min() { pids[slot] = first } }
        if pids != runningPids { runningPids = pids }
    }

    func isRunning(_ slot: AccountSlot) -> Bool { runningPids[slot] != nil }

    /// Reads each account's sign-in and folder off the main thread. `force` rebuilds the cache from disk.
    func reload(_ slots: [AccountSlot], force: Bool) async {
        for slot in slots { loading.insert(slot) }
        let service = self.service
        for slot in slots {
            let folder: SessionFolder? = await Task.detached {
                force ? try? service.refresh(account: slot) : try? service.summary(for: slot)
            }.value
            folders[slot] = folder
            loaded.insert(slot)
            loading.remove(slot)
        }
        revision += 1
    }

    func open(_ slot: AccountSlot) {
        Task {
            do { try await Launcher.open(slot, pid: runningPids[slot], altDataDir: service.locations.altSupport) }
            catch { message = error.localizedDescription }
            await refreshProcesses()
        }
    }

    func restart(_ slot: AccountSlot) async {
        guard let pid = runningPids[slot] else { return }
        do { try await Launcher.restart(slot, pid: pid, altDataDir: service.locations.altSupport) }
        catch { message = error.localizedDescription }
        await refreshProcesses()
    }
}
