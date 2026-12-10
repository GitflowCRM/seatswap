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
    case sessionFolderNotChosen(AccountSlot)
    case chosenFolderMissing(AccountSlot)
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
        case .sessionFolderNotChosen(let slot):
            return "Choose which sign-in \(slot.name) uses."
        case .chosenFolderMissing(let slot):
            return "The session folder chosen for \(slot.name) no longer exists. Choose it again."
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

/// Reads folders and remembers which one each account uses.
public final class SessionService: @unchecked Sendable {
    public let locations: Locations
    let defaults: UserDefaults
    let now: () -> Date
    let fm = FileManager.default
    struct CachedIndex { let folderId: String; let summary: SessionFolder; let index: SessionIndex }
    let cacheLock = NSLock()
    var cache: [AccountSlot: CachedIndex] = [:]

    public init(locations: Locations = .live(), defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() }) {
        self.locations = locations
        self.defaults = defaults
        self.now = now
    }

    static func key(_ slot: AccountSlot) -> String { "sessionFolder.account\(slot.rawValue)" }

    /// Every accountId/orgId folder found in the account's data dir.
    public func foundFolders(for slot: AccountSlot) -> [SessionFolder] {
        let root = locations.sessionsRoot(for: slot)
        var result: [SessionFolder] = []
        for acc in subdirectories(root) {
            for org in subdirectories(acc) {
                let records = loadRecords(in: org)
                let latest = records.compactMap { $0.lastActivity }.max()
                if records.isEmpty { continue }
                result.append(SessionFolder(accountId: acc.lastPathComponent, orgId: org.lastPathComponent,
                                            url: org, sessionCount: records.count, latestActivity: latest))
            }
        }
        return result.sorted { ($0.latestActivity ?? .distantPast) > ($1.latestActivity ?? .distantPast) }
    }

    public func chosenFolderId(for slot: AccountSlot) -> String? {
        defaults.string(forKey: Self.key(slot))
    }

    public func chooseFolder(_ folder: SessionFolder, for slot: AccountSlot) {
        cacheLock.lock(); cache[slot] = nil; cacheLock.unlock()
        defaults.set(folder.id, forKey: Self.key(slot))
    }

    public func chosenFolder(for slot: AccountSlot) throws -> SessionFolder {
        guard let id = chosenFolderId(for: slot) else { throw CopyError.sessionFolderNotChosen(slot) }
        let url = locations.sessionsRoot(for: slot).appendingPathComponent(id, isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            throw CopyError.chosenFolderMissing(slot)
        }
        let parts = id.split(separator: "/").map(String.init)
        return SessionFolder(accountId: parts[0], orgId: parts.count > 1 ? parts[1] : "", url: url,
                             sessionCount: 0, latestActivity: nil)
    }

    func subdirectories(_ url: URL) -> [URL] {
        let items = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
