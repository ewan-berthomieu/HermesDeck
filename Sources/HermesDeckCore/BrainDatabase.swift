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
            """
            CREATE TABLE IF NOT EXISTS agent_notifications (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                title TEXT NOT NULL,
                subtitle TEXT NOT NULL DEFAULT '',
                message TEXT NOT NULL,
                category TEXT NOT NULL DEFAULT 'general',
                source TEXT NOT NULL DEFAULT 'mac-notify',
                session_id TEXT DEFAULT NULL,
                run_id TEXT DEFAULT NULL,
                status TEXT NOT NULL DEFAULT 'unread',
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );
            """,
            """
            CREATE INDEX IF NOT EXISTS idx_agent_notifications_status_created
            ON agent_notifications(status, created_at DESC);
            """,
            """
            CREATE TABLE IF NOT EXISTS sentinel_rules (
                tool_pattern TEXT PRIMARY KEY,
                access_level TEXT NOT NULL DEFAULT 'read',
                policy TEXT NOT NULL DEFAULT 'auto',
                note TEXT NOT NULL DEFAULT '',
                updated_at REAL NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS sentinel_audit (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                tool TEXT NOT NULL,
                access_level TEXT NOT NULL DEFAULT 'read',
                decision TEXT NOT NULL DEFAULT 'allowed',
                summary TEXT NOT NULL DEFAULT '',
                secret_name TEXT DEFAULT NULL,
                source TEXT NOT NULL DEFAULT 'companion',
                created_at REAL NOT NULL
            );
            """,
        ]
        for sql in statements {
            sqlite3_exec(conn, sql, nil, nil, nil)
        }
        seedDefaultSentinelRulesUnlocked(on: conn)
    }

    private func seedDefaultSentinelRulesUnlocked(on conn: OpaquePointer) {
        var count: Int64 = 0
        var cStmt: OpaquePointer?
        if sqlite3_prepare_v2(conn, "SELECT COUNT(*) FROM sentinel_rules;", -1, &cStmt, nil) == SQLITE_OK, let s = cStmt {
            if sqlite3_step(s) == SQLITE_ROW {
                count = sqlite3_column_int64(s, 0)
            }
            sqlite3_finalize(s)
        }
        guard count == 0 else { return }

        let defaults: [(String, String, String, String)] = [
            ("iphone_*_list", "read", "auto", "Lecture locale calendrier/rappels"),
            ("iphone_location*", "read", "auto", "Position GPS actuelle"),
            ("iphone_contacts*", "read", "auto", "Recherche contacts"),
            ("iphone_clipboard_read", "read", "auto", "Lecture presse-papiers"),
            ("iphone_reminders_create", "write", "auto", "Création rappel iPhone"),
            ("iphone_calendar_create", "write", "ask", "Création événement calendrier"),
            ("iphone_shortcut_run", "external", "ask", "Exécution raccourci Apple"),
            ("send_message", "external", "ask", "Envoi de message externe"),
            ("mail_send", "external", "ask", "Envoi d'e-mail"),
            ("infra_reboot*", "external", "deny", "Redémarrage critique bloqué"),
            ("payment_*", "external", "deny", "Paiements automatiques bloqués"),
        ]
        let now = Date().timeIntervalSince1970
        let sql = "INSERT OR IGNORE INTO sentinel_rules (tool_pattern, access_level, policy, note, updated_at) VALUES (?, ?, ?, ?, ?);"
        for (pattern, level, policy, note) in defaults {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                sqlite3_bind_text(s, 1, pattern, -1, sqliteTransient)
                sqlite3_bind_text(s, 2, level, -1, sqliteTransient)
                sqlite3_bind_text(s, 3, policy, -1, sqliteTransient)
                sqlite3_bind_text(s, 4, note, -1, sqliteTransient)
                sqlite3_bind_double(s, 5, now)
                sqlite3_step(s)
                sqlite3_finalize(s)
            }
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

    // MARK: - Proactive Agent Notifications Inbox

    private func decodeNotificationRow(_ stmt: OpaquePointer) -> AgentNotificationDTO {
        let id = Int(sqlite3_column_int64(stmt, 0))
        let title = columnString(stmt, index: 1)
        let subtitle = columnString(stmt, index: 2)
        let message = columnString(stmt, index: 3)
        let category = columnString(stmt, index: 4)
        let source = columnString(stmt, index: 5)
        let sessionIdRaw = sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil : columnString(stmt, index: 6)
        let runIdRaw = sqlite3_column_type(stmt, 7) == SQLITE_NULL ? nil : columnString(stmt, index: 7)
        let status = columnString(stmt, index: 8)
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9))
        let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10))
        return AgentNotificationDTO(
            id: id,
            title: title,
            subtitle: subtitle,
            message: message,
            category: category,
            source: source,
            sessionId: (sessionIdRaw?.isEmpty == false) ? sessionIdRaw : nil,
            runId: (runIdRaw?.isEmpty == false) ? runIdRaw : nil,
            status: status,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    public func createNotification(
        title: String,
        subtitle: String = "",
        message: String,
        category: String? = nil,
        source: String = "mac-notify",
        sessionId: String? = nil,
        runId: String? = nil
    ) -> AgentNotificationDTO? {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSub = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMsg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty || !cleanMsg.isEmpty else { return nil }
        let finalTitle = cleanTitle.isEmpty ? "Hermes" : cleanTitle
        let finalMsg = cleanMsg.isEmpty ? cleanTitle : cleanMsg
        let catTrim = (category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let finalCategory = catTrim.isEmpty
            ? AgentNotificationDTO.inferCategory(title: finalTitle, subtitle: cleanSub, message: finalMsg)
            : catTrim
        let finalSource = source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "mac-notify" : source
        let now = Date().timeIntervalSince1970

        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return nil }
        defer { sqlite3_close(conn) }

        let sql = """
        INSERT INTO agent_notifications
            (title, subtitle, message, category, source, session_id, run_id, status, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, 'unread', ?, ?);
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return nil }
        sqlite3_bind_text(s, 1, finalTitle, -1, sqliteTransient)
        sqlite3_bind_text(s, 2, cleanSub, -1, sqliteTransient)
        sqlite3_bind_text(s, 3, finalMsg, -1, sqliteTransient)
        sqlite3_bind_text(s, 4, finalCategory, -1, sqliteTransient)
        sqlite3_bind_text(s, 5, finalSource, -1, sqliteTransient)
        if let sid = sessionId, !sid.isEmpty {
            sqlite3_bind_text(s, 6, sid, -1, sqliteTransient)
        } else {
            sqlite3_bind_null(s, 6)
        }
        if let rid = runId, !rid.isEmpty {
            sqlite3_bind_text(s, 7, rid, -1, sqliteTransient)
        } else {
            sqlite3_bind_null(s, 7)
        }
        sqlite3_bind_double(s, 8, now)
        sqlite3_bind_double(s, 9, now)
        guard sqlite3_step(s) == SQLITE_DONE else { return nil }
        let newId = Int(sqlite3_last_insert_rowid(conn))
        let nowDate = Date(timeIntervalSince1970: now)
        return AgentNotificationDTO(
            id: newId,
            title: finalTitle,
            subtitle: cleanSub,
            message: finalMsg,
            category: finalCategory,
            source: finalSource,
            sessionId: (sessionId?.isEmpty == false) ? sessionId : nil,
            runId: (runId?.isEmpty == false) ? runId : nil,
            status: "unread",
            createdAt: nowDate,
            updatedAt: nowDate
        )
    }

    public func listNotifications(includeArchived: Bool = false, limit: Int = 60, afterId: Int? = nil) -> [AgentNotificationDTO] {
        let clampedLimit = max(1, min(limit, 200))
        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return [] }
        defer { sqlite3_close(conn) }

        var clauses: [String] = []
        if !includeArchived {
            clauses.append("status != 'archived'")
        }
        if afterId != nil {
            clauses.append("id > ?")
        }
        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let sql = """
        SELECT id, title, subtitle, message, category, source, session_id, run_id, status, created_at, updated_at
        FROM agent_notifications
        \(whereSQL)
        ORDER BY id DESC
        LIMIT ?;
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return [] }
        var bindIdx: Int32 = 1
        if let afterId {
            sqlite3_bind_int64(s, bindIdx, Int64(afterId))
            bindIdx += 1
        }
        sqlite3_bind_int64(s, bindIdx, Int64(clampedLimit))

        var rows: [AgentNotificationDTO] = []
        while sqlite3_step(s) == SQLITE_ROW {
            rows.append(decodeNotificationRow(s))
        }
        return rows
    }

    public func notificationById(_ id: Int) -> AgentNotificationDTO? {
        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return nil }
        defer { sqlite3_close(conn) }
        return fetchNotificationUnlocked(conn: conn, id: id)
    }

    private func fetchNotificationUnlocked(conn: OpaquePointer, id: Int) -> AgentNotificationDTO? {
        let sql = """
        SELECT id, title, subtitle, message, category, source, session_id, run_id, status, created_at, updated_at
        FROM agent_notifications
        WHERE id = ?
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return nil }
        sqlite3_bind_int64(s, 1, Int64(id))
        guard sqlite3_step(s) == SQLITE_ROW else { return nil }
        return decodeNotificationRow(s)
    }

    public func updateNotification(id: Int, status: String?, sessionId: String?) -> AgentNotificationDTO? {
        let allowedStatuses: Set<String> = ["unread", "read", "replied", "archived"]
        let now = Date().timeIntervalSince1970
        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return nil }
        defer { sqlite3_close(conn) }

        guard var existing = fetchNotificationUnlocked(conn: conn, id: id) else { return nil }
        let newStatus = (status.flatMap { allowedStatuses.contains($0) ? $0 : nil }) ?? existing.status
        let newSessionId = sessionId ?? existing.sessionId

        let sql = "UPDATE agent_notifications SET status = ?, session_id = ?, updated_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return nil }
        sqlite3_bind_text(s, 1, newStatus, -1, sqliteTransient)
        if let sid = newSessionId, !sid.isEmpty {
            sqlite3_bind_text(s, 2, sid, -1, sqliteTransient)
        } else {
            sqlite3_bind_null(s, 2)
        }
        sqlite3_bind_double(s, 3, now)
        sqlite3_bind_int64(s, 4, Int64(id))
        guard sqlite3_step(s) == SQLITE_DONE else { return nil }
        existing.status = newStatus
        existing.sessionId = (newSessionId?.isEmpty == false) ? newSessionId : nil
        existing.updatedAt = Date(timeIntervalSince1970: now)
        return existing
    }

    @discardableResult
    public func markAllNotificationsRead() -> Int {
        let now = Date().timeIntervalSince1970
        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return 0 }
        defer { sqlite3_close(conn) }

        let sql = "UPDATE agent_notifications SET status = 'read', updated_at = ? WHERE status = 'unread';"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return 0 }
        sqlite3_bind_double(s, 1, now)
        guard sqlite3_step(s) == SQLITE_DONE else { return 0 }
        return Int(sqlite3_changes(conn))
    }

    public func unreadNotificationsCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return 0 }
        defer { sqlite3_close(conn) }

        let sql = "SELECT COUNT(*) FROM agent_notifications WHERE status = 'unread';"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return 0 }
        guard sqlite3_step(s) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(s, 0))
    }

    // MARK: - Transparent Memory Edit / Forget Topic / Export

    @discardableResult
    public func updateMemory(
        id: Int,
        kind: String? = nil,
        subject: String? = nil,
        content: String? = nil,
        tags: String? = nil,
        importance: Int? = nil
    ) -> Bool {
        let now = Date().timeIntervalSince1970
        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return false }
        defer { sqlite3_close(conn) }

        var curKind = "fact"
        var curSubject = ""
        var curContent = ""
        var curTags = ""
        var curImp = 5
        do {
            var qStmt: OpaquePointer?
            defer { sqlite3_finalize(qStmt) }
            let qSQL = "SELECT kind, subject, content, tags, importance FROM memories WHERE id = ? AND superseded_by IS NULL LIMIT 1;"
            guard sqlite3_prepare_v2(conn, qSQL, -1, &qStmt, nil) == SQLITE_OK, let s = qStmt else { return false }
            sqlite3_bind_int64(s, 1, Int64(id))
            guard sqlite3_step(s) == SQLITE_ROW else { return false }
            curKind = columnString(s, index: 0)
            curSubject = columnString(s, index: 1)
            curContent = columnString(s, index: 2)
            curTags = columnString(s, index: 3)
            curImp = Int(sqlite3_column_int64(s, 4))
        }

        let newKind = (kind?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? curKind
        let newSubject = subject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? curSubject
        let newContent = (content?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? curContent
        let newTags = tags?.trimmingCharacters(in: .whitespacesAndNewlines) ?? curTags
        let newImp = max(1, min(10, importance ?? curImp))

        let sql = "UPDATE memories SET kind = ?, subject = ?, content = ?, tags = ?, importance = ?, updated_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return false }
        sqlite3_bind_text(s, 1, newKind, -1, sqliteTransient)
        sqlite3_bind_text(s, 2, newSubject, -1, sqliteTransient)
        sqlite3_bind_text(s, 3, newContent, -1, sqliteTransient)
        sqlite3_bind_text(s, 4, newTags, -1, sqliteTransient)
        sqlite3_bind_int64(s, 5, Int64(newImp))
        sqlite3_bind_double(s, 6, now)
        sqlite3_bind_int64(s, 7, Int64(id))
        guard sqlite3_step(s) == SQLITE_DONE else { return false }
        return sqlite3_changes(conn) > 0
    }

    @discardableResult
    public func forgetTopic(query rawQuery: String) -> Int {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return 0 }
        let now = Date().timeIntervalSince1970
        let pattern = "%\(q)%"

        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return 0 }
        defer { sqlite3_close(conn) }

        let sql = """
        UPDATE memories SET superseded_by = -1, updated_at = ?
        WHERE superseded_by IS NULL
          AND (lower(subject) LIKE lower(?) OR lower(content) LIKE lower(?) OR lower(tags) LIKE lower(?));
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return 0 }
        sqlite3_bind_double(s, 1, now)
        sqlite3_bind_text(s, 2, pattern, -1, sqliteTransient)
        sqlite3_bind_text(s, 3, pattern, -1, sqliteTransient)
        sqlite3_bind_text(s, 4, pattern, -1, sqliteTransient)
        guard sqlite3_step(s) == SQLITE_DONE else { return 0 }
        return Int(sqlite3_changes(conn))
    }

    public func exportActiveMemoriesMarkdown() -> String {
        let all = listMemories(kind: nil, limit: 2000)
        var out: [String] = [
            "# Export Cerveau HermesDeck",
            "",
            "Souvenirs actifs : \(all.count)",
            "",
        ]
        let grouped = Dictionary(grouping: all) { $0.kind }
        for kind in grouped.keys.sorted() {
            out.append("## \(kind)")
            out.append("")
            for m in grouped[kind] ?? [] {
                let subj = m.subject.isEmpty ? "#\(m.id)" : "\(m.subject) (#\(m.id))"
                out.append("- **\(subj)** (imp. \(m.importance)/10) : \(m.content)")
                if !m.tags.isEmpty {
                    out.append("  - _Tags : \(m.tags)_")
                }
            }
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    // MARK: - Sentinel Rules & Audit Log

    public func listSentinelRules() -> [SentinelRuleDTO] {
        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return [] }
        defer { sqlite3_close(conn) }

        let sql = "SELECT tool_pattern, access_level, policy, note, updated_at FROM sentinel_rules ORDER BY access_level ASC, tool_pattern ASC;"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return [] }
        var rows: [SentinelRuleDTO] = []
        while sqlite3_step(s) == SQLITE_ROW {
            rows.append(SentinelRuleDTO(
                toolPattern: columnString(s, index: 0),
                accessLevel: columnString(s, index: 1),
                policy: columnString(s, index: 2),
                note: columnString(s, index: 3),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(s, 4))
            ))
        }
        return rows
    }

    public func upsertSentinelRule(toolPattern: String, accessLevel: String, policy: String, note: String = "") -> SentinelRuleDTO? {
        let pat = toolPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pat.isEmpty else { return nil }
        let validLevels: Set<String> = ["read", "write", "external"]
        let validPolicies: Set<String> = ["auto", "ask", "deny"]
        let lvl = validLevels.contains(accessLevel) ? accessLevel : "read"
        let pol = validPolicies.contains(policy) ? policy : "ask"
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date().timeIntervalSince1970

        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return nil }
        defer { sqlite3_close(conn) }

        let sql = """
        INSERT INTO sentinel_rules (tool_pattern, access_level, policy, note, updated_at)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(tool_pattern) DO UPDATE SET
            access_level = excluded.access_level,
            policy = excluded.policy,
            note = excluded.note,
            updated_at = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return nil }
        sqlite3_bind_text(s, 1, pat, -1, sqliteTransient)
        sqlite3_bind_text(s, 2, lvl, -1, sqliteTransient)
        sqlite3_bind_text(s, 3, pol, -1, sqliteTransient)
        sqlite3_bind_text(s, 4, cleanNote, -1, sqliteTransient)
        sqlite3_bind_double(s, 5, now)
        guard sqlite3_step(s) == SQLITE_DONE else { return nil }
        return SentinelRuleDTO(toolPattern: pat, accessLevel: lvl, policy: pol, note: cleanNote, updatedAt: Date(timeIntervalSince1970: now))
    }

    @discardableResult
    public func deleteSentinelRule(pattern: String) -> Bool {
        let pat = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pat.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return false }
        defer { sqlite3_close(conn) }

        let sql = "DELETE FROM sentinel_rules WHERE tool_pattern = ?;"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return false }
        sqlite3_bind_text(s, 1, pat, -1, sqliteTransient)
        guard sqlite3_step(s) == SQLITE_DONE else { return false }
        return sqlite3_changes(conn) > 0
    }

    public func evaluateSentinel(tool: String) -> (accessLevel: String, policy: String) {
        let rules = listSentinelRules()
        var best: (specificity: Int, level: String, policy: String)?
        let lowerTool = tool.lowercased()
        for r in rules {
            if Self.matchesGlob(lowerTool, pattern: r.toolPattern.lowercased()) {
                let spec = r.toolPattern.replacingOccurrences(of: "*", with: "").count
                if best == nil || spec > best!.specificity {
                    best = (spec, r.accessLevel, r.policy)
                }
            }
        }
        if let best { return (best.level, best.policy) }
        return ("read", "auto")
    }

    private static func matchesGlob(_ text: String, pattern: String) -> Bool {
        let regexPat = "^" + NSRegularExpression.escapedPattern(for: pattern)
            .replacingOccurrences(of: "\\*", with: ".*") + "$"
        guard let rx = try? NSRegularExpression(pattern: regexPat) else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return rx.firstMatch(in: text, range: range) != nil
    }

    public func recordSentinelAudit(
        tool: String,
        accessLevel: String,
        decision: String,
        summary: String,
        secretName: String? = nil,
        source: String = "companion"
    ) -> SentinelAuditEntryDTO? {
        let now = Date().timeIntervalSince1970
        let cleanTool = String(tool.prefix(120))
        let cleanSummary = String(summary.prefix(300))

        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return nil }
        defer { sqlite3_close(conn) }

        let sql = """
        INSERT INTO sentinel_audit (tool, access_level, decision, summary, secret_name, source, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return nil }
        sqlite3_bind_text(s, 1, cleanTool, -1, sqliteTransient)
        sqlite3_bind_text(s, 2, accessLevel, -1, sqliteTransient)
        sqlite3_bind_text(s, 3, decision, -1, sqliteTransient)
        sqlite3_bind_text(s, 4, cleanSummary, -1, sqliteTransient)
        if let sn = secretName, !sn.isEmpty {
            sqlite3_bind_text(s, 5, sn, -1, sqliteTransient)
        } else {
            sqlite3_bind_null(s, 5)
        }
        sqlite3_bind_text(s, 6, source, -1, sqliteTransient)
        sqlite3_bind_double(s, 7, now)
        guard sqlite3_step(s) == SQLITE_DONE else { return nil }
        let newId = Int(sqlite3_last_insert_rowid(conn))
        return SentinelAuditEntryDTO(
            id: newId,
            tool: cleanTool,
            accessLevel: accessLevel,
            decision: decision,
            summary: cleanSummary,
            secretName: (secretName?.isEmpty == false) ? secretName : nil,
            source: source,
            createdAt: Date(timeIntervalSince1970: now)
        )
    }

    public func listSentinelAudit(limit: Int = 80) -> [SentinelAuditEntryDTO] {
        let clamped = max(1, min(limit, 250))
        lock.lock()
        defer { lock.unlock() }
        guard let conn = openConnection() else { return [] }
        defer { sqlite3_close(conn) }

        let sql = "SELECT id, tool, access_level, decision, summary, secret_name, source, created_at FROM sentinel_audit ORDER BY id DESC LIMIT ?;"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(conn, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return [] }
        sqlite3_bind_int64(s, 1, Int64(clamped))
        var rows: [SentinelAuditEntryDTO] = []
        while sqlite3_step(s) == SQLITE_ROW {
            let secretRaw = sqlite3_column_type(s, 5) == SQLITE_NULL ? nil : columnString(s, index: 5)
            rows.append(SentinelAuditEntryDTO(
                id: Int(sqlite3_column_int64(s, 0)),
                tool: columnString(s, index: 1),
                accessLevel: columnString(s, index: 2),
                decision: columnString(s, index: 3),
                summary: columnString(s, index: 4),
                secretName: (secretRaw?.isEmpty == false) ? secretRaw : nil,
                source: columnString(s, index: 6),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(s, 7))
            ))
        }
        return rows
    }
}
