import Foundation
import SQLite3

public struct VocabEntry: Identifiable, Equatable, Sendable, Codable {
    public var id: Int64
    public var term: String
    public var context: String
    public var sourceApp: String
    public var sourceTitle: String
    public var sourceURL: String
    public var notes: String
    public var createdAt: Date
    public var updatedAt: Date
    public var timesSaved: Int
}

public enum VocabularyError: Error, LocalizedError {
    case sqlite(String)
    case invalid(String)
    public var errorDescription: String? {
        switch self {
        case .sqlite(let m): return "Database error: \(m)"
        case .invalid(let m): return m
        }
    }
}

/// Local SQLite vocabulary database. Lives in Application Support (outside the app bundle),
/// so it survives app updates. Schema changes are additive migrations keyed by `user_version`,
/// and a backup copy is written before any migration runs.
public final class VocabularyStore: @unchecked Sendable {
    public static let schemaVersion: Int32 = 1
    public let url: URL
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "lexivoice.vocab")

    public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LexiVoice/vocabulary.sqlite3")
    }

    public init(url: URL = VocabularyStore.defaultURL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw VocabularyError.sqlite("cannot open \(url.path)")
        }
        try exec("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON;")
        try migrate()
    }

    deinit { sqlite3_close_v2(db) }

    // MARK: schema

    private func userVersion() throws -> Int32 {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &st, nil) == SQLITE_OK else { throw err() }
        defer { sqlite3_finalize(st) }
        return sqlite3_step(st) == SQLITE_ROW ? sqlite3_column_int(st, 0) : 0
    }

    private func migrate() throws {
        let v = try userVersion()
        guard v < Self.schemaVersion else { return }
        if v > 0 { backup(suffix: "pre-v\(Self.schemaVersion)") }
        if v < 1 {
            try exec("""
            CREATE TABLE IF NOT EXISTS vocab (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              term TEXT NOT NULL,
              term_key TEXT NOT NULL,
              context TEXT NOT NULL DEFAULT '',
              source_app TEXT NOT NULL DEFAULT '',
              source_title TEXT NOT NULL DEFAULT '',
              source_url TEXT NOT NULL DEFAULT '',
              notes TEXT NOT NULL DEFAULT '',
              created_at REAL NOT NULL,
              updated_at REAL NOT NULL,
              times_saved INTEGER NOT NULL DEFAULT 1
            );
            CREATE UNIQUE INDEX IF NOT EXISTS vocab_term_ctx ON vocab(term_key, context);
            CREATE INDEX IF NOT EXISTS vocab_created ON vocab(created_at);
            PRAGMA user_version = 1;
            """)
        }
    }

    /// Copies the DB file next to itself. Used before migrations and available to the UI.
    @discardableResult
    public func backup(suffix: String = "manual") -> URL? {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dest = url.deletingPathExtension().appendingPathExtension("\(suffix)-\(stamp).sqlite3")
        // VACUUM INTO produces a consistent copy even in WAL mode.
        let sql = "VACUUM INTO '\(dest.path.replacingOccurrences(of: "'", with: "''"))'"
        return (try? exec(sql)) != nil ? dest : nil
    }

    // MARK: CRUD

    public static func normalizeKey(_ term: String) -> String {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).lowercased()
        // Diacritic folding would merge Japanese kana such as か/が, so Japanese keeps them.
        let opts: String.CompareOptions = LanguageGate.hasCJK(t) ? [.widthInsensitive] : [.diacriticInsensitive, .widthInsensitive]
        return t.folding(options: opts, locale: .init(identifier: "en_US"))
    }

    /// Saves a term. Saving the same term with the same context again bumps `times_saved` instead of duplicating.
    @discardableResult
    public func save(term rawTerm: String, context: String, source: TextSource, notes: String = "", at date: Date = Date()) throws -> VocabEntry {
        let term = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        guard !term.isEmpty else { throw VocabularyError.invalid("Nothing selected to save.") }
        guard term.count <= 200 else { throw VocabularyError.invalid("Selection is too long to save as a word or phrase (max 200 characters).") }
        let ctx = String(context.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000))
        return try queue.sync {
            let sql = """
            INSERT INTO vocab(term, term_key, context, source_app, source_title, source_url, notes, created_at, updated_at)
            VALUES(?,?,?,?,?,?,?,?,?)
            ON CONFLICT(term_key, context) DO UPDATE SET times_saved = times_saved + 1, updated_at = excluded.updated_at,
              notes = CASE WHEN excluded.notes <> '' THEN excluded.notes ELSE notes END
            """
            try run(sql, [term, Self.normalizeKey(term), ctx, source.app, source.title, source.url, notes,
                          date.timeIntervalSince1970, date.timeIntervalSince1970])
            let rows = try query("SELECT * FROM vocab WHERE term_key = ? AND context = ?", [Self.normalizeKey(term), ctx])
            guard let e = rows.first else { throw VocabularyError.sqlite("insert lost") }
            return e
        }
    }

    public func all(search: String = "", limit: Int = 5000) throws -> [VocabEntry] {
        try queue.sync {
            if search.isEmpty {
                return try query("SELECT * FROM vocab ORDER BY created_at DESC LIMIT ?", [Int64(limit)])
            }
            let like = "%" + search.replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%"
            return try query("""
                SELECT * FROM vocab WHERE term LIKE ?1 ESCAPE '\\' OR context LIKE ?1 ESCAPE '\\' OR notes LIKE ?1 ESCAPE '\\'
                ORDER BY created_at DESC LIMIT ?2
                """, [like, Int64(limit)])
        }
    }

    public func count() throws -> Int {
        try queue.sync {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM vocab", -1, &st, nil) == SQLITE_OK else { throw err() }
            defer { sqlite3_finalize(st) }
            return sqlite3_step(st) == SQLITE_ROW ? Int(sqlite3_column_int64(st, 0)) : 0
        }
    }

    public func updateNotes(id: Int64, notes: String) throws {
        try queue.sync { try run("UPDATE vocab SET notes = ?, updated_at = ? WHERE id = ?", [notes, Date().timeIntervalSince1970, id]) }
    }

    public func delete(ids: [Int64]) throws {
        try queue.sync {
            for id in ids { try run("DELETE FROM vocab WHERE id = ?", [id]) }
        }
    }

    // MARK: export

    public enum ExportFormat: String, CaseIterable, Sendable {
        case csv, json, ankiTSV, markdown
        public var fileExtension: String {
            switch self { case .csv: "csv"; case .json: "json"; case .ankiTSV: "tsv"; case .markdown: "md" }
        }
        public var label: String {
            switch self { case .csv: "CSV"; case .json: "JSON"; case .ankiTSV: "Anki (TSV)"; case .markdown: "Markdown table" }
        }
    }

    public func export(_ format: ExportFormat, entries: [VocabEntry]? = nil) throws -> Data {
        let items = try entries ?? all()
        let iso = ISO8601DateFormatter()
        switch format {
        case .json:
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .iso8601
            return try enc.encode(items)
        case .csv:
            func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
            var out = "term,context,notes,source_app,source_title,source_url,created_at,times_saved\r\n"
            for e in items {
                out += [e.term, e.context, e.notes, e.sourceApp, e.sourceTitle, e.sourceURL, iso.string(from: e.createdAt)].map(q).joined(separator: ",")
                out += ",\(e.timesSaved)\r\n"
            }
            return Data(out.utf8)
        case .ankiTSV:
            // Front: term. Back: context with the term in bold + notes. Anki imports "#separator:tab" files directly.
            func clean(_ s: String) -> String { s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: "<br>") }
            var out = "#separator:tab\n#html:true\n#columns:Front\tBack\tSource\n"
            for e in items {
                let bold = e.context.replacingOccurrences(of: e.term, with: "<b>\(e.term)</b>", options: .caseInsensitive)
                let back = clean(bold) + (e.notes.isEmpty ? "" : "<br><i>\(clean(e.notes))</i>")
                out += "\(clean(e.term))\t\(back)\t\(clean(e.sourceApp))\n"
            }
            return Data(out.utf8)
        case .markdown:
            return Data(Self.markdownTable(items).utf8)
        }
    }

    /// A Markdown table of the entries: readable as a table and easy for an AI chat to parse.
    public static func markdownTable(_ items: [VocabEntry]) -> String {
        func cell(_ s: String) -> String {
            s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        var out = "| # | Word / phrase | Context | Notes | Source | Saved |\n|---|---|---|---|---|---|\n"
        for (i, e) in items.enumerated() {
            out += "| \(i + 1) | \(cell(e.term)) | \(cell(e.context)) | \(cell(e.notes)) | \(cell(e.sourceApp)) | \(day.string(from: e.createdAt)) |\n"
        }
        return out
    }

    /// Clipboard text for pasting into an AI chat: a short study request followed by the table.
    public static func aiPrompt(_ items: [VocabEntry]) -> String {
        """
        These are English words and phrases I saved while studying, each with the sentence where I met it.
        For each one, give a short meaning in Korean, explain how it is used in that sentence, and add one new example sentence.
        Then make a 5-question quiz from these words.

        \(markdownTable(items))
        """
    }

    // MARK: sqlite helpers

    private func err() -> VocabularyError { .sqlite(String(cString: sqlite3_errmsg(db))) }

    private func exec(_ sql: String) throws {
        var msg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &msg) != SQLITE_OK {
            let m = msg.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(msg)
            throw VocabularyError.sqlite(m)
        }
    }

    private static let TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func bind(_ st: OpaquePointer?, _ args: [Any]) {
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            switch a {
            case let s as String: sqlite3_bind_text(st, idx, s, -1, Self.TRANSIENT)
            case let d as Double: sqlite3_bind_double(st, idx, d)
            case let n as Int64: sqlite3_bind_int64(st, idx, n)
            case let n as Int: sqlite3_bind_int64(st, idx, Int64(n))
            default: sqlite3_bind_null(st, idx)
            }
        }
    }

    private func run(_ sql: String, _ args: [Any]) throws {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw err() }
        defer { sqlite3_finalize(st) }
        bind(st, args)
        guard sqlite3_step(st) == SQLITE_DONE else { throw err() }
    }

    private func query(_ sql: String, _ args: [Any]) throws -> [VocabEntry] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw err() }
        defer { sqlite3_finalize(st) }
        bind(st, args)
        var out: [VocabEntry] = []
        func text(_ c: Int32) -> String { sqlite3_column_text(st, c).map { String(cString: $0) } ?? "" }
        while sqlite3_step(st) == SQLITE_ROW {
            // column order from CREATE TABLE
            out.append(VocabEntry(
                id: sqlite3_column_int64(st, 0), term: text(1), context: text(3), sourceApp: text(4),
                sourceTitle: text(5), sourceURL: text(6), notes: text(7),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(st, 8)),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(st, 9)),
                timesSaved: Int(sqlite3_column_int64(st, 10))))
        }
        return out
    }
}
