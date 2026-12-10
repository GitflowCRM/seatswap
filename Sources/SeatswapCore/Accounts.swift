import Foundation

/// One Claude desktop copy: the built-in one, or a named copy with its own data folder.
public struct Account: Identifiable, Hashable, Codable, Sendable {
    public static let builtInId = "claude"

    public var id: String
    public var name: String
    public var dataDir: String
    public var launcherPath: String?
    public var iconPath: String?

    public init(id: String, name: String, dataDir: String, launcherPath: String? = nil, iconPath: String? = nil) {
        self.id = id; self.name = name; self.dataDir = dataDir
        self.launcherPath = launcherPath; self.iconPath = iconPath
    }

    public var isBuiltIn: Bool { id == Account.builtInId }
    public var dataDirURL: URL { URL(fileURLWithPath: dataDir, isDirectory: true) }
    public var launcherURL: URL? { launcherPath.map { URL(fileURLWithPath: $0, isDirectory: true) } }

    enum CodingKeys: String, CodingKey { case id, name, dataDir, launcherPath, iconPath }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(dataDir, forKey: .dataDir)
        try c.encode(launcherPath, forKey: .launcherPath)
        try c.encode(iconPath, forKey: .iconPath)
    }
}

/// Where Claude keeps its data, and where the shared transcripts live.
/// Injected so tests never touch the real folders.
public struct Locations: Sendable {
    public let appSupport: URL
    public let projectsRoot: URL
    public let applicationsDir: URL
    public let claudeApp: URL

    public init(appSupport: URL, projectsRoot: URL, applicationsDir: URL, claudeApp: URL) {
        self.appSupport = appSupport
        self.projectsRoot = projectsRoot
        self.applicationsDir = applicationsDir
        self.claudeApp = claudeApp
    }

    public static func live() -> Locations {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return Locations(
            appSupport: home.appendingPathComponent("Library/Application Support", isDirectory: true),
            projectsRoot: home.appendingPathComponent(".claude/projects", isDirectory: true),
            applicationsDir: URL(fileURLWithPath: "/Applications", isDirectory: true),
            claudeApp: URL(fileURLWithPath: "/Applications/Claude.app", isDirectory: true))
    }

    public var builtInDataDir: URL { appSupport.appendingPathComponent("Claude", isDirectory: true) }
    public var altDataDir: URL { appSupport.appendingPathComponent("Claude-alt", isDirectory: true) }
    public var accountsFolder: URL { appSupport.appendingPathComponent("Seatswap", isDirectory: true) }
    /// The app's folder under its former name.
    public var formerAccountsFolder: URL {
        appSupport.appendingPathComponent(["Claude", "Accounts"].joined(separator: " "), isDirectory: true)
    }
    public var accountsFile: URL { accountsFolder.appendingPathComponent("accounts.json") }
    public var copiesFile: URL { accountsFolder.appendingPathComponent("copies.json") }
    public var claudeIcon: URL { claudeApp.appendingPathComponent("Contents/Resources/electron.icns") }

    public func sessionsRoot(for account: Account) -> URL {
        account.dataDirURL.appendingPathComponent("claude-code-sessions", isDirectory: true)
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
    case notSignedIn(Account)
    case sameAccount
    case accountsFileUnreadable(String)
    case copyHistoryUnreadable(String)
    case cancelled(String)
    case invalidName
    case nameTaken(String)
    case folderClash(String)
    case appExists(String)
    case copyIsRunning(String)
    case noApp(String)
    case helperMissing
    case claudeIconMissing
    case iconFailed(String)
    case signingFailed(String)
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
        case .accountsFileUnreadable(let path):
            return "The accounts list could not be read: \(path)"
        case .copyHistoryUnreadable(let path):
            return "The copy history could not be read: \(path)"
        case .cancelled(let to):
            return "Copy cancelled. Nothing was added to \(to)."
        case .invalidName:
            return "Enter a name without slashes or colons."
        case .nameTaken(let name):
            return "A copy named '\(name)' already exists."
        case .folderClash(let path):
            return "The data folder \(path) is already used by another account."
        case .appExists(let path):
            return "\(path) already exists."
        case .copyIsRunning(let name):
            return "\(name) is running. Close it first."
        case .noApp(let name):
            return "\(name) has no app to change."
        case .helperMissing:
            return "The launcher helper is missing from the Seatswap app."
        case .claudeIconMissing:
            return "Claude's icon was not found. Choose an icon image."
        case .iconFailed(let why):
            return "The icon could not be made: \(why)"
        case .signingFailed(let why):
            return "The app could not be signed: \(why)"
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
    let logLock = NSLock()
    var cache: [String: CachedIndex] = [:]

    public init(locations: Locations = .live(), now: @escaping () -> Date = { Date() }) {
        self.locations = locations
        self.now = now
    }

    /// The session folder of the account's current sign-in, from `<data dir>/config.json`.
    /// Only `lastKnownAccountUuid` and `lastActiveOrgUuid` are read; the file also holds tokens.
    func resolveFolder(for slot: Account) throws -> URL {
        let config = slot.dataDirURL.appendingPathComponent("config.json")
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
