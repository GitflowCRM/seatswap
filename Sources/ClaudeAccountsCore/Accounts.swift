import Foundation

/// The two fixed accounts the app manages.
public enum AccountSlot: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case one = 1
    case two = 2

    public var id: Int { rawValue }
    public var name: String { "Account \(rawValue)" }
    public var other: AccountSlot { self == .one ? .two : .one }
}

/// Where Claude keeps its data, and where the shared transcripts live.
/// Injected so tests never touch the real folders.
public struct Locations: Sendable {
    public let claudeSupport: URL
    public let altSupport: URL
    public let projectsRoot: URL

    public init(claudeSupport: URL, altSupport: URL, projectsRoot: URL) {
        self.claudeSupport = claudeSupport
        self.altSupport = altSupport
        self.projectsRoot = projectsRoot
    }

    public static func live() -> Locations {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        return Locations(
            claudeSupport: support.appendingPathComponent("Claude", isDirectory: true),
            altSupport: support.appendingPathComponent("Claude-alt", isDirectory: true),
            projectsRoot: home.appendingPathComponent(".claude/projects", isDirectory: true)
        )
    }

    public func dataDir(for slot: AccountSlot) -> URL {
        slot == .one ? claudeSupport : altSupport
    }

    public func sessionsRoot(for slot: AccountSlot) -> URL {
        dataDir(for: slot).appendingPathComponent("claude-code-sessions", isDirectory: true)
    }
}

/// One accountId/orgId folder inside a data dir.
public struct SessionFolder: Identifiable, Hashable, Sendable {
    public let accountId: String
    public let orgId: String
    public let url: URL
    public let sessionCount: Int
    public let latestActivity: Date?

    public var id: String { "\(accountId)/\(orgId)" }
}

public enum CopyError: LocalizedError, Equatable {
    case notSignedIn(AccountSlot)
    case sameAccount
    case sessionNotFound(String)
    case transcriptMissing(title: String)
    case transcriptAmbiguous(title: String)
    case noTranscriptId(title: String)
    case stillRunning(title: String)
    case targetExists(String)
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .notSignedIn(let slot):
            return "\(slot.name) is not signed in. Open it and sign in to Claude."
        case .sameAccount:
            return "Choose two different accounts."
        case .sessionNotFound(let id):
            return "Session \(id) was not found."
        case .transcriptMissing(let title):
            return "The transcript of '\(title)' was not found."
        case .transcriptAmbiguous(let title):
            return "The transcript of '\(title)' was found in more than one place."
        case .noTranscriptId(let title):
            return "'\(title)' has no transcript to copy."
        case .stillRunning(let title):
            return "'\(title)' is still running. Stop it first."
        case .targetExists(let name):
            return "\(name) already exists in the target account."
        case .unreadable(let what):
            return "Could not read \(what)."
        }
    }
}

/// Reads each account's sign-in from Claude's own settings and lists its sessions.
public final class SessionService: @unchecked Sendable {
    public let locations: Locations
    let now: () -> Date
    let fm = FileManager.default
    struct CachedIndex { let summary: SessionFolder; let index: SessionIndex }
    let cacheLock = NSLock()
    var cache: [AccountSlot: CachedIndex] = [:]

    public init(locations: Locations = .live(), now: @escaping () -> Date = { Date() }) {
        self.locations = locations
        self.now = now
    }

    /// The session folder of the account's current sign-in, from `<data dir>/config.json`.
    /// Only `lastKnownAccountUuid` and `lastActiveOrgUuid` are read; the file also holds tokens.
    func resolveFolder(for slot: AccountSlot) throws -> URL {
        let config = locations.dataDir(for: slot).appendingPathComponent("config.json")
        guard let data = try? Data(contentsOf: config),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = obj["lastKnownAccountUuid"] as? String, !account.isEmpty,
              let org = obj["lastActiveOrgUuid"] as? String, !org.isEmpty,
              !account.contains("/"), !org.contains("/"), account != "..", org != ".." else {
            throw CopyError.notSignedIn(slot)
        }
        let url = locations.sessionsRoot(for: slot)
            .appendingPathComponent(account, isDirectory: true)
            .appendingPathComponent(org, isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            throw CopyError.notSignedIn(slot)
        }
        return url
    }

    func subdirectories(_ url: URL) -> [URL] {
        let items = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
