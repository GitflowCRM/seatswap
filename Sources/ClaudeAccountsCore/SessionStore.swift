import Foundation

/// A session record, kept as generic JSON so unknown fields survive.
/// Only the fields the list needs. The full record is read at copy time.
struct SessionRecord {
    let id: String
    let url: URL
    let title: String
    let cwd: String
    let isArchived: Bool
    let cliSessionId: String?
    let parentId: String?
    let lastActivity: Date?
}

public struct SessionItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let cwd: String
    public let lastActivityAt: Date?
    public let isArchived: Bool
    public let subSessionCount: Int
}

public struct SessionPage: Sendable {
    public let total: Int
    public let items: [SessionItem]
    public let page: Int
    public let perPage: Int
}

public struct SessionNode: Identifiable, Sendable {
    public let item: SessionItem
    public let children: [SessionNode]
    public var id: String { item.id }
}

struct SessionIndex {
    var records: [String: SessionRecord]
    var children: [String: [String]]

    init(records list: [SessionRecord]) {
        let recs = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        records = recs
        var kids: [String: [String]] = [:]
        for r in list {
            if let p = r.parentId, recs[p] != nil, p != r.id { kids[p, default: []].append(r.id) }
        }
        for key in kids.keys {
            kids[key]?.sort {
                let a = recs[$0]?.lastActivity ?? .distantPast
                let b = recs[$1]?.lastActivity ?? .distantPast
                return a == b ? $0 < $1 : a > b
            }
        }
        children = kids
    }

    var rootIds: [String] {
        records.values.filter { r in
            guard let p = r.parentId else { return true }
            return records[p] == nil || p == r.id
        }.map(\.id)
    }

    /// Every descendant, parents before children.
    func descendants(of id: String) -> [String] {
        var out: [String] = []
        var seen: Set<String> = [id]
        var queue = children[id] ?? []
        while !queue.isEmpty {
            let next = queue.removeFirst()
            if !seen.insert(next).inserted { continue }
            out.append(next)
            queue.append(contentsOf: children[next] ?? [])
        }
        return out
    }
}

extension SessionService {
    func loadRecords(in folder: URL) -> [SessionRecord] {
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var out: [SessionRecord] = []
        for f in files where f.lastPathComponent.hasPrefix("local_") && f.pathExtension == "json" {
            guard let data = try? Data(contentsOf: f),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = obj["sessionId"] as? String,
                  id == f.deletingPathExtension().lastPathComponent else { continue }
            let activity = (obj["lastActivityAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
            out.append(SessionRecord(
                id: id, url: f, title: obj["title"] as? String ?? "", cwd: obj["cwd"] as? String ?? "",
                isArchived: obj["isArchived"] as? Bool ?? false, cliSessionId: obj["cliSessionId"] as? String,
                parentId: (obj["spawnedFrom"] as? [String: Any])?["sessionId"] as? String, lastActivity: activity))
        }
        return out
    }

    /// The cached index of the account's folder; built once, then answered from memory.
    func index(for slot: AccountSlot) throws -> (SessionFolder, SessionIndex) {
        cacheLock.lock()
        if let c = cache[slot] {
            cacheLock.unlock()
            return (c.summary, c.index)
        }
        cacheLock.unlock()
        return try buildIndex(for: slot)
    }

    /// Resolves the sign-in again and reads the folder.
    func buildIndex(for slot: AccountSlot) throws -> (SessionFolder, SessionIndex) {
        let url: URL
        do { url = try resolveFolder(for: slot) } catch {
            cacheLock.lock(); cache[slot] = nil; cacheLock.unlock()
            throw error
        }
        let records = loadRecords(in: url)
        let summary = SessionFolder(accountId: url.deletingLastPathComponent().lastPathComponent,
                                    orgId: url.lastPathComponent, url: url, sessionCount: records.count,
                                    latestActivity: records.compactMap { $0.lastActivity }.max())
        let idx = SessionIndex(records: records)
        cacheLock.lock()
        cache[slot] = CachedIndex(summary: summary, index: idx)
        cacheLock.unlock()
        return (summary, idx)
    }

    /// Re-reads the sign-in and the account's folder, and replaces its cache.
    @discardableResult
    public func refresh(account slot: AccountSlot) throws -> SessionFolder {
        try buildIndex(for: slot).0
    }

    /// The account's folder with its session count and latest activity, from the cache.
    public func summary(for slot: AccountSlot) throws -> SessionFolder {
        try index(for: slot).0
    }

    func item(_ r: SessionRecord, in idx: SessionIndex) -> SessionItem {
        SessionItem(id: r.id, title: r.title, cwd: r.cwd, lastActivityAt: r.lastActivity,
                    isArchived: r.isArchived, subSessionCount: idx.descendants(of: r.id).count)
    }

    /// Root sessions of the account's chosen folder, newest first. `page` starts at 1.
    public func listRootSessions(account: AccountSlot, query: String, page: Int, perPage: Int) throws -> SessionPage {
        let (_, idx) = try index(for: account)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var roots = idx.rootIds.compactMap { idx.records[$0] }
        if !q.isEmpty {
            roots = roots.filter {
                $0.title.range(of: q, options: .caseInsensitive) != nil
                    || $0.cwd.range(of: q, options: .caseInsensitive) != nil
            }
        }
        roots.sort {
            let a = $0.lastActivity ?? .distantPast, b = $1.lastActivity ?? .distantPast
            return a == b ? $0.id < $1.id : a > b
        }
        let per = max(1, perPage)
        let start = max(0, (max(1, page) - 1) * per)
        let slice = start < roots.count ? Array(roots[start..<min(roots.count, start + per)]) : []
        return SessionPage(total: roots.count, items: slice.map { item($0, in: idx) }, page: max(1, page), perPage: per)
    }

    /// The tree below a session (the session itself is not included).
    public func subSessions(of rootId: String, account: AccountSlot) throws -> [SessionNode] {
        let (_, idx) = try index(for: account)
        guard idx.records[rootId] != nil else { throw CopyError.sessionNotFound(rootId) }
        func build(_ id: String, _ seen: inout Set<String>) -> [SessionNode] {
            (idx.children[id] ?? []).compactMap { cid in
                guard let r = idx.records[cid], seen.insert(cid).inserted else { return nil }
                return SessionNode(item: item(r, in: idx), children: build(cid, &seen))
            }
        }
        var seen: Set<String> = [rootId]
        return build(rootId, &seen)
    }
}
