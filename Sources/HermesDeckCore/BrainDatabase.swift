import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class BrainDatabase: @unchecked Sendable {
    public let dbPath: String
    private let lock = NSLock()
    private var schemaVerified = false

    public init(dbPath: String) {
        self.dbPath = dbPath
    }

    public static var defaultPath: String {
        #if os(macOS)
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".hermes/brain/brain.db").path
        #else
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent("brain.db").path
        #endif
    }

    private func openConnection() -> OpaquePointer? {
        let dir = URL(fileURLWithPath: dbPath).deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(dbPath, &db, flags, nil) == SQLITE_OK, let conn = db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        sqlite3_busy_timeout(conn, 3000)
        if !schemaVerified {
            ensureSchema(on: conn)
            schemaVerified = true
        }
        return conn
    }

    public func ensureSchema() {
        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return }
        ensureSchema(on: conn)
        sqlite3_close(conn)
    }

    private func ensureSchema(on conn: OpaquePointer) {
        let statements = [
            "PRAGMA journal_mode=WAL;",
            "PRAGMA busy_timeout=3000;",
            """
            CREATE TABLE IF NOT EXISTS memories (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                kind TEXT NOT NULL DEFAULT 'fact',
                subject TEXT NOT NULL DEFAULT '',
                content TEXT NOT NULL,
                tags TEXT NOT NULL DEFAULT '',
                importance INTEGER NOT NULL DEFAULT 5,
                source_session TEXT NOT NULL DEFAULT '',
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                last_accessed_at REAL NOT NULL,
                access_count INTEGER NOT NULL DEFAULT 0,
                superseded_by INTEGER DEFAULT NULL,
                embedding BLOB NOT NULL
            );
            """,
            """
            CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts USING fts5(
                subject, content, tags, content='memories', content_rowid='id'
            );
            """,
            """
            CREATE TRIGGER IF NOT EXISTS memories_ai AFTER INSERT ON memories BEGIN
                INSERT INTO memories_fts(rowid, subject, content, tags)
                VALUES (new.id, new.subject, new.content, new.tags);
            END;
            """,
            """
            CREATE TRIGGER IF NOT EXISTS memories_ad AFTER DELETE ON memories BEGIN
                INSERT INTO memories_fts(memories_fts, rowid, subject, content, tags)
                VALUES ('delete', old.id, old.subject, old.content, old.tags);
            END;
            """,
            """
            CREATE TRIGGER IF NOT EXISTS memories_au AFTER UPDATE ON memories BEGIN
                INSERT INTO memories_fts(memories_fts, rowid, subject, content, tags)
                VALUES ('delete', old.id, old.subject, old.content, old.tags);
                INSERT INTO memories_fts(rowid, subject, content, tags)
                VALUES (new.id, new.subject, new.content, new.tags);
            END;
            """,
            """
            CREATE TABLE IF NOT EXISTS consolidation_state (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS edges (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                src TEXT NOT NULL,
                rel TEXT NOT NULL,
                dst TEXT NOT NULL,
                created_at REAL NOT NULL,
                UNIQUE(src, rel, dst)
            );
            """,
        ]
        for sql in statements {
            sqlite3_exec(conn, sql, nil, nil, nil)
        }
    }

    private func columnString(_ stmt: OpaquePointer, index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }

    private func readMemoryRow(_ stmt: OpaquePointer) -> MemoryItem {
        MemoryItem(
            id: Int(sqlite3_column_int64(stmt, 0)),
            kind: columnString(stmt, index: 1),
            subject: columnString(stmt, index: 2),
            content: columnString(stmt, index: 3),
            importance: Int(sqlite3_column_int(stmt, 4)),
            source: columnString(stmt, index: 5),
            tags: columnString(stmt, index: 6),
            updatedAt: sqlite3_column_double(stmt, 7)
        )
    }

    public func stats() -> BrainStats {
        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return .empty }
        defer { sqlite3_close(conn) }

        var active = 0
        var archived = 0
        var edges = 0
        var byKind: [String: Int] = [:]

        func scalarInt(_ sql: String) -> Int {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK,
                  let s = stmt, sqlite3_step(s) == SQLITE_ROW else {
                return 0
            }
            return Int(sqlite3_column_int64(s, 0))
        }

        active = scalarInt("SELECT COUNT(*) FROM memories WHERE superseded_by IS NULL;")
        archived = scalarInt("SELECT COUNT(*) FROM memories WHERE superseded_by IS NOT NULL;")
        edges = scalarInt("SELECT COUNT(*) FROM edges;")

        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(conn, "SELECT kind, COUNT(*) FROM memories WHERE superseded_by IS NULL GROUP BY kind;", -1, &stmt, nil) == SQLITE_OK,
           let s = stmt {
            while sqlite3_step(s) == SQLITE_ROW {
                let kind = columnString(s, index: 0)
                let count = Int(sqlite3_column_int64(s, 1))
                byKind[kind] = count
            }
        }
        sqlite3_finalize(stmt)

        return BrainStats(active: active, archived: archived, edges: edges, byKind: byKind)
    }

    public func listMemories(kind: String? = nil, limit: Int = 500) -> [MemoryItem] {
        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return [] }
        defer { sqlite3_close(conn) }

        let filterKind = kind?.trimmingCharacters(in: .whitespacesAndNewlines)
        let useKind = (filterKind != nil && !filterKind!.isEmpty && filterKind != "all")

        let sql: String
        if useKind {
            sql = """
            SELECT id, kind, subject, content, importance, source_session, tags, updated_at
            FROM memories
            WHERE superseded_by IS NULL AND kind = ?
            ORDER BY updated_at DESC, id DESC
            LIMIT ?;
            """
        } else {
            sql = """
            SELECT id, kind, subject, content, importance, source_session, tags, updated_at
            FROM memories
            WHERE superseded_by IS NULL
            ORDER BY updated_at DESC, id DESC
            LIMIT ?;
            """
        }

        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            return []
        }

        if useKind, let fk = filterKind {
            sqlite3_bind_text(s, 1, fk, -1, sqliteTransient)
            sqlite3_bind_int(s, 2, Int32(max(1, limit)))
        } else {
            sqlite3_bind_int(s, 1, Int32(max(1, limit)))
        }

        var items: [MemoryItem] = []
        while sqlite3_step(s) == SQLITE_ROW {
            items.append(readMemoryRow(s))
        }
        return items
    }

    private func sanitizeFTSQuery(_ query: String) -> String {
        let tokens = query
            .split { $0.isWhitespace || $0.isNewline }
            .map { raw -> String in
                let escaped = raw.replacingOccurrences(of: "\"", with: "\"\"")
                return "\"\(escaped)\""
            }
            .filter { $0 != "\"\"" }
        return tokens.joined(separator: " ")
    }

    public func search(query: String, kind: String? = nil, limit: Int = 40, recordAccess: Bool = false) -> [MemoryItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return listMemories(kind: kind, limit: limit) }

        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return [] }
        defer { sqlite3_close(conn) }

        let filterKind = kind?.trimmingCharacters(in: .whitespacesAndNewlines)
        let useKind = (filterKind != nil && !filterKind!.isEmpty && filterKind != "all")

        func touchAccess(_ items: [MemoryItem]) {
            guard recordAccess, !items.isEmpty else { return }
            let now = Date().timeIntervalSince1970
            let placeholders = items.map { _ in "?" }.joined(separator: ",")
            let sql = "UPDATE memories SET access_count = access_count + 1, last_accessed_at = ? WHERE id IN (\(placeholders));"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return }
            sqlite3_bind_double(s, 1, now)
            for (offset, item) in items.enumerated() {
                sqlite3_bind_int64(s, Int32(offset + 2), Int64(item.id))
            }
            sqlite3_step(s)
        }

        // 1. Try FTS5 BM25 match
        let ftsQuery = sanitizeFTSQuery(trimmed)
        if !ftsQuery.isEmpty {
            let ftsSQL: String
            if useKind {
                ftsSQL = """
                SELECT m.id, m.kind, m.subject, m.content, m.importance, m.source_session, m.tags, m.updated_at
                FROM memories m
                JOIN memories_fts ON m.id = memories_fts.rowid
                WHERE m.superseded_by IS NULL AND m.kind = ? AND memories_fts MATCH ?
                ORDER BY bm25(memories_fts)
                LIMIT ?;
                """
            } else {
                ftsSQL = """
                SELECT m.id, m.kind, m.subject, m.content, m.importance, m.source_session, m.tags, m.updated_at
                FROM memories m
                JOIN memories_fts ON m.id = memories_fts.rowid
                WHERE m.superseded_by IS NULL AND memories_fts MATCH ?
                ORDER BY bm25(memories_fts)
                LIMIT ?;
                """
            }

            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(conn, ftsSQL, -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                var idx: Int32 = 1
                if useKind, let fk = filterKind {
                    sqlite3_bind_text(s, idx, fk, -1, sqliteTransient)
                    idx += 1
                }
                sqlite3_bind_text(s, idx, ftsQuery, -1, sqliteTransient)
                idx += 1
                sqlite3_bind_int(s, idx, Int32(max(1, limit)))

                var results: [MemoryItem] = []
                while sqlite3_step(s) == SQLITE_ROW {
                    results.append(readMemoryRow(s))
                }
                sqlite3_finalize(s)
                if !results.isEmpty {
                    touchAccess(results)
                    return results
                }
            } else {
                sqlite3_finalize(stmt)
            }
        }

        // 2. Fallback LIKE search (handles substrings & punctuation)
        let likePattern = "%\(trimmed)%"
        let likeSQL: String
        if useKind {
            likeSQL = """
            SELECT id, kind, subject, content, importance, source_session, tags, updated_at
            FROM memories
            WHERE superseded_by IS NULL AND kind = ?
              AND (subject LIKE ? OR content LIKE ? OR tags LIKE ?)
            ORDER BY importance DESC, updated_at DESC
            LIMIT ?;
            """
        } else {
            likeSQL = """
            SELECT id, kind, subject, content, importance, source_session, tags, updated_at
            FROM memories
            WHERE superseded_by IS NULL
              AND (subject LIKE ? OR content LIKE ? OR tags LIKE ?)
            ORDER BY importance DESC, updated_at DESC
            LIMIT ?;
            """
        }

        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, likeSQL, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            return []
        }

        var idx: Int32 = 1
        if useKind, let fk = filterKind {
            sqlite3_bind_text(s, idx, fk, -1, sqliteTransient)
            idx += 1
        }
        sqlite3_bind_text(s, idx, likePattern, -1, sqliteTransient); idx += 1
        sqlite3_bind_text(s, idx, likePattern, -1, sqliteTransient); idx += 1
        sqlite3_bind_text(s, idx, likePattern, -1, sqliteTransient); idx += 1
        sqlite3_bind_int(s, idx, Int32(max(1, limit)))

        var items: [MemoryItem] = []
        while sqlite3_step(s) == SQLITE_ROW {
            items.append(readMemoryRow(s))
        }
        touchAccess(items)
        return items
    }

    @discardableResult
    public func remember(
        content: String,
        kind: String = "fact",
        subject: String = "",
        tags: String = "",
        importance: Int = 5,
        source: String = "hermesdeck"
    ) -> Int64? {
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanContent.isEmpty else { return nil }
        let cleanKind = kind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "fact" : kind.trimmingCharacters(in: .whitespacesAndNewlines)
        let clampedImp = min(10, max(1, importance))
        let now = Date().timeIntervalSince1970

        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return nil }
        defer { sqlite3_close(conn) }

        let sql = """
        INSERT INTO memories (kind, subject, content, tags, importance, source_session, created_at, updated_at, last_accessed_at, access_count, superseded_by, embedding)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0, NULL, ?);
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            return nil
        }

        sqlite3_bind_text(s, 1, cleanKind, -1, sqliteTransient)
        sqlite3_bind_text(s, 2, subject.trimmingCharacters(in: .whitespacesAndNewlines), -1, sqliteTransient)
        sqlite3_bind_text(s, 3, cleanContent, -1, sqliteTransient)
        sqlite3_bind_text(s, 4, tags.trimmingCharacters(in: .whitespacesAndNewlines), -1, sqliteTransient)
        sqlite3_bind_int(s, 5, Int32(clampedImp))
        sqlite3_bind_text(s, 6, source, -1, sqliteTransient)
        sqlite3_bind_double(s, 7, now)
        sqlite3_bind_double(s, 8, now)
        sqlite3_bind_double(s, 9, now)
        // Always bind an empty NON-NULL blob safely to satisfy `embedding BLOB NOT NULL`.
        var emptyByte: UInt8 = 0
        sqlite3_bind_blob(s, 10, &emptyByte, 0, sqliteTransient)

        guard sqlite3_step(s) == SQLITE_DONE else { return nil }
        return sqlite3_last_insert_rowid(conn)
    }

    public enum UpsertOutcome: Equatable, Sendable {
        case inserted(Int64)
        case updated(Int64)
        case unchanged(Int64)
        case failed
    }

    /// Deduplicating upsert keyed by `(subject, source_session)` on active rows.
    /// Avoids duplicate entries and archive bloat when syncing recurring context snapshots.
    @discardableResult
    public func upsertContextMemory(
        subject: String,
        kind: String = "fact",
        content: String,
        tags: String = "",
        importance: Int = 5,
        source: String = "iphone_context"
    ) -> UpsertOutcome {
        let cleanSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSubject.isEmpty, !cleanContent.isEmpty else { return .failed }
        let cleanKind = kind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "fact" : kind.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTags = tags.trimmingCharacters(in: .whitespacesAndNewlines)
        let clampedImp = min(10, max(1, importance))
        let now = Date().timeIntervalSince1970

        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return .failed }
        defer { sqlite3_close(conn) }

        // 1. Check latest active row matching (subject, source_session)
        var existingId: Int64?
        var existingContent = ""
        do {
            let findSQL = """
            SELECT id, content FROM memories
            WHERE superseded_by IS NULL AND subject = ? AND source_session = ?
            ORDER BY id DESC LIMIT 1;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            if sqlite3_prepare_v2(conn, findSQL, -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                sqlite3_bind_text(s, 1, cleanSubject, -1, sqliteTransient)
                sqlite3_bind_text(s, 2, source, -1, sqliteTransient)
                if sqlite3_step(s) == SQLITE_ROW {
                    existingId = sqlite3_column_int64(s, 0)
                    existingContent = columnString(s, index: 1)
                }
            }
        }

        // 2. If identical content already stored, just touch updated_at
        if let eid = existingId, existingContent == cleanContent {
            let touchSQL = "UPDATE memories SET updated_at = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            if sqlite3_prepare_v2(conn, touchSQL, -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                sqlite3_bind_double(s, 1, now)
                sqlite3_bind_int64(s, 2, eid)
                sqlite3_step(s)
            }
            return .unchanged(eid)
        }

        // 3. Insert fresh snapshot row
        let insertSQL = """
        INSERT INTO memories (kind, subject, content, tags, importance, source_session, created_at, updated_at, last_accessed_at, access_count, superseded_by, embedding)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0, NULL, ?);
        """
        var newId: Int64?
        do {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(conn, insertSQL, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
                return .failed
            }
            sqlite3_bind_text(s, 1, cleanKind, -1, sqliteTransient)
            sqlite3_bind_text(s, 2, cleanSubject, -1, sqliteTransient)
            sqlite3_bind_text(s, 3, cleanContent, -1, sqliteTransient)
            sqlite3_bind_text(s, 4, cleanTags, -1, sqliteTransient)
            sqlite3_bind_int(s, 5, Int32(clampedImp))
            sqlite3_bind_text(s, 6, source, -1, sqliteTransient)
            sqlite3_bind_double(s, 7, now)
            sqlite3_bind_double(s, 8, now)
            sqlite3_bind_double(s, 9, now)
            var emptyByte: UInt8 = 0
            sqlite3_bind_blob(s, 10, &emptyByte, 0, sqliteTransient)
            guard sqlite3_step(s) == SQLITE_DONE else { return .failed }
            newId = sqlite3_last_insert_rowid(conn)
        }

        guard let insertedId = newId else { return .failed }

        // 4. Supersede any previous active rows with the same (subject, source_session)
        if existingId != nil {
            let supSQL = """
            UPDATE memories SET superseded_by = ?, updated_at = ?
            WHERE superseded_by IS NULL AND subject = ? AND source_session = ? AND id != ?;
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            if sqlite3_prepare_v2(conn, supSQL, -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                sqlite3_bind_int64(s, 1, insertedId)
                sqlite3_bind_double(s, 2, now)
                sqlite3_bind_text(s, 3, cleanSubject, -1, sqliteTransient)
                sqlite3_bind_text(s, 4, source, -1, sqliteTransient)
                sqlite3_bind_int64(s, 5, insertedId)
                sqlite3_step(s)
            }
            return .updated(insertedId)
        }
        return .inserted(insertedId)
    }

    @discardableResult
    public func forget(id: Int) -> Bool {
        let now = Date().timeIntervalSince1970
        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return false }
        defer { sqlite3_close(conn) }

        let sql = "UPDATE memories SET superseded_by = -1, updated_at = ? WHERE id = ? AND superseded_by IS NULL;"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            return false
        }
        sqlite3_bind_double(s, 1, now)
        sqlite3_bind_int64(s, 2, Int64(id))
        guard sqlite3_step(s) == SQLITE_DONE else { return false }
        return sqlite3_changes(conn) > 0
    }

    @discardableResult
    public func link(src: String, rel: String, dst: String) -> Bool {
        let sTrim = src.trimmingCharacters(in: .whitespacesAndNewlines)
        let rTrim = rel.trimmingCharacters(in: .whitespacesAndNewlines)
        let dTrim = dst.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sTrim.isEmpty, !rTrim.isEmpty, !dTrim.isEmpty else { return false }
        let now = Date().timeIntervalSince1970

        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return false }
        defer { sqlite3_close(conn) }

        let sql = "INSERT OR IGNORE INTO edges (src, rel, dst, created_at) VALUES (?, ?, ?, ?);"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            return false
        }
        sqlite3_bind_text(s, 1, sTrim, -1, sqliteTransient)
        sqlite3_bind_text(s, 2, rTrim, -1, sqliteTransient)
        sqlite3_bind_text(s, 3, dTrim, -1, sqliteTransient)
        sqlite3_bind_double(s, 4, now)
        return sqlite3_step(s) == SQLITE_DONE
    }
}
