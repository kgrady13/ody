import DevKit
import Foundation
import SQLite3

struct ChromiumHistory: Codable, Equatable {
    private struct Identity: Codable, Equatable {
        let device: dev_t
        let inode: ino_t
        let created: Int
        let nanos: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            created = info.st_birthtimespec.tv_sec
            nanos = info.st_birthtimespec.tv_nsec
        }
    }

    private let directory: Identity
    private let database: Identity

    init(_ file: URL) throws {
        var info = stat()
        guard lstat(file.deletingLastPathComponent().path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            throw ImportError.history
        }
        directory = Identity(info)
        guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw ImportError.history }
        database = Identity(info)
    }

    // Foundation shortens /private/var to /var, which O_NOFOLLOW_ANY rejects on macOS.
    private static func resolved(_ directory: URL) -> URL {
        guard let path = realpath(directory.path, nil) else { return directory }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    static func file(in userData: URL, profile: String) -> URL? {
        guard !profile.isEmpty, !profile.contains("/"), !profile.contains("\0"), profile != ".", profile != ".." else {
            return nil
        }
        return resolved(userData).appendingPathComponent(profile, isDirectory: true).appendingPathComponent("History")
    }

    // Lock each private copy until SQLite closes it. Another Ody instance can clean up only abandoned copies.
    private static let snapshots = resolved(FileManager.default.temporaryDirectory)
        .appendingPathComponent("org.odybrowser.History", isDirectory: true)

    private static func lock(_ directory: URL) -> Int32 {
        open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_EXLOCK | O_NONBLOCK)
    }

    static func cleanUpSnapshots() {
        let manager = FileManager.default
        guard resolved(snapshots).path == snapshots.path,
            let directories = try? manager.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil)
        else {
            return
        }
        for directory in directories where UUID(uuidString: directory.lastPathComponent) != nil {
            let fd = lock(directory)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            try? manager.removeItem(at: directory)
        }
    }

    private func snapshot(_ file: URL, to copy: URL) throws {
        // Chromium can hold an exclusive lock. Include committed pages still in the WAL and reject a changing copy.
        struct Version: Equatable {
            let identity: Identity
            let modified: Int
            let nanos: Int
            let size: off_t
        }
        func versions() throws -> [String: Version] {
            guard try ChromiumHistory(file) == self else { throw ImportError.history }
            var versions: [String: Version] = [:]
            for suffix in ["", "-wal", "-journal"] {
                var info = stat()
                if lstat(file.path + suffix, &info) != 0 {
                    if !suffix.isEmpty, errno == ENOENT { continue }
                    throw ImportError.history
                }
                guard info.st_mode & S_IFMT == S_IFREG else { throw ImportError.history }
                versions[suffix] = Version(
                    identity: Identity(info), modified: info.st_mtimespec.tv_sec,
                    nanos: info.st_mtimespec.tv_nsec, size: info.st_size)
            }
            return versions
        }
        let before = try versions()
        for (suffix, version) in before {
            let source = open(file.path + suffix, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK)
            guard source >= 0 else { throw ImportError.history }
            defer { close(source) }
            var info = stat()
            guard fstat(source, &info) == 0, Identity(info) == version.identity,
                !suffix.isEmpty || version.identity == database
            else { throw ImportError.history }
            let target = open(copy.path + suffix, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY, 0o600)
            guard target >= 0 else { throw ImportError.history }
            defer { close(target) }
            guard fcopyfile(source, target, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else {
                throw ImportError.history
            }
        }
        guard try versions() == before else { throw ImportError.history }
    }

    func read(_ file: URL, through date: Date, add: @MainActor @Sendable ([ImportedHistoryPage]) async throws -> Void)
        async throws
    {
        let manager = FileManager.default
        let directory = Self.snapshots.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = Self.lock(directory)
        guard lock >= 0 else { throw ImportError.history }
        defer {
            try? manager.removeItem(at: directory)
            close(lock)
        }
        let copy = directory.appendingPathComponent("History")
        try snapshot(file, to: copy)

        // Only the copy is writable. SQLite may need to roll back an interrupted Arc transaction.
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK else {
            throw ImportError.history
        }
        // A page opened in Arc again since the request keeps its last visit from before it.
        let query = """
            SELECT url, title,
                CASE WHEN last_visit_time <= ?2 THEN last_visit_time ELSE
                    (SELECT MAX(visit_time) FROM visits WHERE visits.url = urls.id AND visit_time <= ?2)
                END AS visited, visit_count, typed_count
            FROM urls
            WHERE hidden = 0 AND visit_count > 0 AND last_visit_time >= ?1 AND visited BETWEEN ?1 AND ?2
            ORDER BY visited DESC
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { throw ImportError.history }
        // Chromium counts microseconds from 1601 and expires history after 90 days.
        let epoch: Int64 = 11_644_473_600_000_000
        let now = Date()
        let start = now.addingTimeInterval(-90 * 86_400)
        // A later retry must not pull in visits made after the user chose Import.
        guard date >= start else { return }
        sqlite3_bind_int64(statement, 1, Int64(start.timeIntervalSince1970 * 1_000_000) + epoch)
        sqlite3_bind_int64(statement, 2, Int64(min(date, now).timeIntervalSince1970 * 1_000_000) + epoch)
        var batch: [ImportedHistoryPage] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE:
                if !batch.isEmpty { try await add(batch) }
                return
            case SQLITE_ROW:
                // Chromium keeps [ ] | { } ^ unescaped, which a strict parse rejects. The engine checks the address again.
                guard let address = sqlite3_column_text(statement, 0).map({ String(cString: $0) }),
                    let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()),
                    url.host?.isEmpty == false, url.user == nil, url.password == nil
                else { continue }
                let title = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
                let time = Date(timeIntervalSince1970: Double(sqlite3_column_int64(statement, 2) - epoch) / 1_000_000)
                let visits = Int32(clamping: sqlite3_column_int64(statement, 3))
                let typed = Int32(clamping: sqlite3_column_int64(statement, 4))
                batch.append(
                    ImportedHistoryPage(
                        url: address, title: title, visitTime: time,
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
