import AppKit
import ClaudeAccountsCore

struct LauncherError: LocalizedError {
    let errorDescription: String?
}

enum Launcher {
    static let claudeApp = URL(fileURLWithPath: "/Applications/Claude.app")

    static func open(_ a: Account, pid: Int32?) async throws {
        if let pid {
            guard let app = NSRunningApplication(processIdentifier: pid) else {
                throw LauncherError(errorDescription: "\(a.name) could not be brought forward.")
            }
            app.activate()
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if a.isBuiltIn {
            _ = try await NSWorkspace.shared.openApplication(at: claudeApp, configuration: config)
        } else if let app = a.launcherURL, FileManager.default.fileExists(atPath: app.path) {
            _ = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
        } else {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: ClaudeProcesses.mainExecutable)
            process.arguments = ["--user-data-dir=\(a.dataDir)"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            try process.run()
        }
    }

    /// Closes only the given process, waits for it to exit, then opens the account again.
    static func restart(_ a: Account, pid: Int32) async throws {
        if let app = NSRunningApplication(processIdentifier: pid) {
            app.terminate()
        } else {
            kill(pid, SIGTERM)
        }
        let deadline = Date().addingTimeInterval(15)
        while isAlive(pid) {
            if Date() > deadline {
                throw LauncherError(errorDescription: "\(a.name) did not close in time. Close it yourself, then open it again.")
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        try await open(a, pid: nil)
    }

    static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    static func pickFile(types: [String]) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types.compactMap { .init(filenameExtension: $0) }
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func pickFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }
}
