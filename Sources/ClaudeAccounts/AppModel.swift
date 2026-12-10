import SwiftUI
import Observation
import ClaudeAccountsCore

@MainActor
@Observable
final class AppModel {
    let service = SessionService()
    var runningPids: [AccountSlot: Int32] = [:]
    /// Bumped whenever a chosen folder changes, so views reload.
    var folderRevision = 0
    var message: String?

    func refreshProcesses() async {
        let alt = service.locations.altSupport
        let found = await Task.detached { ClaudeProcesses.running(altDataDir: alt) }.value
        var pids: [AccountSlot: Int32] = [:]
        for (slot, list) in found { if let first = list.min() { pids[slot] = first } }
        if pids != runningPids { runningPids = pids }
    }

    func isRunning(_ slot: AccountSlot) -> Bool { runningPids[slot] != nil }

    func chosen(_ slot: AccountSlot) -> SessionFolder? {
        _ = folderRevision
        return try? service.chosenFolder(for: slot)
    }

    func choose(_ folder: SessionFolder, for slot: AccountSlot) {
        service.chooseFolder(folder, for: slot)
        folderRevision += 1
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
