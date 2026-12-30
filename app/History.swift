import AppKit
import Foundation
import SQLite3

final class SearchIndex {
    var db: OpaquePointer?
    init(_ location: URL) {
        if sqlite3_open(location.path, &db) != SQLITE_OK { return }
        sqlite3_busy_timeout(db, 1500)
        sqlite3_exec(
            db, "CREATE VIRTUAL TABLE IF NOT EXISTS passages USING fts5(key UNINDEXED, rev UNINDEXED, body, tokenize='unicode61 remove_diacritics 0')", nil,
            nil, nil)
    }
    deinit { sqlite3_close(db) }
    @discardableResult func sql(_ query: String, _ values: [String] = []) -> [[String]] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &st, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(st) }
        for (i, v) in values.enumerated() {
            _ = v.withCString { sqlite3_bind_text(st, Int32(i + 1), $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        }
        var rows = [[String]]()
        while sqlite3_step(st) == SQLITE_ROW { rows.append((0..<sqlite3_column_count(st)).map { String(cString: sqlite3_column_text(st, $0)) }) }
        return rows
    }
    func sync(_ rows: [Entry]) {
        sql("BEGIN IMMEDIATE")
        let revisions = Dictionary(uniqueKeysWithValues: sql("SELECT key,max(rev) FROM passages GROUP BY key").map { ($0[0], $0[1]) })
        let ids = Set(rows.map { $0.id })
        for key in revisions.keys where !ids.contains(key) { sql("DELETE FROM passages WHERE key=?", [key]) }
        for r in rows where revisions[r.id] != r.updated {
            sql("DELETE FROM passages WHERE key=?", [r.id])
            for task in ["original", "english"] {
                for segment in (try? r.segments(task)) ?? [] {
                    sql("INSERT INTO passages VALUES(?,?,?)", [r.id, r.updated, task + " [" + timestamp(segment.startMs) + "] " + segment.text])
                }
            }
        }
        sql("COMMIT")
    }
    func find(_ phrase: String) -> [[String]] {
        let q = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let args = ["\"" + q.replacingOccurrences(of: "\"", with: "\"\"") + "\""]
        let result = sql("SELECT key,body FROM passages WHERE passages MATCH ? ORDER BY rank", args)
        return result.isEmpty ? sql("SELECT key,body FROM passages WHERE instr(lower(body),lower(?))>0", [q]) : result
    }
}
extension Studio {
    var matches: [Entry] {
        if search.isEmpty { return history }
        let ids = Set(index.find(search).map { $0[0] })
        return history.filter { ids.contains($0.id) || $0.aliases.joined(separator: " ").localizedCaseInsensitiveContains(search) }
    }
    func context(_ mode: String) -> ([String], String) {
        if mode.hasSuffix("history") {
            let names = Dictionary(uniqueKeysWithValues: history.map { ($0.id, $0.name) })
            return (index.find(search).prefix(40).map { (names[$0[0]] ?? "") + " " + $0[1] }, "history")
        }
        guard let r = current else { return ([], "none") }
        let segments = (try? r.segments("original")) ?? (try? r.segments("english")) ?? []
        let lines = segments.map { "[" + timestamp($0.startMs) + "] " + $0.text }
        if mode.hasPrefix("Suggest") {
            let flagged = segments.filter { !($0.flags ?? []).isEmpty }
            if !flagged.isEmpty { return (flagged.map { "[" + timestamp($0.startMs) + "] " + $0.text }, r.id) }
        }
        if mode == "Full English translation" && r.outputs["original"] == nil { return ([], "none") }
        return (lines, r.id)
    }
    func removeResult(_ row: Entry) {
        guard !busy else { return }
        let prompt = NSAlert()
        prompt.messageText = "Move this result to Trash?"
        prompt.informativeText = row.name + "\nOnly this processing result and its cached analysis will move to Trash. Audio stays in place."
        prompt.addButton(withTitle: "Move Result to Trash")
        prompt.addButton(withTitle: "Cancel")
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        do {
            try Engine(defaults, Stop(), progress: { _ in }).withLock {
                let dir = row.dir.resolvingSymlinksInPath()
                guard dir.deletingLastPathComponent().deletingLastPathComponent().path == defaults.records.resolvingSymlinksInPath().path,
                    dir.lastPathComponent.hasPrefix(row.model + "-"), (readJSON(row.metadata) as Entry?)?.id == row.id,
                    !row.source.hasPrefix(dir.path + "/"), !row.id.contains("/"), row.id.hasPrefix(row.sha256 + "-")
                else { throw Failure("Unsafe archive path.") }
                let cache = defaults.support.appendingPathComponent("Analysis/" + row.id)
                if exists(cache) { try fm.trashItem(at: cache, resultingItemURL: nil) }
                try fm.trashItem(at: dir, resultingItemURL: nil)
                let rest = indexEntries(defaults).filter { $0.id != row.id }
                try saveJSON(rest, defaults.index)
                try saveJSON(Array(rest.prefix(1)), defaults.latest)
            }
            queue.removeAll { $0.entry?.id == row.id }
            reload()
            if current?.id == row.id { current = history.first }
        } catch { alert = error.localizedDescription }
    }
}
