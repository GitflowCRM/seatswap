import XCTest
@testable import ClaudeAccountsCore

final class CoreTests: XCTestCase {
    var fx: Fixture!

    override func setUpWithError() throws { fx = try Fixture() }
    override func tearDown() { fx.cleanup() }

    func testFolderResolvedFromConfig() throws {
        let s = fx.service()
        try fx.add(.one, title: "A", activity: 1)
        let f = try s.summary(for: .one)
        XCTAssertEqual(f.id, "acc1/org1")
        XCTAssertEqual(f.sessionCount, 1)
        XCTAssertEqual(try s.listRootSessions(account: .one, query: "", page: 1, perPage: 10).total, 1)
    }

    func testNotSignedInCases() throws {
        let s = fx.service()
        let expected = "Account 1 is not signed in. Open it and sign in to Claude."
        // missing key
        try fx.writeConfig(.one, account: "acc1", org: nil)
        XCTAssertThrowsError(try s.refresh(account: .one)) {
            XCTAssertEqual($0 as? CopyError, .notSignedIn(.one)); XCTAssertEqual($0.localizedDescription, expected)
        }
        // folder does not exist
        try fx.writeConfig(.one, account: "acc1", org: "nope")
        XCTAssertThrowsError(try s.refresh(account: .one)) { XCTAssertEqual($0 as? CopyError, .notSignedIn(.one)) }
        // missing file
        try fx.fm.removeItem(at: fx.locations.dataDir(for: .one).appendingPathComponent("config.json"))
        XCTAssertThrowsError(try s.listRootSessions(account: .one, query: "", page: 1, perPage: 10)) {
            XCTAssertEqual($0 as? CopyError, .notSignedIn(.one))
        }
        // a copy refuses on an unresolved source or target
        let a = try fx.add(.two, title: "A", activity: 1)
        XCTAssertThrowsError(try s.planCopy(rootId: a.local, from: .two, to: .one)) {
            XCTAssertEqual($0 as? CopyError, .notSignedIn(.one))
        }
        XCTAssertThrowsError(try s.planCopy(rootId: a.local, from: .one, to: .two)) {
            XCTAssertEqual($0 as? CopyError, .notSignedIn(.one))
        }
    }

    func testConfigChangePickedUpOnRefresh() throws {
        let s = fx.service()
        try fx.add(.one, title: "In first", activity: 1)
        XCTAssertEqual(try s.summary(for: .one).id, "acc1/org1")
        let other = fx.locations.sessionsRoot(for: .one).appendingPathComponent("acc2/org2", isDirectory: true)
        try fx.fm.createDirectory(at: other, withIntermediateDirectories: true)
        try Data(try JSONSerialization.data(withJSONObject: ["sessionId": "local_z", "title": "Second", "cwd": "/z", "lastActivityAt": 5]))
            .write(to: other.appendingPathComponent("local_z.json"))
        try fx.writeConfig(.one, account: "acc2", org: "org2")
        XCTAssertEqual(try s.summary(for: .one).id, "acc1/org1")  // cached until refresh
        XCTAssertEqual(try s.refresh(account: .one).id, "acc2/org2")
        XCTAssertEqual(try s.listRootSessions(account: .one, query: "", page: 1, perPage: 10).items.map(\.title), ["Second"])
    }

    func testListingPagingSearchRootsOnly() throws {
        let s = fx.service();
        var parentId = ""
        for i in 1...25 {
            let r = try fx.add(.one, title: "Session \(i)", cwd: i % 2 == 0 ? "/a/Alpha" : "/a/beta", activity: Double(i * 1000))
            if i == 25 { parentId = r.local }
        }
        try fx.add(.one, title: "Child", parent: parentId, activity: 99_000)
        try fx.add(.one, title: "Orphan child", parent: "local_missing", activity: 500)

        let p1 = try s.listRootSessions(account: .one, query: "", page: 1, perPage: 10)
        XCTAssertEqual(p1.total, 26)  // 25 + orphan, child excluded
        XCTAssertEqual(p1.items.count, 10)
        XCTAssertEqual(p1.items.first?.title, "Session 25")
        XCTAssertEqual(p1.items.first?.subSessionCount, 1)
        let p3 = try s.listRootSessions(account: .one, query: "", page: 3, perPage: 10)
        XCTAssertEqual(p3.items.count, 6)
        let q = try s.listRootSessions(account: .one, query: "alpha", page: 1, perPage: 50)
        XCTAssertEqual(q.total, 12)
        let q2 = try s.listRootSessions(account: .one, query: "SESSION 7", page: 1, perPage: 50)
        XCTAssertEqual(q2.items.map(\.title), ["Session 7"])
        XCTAssertEqual(try s.subSessions(of: parentId, account: .one).map(\.item.title), ["Child"])
    }

    func testCopyParentChildrenGrandchild() throws {
        let s = fx.service();
        let p = try fx.add(.one, title: "Parent", activity: 1000, folder: true)
        let c1 = try fx.add(.one, title: "Child 1", parent: p.local, activity: 2000)
        let c2 = try fx.add(.one, title: "Child 2", parent: p.local, activity: 3000, folder: true)
        let g = try fx.add(.one, title: "Grand", parent: c1.local, activity: 4000)
        let other = try fx.add(.one, title: "Other", activity: 5000)
        let before = try fx.snapshot()

        let plan = try s.planCopy(rootId: p.local, from: .one, to: .two)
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
        let rec = try fx.readRecord(.two, byOld[g.local]!.newId)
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
        let c2rec = try fx.readRecord(.two, byOld[c2.local]!.newId)
        let c2cli = c2rec["cliSessionId"] as! String
        let note = try String(contentsOf: proj.appendingPathComponent("\(c2cli)/sub/notes.txt"), encoding: .utf8)
        XCTAssertEqual(note, "note \(c2cli)")
        XCTAssertEqual(try Data(contentsOf: proj.appendingPathComponent("\(c2cli)/blob.bin")), Data([0, 255, 1, 2, 3]))

        // Originals byte-identical, nothing else touched
        let after = try fx.snapshot()
        for (path, data) in before { XCTAssertEqual(after[path], data, path) }
        XCTAssertEqual(after.count, before.count + 4 + 4 + 2 + 2)  // 4 records, 4 transcripts, 2 folders x 2 files

        // Target lists it as one root with 3 sub sessions
        let page = try s.listRootSessions(account: .two, query: "", page: 1, perPage: 10)
        XCTAssertEqual(page.total, 1)
        XCTAssertEqual(page.items[0].subSessionCount, 3)
    }

    func testUnknownFieldsSurvive() throws {
        let s = fx.service();
        let a = try fx.add(.one, title: "X", activity: 1, extra: ["futureField": ["a": [1, "two", ["three": 3.5]], "ok": false], "forkedFromSessionId": "nothing"])
        let moved = try s.copy(try s.planCopy(rootId: a.local, from: .one, to: .two))
        let rec = try fx.readRecord(.two, moved[0].newId)
        let ff = rec["futureField"] as! [String: Any]
        XCTAssertEqual(ff["ok"] as? Bool, false)
        XCTAssertEqual((ff["a"] as! [Any]).count, 3)
        XCTAssertEqual((rec["mystery"] as! [String: Any])["flag"] as? Bool, true)
        XCTAssertEqual(rec["forkedFromSessionId"] as? String, "nothing")
        XCTAssertEqual(rec["title"] as? String, "X")
    }

    func testRunningSessionRefused() throws {
        let s = fx.service();
        let p = try fx.add(.one, title: "Parent", activity: 1)
        let c = try fx.add(.one, title: "Busy child", parent: p.local, activity: 2, transcriptAge: 10)
        _ = c
        let before = try fx.snapshot()
        XCTAssertThrowsError(try s.planCopy(rootId: p.local, from: .one, to: .two)) {
            XCTAssertEqual($0 as? CopyError, .stillRunning(title: "Busy child"))
            XCTAssertEqual($0.localizedDescription, "'Busy child' is still running. Stop it first.")
        }
        XCTAssertEqual(try fx.snapshot().count, before.count)
    }

    func testExistingTargetRefused() throws {
        let s = fx.service();
        let a = try fx.add(.one, title: "A", activity: 1)
        let plan = try s.planCopy(rootId: a.local, from: .one, to: .two)
        let clash = fx.folderURL(.two).appendingPathComponent("\(plan.sessions[0].newId).json")
        try Data("{}".utf8).write(to: clash)
        let before = try fx.snapshot()
        XCTAssertThrowsError(try s.copy(plan)) {
            XCTAssertEqual($0 as? CopyError, .targetExists("\(plan.sessions[0].newId).json"))
        }
        XCTAssertEqual(try fx.snapshot(), before)
    }

    func testSameAccountAndMissingTranscript() throws {
        let s = fx.service();
        let a = try fx.add(.one, title: "A", activity: 1)
        XCTAssertThrowsError(try s.planCopy(rootId: a.local, from: .one, to: .one)) {
            XCTAssertEqual($0 as? CopyError, .sameAccount)
        }
        try fx.fm.removeItem(at: fx.locations.projectsRoot.appendingPathComponent("-Users-x-proj/\(a.cli).jsonl"))
        XCTAssertThrowsError(try s.planCopy(rootId: a.local, from: .one, to: .two)) {
            XCTAssertEqual($0 as? CopyError, .transcriptMissing(title: "A"))
        }
    }

    func testClassifyProcesses() {
        let alt = URL(fileURLWithPath: "/Users/x/Library/Application Support/Claude-alt")
        let exe = ClaudeProcesses.mainExecutable
        XCTAssertEqual(ClaudeProcesses.classify(executable: exe, arguments: [exe], altDataDir: alt), .one)
        XCTAssertEqual(ClaudeProcesses.classify(executable: exe, arguments: [exe, "--user-data-dir=/Users/x/Library/Application Support/Claude-alt"], altDataDir: alt), .two)
        XCTAssertNil(ClaudeProcesses.classify(executable: exe, arguments: [exe, "--type=renderer"], altDataDir: alt))
        XCTAssertNil(ClaudeProcesses.classify(executable: "/bin/ls", arguments: ["ls"], altDataDir: alt))
    }

    func testCachedIndexAnswersWithoutDisk() throws {
        let s = fx.service();
        for i in 1...30 { try fx.add(.one, title: i % 2 == 0 ? "Even \(i)" : "Odd \(i)", activity: Double(i)) }
        XCTAssertEqual(try s.listRootSessions(account: .one, query: "", page: 1, perPage: 10).total, 30)
        // Remove every record from disk; the cache still answers.
        for f in try fx.fm.contentsOfDirectory(at: fx.folderURL(.one), includingPropertiesForKeys: nil) {
            try fx.fm.removeItem(at: f)
        }
        let all = try s.listRootSessions(account: .one, query: "", page: 2, perPage: 10)
        XCTAssertEqual(all.total, 30)
        XCTAssertEqual(all.items.count, 10)
        XCTAssertEqual(try s.listRootSessions(account: .one, query: "even", page: 1, perPage: 50).total, 15)
        // Refresh sees the empty folder, then a new record.
        try s.refresh(account: .one)
        XCTAssertEqual(try s.listRootSessions(account: .one, query: "", page: 1, perPage: 10).total, 0)
        try fx.add(.one, title: "Fresh", activity: 99)
        XCTAssertEqual(try s.listRootSessions(account: .one, query: "", page: 1, perPage: 10).total, 0)
        try s.refresh(account: .one)
        XCTAssertEqual(try s.listRootSessions(account: .one, query: "", page: 1, perPage: 10).items.map(\.title), ["Fresh"])
    }

    func testCopyRefreshesTargetCache() throws {
        let s = fx.service();
        let a = try fx.add(.one, title: "A", activity: 1)
        XCTAssertEqual(try s.listRootSessions(account: .two, query: "", page: 1, perPage: 10).total, 0)
        _ = try s.copy(try s.planCopy(rootId: a.local, from: .one, to: .two))
        XCTAssertEqual(try s.listRootSessions(account: .two, query: "", page: 1, perPage: 10).total, 1)
    }
}
