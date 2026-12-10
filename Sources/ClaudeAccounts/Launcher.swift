import AppKit
import ClaudeAccountsCore

struct LauncherError: LocalizedError {
    let errorDescription: String?
}

enum Launcher {
    static let appURL = URL(fileURLWithPath: "/Applications/Claude.app")

    static func open(_ slot: AccountSlot, pid: Int32?, altDataDir: URL) async throws {
        if let pid {
            guard let app = NSRunningApplication(processIdentifier: pid) else {
                throw LauncherError(errorDescription: "\(slot.name) could not be brought forward.")
            }
            app.activate()
            return
        }
        switch slot {
        case .one:
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        case .two:
            let process = Process()
            process.executableURL = URL(fileURLWithPath: ClaudeProcesses.mainExecutable)
            process.arguments = ["--user-data-dir=\(altDataDir.path)"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            try process.run()
        }
    }

    /// Closes only the given process, waits for it to exit, then opens the account again.
    static func restart(_ slot: AccountSlot, pid: Int32, altDataDir: URL) async throws {
        if let app = NSRunningApplication(processIdentifier: pid) {
            app.terminate()
        } else {
            kill(pid, SIGTERM)
        }
        let deadline = Date().addingTimeInterval(15)
        while isAlive(pid) {
            if Date() > deadline {
                throw LauncherError(errorDescription: "\(slot.name) did not close in time. Close it yourself, then open it again.")
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        try await open(slot, pid: nil, altDataDir: altDataDir)
    }

    static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
