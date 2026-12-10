import Foundation

/// The saved list of Claude copies, and the work of creating, renaming and removing their apps.
public final class AccountStore: @unchecked Sendable {
    public let locations: Locations
    /// The compiled launcher that every created app runs.
    public let launcherHelper: URL
    let fm = FileManager.default

    public init(locations: Locations, launcherHelper: URL) {
        self.locations = locations
        self.launcherHelper = launcherHelper
    }

    // MARK: List

    public var builtIn: Account {
        Account(id: Account.builtInId, name: "Claude", dataDir: locations.builtInDataDir.path)
    }

    /// Loads the list. With no accounts folder yet (first start) it creates the file.
    /// A missing or unreadable file after that is an error, never a silent reset.
    public func load() throws -> [Account] {
        try migrateFormerFolder()
        let file = locations.accountsFile
        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: locations.accountsFolder.path, isDirectory: &isDir) {
            var list = [builtIn]
            if fm.fileExists(atPath: locations.altDataDir.path) {
                let app = locations.applicationsDir.appendingPathComponent("Claude Account 2.app")
                list.append(Account(id: "claude-account-2", name: "Claude Account 2", dataDir: locations.altDataDir.path,
                                    launcherPath: fm.fileExists(atPath: app.path) ? app.path : nil))
            }
            try save(list)
            return list
        }
        guard let data = try? Data(contentsOf: file),
              let list = try? JSONDecoder().decode([Account].self, from: data),
              let first = list.first, first.isBuiltIn,
              Set(list.map(\.id)).count == list.count else {
            throw CopyError.accountsFileUnreadable(file.path)
        }
        return [builtIn] + list.dropFirst()
    }

    /// Once: moves the folder from the app's former name to the current one.
    func migrateFormerFolder() throws {
        let old = locations.formerAccountsFolder, new = locations.accountsFolder
        if !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) {
            try fm.moveItem(at: old, to: new)
        }
    }

    func save(_ list: [Account]) throws {
        try fm.createDirectory(at: locations.accountsFolder, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(list).write(to: locations.accountsFile, options: .atomic)
    }

    // MARK: Names and folders

    public static func slug(_ name: String) -> String {
        let lowered = name.lowercased()
        var out = ""
        for ch in lowered {
            if ch.isASCII, ch.isLetter || ch.isNumber { out.append(ch) }
            else if !out.hasSuffix("-") { out.append("-") }
        }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    public func defaultDataDir(for name: String) -> URL {
        locations.appSupport.appendingPathComponent("Claude-\(Self.slug(name))", isDirectory: true)
    }

    func validName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.contains("/") || name.contains(":") || name.hasPrefix(".") || Self.slug(name).isEmpty {
            throw CopyError.invalidName
        }
        return name
    }

    func checkUnique(name: String, slug: String, in list: [Account], excluding: String? = nil) throws {
        for a in list where a.id != excluding {
            if a.name.caseInsensitiveCompare(name) == .orderedSame || a.id == slug { throw CopyError.nameTaken(name) }
        }
    }

    func norm(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }

    // MARK: Create

    @discardableResult
    public func create(name rawName: String, icon: URL?, dataDir: URL) throws -> Account {
        let name = try validName(rawName)
        var list = try load()
        let slug = Self.slug(name)
        try checkUnique(name: name, slug: slug, in: list)
        for a in list where norm(a.dataDirURL) == norm(dataDir) { throw CopyError.folderClash(dataDir.path) }
        if norm(locations.builtInDataDir) == norm(dataDir) { throw CopyError.folderClash(dataDir.path) }
        let app = locations.applicationsDir.appendingPathComponent("\(name).app", isDirectory: true)
        if fm.fileExists(atPath: app.path) { throw CopyError.appExists(app.path) }
        guard fm.isExecutableFile(atPath: launcherHelper.path) else { throw CopyError.helperMissing }

        let createdFolder = !fm.fileExists(atPath: dataDir.path)
        do {
            try fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
            let macos = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
            let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
            try fm.createDirectory(at: macos, withIntermediateDirectories: true)
            try fm.createDirectory(at: resources, withIntermediateDirectories: true)
            try fm.copyItem(at: launcherHelper, to: macos.appendingPathComponent("launcher"))
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: macos.appendingPathComponent("launcher").path)
            try installIcon(icon, at: resources.appendingPathComponent("icon.icns"))
            let plist: [String: Any] = [
                "CFBundleName": name, "CFBundleDisplayName": name,
                "CFBundleIdentifier": "local.seatswap.copy.\(slug)",
                "CFBundleExecutable": "launcher", "CFBundleIconFile": "icon",
                "CFBundlePackageType": "APPL", "CFBundleVersion": "1", "CFBundleShortVersionString": "1.0",
                "LSMinimumSystemVersion": "14.0", "NSHighResolutionCapable": true,
                "ClaudeCopyDataDir": dataDir.path,
            ]
            try writePlist(plist, to: app)
            try sign(app)
            let account = Account(id: slug, name: name, dataDir: dataDir.path, launcherPath: app.path,
                                  iconPath: resources.appendingPathComponent("icon.icns").path)
            list.append(account)
            try save(list)
            return account
        } catch {
            try? fm.removeItem(at: app)
            if createdFolder { try? fm.removeItem(at: dataDir) }
            throw error
        }
    }

    func writePlist(_ plist: [String: Any], to app: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: app.appendingPathComponent("Contents/Info.plist"), options: .atomic)
    }

    func readPlist(_ app: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let p = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw CopyError.noApp(app.deletingPathExtension().lastPathComponent)
        }
        return p
    }

    // MARK: Rename, icon, remove

    @discardableResult
    public func rename(_ account: Account, to rawName: String) throws -> Account {
        guard !account.isBuiltIn else { throw CopyError.invalidName }
        let name = try validName(rawName)
        var list = try load()
        guard let idx = list.firstIndex(where: { $0.id == account.id }) else { throw CopyError.noApp(account.name) }
        try checkUnique(name: name, slug: "\u{0}", in: list, excluding: account.id)
        var updated = list[idx]
        updated.name = name
        if let old = updated.launcherURL, fm.fileExists(atPath: old.path) {
            let new = locations.applicationsDir.appendingPathComponent("\(name).app", isDirectory: true)
            if new.path != old.path, fm.fileExists(atPath: new.path) { throw CopyError.appExists(new.path) }
            var plist = try readPlist(old)
            if new.path != old.path { try fm.moveItem(at: old, to: new) }
            plist["CFBundleName"] = name
            plist["CFBundleDisplayName"] = name
            try writePlist(plist, to: new)
            try sign(new)
            updated.launcherPath = new.path
            if updated.iconPath != nil { updated.iconPath = new.appendingPathComponent("Contents/Resources/icon.icns").path }
        }
        list[idx] = updated
        try save(list)
        return updated
    }

    @discardableResult
    public func changeIcon(_ account: Account, to icon: URL) throws -> Account {
        var list = try load()
        guard let idx = list.firstIndex(where: { $0.id == account.id }), !account.isBuiltIn,
              let app = list[idx].launcherURL, fm.fileExists(atPath: app.path) else { throw CopyError.noApp(account.name) }
        let target = app.appendingPathComponent("Contents/Resources/icon.icns")
        try installIcon(icon, at: target)
        try sign(app)
        list[idx].iconPath = target.path
        try save(list)
        return list[idx]
    }

    /// Deletes the launcher app and the list entry. The data folder is never touched.
    public func remove(_ account: Account, isRunning: Bool) throws {
        guard !account.isBuiltIn else { throw CopyError.invalidName }
        if isRunning { throw CopyError.copyIsRunning(account.name) }
        var list = try load()
        guard list.contains(where: { $0.id == account.id }) else { return }
        if let app = account.launcherURL, app.pathExtension == "app", fm.fileExists(atPath: app.path),
           (try? readPlist(app))?["ClaudeCopyDataDir"] != nil {
            try fm.removeItem(at: app)
        }
        list.removeAll { $0.id == account.id }
        try save(list)
    }

    // MARK: Icon and signing

    func installIcon(_ source: URL?, at target: URL) throws {
        try? fm.removeItem(at: target)
        guard let source else {
            guard fm.fileExists(atPath: locations.claudeIcon.path) else { throw CopyError.claudeIconMissing }
            try fm.copyItem(at: locations.claudeIcon, to: target)
            return
        }
        if source.pathExtension.lowercased() == "icns" { try fm.copyItem(at: source, to: target); return }
        let set = fm.temporaryDirectory.appendingPathComponent("icon-\(UUID().uuidString).iconset", isDirectory: true)
        try fm.createDirectory(at: set, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: set) }
        let sizes: [(String, Int)] = [("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
                                      ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256),
                                      ("icon_256x256@2x", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1024)]
        for (name, px) in sizes {
            let r = Self.run("/usr/bin/sips", ["-s", "format", "png", "-z", "\(px)", "\(px)", source.path,
                                              "--out", set.appendingPathComponent("\(name).png").path])
            if r.status != 0 { throw CopyError.iconFailed(r.output) }
        }
        let r = Self.run("/usr/bin/iconutil", ["-c", "icns", set.path, "-o", target.path])
        if r.status != 0 { throw CopyError.iconFailed(r.output) }
    }

    func sign(_ app: URL) throws {
        let r = Self.run("/usr/bin/codesign", ["--force", "--deep", "-s", "-", app.path])
        if r.status != 0 { throw CopyError.signingFailed(r.output) }
    }

    static func run(_ tool: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
