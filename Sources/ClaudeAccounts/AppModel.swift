import SwiftUI
import Observation
import ClaudeAccountsCore

@MainActor
@Observable
final class AppModel {
    let service = SessionService()
    var runningPids: [AccountSlot: Int32] = [:]
    /// Chosen folder with counts, per account. Filled in the background.
    var chosen: [AccountSlot: SessionFolder] = [:]
    var found: [AccountSlot: [SessionFolder]] = [:]
    var loading: Set<AccountSlot> = []
    /// Bumped whenever a cache was rebuilt, so lists reload from it.
    var revision = 0
    var message: String?

    func refreshProcesses() async {
        let alt = service.locations.altSupport
        let found = await Task.detached { ClaudeProcesses.running(altDataDir: alt) }.value
        var pids: [AccountSlot: Int32] = [:]
        for (slot, list) in found { if let first = list.min() { pids[slot] = first } }
        if pids != runningPids { runningPids = pids }
    }

    func isRunning(_ slot: AccountSlot) -> Bool { runningPids[slot] != nil }

    /// Loads the chosen folder's index and the list of sign-in folders off the main thread.
    /// `force` rebuilds the cache from disk.
    func reload(_ slots: [AccountSlot], force: Bool) async {
        for slot in slots { loading.insert(slot) }
        let service = self.service
        for slot in slots {
            let result: (SessionFolder?, [SessionFolder]) = await Task.detached {
                let summary: SessionFolder?
                if service.chosenFolderId(for: slot) == nil { summary = nil }
                else if force { summary = try? service.refresh(account: slot) }
                else { summary = try? service.chosenSummary(for: slot) }
                let need = summary == nil || force
                return (summary, need ? service.foundFolders(for: slot) : [])
            }.value
            chosen[slot] = result.0
            if result.0 == nil || force { found[slot] = result.1 }
            loading.remove(slot)
        }
        revision += 1
    }

    func choose(_ folder: SessionFolder, for slot: AccountSlot) async {
        service.chooseFolder(folder, for: slot)
        await reload([slot], force: false)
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
