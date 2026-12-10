import AppKit
import ClaudeAccountsCore

/// Runs inside every Claude copy app made by Claude Accounts.
/// Brings the copy to the front if it is running, otherwise starts Claude on this app's data folder.

func fail(_ message: String) -> Never {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = message
    alert.runModal()
    exit(1)
}

guard let dir = Bundle.main.object(forInfoDictionaryKey: "ClaudeCopyDataDir") as? String, !dir.isEmpty else {
    fail("This app has no data folder set.")
}
let executable = ClaudeProcesses.mainExecutable
guard FileManager.default.isExecutableFile(atPath: executable) else {
    fail("Claude was not found at /Applications/Claude.app.")
}

let me = Account(id: "copy", name: "copy", dataDir: dir)
if let pid = ClaudeProcesses.running(accounts: [me])["copy"]?.min(),
   let running = NSRunningApplication(processIdentifier: pid) {
    running.activate()
    exit(0)
}

let args = [executable, "--user-data-dir=\(dir)"]
var cargs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
execv(executable, &cargs)
fail("Claude could not be started: \(String(cString: strerror(errno)))")
