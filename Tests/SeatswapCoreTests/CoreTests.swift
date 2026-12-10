import XCTest
import AppKit
@testable import SeatswapCore

final class CoreTests: XCTestCase {
    var fx: Fixture!

    override func setUpWithError() throws { fx = try Fixture() }
    override func tearDown() { fx.cleanup() }

    func testFolderResolvedFromConfig() throws {
        let s = fx.service()
        try fx.add(fx.one, title: "A", activity: 1)
        let f = try s.summary(for: fx.one)
        XCTAssertEqual(f.id, "acc1/org1")
        XCTAssertEqual(f.sessionCount, 1)
        XCTAssertEqual(try s.listRootSessions(account: fx.one, query: "", page: 1, perPage: 10).total, 1)
    }

    func testNotSignedInCases() throws {
        let s = fx.service()
        let expected = "Account 1 is not signed in. Open it and sign in to Claude."
        // missing key
        try fx.writeConfig(fx.one, account: "acc1", org: nil)
        XCTAssertThrowsError(try s.refresh(account: fx.one)) {
            XCTAssertEqual($0 as? CopyError, .notSignedIn(fx.one)); XCTAssertEqual($0.localizedDescription, expected)
        }
        // folder does not exist
        try fx.writeConfig(fx.one, account: "acc1", org: "nope")
        XCTAssertThrowsError(try s.refresh(account: fx.one)) { XCTAssertEqual($0 as? CopyError, .notSignedIn(fx.one)) }
        // missing file
        try fx.fm.removeItem(at: fx.one.dataDirURL.appendingPathComponent("config.json"))
        XCTAssertThrowsError(try s.listRootSessions(account: fx.one, query: "", page: 1, perPage: 10)) {
            XCTAssertEqual($0 as? CopyError, .notSignedIn(fx.one))
        }
        // a copy refuses on an unresolved source or target
        let a = try fx.add(fx.two, title: "A", activity: 1)
        XCTAssertThrowsError(try s.planCopy(rootId: a.local, from: fx.two, to: fx.one)) {
            XCTAssertEqual($0 as? CopyError, .notSignedIn(fx.one))
        }
        XCTAssertThrowsError(try s.planCopy(rootId: a.local, from: fx.one, to: fx.two)) {
            XCTAssertEqual($0 as? CopyError, .notSignedIn(fx.one))
        }
    }

    func testConfigChangePickedUpOnRefresh() throws {
        let s = fx.service()
        try fx.add(fx.one, title: "In first", activity: 1)
        XCTAssertEqual(try s.summary(for: fx.one).id, "acc1/org1")
        let other = fx.locations.sessionsRoot(for: fx.one).appendingPathComponent("acc2/org2", isDirectory: true)
        try fx.fm.createDirectory(at: other, withIntermediateDirectories: true)
        try Data(try JSONSerialization.data(withJSONObject: ["sessionId": "local_z", "title": "Second", "cwd": "/z", "lastActivityAt": 5]))
            .write(to: other.appendingPathComponent("local_z.json"))
        try fx.writeConfig(fx.one, account: "acc2", org: "org2")
        XCTAssertEqual(try s.summary(for: fx.one).id, "acc1/org1")  // cached until refresh
        XCTAssertEqual(try s.refresh(account: fx.one).id, "acc2/org2")
        XCTAssertEqual(try s.listRootSessions(account: fx.one, query: "", page: 1, perPage: 10).items.map(\.title), ["Second"])
    }

    func testListingPagingSearchRootsOnly() throws {
        let s = fx.service();
        var parentId = ""
        for i in 1...25 {
            let r = try fx.add(fx.one, title: "Session \(i)", cwd: i % 2 == 0 ? "/a/Alpha" : "/a/beta", activity: Double(i * 1000))
            if i == 25 { parentId = r.local }
        }
        try fx.add(fx.one, title: "Child", parent: parentId, activity: 99_000)
        try fx.add(fx.one, title: "Orphan child", parent: "local_missing", activity: 500)

        let p1 = try s.listRootSessions(account: fx.one, query: "", page: 1, perPage: 10)
        XCTAssertEqual(p1.total, 26)  // 25 + orphan, child excluded
        XCTAssertEqual(p1.items.count, 10)
        XCTAssertEqual(p1.items.first?.title, "Session 25")
        XCTAssertEqual(p1.items.first?.subSessionCount, 1)
        let p3 = try s.listRootSessions(account: fx.one, query: "", page: 3, perPage: 10)
        XCTAssertEqual(p3.items.count, 6)
        let q = try s.listRootSessions(account: fx.one, query: "alpha", page: 1, perPage: 50)
        XCTAssertEqual(q.total, 12)
        let q2 = try s.listRootSessions(account: fx.one, query: "SESSION 7", page: 1, perPage: 50)
        XCTAssertEqual(q2.items.map(\.title), ["Session 7"])
        XCTAssertEqual(try s.subSessions(of: parentId, account: fx.one).map(\.item.title), ["Child"])
    }

    func testCopyParentChildrenGrandchild() throws {
        let s = fx.service();
        let p = try fx.add(fx.one, title: "Parent", activity: 1000, folder: true)
        let c1 = try fx.add(fx.one, title: "Child 1", parent: p.local, activity: 2000)
        let c2 = try fx.add(fx.one, title: "Child 2", parent: p.local, activity: 3000, folder: true)
        let g = try fx.add(fx.one, title: "Grand", parent: c1.local, activity: 4000)
        let other = try fx.add(fx.one, title: "Other", activity: 5000)
        let before = try fx.snapshot()

        let plan = try s.planCopy(rootId: p.local, from: fx.one, to: fx.two)
        XCTAssertEqual(plan.subSessionCount, 3)
        let moved = try s.copy(plan)
        XCTAssertEqual(moved.count, 4)

        let byOld = Dictionary(uniqueKeysWithValues: moved.map { ($0.oldId, $0) })
        XCTAssertNil(byOld[p.local]!.newParentId)
        XCTAssertEqual(byOld[c1.local]!.newParentId, byOld[p.local]!.newId)
        XCTAssertEqual(byOld[c2.local]!.newParentId, byOld[p.local]!.newId)
        XCTAssertEqual(byOld[g.local]!.newParentId, byOld[c1.local]!.newId)
        XCTAssertNil(byOld[other.local])

        // New records
        let rec = try fx.readRecord(fx.two, byOld[g.local]!.newId)
        XCTAssertEqual(rec["sessionId"] as? String, byOld[g.local]!.newId)
        XCTAssertEqual((rec["spawnedFrom"] as? [String: Any])?["sessionId"] as? String, byOld[c1.local]!.newId)
        XCTAssertEqual((rec["spawnedFrom"] as? [String: Any])?["kind"] as? String, "task")
        for k in SessionService.removedKeys { XCTAssertNil(rec[k], k) }
        let newCli = rec["cliSessionId"] as! String
        XCTAssertNotEqual(newCli, g.cli)
        XCTAssertEqual(rec["lastAssistantCliSessionId"] as? String, newCli)

        // Transcript forked with replacements
        let proj = fx.locations.projectsRoot.appendingPathComponent("-Users-x-proj")
        let t = try String(contentsOf: proj.appendingPathComponent("\(newCli).jsonl"), encoding: .utf8)
        XCTAssertTrue(t.contains(newCli)); XCTAssertFalse(t.contains(g.cli)); XCTAssertFalse(t.contains(g.local))
        XCTAssertTrue(t.contains(byOld[g.local]!.newId))

        // Folder copy: text replaced, binary identical
        let c2rec = try fx.readRecord(fx.two, byOld[c2.local]!.newId)
        let c2cli = c2rec["cliSessionId"] as! String
        let note = try String(contentsOf: proj.appendingPathComponent("\(c2cli)/sub/notes.txt"), encoding: .utf8)
        XCTAssertEqual(note, "note \(c2cli)")
        XCTAssertEqual(try Data(contentsOf: proj.appendingPathComponent("\(c2cli)/blob.bin")), Data([0, 255, 1, 2, 3]))

        // Originals byte-identical, nothing else touched
        let after = try fx.snapshot()
        for (path, data) in before { XCTAssertEqual(after[path], data, path) }
        XCTAssertEqual(after.count, before.count + 4 + 4 + 2 + 2 + 1)  // 4 records, 4 transcripts, 2 folders x 2 files, copies.json

        // Target lists it as one root with 3 sub sessions
        let page = try s.listRootSessions(account: fx.two, query: "", page: 1, perPage: 10)
        XCTAssertEqual(page.total, 1)
        XCTAssertEqual(page.items[0].subSessionCount, 3)
    }

    func testUnknownFieldsSurvive() throws {
        let s = fx.service();
        let a = try fx.add(fx.one, title: "X", activity: 1, extra: ["futureField": ["a": [1, "two", ["three": 3.5]], "ok": false], "forkedFromSessionId": "nothing"])
        let moved = try s.copy(try s.planCopy(rootId: a.local, from: fx.one, to: fx.two))
        let rec = try fx.readRecord(fx.two, moved[0].newId)
        let ff = rec["futureField"] as! [String: Any]
        XCTAssertEqual(ff["ok"] as? Bool, false)
        XCTAssertEqual((ff["a"] as! [Any]).count, 3)
        XCTAssertEqual((rec["mystery"] as! [String: Any])["flag"] as? Bool, true)
        XCTAssertEqual(rec["forkedFromSessionId"] as? String, "nothing")
        XCTAssertEqual(rec["title"] as? String, "X")
    }

    func testRunningSessionRefused() throws {
        let s = fx.service();
        let p = try fx.add(fx.one, title: "Parent", activity: 1)
        let c = try fx.add(fx.one, title: "Busy child", parent: p.local, activity: 2, transcriptAge: 10)
        _ = c
        let before = try fx.snapshot()
        XCTAssertThrowsError(try s.planCopy(rootId: p.local, from: fx.one, to: fx.two)) {
            XCTAssertEqual($0 as? CopyError, .stillRunning(title: "Busy child"))
            XCTAssertEqual($0.localizedDescription, "'Busy child' is still running. Stop it first.")
        }
        XCTAssertEqual(try fx.snapshot().count, before.count)
    }

    func testExistingTargetRefused() throws {
        let s = fx.service();
        let a = try fx.add(fx.one, title: "A", activity: 1)
        let plan = try s.planCopy(rootId: a.local, from: fx.one, to: fx.two)
        let clash = fx.folderURL(fx.two).appendingPathComponent("\(plan.sessions[0].newId).json")
        try Data("{}".utf8).write(to: clash)
        let before = try fx.snapshot()
        XCTAssertThrowsError(try s.copy(plan)) {
            XCTAssertEqual($0 as? CopyError, .targetExists("\(plan.sessions[0].newId).json"))
        }
        XCTAssertEqual(try fx.snapshot(), before)
    }

    func testSameAccountAndMissingTranscript() throws {
        let s = fx.service();
        let a = try fx.add(fx.one, title: "A", activity: 1)
        XCTAssertThrowsError(try s.planCopy(rootId: a.local, from: fx.one, to: fx.one)) {
            XCTAssertEqual($0 as? CopyError, .sameAccount)
        }
        try fx.fm.removeItem(at: fx.locations.projectsRoot.appendingPathComponent("-Users-x-proj/\(a.cli).jsonl"))
        XCTAssertThrowsError(try s.planCopy(rootId: a.local, from: fx.one, to: fx.two)) {
            XCTAssertEqual($0 as? CopyError, .transcriptMissing(title: "A"))
        }
    }

    func testClassifyProcesses() {
        let exe = ClaudeProcesses.mainExecutable
        let b = Account(id: "claude", name: "Claude", dataDir: "/Users/x/Library/Application Support/Claude")
        let c = Account(id: "work", name: "Work", dataDir: "/Users/x/Library/Application Support/Claude-work")
        let all = [b, c]
        XCTAssertEqual(ClaudeProcesses.classify(executable: exe, arguments: [exe], accounts: all), "claude")
        XCTAssertEqual(ClaudeProcesses.classify(executable: exe, arguments: [exe, "--user-data-dir=/Users/x/Library/Application Support/Claude-work"], accounts: all), "work")
        XCTAssertNil(ClaudeProcesses.classify(executable: exe, arguments: [exe, "--user-data-dir=/elsewhere"], accounts: all))
        XCTAssertNil(ClaudeProcesses.classify(executable: exe, arguments: [exe, "--type=renderer"], accounts: all))
        XCTAssertNil(ClaudeProcesses.classify(executable: "/bin/ls", arguments: ["ls"], accounts: all))
    }

    // MARK: Accounts list and Claude copies

    func testFirstStartImportsAlt() throws {
        let store = fx.store()
        let app = fx.apps.appendingPathComponent("Claude Account 2.app")
        try fx.fm.createDirectory(at: app, withIntermediateDirectories: true)
        try fx.fm.createDirectory(at: fx.locations.altDataDir, withIntermediateDirectories: true)
        let list = try store.load()
        XCTAssertEqual(list.map(\.name), ["Claude", "Claude Account 2"])
        XCTAssertEqual(list[0].dataDir, fx.locations.builtInDataDir.path)
        XCTAssertNil(list[0].launcherPath)
        XCTAssertEqual(list[1].dataDir, fx.locations.altDataDir.path)
        XCTAssertEqual(list[1].launcherPath, app.path)
        XCTAssertEqual(try store.load(), list)  // loads the saved file
        // The file is JSON with null for missing paths.
        let text = try String(contentsOf: fx.locations.accountsFile, encoding: .utf8)
        XCTAssertTrue(text.contains("\"iconPath\" : null"))
    }

    func testFormerFolderIsMovedOnce() throws {
        let old = fx.locations.formerAccountsFolder
        try fx.fm.createDirectory(at: old, withIntermediateDirectories: true)
        let saved = [Account(id: "claude", name: "Claude", dataDir: fx.locations.builtInDataDir.path),
                     Account(id: "x", name: "X", dataDir: "/tmp/x-data")]
        try JSONEncoder().encode(saved).write(to: old.appendingPathComponent("accounts.json"))
        try Data("[]".utf8).write(to: old.appendingPathComponent("copies.json"))
        let list = try fx.store().load()
        XCTAssertEqual(list.map(\.name), ["Claude", "X"])  // read from the moved file, not re-created
        XCTAssertFalse(fx.fm.fileExists(atPath: old.path))
        XCTAssertEqual(fx.locations.accountsFolder.lastPathComponent, "Seatswap")
        XCTAssertTrue(fx.fm.fileExists(atPath: fx.locations.copiesFile.path))
        // A new folder that already exists is never overwritten by an old one.
        try fx.fm.createDirectory(at: old, withIntermediateDirectories: true)
        _ = try fx.store().load()
        XCTAssertTrue(fx.fm.fileExists(atPath: old.path))
    }

    func testUnreadableFileIsAnErrorNotAReset() throws {
        let store = fx.store()
        _ = try store.load()
        try Data("not json".utf8).write(to: fx.locations.accountsFile)
        XCTAssertThrowsError(try store.load()) {
            XCTAssertEqual($0 as? CopyError, .accountsFileUnreadable(fx.locations.accountsFile.path))
        }
        XCTAssertEqual(try String(contentsOf: fx.locations.accountsFile, encoding: .utf8), "not json")
        try fx.fm.removeItem(at: fx.locations.accountsFile)
        XCTAssertThrowsError(try store.load())
    }

    func testCreateWritesLauncherBundle() throws {
        let store = fx.store()
        let dir = store.defaultDataDir(for: "Work Team")
        XCTAssertEqual(dir.lastPathComponent, "Claude-work-team")
        let a = try store.create(name: "Work Team", icon: nil, dataDir: dir)
        XCTAssertTrue(fx.fm.fileExists(atPath: dir.path))
        let app = fx.apps.appendingPathComponent("Work Team.app")
        XCTAssertEqual(a.launcherPath, app.path)
        let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        let p = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        XCTAssertEqual(p["CFBundleName"] as? String, "Work Team")
        XCTAssertEqual(p["CFBundleDisplayName"] as? String, "Work Team")
        XCTAssertEqual(p["CFBundleIdentifier"] as? String, "local.seatswap.copy.work-team")
        XCTAssertEqual(p["CFBundleExecutable"] as? String, "launcher")
        XCTAssertEqual(p["CFBundleIconFile"] as? String, "icon")
        XCTAssertEqual(p["LSMinimumSystemVersion"] as? String, "14.0")
        XCTAssertEqual(p["ClaudeCopyDataDir"] as? String, dir.path)
        XCTAssertTrue(fx.fm.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/launcher").path))
        XCTAssertEqual(try Data(contentsOf: app.appendingPathComponent("Contents/Resources/icon.icns")), Data("ICNS".utf8))
        XCTAssertTrue(fx.fm.fileExists(atPath: app.appendingPathComponent("Contents/_CodeSignature").path))
        XCTAssertEqual(try store.load().map(\.name), ["Claude", "Claude Account 2", "Work Team"])  // Claude-alt imported on first start
    }

    func testNameAndFolderRefusals() throws {
        let store = fx.store()
        let dir = fx.locations.appSupport.appendingPathComponent("Claude-a")
        _ = try store.create(name: "Alpha", icon: nil, dataDir: dir)
        let other = fx.locations.appSupport.appendingPathComponent("Claude-b")
        XCTAssertThrowsError(try store.create(name: "alpha", icon: nil, dataDir: other)) {
            XCTAssertEqual($0 as? CopyError, .nameTaken("alpha"))
        }
        XCTAssertThrowsError(try store.create(name: "Claude", icon: nil, dataDir: other)) {
            XCTAssertEqual($0 as? CopyError, .nameTaken("Claude"))
        }
        XCTAssertThrowsError(try store.create(name: "Beta", icon: nil, dataDir: dir)) {
            XCTAssertEqual($0 as? CopyError, .folderClash(dir.path))
        }
        XCTAssertThrowsError(try store.create(name: "Beta", icon: nil, dataDir: fx.locations.builtInDataDir)) {
            XCTAssertEqual($0 as? CopyError, .folderClash(fx.locations.builtInDataDir.path))
        }
        XCTAssertThrowsError(try store.create(name: "  ", icon: nil, dataDir: other)) { XCTAssertEqual($0 as? CopyError, .invalidName) }
        XCTAssertThrowsError(try store.create(name: "a/b", icon: nil, dataDir: other)) { XCTAssertEqual($0 as? CopyError, .invalidName) }
        // An existing app of that name blocks creation, and nothing is left behind.
        try fx.fm.createDirectory(at: fx.apps.appendingPathComponent("Gamma.app"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try store.create(name: "Gamma", icon: nil, dataDir: other)) {
            XCTAssertEqual($0 as? CopyError, .appExists(fx.apps.appendingPathComponent("Gamma.app").path))
        }
        XCTAssertFalse(fx.fm.fileExists(atPath: other.path))
        XCTAssertEqual(try store.load().count, 3)
    }

    func testRenameAndRemoveNeverTouchDataFolder() throws {
        let store = fx.store()
        let dir = fx.locations.appSupport.appendingPathComponent("Claude-w")
        let a = try store.create(name: "Work", icon: nil, dataDir: dir)
        try Data("keep".utf8).write(to: dir.appendingPathComponent("marker.txt"))

        let r = try store.rename(a, to: "Office")
        XCTAssertEqual(r.name, "Office")
        XCTAssertEqual(r.id, "work")
        XCTAssertEqual(r.dataDir, dir.path)
        XCTAssertFalse(fx.fm.fileExists(atPath: fx.apps.appendingPathComponent("Work.app").path))
        let app = fx.apps.appendingPathComponent("Office.app")
        let p = try PropertyListSerialization.propertyList(from: Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")), format: nil) as! [String: Any]
        XCTAssertEqual(p["CFBundleDisplayName"] as? String, "Office")
        XCTAssertEqual(p["ClaudeCopyDataDir"] as? String, dir.path)
        XCTAssertTrue(fx.fm.fileExists(atPath: dir.appendingPathComponent("marker.txt").path))
        XCTAssertThrowsError(try store.rename(try store.load()[0], to: "X"))

        XCTAssertThrowsError(try store.remove(r, isRunning: true)) { XCTAssertEqual($0 as? CopyError, .copyIsRunning("Office")) }
        XCTAssertTrue(fx.fm.fileExists(atPath: app.path))
        try store.remove(r, isRunning: false)
        XCTAssertFalse(fx.fm.fileExists(atPath: app.path))
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("marker.txt"), encoding: .utf8), "keep")
        XCTAssertEqual(try store.load().map(\.name), ["Claude", "Claude Account 2"])
    }

    func testIconFromPNGAndChangeIcon() throws {
        let png = fx.root.appendingPathComponent("pic.png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        try rep.representation(using: .png, properties: [:])!.write(to: png)
        let store = fx.store()
        let a = try store.create(name: "Pic", icon: png, dataDir: fx.locations.appSupport.appendingPathComponent("Claude-pic"))
        let icns = URL(fileURLWithPath: a.iconPath!)
        XCTAssertEqual(try Data(contentsOf: icns).prefix(4), Data("icns".utf8))
        let b = try store.changeIcon(a, to: png)
        XCTAssertEqual(b.iconPath, a.iconPath)
    }

    func testCachedIndexAnswersWithoutDisk() throws {
        let s = fx.service();
        for i in 1...30 { try fx.add(fx.one, title: i % 2 == 0 ? "Even \(i)" : "Odd \(i)", activity: Double(i)) }
        XCTAssertEqual(try s.listRootSessions(account: fx.one, query: "", page: 1, perPage: 10).total, 30)
        // Remove every record from disk; the cache still answers.
        for f in try fx.fm.contentsOfDirectory(at: fx.folderURL(fx.one), includingPropertiesForKeys: nil) {
            try fx.fm.removeItem(at: f)
        }
        let all = try s.listRootSessions(account: fx.one, query: "", page: 2, perPage: 10)
        XCTAssertEqual(all.total, 30)
        XCTAssertEqual(all.items.count, 10)
        XCTAssertEqual(try s.listRootSessions(account: fx.one, query: "even", page: 1, perPage: 50).total, 15)
        // Refresh sees the empty folder, then a new record.
        try s.refresh(account: fx.one)
        XCTAssertEqual(try s.listRootSessions(account: fx.one, query: "", page: 1, perPage: 10).total, 0)
        try fx.add(fx.one, title: "Fresh", activity: 99)
        XCTAssertEqual(try s.listRootSessions(account: fx.one, query: "", page: 1, perPage: 10).total, 0)
        try s.refresh(account: fx.one)
        XCTAssertEqual(try s.listRootSessions(account: fx.one, query: "", page: 1, perPage: 10).items.map(\.title), ["Fresh"])
    }

    func testCopyRefreshesTargetCache() throws {
        let s = fx.service();
        let a = try fx.add(fx.one, title: "A", activity: 1)
        XCTAssertEqual(try s.listRootSessions(account: fx.two, query: "", page: 1, perPage: 10).total, 0)
        _ = try s.copy(try s.planCopy(rootId: a.local, from: fx.one, to: fx.two))
        XCTAssertEqual(try s.listRootSessions(account: fx.two, query: "", page: 1, perPage: 10).total, 1)
    }

    /// Puts a second copy of a session's transcript (and its folder) under another project folder.
    func duplicate(_ cli: String, age: TimeInterval, folder: Bool) throws -> URL {
        let proj2 = fx.locations.projectsRoot.appendingPathComponent("-Volumes-other-proj", isDirectory: true)
        try fx.fm.createDirectory(at: proj2, withIntermediateDirectories: true)
        let t = proj2.appendingPathComponent("\(cli).jsonl")
        try "{\"sessionId\":\"\(cli)\",\"copy\":\"newer\"}\n".write(to: t, atomically: true, encoding: .utf8)
        try fx.fm.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: t.path)
        if folder {
            let d = proj2.appendingPathComponent(cli, isDirectory: true)
            try fx.fm.createDirectory(at: d, withIntermediateDirectories: true)
            try "other \(cli)".write(to: d.appendingPathComponent("n.txt"), atomically: true, encoding: .utf8)
        }
        return t
    }

    func testNewestTranscriptWinsWhenSavedTwice() throws {
        let s = fx.service()
        let a = try fx.add(fx.one, title: "Twice", activity: 1, transcriptAge: 7200, folder: true)  // older, in -Users-x-proj
        let newer = try duplicate(a.cli, age: 3600, folder: true)
        let before = try fx.snapshot()
        let plan = try s.planCopy(rootId: a.local, from: fx.one, to: fx.two)
        let moved = try s.copy(plan)
        let rec = try fx.readRecord(fx.two, moved[0].newId)
        let newCli = rec["cliSessionId"] as! String
        let proj2 = newer.deletingLastPathComponent()
        let t = try String(contentsOf: proj2.appendingPathComponent("\(newCli).jsonl"), encoding: .utf8)
        XCTAssertTrue(t.contains("newer"))
        XCTAssertEqual(try String(contentsOf: proj2.appendingPathComponent("\(newCli)/n.txt"), encoding: .utf8), "other \(newCli)")
        let oldProj = fx.locations.projectsRoot.appendingPathComponent("-Users-x-proj")
        XCTAssertFalse(fx.fm.fileExists(atPath: oldProj.appendingPathComponent("\(newCli).jsonl").path))
        let after = try fx.snapshot()
        for (path, data) in before { XCTAssertEqual(after[path], data, path) }
    }

    func testEqualTranscriptTimesRefused() throws {
        let s = fx.service()
        let a = try fx.add(fx.one, title: "Tie", activity: 1, transcriptAge: 3600)
        let t = try duplicate(a.cli, age: 3600, folder: false)
        let orig = fx.locations.projectsRoot.appendingPathComponent("-Users-x-proj/\(a.cli).jsonl")
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        for f in [t, orig] { try fx.fm.setAttributes([.modificationDate: when], ofItemAtPath: f.path) }
        XCTAssertThrowsError(try s.planCopy(rootId: a.local, from: fx.one, to: fx.two)) {
            XCTAssertEqual($0 as? CopyError, .transcriptAmbiguous(title: "Tie"))
        }
    }

    func testCopyLogWarnsAndClears() throws {
        let s = fx.service()
        let a = try fx.add(fx.one, title: "Logged", activity: 1)
        XCTAssertTrue(try s.earlierCopies(from: fx.one, to: fx.two).isEmpty)  // missing file = empty log
        let moved = try s.copy(try s.planCopy(rootId: a.local, from: fx.one, to: fx.two))
        let log = try JSONDecoder.iso.decode([CopyLogEntry].self, from: Data(contentsOf: fx.locations.copiesFile))
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(log[0].sourceAccountId, "claude"); XCTAssertEqual(log[0].targetAccountId, "two")
        XCTAssertEqual(log[0].sourceSessionId, a.local); XCTAssertEqual(log[0].newRootSessionId, moved[0].newId)
        XCTAssertEqual(log[0].title, "Logged")
        // Second copy: the warning state is there.
        let earlier = try s.earlierCopies(from: fx.one, to: fx.two)
        XCTAssertEqual(earlier[a.local]?.newRootSessionId, moved[0].newId)
        XCTAssertTrue(try s.earlierCopies(from: fx.two, to: fx.one).isEmpty)
        // Copying again appends a second entry.
        _ = try s.copy(try s.planCopy(rootId: a.local, from: fx.one, to: fx.two))
        XCTAssertEqual(try JSONDecoder.iso.decode([CopyLogEntry].self, from: Data(contentsOf: fx.locations.copiesFile)).count, 2)
        // Delete every copied record from the target: the warning is gone.
        for f in try fx.fm.contentsOfDirectory(at: fx.folderURL(fx.two), includingPropertiesForKeys: nil) { try fx.fm.removeItem(at: f) }
        XCTAssertTrue(try s.earlierCopies(from: fx.one, to: fx.two).isEmpty)
    }

    func testUnreadableCopyLogRefusesCopy() throws {
        let s = fx.service()
        let a = try fx.add(fx.one, title: "X", activity: 1)
        try fx.fm.createDirectory(at: fx.locations.accountsFolder, withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: fx.locations.copiesFile)
        let before = try fx.snapshot()
        let expected = CopyError.copyHistoryUnreadable(fx.locations.copiesFile.path)
        XCTAssertThrowsError(try s.planCopy(rootId: a.local, from: fx.one, to: fx.two)) { XCTAssertEqual($0 as? CopyError, expected) }
        XCTAssertEqual(messageOf(expected), "The copy history could not be read: \(fx.locations.copiesFile.path)")
        XCTAssertEqual(try fx.snapshot(), before)
    }

    func testProgressReachesTotalAndCancelLeavesNothing() throws {
        let s = fx.service()
        let p = try fx.add(fx.one, title: "P", activity: 1, folder: true)
        for i in 1...3 { _ = try fx.add(fx.one, title: "C\(i)", parent: p.local, activity: Double(i + 1), folder: true) }
        let plan = try s.planCopy(rootId: p.local, from: fx.one, to: fx.two)
        XCTAssertGreaterThan(plan.totalBytes, 0)
        var last: CopyProgress?
        var seenSessions = Set<Int>()
        _ = try s.copy(plan, progress: { last = $0; seenSessions.insert($0.sessionIndex) })
        XCTAssertEqual(last?.bytesDone, plan.totalBytes)
        XCTAssertEqual(last?.bytesTotal, plan.totalBytes)
        XCTAssertEqual(last?.sessionCount, 4)
        XCTAssertEqual(seenSessions, [1, 2, 3, 4])

        // Cancel after the second progress report: every new file is removed.
        let plan2 = try s.planCopy(rootId: p.local, from: fx.one, to: fx.two)
        let before = try fx.snapshot()
        var reports = 0
        XCTAssertThrowsError(try s.copy(plan2, progress: { _ in reports += 1 }, isCancelled: { reports >= 2 })) {
            XCTAssertEqual($0 as? CopyError, .cancelled("Account 2"))
            XCTAssertEqual($0.localizedDescription, "Copy cancelled. Nothing was added to Account 2.")
        }
        XCTAssertEqual(try fx.snapshot(), before)
    }

    func testIdAcrossChunkBoundaryIsReplaced() throws {
        let old = UUID().uuidString.lowercased(), new = UUID().uuidString.lowercased()
        let mapper = IdMapper(pairs: [(old, new)])
        var data = Data(repeating: 0x61, count: SessionService.chunkSize + 100)
        data.replaceSubrange((SessionService.chunkSize - 10)..<(SessionService.chunkSize + 26), with: Data(old.utf8))
        let src = fx.root.appendingPathComponent("big.jsonl"), dst = fx.root.appendingPathComponent("big.out")
        try data.write(to: src)
        let s = fx.service()
        // Use the mapper through the same streaming code.
        let run2 = SessionService.CopyRun(mapper: mapper, total: Int64(data.count), count: 1, toName: "x")
        try s.streamReplace(from: src, to: dst, run: run2)
        let out = try Data(contentsOf: dst)
        XCTAssertEqual(out.count, data.count)
        XCTAssertEqual(out.subdata(in: (SessionService.chunkSize - 10)..<(SessionService.chunkSize + 26)), Data(new.utf8))
        XCTAssertNil(out.range(of: Data(old.utf8)))
    }

    func testLargeTranscriptCopiesFast() throws {
        let s = fx.service()
        let a = try fx.add(fx.one, title: "Big", activity: 1)
        let oldCli = a.cli
        // About 50 MB: 100,000 lines of ~500 bytes, each with both ids.
        let line = "{\"sessionId\":\"\(oldCli)\",\"owner\":\"\(a.local)\",\"text\":\"" + String(repeating: "x", count: 400) + "\"}\n"
        let block = Data(String(repeating: line, count: 1000).utf8)
        var big = Data()
        for _ in 0..<100 { big.append(block) }
        let t = fx.locations.projectsRoot.appendingPathComponent("-Users-x-proj/\(oldCli).jsonl")
        try big.write(to: t)
        try fx.fm.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: t.path)
        let plan = try s.planCopy(rootId: a.local, from: fx.one, to: fx.two)
        let started = Date()
        let res = try s.copy(plan)
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertLessThan(elapsed, 2.0)
        let newRec = try fx.readRecord(fx.two, res[0].newId)
        let newCli = newRec["cliSessionId"] as! String
        let out = try Data(contentsOf: fx.locations.projectsRoot.appendingPathComponent("-Users-x-proj/\(newCli).jsonl"))
        XCTAssertEqual(out.count, big.count)
        XCTAssertNil(out.range(of: Data(oldCli.utf8)))
        XCTAssertNil(out.range(of: Data(a.local.dropFirst(6).utf8)))
        XCTAssertEqual(out.prefix(80), Data(("{\"sessionId\":\"\(newCli)\",\"owner\":\"" + res[0].newId).utf8).prefix(80))
        let tail = String(decoding: out.suffix(520), as: UTF8.self)
        XCTAssertTrue(tail.contains(newCli) && tail.contains(res[0].newId))
    }

    func testDemoModeStaysInsideItsFolderAndWorks() throws {
        let root = fx.root.appendingPathComponent("demo", isDirectory: true)
        let loc = Demo.locations(root: root)
        let live = Locations.live()
        for u in [loc.appSupport, loc.projectsRoot, loc.applicationsDir, loc.claudeApp, loc.accountsFolder, loc.accountsFile,
                  loc.copiesFile, loc.builtInDataDir, loc.formerAccountsFolder] {
            XCTAssertTrue(u.path.hasPrefix(root.path + "/"), u.path)
            XCTAssertFalse(u.path.hasPrefix(live.appSupport.path), u.path)
        }
        let realProjects = live.projectsRoot.path
        let realBefore = try? fx.fm.contentsOfDirectory(atPath: realProjects)

        try Demo.generate(into: root)
        let icon = try Data(contentsOf: root.appendingPathComponent("placeholder-icon.png"))
        XCTAssertEqual(icon.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))  // a PNG
        XCTAssertThrowsError(try Demo.generate(into: root))  // not empty
        XCTAssertEqual(try Demo.runningAccountIds(root: root), ["claude", "work"])

        let store = AccountStore(locations: loc, launcherHelper: fx.helper)
        let accounts = try store.load()
        XCTAssertEqual(accounts.map(\.name), ["Claude", "Work", "Client projects"])
        let s = SessionService(locations: loc)
        let claude = try s.listRootSessions(account: accounts[0], query: "", page: 1, perPage: 50)
        XCTAssertEqual(claude.total, 6)
        let billing = claude.items.first { $0.title == "Refactor billing module" }
        XCTAssertEqual(billing?.subSessionCount, 4)
        XCTAssertEqual(try s.listRootSessions(account: accounts[1], query: "", page: 1, perPage: 50).total, 3)
        XCTAssertEqual(try s.listRootSessions(account: accounts[2], query: "", page: 1, perPage: 50).total, 3)
        // One row shows "Copied to Work".
        let earlier = try s.earlierCopies(from: accounts[0], to: accounts[1])
        XCTAssertEqual(earlier.count, 1)
        XCTAssertEqual(claude.items.first { earlier[$0.id] != nil }?.title, "Plan Q3 roadmap")
        // A copy inside the demo works and writes only inside the demo folder.
        let plan = try s.planCopy(rootId: billing!.id, from: accounts[0], to: accounts[2])
        XCTAssertEqual(plan.subSessionCount, 4)
        _ = try s.copy(plan)
        XCTAssertTrue(fx.fm.fileExists(atPath: loc.copiesFile.path))
        XCTAssertEqual(try? fx.fm.contentsOfDirectory(atPath: realProjects), realBefore)
    }

    func testCreateReSignsAHardenedRuntimeHelper() throws {
        // A release helper is signed with the hardened runtime. A copy made from it is re-signed ad hoc.
        let hardened = fx.root.appendingPathComponent("hardened-helper")
        try fx.fm.copyItem(at: fx.helper, to: hardened)
        let r = AccountStore.run("/usr/bin/codesign", ["--force", "--options", "runtime", "-s", "-", hardened.path])
        XCTAssertEqual(r.status, 0, r.output)
        let store = AccountStore(locations: fx.locations, launcherHelper: hardened)
        let a = try store.create(name: "Hardened", icon: nil, dataDir: fx.locations.appSupport.appendingPathComponent("Claude-hardened"))
        let app = URL(fileURLWithPath: a.launcherPath!)
        let v = AccountStore.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        XCTAssertEqual(v.status, 0, v.output)
        // The new bundle runs as a plain ad-hoc signed app: the runtime flag of the source is not carried over.
        let d = AccountStore.run("/usr/bin/codesign", ["-dv", app.path])
        XCTAssertTrue(d.output.contains("Signature=adhoc"), d.output)
    }

    func messageOf(_ e: CopyError) -> String { e.localizedDescription }
}

extension JSONDecoder {
    static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
