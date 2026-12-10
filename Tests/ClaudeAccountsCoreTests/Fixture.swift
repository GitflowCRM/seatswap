import Foundation
import XCTest
@testable import ClaudeAccountsCore

final class Fixture {
    let root: URL
    let locations: Locations
    let one: Account
    let two: Account
    let apps: URL
    let helper: URL
    let fm = FileManager.default
    let accountId = "acc1"
    let orgId = "org1"

    init() throws {
        root = fm.temporaryDirectory.appendingPathComponent("claude-accounts-tests-\(UUID().uuidString)", isDirectory: true)
        apps = root.appendingPathComponent("Applications", isDirectory: true)
        let claudeApp = apps.appendingPathComponent("Claude.app", isDirectory: true)
        let support = root.appendingPathComponent("Support", isDirectory: true)
        locations = Locations(appSupport: support, projectsRoot: root.appendingPathComponent("projects"),
                              applicationsDir: apps, claudeApp: claudeApp)
        one = Account(id: "claude", name: "Account 1", dataDir: support.appendingPathComponent("Claude").path)
        two = Account(id: "two", name: "Account 2", dataDir: support.appendingPathComponent("Claude-alt").path)
        helper = root.appendingPathComponent("helper-bin")
        try fm.createDirectory(at: locations.projectsRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: claudeApp.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        try Data("ICNS".utf8).write(to: locations.claudeIcon)
        // A real, signable executable to stand in for the launcher helper.
        try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: helper)
        for slot in [one, two] {
            try fm.createDirectory(at: folderURL(slot), withIntermediateDirectories: true)
            try writeConfig(slot, account: accountId, org: orgId)
        }
    }

    func store() -> AccountStore { AccountStore(locations: locations, launcherHelper: helper) }

    func folderURL(_ slot: Account) -> URL {
        locations.sessionsRoot(for: slot).appendingPathComponent("\(accountId)/\(orgId)", isDirectory: true)
    }

    func service(now: Date = Date()) -> SessionService {
        SessionService(locations: locations, now: { now })
    }

    /// Writes the account's config.json, with an unrelated secret key that must never be needed.
    func writeConfig(_ slot: Account, account: String?, org: String?) throws {
        var obj: [String: Any] = ["oauth:tokenCache": "SECRET"]
        if let account { obj["lastKnownAccountUuid"] = account }
        if let org { obj["lastActiveOrgUuid"] = org }
        try fm.createDirectory(at: slot.dataDirURL, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: obj).write(to: slot.dataDirURL.appendingPathComponent("config.json"))
    }

    @discardableResult
    func add(_ slot: Account, title: String, cwd: String = "/Users/x/proj", parent: String? = nil,
             activity: Double, transcriptAge: TimeInterval = 3600, folder: Bool = false,
             extra: [String: Any] = [:]) throws -> (local: String, cli: String) {
        let cli = UUID().uuidString.lowercased()
        let local = "local_" + UUID().uuidString.lowercased()
        var rec: [String: Any] = [
            "sessionId": local, "cliSessionId": cli, "lastAssistantCliSessionId": cli,
            "title": title, "cwd": cwd, "lastActivityAt": activity, "isArchived": false,
            "bridgeSessionIds": ["b1"], "pinCopyId": "p", "lastAssistantUuid": "u", "turnOpenAt": 5,
            "mystery": ["nested": [1, 2, 3], "flag": true],
        ]
        if let parent { rec["spawnedFrom"] = ["sessionId": parent, "kind": "task"] }
        for (k, v) in extra { rec[k] = v }
        let data = try JSONSerialization.data(withJSONObject: rec)
        try data.write(to: folderURL(slot).appendingPathComponent("\(local).json"))

        let proj = locations.projectsRoot.appendingPathComponent("-Users-x-proj", isDirectory: true)
        try fm.createDirectory(at: proj, withIntermediateDirectories: true)
        let t = proj.appendingPathComponent("\(cli).jsonl")
        try "{\"sessionId\":\"\(cli)\",\"owner\":\"\(local)\"}\n{\"text\":\"hello \(cli)\"}\n".write(to: t, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-transcriptAge)], ofItemAtPath: t.path)
        if folder {
            let d = proj.appendingPathComponent(cli, isDirectory: true)
            try fm.createDirectory(at: d.appendingPathComponent("sub"), withIntermediateDirectories: true)
            try "note \(cli)".write(to: d.appendingPathComponent("sub/notes.txt"), atomically: true, encoding: .utf8)
            try Data([0, 255, 1, 2, 3]).write(to: d.appendingPathComponent("blob.bin"))
        }
        return (local, cli)
    }

    /// Every file under the root with its bytes.
    func snapshot() throws -> [String: Data] {
        var out: [String: Data] = [:]
        let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])!
        for case let u as URL in e where (try u.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true {
            out[u.path] = try Data(contentsOf: u)
        }
        return out
    }

    func cleanup() {
        try? fm.removeItem(at: root)
    }

    func readRecord(_ slot: Account, _ id: String) throws -> [String: Any] {
        let d = try Data(contentsOf: folderURL(slot).appendingPathComponent("\(id).json"))
        return try JSONSerialization.jsonObject(with: d) as! [String: Any]
    }
}
