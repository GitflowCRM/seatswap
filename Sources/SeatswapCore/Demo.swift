import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Demo mode: every folder the app uses lives inside one folder, and nothing real is read.
public enum Demo {
    public static func locations(root: URL) -> Locations {
        Locations(appSupport: root.appendingPathComponent("support", isDirectory: true),
                  projectsRoot: root.appendingPathComponent("projects", isDirectory: true),
                  applicationsDir: root.appendingPathComponent("apps", isDirectory: true),
                  claudeApp: root.appendingPathComponent("apps/Claude.app", isDirectory: true))
    }

    static func stateFile(_ root: URL) -> URL { root.appendingPathComponent("demo-state.json") }

    /// Account ids that the demo shows as running, from `demo-state.json`: {"running": ["claude", "work"]}.
    public static func runningAccountIds(root: URL) throws -> Set<String> {
        let file = stateFile(root)
        guard let data = try? Data(contentsOf: file),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ids = obj["running"] as? [String] else {
            throw CopyError.unreadable("demo-state.json in \(root.path)")
        }
        return Set(ids)
    }

    // MARK: Fake data

    struct FakeSession {
        let key: String
        let title: String
        let cwd: String
        let parent: String?
        let hoursAgo: Double
    }

    struct FakeAccount {
        let id: String
        let name: String
        let folder: String
        let account: String
        let org: String
        let sessions: [FakeSession]
    }

    static let fakeAccounts: [FakeAccount] = [
        FakeAccount(id: Account.builtInId, name: "Claude", folder: "Claude",
                    account: "3f6a1c52-8d0e-4b7a-9c14-2a5e7b90d611", org: "b81d4e07-5c32-4f9a-a6d8-0e13c7f2a954", sessions: [
            FakeSession(key: "billing", title: "Refactor billing module", cwd: "/Users/demo/projects/billing", parent: nil, hoursAgo: 2),
            FakeSession(key: "totals", title: "Extract invoice totals", cwd: "/Users/demo/projects/billing", parent: "billing", hoursAgo: 3),
            FakeSession(key: "tax", title: "Add tax rounding tests", cwd: "/Users/demo/projects/billing", parent: "billing", hoursAgo: 4),
            FakeSession(key: "docs", title: "Update API docs", cwd: "/Users/demo/projects/billing", parent: "billing", hoursAgo: 5),
            FakeSession(key: "discount", title: "Remove old discount code", cwd: "/Users/demo/projects/billing", parent: "tax", hoursAgo: 6),
            FakeSession(key: "emails", title: "Write onboarding emails", cwd: "/Users/demo/projects/marketing", parent: nil, hoursAgo: 26),
            FakeSession(key: "login", title: "Fix flaky login test", cwd: "/Users/demo/projects/webapp", parent: nil, hoursAgo: 50),
            FakeSession(key: "roadmap", title: "Plan Q3 roadmap", cwd: "/Users/demo/projects/planning", parent: nil, hoursAgo: 75),
            FakeSession(key: "interviews", title: "Summarize customer interviews", cwd: "/Users/demo/projects/research", parent: nil, hoursAgo: 120),
            FakeSession(key: "notes", title: "Draft release notes", cwd: "/Users/demo/projects/webapp", parent: nil, hoursAgo: 200),
        ]),
        FakeAccount(id: "work", name: "Work", folder: "Claude-work",
                    account: "9c2e7d41-0b6f-4a83-8e5d-71f4a3c6b2e0", org: "5a07f3b9-e1c8-4d62-b4a7-3d9e8c150f26", sessions: [
            FakeSession(key: "review", title: "Review pull request feedback", cwd: "/Users/demo/work/api", parent: nil, hoursAgo: 5),
            FakeSession(key: "status", title: "Weekly status report", cwd: "/Users/demo/work/reports", parent: nil, hoursAgo: 30),
            FakeSession(key: "roadmap-copy", title: "Plan Q3 roadmap", cwd: "/Users/demo/projects/planning", parent: nil, hoursAgo: 70),
        ]),
        FakeAccount(id: "client-projects", name: "Client projects", folder: "Claude-client-projects",
                    account: "e45b8a16-72d3-4c09-9f1e-b6a0d5c3817f", org: "07c9d2e8-a3f5-4b14-8d6c-52e1b7f09a43", sessions: [
            FakeSession(key: "bakery", title: "Landing page copy for the bakery", cwd: "/Users/demo/clients/bakery", parent: nil, hoursAgo: 8),
            FakeSession(key: "invoices", title: "Quarterly invoice cleanup", cwd: "/Users/demo/clients/studio", parent: nil, hoursAgo: 40),
            FakeSession(key: "calendar", title: "Set up shared calendar", cwd: "/Users/demo/clients/studio", parent: nil, hoursAgo: 90),
        ]),
    ]

    /// Writes a believable fake tree into an empty folder. Nothing in it is real.
    public static func generate(into root: URL) throws {
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(atPath: root.path), !items.isEmpty {
            throw CopyError.unreadable("\(root.path) is not empty. Use a new or empty folder")
        }
        let loc = locations(root: root)
        try fm.createDirectory(at: loc.applicationsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: loc.projectsRoot, withIntermediateDirectories: true)
        let now = Date()
        var accounts: [Account] = []
        var localIds: [String: String] = [:]  // "<account id>/<key>" to local id

        for fa in fakeAccounts {
            let dataDir = loc.appSupport.appendingPathComponent(fa.folder, isDirectory: true)
            accounts.append(Account(id: fa.id, name: fa.name, dataDir: dataDir.path))
            let sessionsDir = dataDir.appendingPathComponent("claude-code-sessions/\(fa.account)/\(fa.org)", isDirectory: true)
            try fm.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
            let config: [String: Any] = ["lastKnownAccountUuid": fa.account, "lastActiveOrgUuid": fa.org]
            try JSONSerialization.data(withJSONObject: config).write(to: dataDir.appendingPathComponent("config.json"))

            let ids = Dictionary(uniqueKeysWithValues: fa.sessions.map { ($0.key, "local_" + UUID().uuidString.lowercased()) })
            for s in fa.sessions {
                let local = ids[s.key]!
                localIds["\(fa.id)/\(s.key)"] = local
                let cli = UUID().uuidString.lowercased()
                var rec: [String: Any] = [
                    "sessionId": local, "cliSessionId": cli, "lastAssistantCliSessionId": cli,
                    "title": s.title, "cwd": s.cwd, "isArchived": false,
                    "lastActivityAt": Int((now.timeIntervalSince1970 - s.hoursAgo * 3600) * 1000),
                ]
                if let p = s.parent { rec["spawnedFrom"] = ["sessionId": ids[p]!] }
                try JSONSerialization.data(withJSONObject: rec).write(to: sessionsDir.appendingPathComponent("\(local).json"))

                let project = loc.projectsRoot.appendingPathComponent("-Users-demo-" + (s.cwd as NSString).lastPathComponent, isDirectory: true)
                try fm.createDirectory(at: project, withIntermediateDirectories: true)
                let t = project.appendingPathComponent("\(cli).jsonl")
                let lines = [
                    "{\"sessionId\":\"\(cli)\",\"type\":\"user\",\"text\":\"\(s.title)\"}",
                    "{\"sessionId\":\"\(cli)\",\"type\":\"assistant\",\"text\":\"Here is a plan for: \(s.title)\"}",
                ].joined(separator: "\n") + "\n"
                try lines.write(to: t, atomically: true, encoding: .utf8)
                try fm.setAttributes([.modificationDate: now.addingTimeInterval(-s.hoursAgo * 3600)], ofItemAtPath: t.path)
            }
        }

        // One earlier copy: "Plan Q3 roadmap" from Claude to Work.
        let entry = CopyLogEntry(sourceAccountId: Account.builtInId, sourceSessionId: localIds["claude/roadmap"]!,
                                 targetAccountId: "work", newRootSessionId: localIds["work/roadmap-copy"]!,
                                 title: "Plan Q3 roadmap", copiedAt: now.addingTimeInterval(-2 * 86400))
        let (enc, _) = SessionService.logCoders()
        try fm.createDirectory(at: loc.accountsFolder, withIntermediateDirectories: true)
        try enc.encode([entry]).write(to: loc.copiesFile)
        let listEnc = JSONEncoder()
        listEnc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try listEnc.encode(accounts).write(to: loc.accountsFile)
        try JSONSerialization.data(withJSONObject: ["running": ["claude", "work"]]).write(to: stateFile(root))
        try writePlaceholderIcon(to: root.appendingPathComponent("placeholder-icon.png"))
    }

    /// A plain rounded square in the system accent colour. No Claude or Anthropic artwork.
    static func writePlaceholderIcon(to url: URL) throws {
        let size = 512
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CopyError.iconFailed("no drawing context")
        }
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? NSColor.systemBlue
        ctx.setFillColor(accent.cgColor)
        let rect = CGRect(x: 32, y: 32, width: size - 64, height: size - 64)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 110, cornerHeight: 110, transform: nil))
        ctx.fillPath()
        guard let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CopyError.iconFailed("no image")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CopyError.iconFailed("could not write the image") }
    }
}
