import Foundation
import Darwin

/// Finds the running copies of the Claude desktop app.
public enum ClaudeProcesses {
    public static let mainExecutable = "/Applications/Claude.app/Contents/MacOS/Claude"

    /// Which account a process belongs to, or nil for helpers and unrelated programs.
    /// The built-in copy has no `--user-data-dir`; every other copy is matched by its folder.
    public static func classify(executable: String, arguments: [String], accounts: [Account]) -> String? {
        guard executable == mainExecutable else { return nil }
        if arguments.contains(where: { $0.hasPrefix("--type=") }) { return nil }
        let prefix = "--user-data-dir="
        guard let arg = arguments.first(where: { $0.hasPrefix(prefix) }) else {
            return accounts.first(where: { $0.isBuiltIn })?.id
        }
        let given = URL(fileURLWithPath: String(arg.dropFirst(prefix.count))).standardizedFileURL.path
        return accounts.first(where: { !$0.isBuiltIn && $0.dataDirURL.standardizedFileURL.path == given })?.id
    }

    /// Main process ids per account id.
    public static func running(accounts: [Account]) -> [String: [Int32]] {
        var result: [String: [Int32]] = [:]
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        var pids = [Int32](repeating: 0, count: capacity)
        let n = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<Int32>.size)))
        for pid in pids.prefix(max(0, n)) where pid > 0 {
            guard let exe = executablePath(pid), exe == mainExecutable,
                  let args = arguments(pid),
                  let id = classify(executable: exe, arguments: args, accounts: accounts) else { continue }
            result[id, default: []].append(pid)
        }
        return result
    }

    static func executablePath(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        let len = proc_pidpath(pid, &buf, UInt32(buf.count))
        return len > 0 ? String(cString: buf) : nil
    }

    static func arguments(_ pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return nil }
        return parseProcArgs(Array(buf.prefix(size)))
    }

    /// Layout: argc (Int32), executable path, NUL padding, argv strings, environment.
    static func parseProcArgs(_ buf: [UInt8]) -> [String]? {
        guard buf.count > 4 else { return nil }
        let argc = Int(buf[0]) | Int(buf[1]) << 8 | Int(buf[2]) << 16 | Int(buf[3]) << 24
        var i = 4
        while i < buf.count, buf[i] != 0 { i += 1 }
        while i < buf.count, buf[i] == 0 { i += 1 }
        var args: [String] = []
        while args.count < argc, i < buf.count {
            var j = i
            while j < buf.count, buf[j] != 0 { j += 1 }
            args.append(String(decoding: buf[i..<j], as: UTF8.self))
            i = j + 1
        }
        return args
    }
}
