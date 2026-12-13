import DevKit
import Foundation
import SQLite3

enum ChromiumHistory {
    static func file(in userData: URL, profile: String) -> URL? {
        guard !profile.isEmpty, !profile.contains("/"), profile != ".", profile != ".." else { return nil }
        let root = userData.resolvingSymlinksInPath()
        let file = root.appendingPathComponent(profile, isDirectory: true).appendingPathComponent("History")
        guard file.resolvingSymlinksInPath().path == file.path,
            (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        else { return nil }
        return file
    }

    private static func snapshot(_ file: URL, to copy: URL) throws {
        // Chromium can hold an exclusive lock. Include committed pages still in the WAL and reject a changing copy.
        let manager = FileManager.default
        func versions() throws -> [String: Date] {
            var versions: [String: Date] = [:]
            for suffix in ["", "-wal", "-journal"] {
                let path = file.path + suffix
                if !suffix.isEmpty, !manager.fileExists(atPath: path) { continue }
                let attributes = try manager.attributesOfItem(atPath: path)
                guard URL(fileURLWithPath: path).resolvingSymlinksInPath().path == path,
                    attributes[.type] as? FileAttributeType == .typeRegular,
                    let modified = attributes[.modificationDate] as? Date
                else { throw ImportError.history }
                versions[suffix] = modified
            }
            return versions
        }
        let before = try versions()
        for suffix in before.keys {
            try manager.copyItem(atPath: file.path + suffix, toPath: copy.path + suffix)
        }
        guard try versions() == before else { throw ImportError.history }
    }

    static func read(_ file: URL, add: @MainActor @Sendable ([ImportedHistoryPage]) async throws -> Void) async throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: directory) }
        let copy = directory.appendingPathComponent("History")
        try snapshot(file, to: copy)

        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw ImportError.history }
        let query = """
            SELECT url, title, last_visit_time, visit_count, typed_count FROM urls
            WHERE hidden = 0 AND visit_count > 0 AND last_visit_time BETWEEN ? AND ?
            ORDER BY last_visit_time DESC
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { throw ImportError.history }
        // Chromium counts microseconds from 1601 and expires history after 90 days.
        let epoch: Int64 = 11_644_473_600_000_000
        let now = Int64(Date().timeIntervalSince1970 * 1_000_000) + epoch
        sqlite3_bind_int64(statement, 1, now - 90 * 86_400_000_000)
        sqlite3_bind_int64(statement, 2, now)
        var batch: [ImportedHistoryPage] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE:
                if !batch.isEmpty { try await add(batch) }
                return
            case SQLITE_ROW:
                guard let text = sqlite3_column_text(statement, 0),
                    let url = URL(string: String(cString: text), encodingInvalidCharacters: false),
                    ["http", "https"].contains(url.scheme?.lowercased()), url.host?.isEmpty == false,
                    url.user == nil, url.password == nil
                else { continue }
                let title = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
                let time = Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, 2) - epoch) / 1_000_000)
                let visits = Int32(clamping: sqlite3_column_int64(statement, 3))
                let typed = Int32(clamping: sqlite3_column_int64(statement, 4))
                batch.append(
                    ImportedHistoryPage(
                        url: url.absoluteString, title: title, visitTime: time,
                        visitCount: visits, typedCount: min(visits, max(0, typed))))
                if batch.count == 500 {
                    try await add(batch)
                    batch.removeAll(keepingCapacity: true)
                }
            default: throw ImportError.history
            }
        }
    }
}
