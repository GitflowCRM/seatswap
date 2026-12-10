import Foundation

public struct PlannedSession: Sendable {
    public let oldId: String
    public let newId: String
    public let oldCli: String
    public let newCli: String
    public let title: String
    public let oldParentId: String?
    public let newParentId: String?
    let sourceRecord: URL
    let transcript: URL
    let newTranscript: URL
    let cliFolder: URL?
    let newCliFolder: URL?
}

public struct CopyPlan: Sendable {
    public let rootId: String
    public let from: Account
    public let to: Account
    public let rootTitle: String
    public let sessions: [PlannedSession]
    let targetFolder: URL
    /// Old to new, local ids first, longest first.
    let mapper: IdMapper
    public let totalBytes: Int64

    public var subSessionCount: Int { sessions.count - 1 }
}

/// One copied session tree, as saved in copies.json.
public struct CopyLogEntry: Codable, Equatable, Sendable {
    public let sourceAccountId: String
    public let sourceSessionId: String
    public let targetAccountId: String
    public let newRootSessionId: String
    public let title: String
    public let copiedAt: Date
}

public struct CopyProgress: Equatable, Sendable {
    public let sessionIndex: Int
    public let sessionCount: Int
    public let bytesDone: Int64
    public let bytesTotal: Int64

    public init(sessionIndex: Int, sessionCount: Int, bytesDone: Int64, bytesTotal: Int64) {
        self.sessionIndex = sessionIndex; self.sessionCount = sessionCount
        self.bytesDone = bytesDone; self.bytesTotal = bytesTotal
    }
}

public struct CopiedSession: Equatable, Sendable {
    public let oldId: String
    public let newId: String
    public let title: String
    public let newParentId: String?
}

extension SessionService {
    static let removedKeys = ["bridgeSessionIds", "pinCopyId", "remoteMcpServersConfig", "connectorKeyHolders",
                              "cliMcpAppServerNames", "interruptedAwaitingPerson", "turnOpenAt", "lastAssistantUuid"]
    static let textExtensions: Set<String> = ["jsonl", "json", "txt", "md"]
    static let runningWindow: TimeInterval = 60

    func newUUID() -> String { UUID().uuidString.lowercased() }

    func findTranscript(cli: String, title: String) throws -> URL {
        var matches: [URL] = []
        for project in subdirectories(locations.projectsRoot) {
            let f = project.appendingPathComponent("\(cli).jsonl")
            if fm.fileExists(atPath: f.path) { matches.append(f) }
        }
        if matches.isEmpty { throw CopyError.transcriptMissing(title: title) }
        if matches.count == 1 { return matches[0] }
        // The same session saved under two folder paths: the newest file is the live one.
        let stamped: [(URL, Int)] = matches.map {
            let m = (try? fm.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date) ?? nil
            return ($0, Int((m ?? .distantPast).timeIntervalSince1970.rounded(.down)))
        }
        let newest = stamped.map(\.1).max()!
        let top = stamped.filter { $0.1 == newest }
        if top.count > 1 { throw CopyError.transcriptAmbiguous(title: title) }
        return top[0].0
    }

    func checkNotRunning(_ s: PlannedSession) throws {
        let attrs = try? fm.attributesOfItem(atPath: s.transcript.path)
        if let m = attrs?[.modificationDate] as? Date, now().timeIntervalSince(m) < Self.runningWindow {
            throw CopyError.stillRunning(title: s.title)
        }
    }

    public func planCopy(rootId: String, from: Account, to: Account) throws -> CopyPlan {
        guard from != to else { throw CopyError.sameAccount }
        _ = try readCopyLog()
        let (_, idx) = try index(for: from)
        let target = try index(for: to).0
        guard let root = idx.records[rootId] else { throw CopyError.sessionNotFound(rootId) }
        let ids = [rootId] + idx.descendants(of: rootId)

        var localMap: [String: String] = [:]
        var cliMap: [String: String] = [:]
        for id in ids {
            guard let r = idx.records[id] else { throw CopyError.sessionNotFound(id) }
            guard let cli = r.cliSessionId, !cli.isEmpty else { throw CopyError.noTranscriptId(title: r.title) }
            localMap[id] = "local_" + newUUID()
            cliMap[cli] = newUUID()
        }

        var planned: [PlannedSession] = []
        for id in ids {
            let r = idx.records[id]!
            let cli = r.cliSessionId!
            let transcript = try findTranscript(cli: cli, title: r.title)
            let dir = transcript.deletingLastPathComponent()
            let cliFolder = dir.appendingPathComponent(cli, isDirectory: true)
            var isDir: ObjCBool = false
            let hasFolder = fm.fileExists(atPath: cliFolder.path, isDirectory: &isDir) && isDir.boolValue
            let newCli = cliMap[cli]!
            let parent = r.parentId.flatMap { localMap[$0] != nil && id != rootId ? $0 : nil }
            planned.append(PlannedSession(
                oldId: id, newId: localMap[id]!, oldCli: cli, newCli: newCli, title: r.title,
                oldParentId: parent, newParentId: parent.flatMap { localMap[$0] },
                sourceRecord: r.url,
                transcript: transcript, newTranscript: dir.appendingPathComponent("\(newCli).jsonl"),
                cliFolder: hasFolder ? cliFolder : nil,
                newCliFolder: hasFolder ? dir.appendingPathComponent(newCli, isDirectory: true) : nil))
        }
        let mapper = IdMapper(pairs: localMap.map { ($0.key, $0.value) } + cliMap.map { ($0.key, $0.value) })
        var total: Int64 = 0
        for p in planned {
            total += fileSize(p.transcript)
            if let f = p.cliFolder { total += folderSize(f) }
        }
        let plan = CopyPlan(rootId: rootId, from: from, to: to, rootTitle: root.title, sessions: planned,
                            targetFolder: target.url, mapper: mapper, totalBytes: total)
        for s in planned { try checkNotRunning(s) }
        for s in planned {
            let f = target.url.appendingPathComponent("\(s.newId).json")
            if fm.fileExists(atPath: f.path) { throw CopyError.targetExists(f.lastPathComponent) }
        }
        return plan
    }

    func fileSize(_ url: URL) -> Int64 {
        Int64((try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)??.int64Value ?? 0)
    }

    func folderSize(_ url: URL) -> Int64 {
        var total: Int64 = 0
        let e = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        while let u = e?.nextObject() as? URL {
            let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if v?.isRegularFile == true { total += Int64(v?.fileSize ?? 0) }
        }
        return total
    }

    func deepReplace(_ value: Any, _ m: IdMapper) -> Any {
        if let s = value as? String { return m.replace(in: s) }
        if let d = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in d { out[m.replace(in: k)] = deepReplace(v, m) }
            return out
        }
        if let a = value as? [Any] { return a.map { deepReplace($0, m) } }
        return value
    }

    /// State of one running copy: bytes done, cancellation and progress reports.
    final class CopyRun {
        let mapper: IdMapper
        let total: Int64
        let count: Int
        let toName: String
        let progress: ((CopyProgress) -> Void)?
        let isCancelled: (() -> Bool)?
        var done: Int64 = 0
        var current = 1
        init(plan: CopyPlan, progress: ((CopyProgress) -> Void)?, isCancelled: (() -> Bool)?) {
            mapper = plan.mapper; total = plan.totalBytes; count = plan.sessions.count
            toName = plan.to.name; self.progress = progress; self.isCancelled = isCancelled
        }
        init(mapper: IdMapper, total: Int64, count: Int, toName: String) {
            self.mapper = mapper; self.total = total; self.count = count; self.toName = toName
            progress = nil; isCancelled = nil
        }
        func check() throws { if isCancelled?() == true { throw CopyError.cancelled(toName) } }
        func tick(_ n: Int64) {
            done += n
            progress?(CopyProgress(sessionIndex: current, sessionCount: count, bytesDone: min(done, total), bytesTotal: total))
        }
    }

    static let chunkSize = 4 << 20
    static let overlap = 35

    /// Streams a file through the id mapper in chunks; an id is never split across two chunks.
    func streamReplace(from: URL, to: URL, run: CopyRun) throws {
        let input = try FileHandle(forReadingFrom: from)
        defer { try? input.close() }
        guard fm.createFile(atPath: to.path, contents: nil) else { throw CopyError.unreadable(to.lastPathComponent) }
        let output = try FileHandle(forWritingTo: to)
        defer { try? output.close() }
        var carry = Data()
        while true {
            try run.check()
            let chunk = try input.read(upToCount: Self.chunkSize) ?? Data()
            if chunk.isEmpty { break }
            var buf = carry
            buf.append(chunk)
            run.mapper.replace(in: &buf)
            let keep = min(Self.overlap, buf.count)
            try output.write(contentsOf: buf.prefix(buf.count - keep))
            carry = Data(buf.suffix(keep))
            run.tick(Int64(chunk.count))
        }
        try output.write(contentsOf: carry)
    }

    func copyFolder(from: URL, to: URL, run: CopyRun) throws {
        try fm.createDirectory(at: to, withIntermediateDirectories: true)
        let entries = try fm.contentsOfDirectory(at: from, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [])
        for e in entries {
            try run.check()
            let dest = to.appendingPathComponent(e.lastPathComponent)
            let values = try e.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                try fm.copyItem(at: e, to: dest)
            } else if values.isDirectory == true {
                try copyFolder(from: e, to: dest, run: run)
            } else if Self.textExtensions.contains(e.pathExtension.lowercased()) {
                try streamReplace(from: e, to: dest, run: run)
            } else {
                try fm.copyItem(at: e, to: dest)
                run.tick(fileSize(e))
            }
        }
    }

    // MARK: Copy history

    static func logCoders() -> (JSONEncoder, JSONDecoder) {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return (e, d)
    }

    /// A missing file is an empty log; an unreadable one is an error.
    func readCopyLog() throws -> [CopyLogEntry] {
        let file = locations.copiesFile
        guard fm.fileExists(atPath: file.path) else { return [] }
        guard let data = try? Data(contentsOf: file),
              let list = try? Self.logCoders().1.decode([CopyLogEntry].self, from: data) else {
            throw CopyError.copyHistoryUnreadable(file.path)
        }
        return list
    }

    func appendCopyLog(_ entry: CopyLogEntry) throws {
        logLock.lock(); defer { logLock.unlock() }
        var list = try readCopyLog()
        list.append(entry)
        try fm.createDirectory(at: locations.accountsFolder, withIntermediateDirectories: true)
        try Self.logCoders().0.encode(list).write(to: locations.copiesFile, options: .atomic)
    }

    /// For each source root already copied from `from` to `to`, the latest copy whose new record still exists in the target.
    public func earlierCopies(from: Account, to: Account) throws -> [String: CopyLogEntry] {
        let entries = try readCopyLog().filter { $0.sourceAccountId == from.id && $0.targetAccountId == to.id }
        if entries.isEmpty { return [:] }
        let folder = try resolveFolder(for: to)
        var out: [String: CopyLogEntry] = [:]
        for e in entries.sorted(by: { $0.copiedAt < $1.copiedAt })
        where fm.fileExists(atPath: folder.appendingPathComponent("\(e.newRootSessionId).json").path) {
            out[e.sourceSessionId] = e
        }
        return out
    }

    public func copy(_ plan: CopyPlan, progress: ((CopyProgress) -> Void)? = nil,
                     isCancelled: (() -> Bool)? = nil) throws -> [CopiedSession] {
        _ = try readCopyLog()
        let run = CopyRun(plan: plan, progress: progress, isCancelled: isCancelled)
        for s in plan.sessions {
            try checkNotRunning(s)
            let f = plan.targetFolder.appendingPathComponent("\(s.newId).json")
            if fm.fileExists(atPath: f.path) { throw CopyError.targetExists(f.lastPathComponent) }
        }
        var created: [URL] = []
        do {
            for (i, s) in plan.sessions.enumerated() {
                run.current = i + 1
                try run.check()
                created.append(s.newTranscript)
                try streamReplace(from: s.transcript, to: s.newTranscript, run: run)
                if let src = s.cliFolder, let dst = s.newCliFolder {
                    created.append(dst)
                    try copyFolder(from: src, to: dst, run: run)
                }
            }
            run.current = plan.sessions.count
            for s in plan.sessions {
                try run.check()
                let data = try Data(contentsOf: s.sourceRecord)
                guard var json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw CopyError.unreadable(s.sourceRecord.lastPathComponent)
                }
                let oldJson = json
                json = deepReplace(json, plan.mapper) as! [String: Any]
                for k in Self.removedKeys { json.removeValue(forKey: k) }
                json["sessionId"] = s.newId
                json["cliSessionId"] = s.newCli
                if let la = oldJson["lastAssistantCliSessionId"] as? String, la == s.oldCli {
                    json["lastAssistantCliSessionId"] = s.newCli
                }
                let out = try JSONSerialization.data(withJSONObject: json, options: [.withoutEscapingSlashes])
                let final = plan.targetFolder.appendingPathComponent("\(s.newId).json")
                let tmp = plan.targetFolder.appendingPathComponent(".\(s.newId).json.tmp")
                try out.write(to: tmp)
                created.append(tmp)
                if fm.fileExists(atPath: final.path) { throw CopyError.targetExists(final.lastPathComponent) }
                try fm.moveItem(at: tmp, to: final)
                created.removeAll { $0 == tmp }
                created.append(final)
            }
        } catch {
            for u in created.reversed() { try? fm.removeItem(at: u) }
            throw error
        }
        try appendCopyLog(CopyLogEntry(sourceAccountId: plan.from.id, sourceSessionId: plan.rootId, targetAccountId: plan.to.id,
                                       newRootSessionId: plan.sessions[0].newId, title: plan.rootTitle, copiedAt: now()))
        _ = try? refresh(account: plan.to)
        return plan.sessions.map {
            CopiedSession(oldId: $0.oldId, newId: $0.newId, title: $0.title, newParentId: $0.newParentId)
        }
    }
}
