// L'historique du presse-papiers : une base SQLite et un dossier d'images, dans le dossier de l'app,
// lisibles par le seul compte de l'utilisateur et hors des sauvegardes Time Machine.
import CryptoKit
import Foundation
import SQLite3

/// Ce qui vient du presse-papiers, avant enregistrement.
struct NewClip {
    var kind: ClipKind
    var text = ""
    var rtf: Data?
    var html: Data?
    var png: Data?
    var pixelSize: CGSize?
    var app: String?
}

final class ClipStore {
    private static let columns = "id, kind, text, ocr, image, width, height, bytes, app, used, pinned"
    private static let searchLimit = 20_000
    private let folder: URL
    private var images: URL { folder.appendingPathComponent("images", isDirectory: true) }
    private var db: OpaquePointer?
    /// Tout l'historique, du plus récent au plus ancien.
    private(set) var clips: [Clip] = []

    init(folder: URL) throws {
        self.folder = folder
        let manager = FileManager.default
        try manager.createDirectory(at: folder.appendingPathComponent("images"), withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = folder
        try? excluded.setResourceValues(values)
        guard sqlite3_open(folder.appendingPathComponent("clips.db").path, &db) == SQLITE_OK else { throw failure() }
        // Une entrée effacée l'est vraiment, au lieu de rester lisible dans le fichier.
        try run("PRAGMA secure_delete = ON")
        try run("""
            CREATE TABLE IF NOT EXISTS clips (
                id INTEGER PRIMARY KEY, hash TEXT UNIQUE NOT NULL, kind TEXT NOT NULL, text TEXT NOT NULL,
                ocr TEXT NOT NULL DEFAULT '', rtf BLOB, html BLOB, image TEXT, width REAL, height REAL,
                bytes INTEGER NOT NULL, app TEXT, used REAL NOT NULL, pinned INTEGER NOT NULL DEFAULT 0)
            """)
        try reload()
    }

    deinit { sqlite3_close(db) }

    // MARK: - Écriture

    /// Enregistre une copie. La même chose copiée deux fois remonte, sans doublon, avec sa dernière mise en forme.
    @discardableResult
    func add(_ new: NewClip, now: Date = Date()) throws -> Clip? {
        let content = new.png ?? Data(new.text.utf8)
        guard !content.isEmpty else { return nil }
        let family = new.png != nil ? "image" : new.kind == .file ? "file" : "text"
        let hash = family + ":" + SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined()
        if let id = try rows("SELECT id FROM clips WHERE hash = ?", [hash], { sqlite3_column_int64($0, 0) }).first {
            try run("UPDATE clips SET rtf = ?, html = ?, app = ? WHERE id = ?", [new.rtf, new.html, new.app, id])
            if let index = clips.firstIndex(where: { $0.id == id }) { clips[index].app = new.app }
            try touch(id, now: now)
            return clips.first { $0.id == id }
        }
        var image: String?
        if let png = new.png {
            let name = UUID().uuidString + ".png"
            try png.write(to: images.appendingPathComponent(name), options: .atomic)
            image = name
        }
        do { try run("""
            INSERT INTO clips (hash, kind, text, rtf, html, image, width, height, bytes, app, used)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [hash, new.kind.rawValue, new.text, new.rtf, new.html, image, new.pixelSize?.width,
                  new.pixelSize?.height, content.count, new.app, now.timeIntervalSince1970])
        } catch {
            if let image { try? FileManager.default.removeItem(at: images.appendingPathComponent(image)) }
            throw error
        }
        let id = sqlite3_last_insert_rowid(db)
        if let clip = try load("WHERE id = ?", [id]).first { clips.insert(clip, at: 0) }
        return clips.first
    }

    func touch(_ id: Int64, now: Date = Date()) throws {
        try run("UPDATE clips SET used = ? WHERE id = ?", [now.timeIntervalSince1970, id])
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        var clip = clips.remove(at: index)
        clip.used = now
        clips.insert(clip, at: 0)
    }

    func setPinned(_ id: Int64, _ pinned: Bool) throws {
        try run("UPDATE clips SET pinned = ? WHERE id = ?", [pinned ? 1 : 0, id])
        if let index = clips.firstIndex(where: { $0.id == id }) { clips[index].pinned = pinned }
    }

    func setOCR(_ id: Int64, _ text: String) throws {
        try run("UPDATE clips SET ocr = ? WHERE id = ?", [text, id])
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        clips[index].ocr = text
        clips[index].searchable = Self.searchable(clips[index].text, text)
    }

    func delete(_ id: Int64) throws { try delete("WHERE id = ?", [id]) }

    /// Efface tout, sauf les favoris.
    func clear() throws { try delete("WHERE pinned = 0", []) }

    /// Efface ce qui n'a pas servi depuis `date`, sauf les favoris.
    func purge(before date: Date) throws {
        try delete("WHERE pinned = 0 AND used < ?", [date.timeIntervalSince1970])
    }

    private func delete(_ condition: String, _ values: [Any?]) throws {
        let names = try rows("SELECT image FROM clips \(condition)", values) { Self.text($0, 0) }
        try run("DELETE FROM clips \(condition)", values)
        for case let name? in names { try? FileManager.default.removeItem(at: images.appendingPathComponent(name)) }
        try reload()
    }

    // MARK: - Lecture

    func imageURL(_ clip: Clip) -> URL? { clip.image.map(images.appendingPathComponent) }

    /// La mise en forme, lue seulement au moment de coller.
    func formatting(_ id: Int64) -> (rtf: Data?, html: Data?) {
        let found = try? rows("SELECT rtf, html FROM clips WHERE id = ?", [id]) { (Self.blob($0, 0), Self.blob($0, 1)) }
        return found?.first ?? (nil, nil)
    }

    private func reload() throws { clips = try load("", []) }

    private func load(_ condition: String, _ values: [Any?]) throws -> [Clip] {
        try rows("SELECT \(Self.columns) FROM clips \(condition) ORDER BY used DESC", values) { row in
            let text = Self.text(row, 2) ?? "", ocr = Self.text(row, 3) ?? ""
            let width = sqlite3_column_double(row, 5), height = sqlite3_column_double(row, 6)
            return Clip(id: sqlite3_column_int64(row, 0), kind: Self.text(row, 1).flatMap(ClipKind.init) ?? .text,
                        text: text, ocr: ocr, image: Self.text(row, 4),
                        pixelSize: width > 0 ? CGSize(width: width, height: height) : nil,
                        bytes: Int(sqlite3_column_int64(row, 7)), app: Self.text(row, 8),
                        used: Date(timeIntervalSince1970: sqlite3_column_double(row, 9)),
                        pinned: sqlite3_column_int(row, 10) != 0, searchable: Self.searchable(text, ocr))
        }
    }

    private static func searchable(_ text: String, _ ocr: String) -> String {
        Matcher.fold(String(text.prefix(searchLimit)) + "\n" + String(ocr.prefix(searchLimit)))
    }

    // MARK: - SQLite

    private func run(_ sql: String, _ values: [Any?] = []) throws { _ = try rows(sql, values) { _ in } }

    private func rows<T>(_ sql: String, _ values: [Any?], _ read: (OpaquePointer) -> T) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let value as String: sqlite3_bind_text(statement, index, value, Int32(value.utf8.count), transient)
            case let value as Data: _ = value.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(value.count), transient) }
            case let value as Int64: sqlite3_bind_int64(statement, index, value)
            case let value as Int: sqlite3_bind_int64(statement, index, Int64(value))
            case let value as Double: sqlite3_bind_double(statement, index, value)
            case let value as CGFloat: sqlite3_bind_double(statement, index, Double(value))
            default: sqlite3_bind_null(statement, index)
            }
        }
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(read(statement))
            case SQLITE_DONE: return result
            default: throw failure()
            }
        }
    }

    private static func text(_ row: OpaquePointer, _ column: Int32) -> String? {
        // La longueur, et non la fin de chaîne : un texte peut contenir un caractère nul.
        sqlite3_column_text(row, column).map {
            String(decoding: UnsafeBufferPointer(start: $0, count: Int(sqlite3_column_bytes(row, column))), as: UTF8.self)
        }
    }

    private static func blob(_ row: OpaquePointer, _ column: Int32) -> Data? {
        sqlite3_column_blob(row, column).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(row, column))) }
    }

    private func failure() -> NSError {
        NSError(domain: "local.palette", code: Int(sqlite3_errcode(db)),
                userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }
}
