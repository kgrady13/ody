import AppKit
import SQLite3

/// What the engine's source catalogue and bookmark importer read, for the stub.
@MainActor
enum StubImportSources {
    /// `folder` is a Chromium-family browser's data folder in Application Support.
    private static let rows: [(id: Int, browser: ImportSource.Browser, bundleID: String, folder: String?)] = [
        (0, .chrome, "com.google.Chrome", "Google/Chrome"),
        (2, .brave, "com.brave.Browser", "BraveSoftware/Brave-Browser"),
        (3, .edge, "com.microsoft.edgemac", "Microsoft Edge"),
        (8, .safari, "com.apple.Safari", nil),
        (9, .firefox, "org.mozilla.firefox", nil),
        (10, .dia, "company.thebrowser.dia", "Dia/User Data"),
    ]

    static var available: [ImportSource] {
        rows.compactMap { row in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: row.bundleID).map {
                ImportSource(id: row.id, browser: row.browser, app: $0)
            }
        }
    }

    static func profiles(of source: ImportSource) -> [ImportSourceProfile] {
        guard let row = rows.first(where: { $0.id == source.id }) else { return [] }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        if row.browser == .firefox { return firefoxProfiles(in: support.appendingPathComponent("Firefox")) }
        guard let relative = row.folder else {
            // As the engine: Safari is one profile, the user's Library.
            let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            return profile(.safari, name: "Safari", at: library).map { [$0] } ?? []
        }
        let folder = support.appendingPathComponent(relative, isDirectory: true)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("Local State")),
            let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let cache = (state["profile"] as? [String: Any])?["info_cache"] as? [String: [String: Any]]
        else { return [] }
        return cache.sorted { $0.key < $1.key }.compactMap { key, info in
            guard let name = info["name"] as? String, !key.isEmpty, key != ".", key != "..", !key.contains("/") else {
                return nil
            }
            return profile(
                row.browser, name: name, accountName: info["user_name"] as? String ?? "",
                at: folder.appendingPathComponent(key, isDirectory: true))
        }
    }

    /// As the engine, which finds them as Chromium does: the profiles in `profiles.ini` that Firefox 48 or later
    /// last ran, a dash in a name as a space, and no name when the file lists one profile.
    private static func firefoxProfiles(in folder: URL) -> [ImportSourceProfile] {
        func sections(of file: URL) -> [String: [String: String]] {
            var sections: [String: [String: String]] = [:]
            var section = ""
            for line in (try? String(contentsOf: file, encoding: .utf8))?.split(whereSeparator: \.isNewline) ?? [] {
                if line.hasPrefix("[") {
                    section = String(line.dropFirst().prefix { $0 != "]" })
                } else if let equal = line.firstIndex(of: "="), !line.hasPrefix("#"), !line.hasPrefix(";") {
                    sections[section, default: [:]][String(line[..<equal])] = String(line[line.index(after: equal)...])
                }
            }
            return sections
        }
        let listed = sections(of: folder.appendingPathComponent("profiles.ini"))
        var found: [(name: String, path: URL?)] = []
        var index = 0
        while let entry = listed["Profile\(index)"] {
            index += 1
            guard let path = entry["Path"] else { continue }
            let url = entry["IsRelative"].map {
                $0 == "1" ? folder.appendingPathComponent(path, isDirectory: true) : URL(fileURLWithPath: path)
            }
            found.append(((entry["Name"] ?? "").replacingOccurrences(of: "-", with: " "), url))
        }
        return found.compactMap { name, path in
            guard let path,
                let version = sections(of: path.appendingPathComponent("compatibility.ini"))["Compatibility"]?[
                    "LastVersion"],
                Int(version.prefix(while: \.isNumber)) ?? 0 >= 48
            else { return nil }
            return profile(.firefox, name: found.count == 1 ? "" : name, at: path)
        }
    }

    /// A profile's files by what they hold. Only Firefox's keeps form entries.
    static func files(of browser: ImportSource.Browser, at path: URL) -> (history: URL, bookmarks: URL, forms: URL?) {
        switch browser {
        case .safari:
            (
                path.appendingPathComponent("Safari/History.db"), path.appendingPathComponent("Safari/Bookmarks.plist"),
                nil
            )
        case .firefox:
            (
                path.appendingPathComponent("places.sqlite"), path.appendingPathComponent("places.sqlite"),
                path.appendingPathComponent("formhistory.sqlite")
            )
        case .chrome, .edge, .brave, .dia:
            (path.appendingPathComponent("History"), path.appendingPathComponent("Bookmarks"), nil)
        }
    }

    /// With the categories it has a file for, nil when it has none.
    private static func profile(
        _ browser: ImportSource.Browser, name: String, accountName: String = "", at path: URL
    ) -> ImportSourceProfile? {
        let files = files(of: browser, at: path)
        var categories: ImportCategories = []
        if FileManager.default.fileExists(atPath: files.history.path) {
            categories.formUnion([.recentHistory, .notRecentHistory])
        }
        if FileManager.default.fileExists(atPath: files.bookmarks.path) { categories.insert(.bookmarks) }
        if let forms = files.forms, FileManager.default.fileExists(atPath: forms.path) {
            categories.insert(.autofillFormData)
        }
        guard !categories.isEmpty else { return nil }
        return ImportSourceProfile(
            name: name, accountName: accountName, browser: browser, path: path, supportedCategories: categories)
    }

    /// As the engine leaves an import: one folder named after the source, holding the source's root folders.
    static func bookmarks(of profile: ImportSourceProfile) -> [BookmarkTreeNode]? {
        let file = files(of: profile.browser, at: profile.path).bookmarks
        if profile.browser == .firefox {
            return firefoxNodes(in: file).map {
                [BookmarkTreeNode(title: "Imported From Firefox", url: nil, isFolder: true, children: $0)]
            }
        }
        guard let data = try? Data(contentsOf: file) else { return nil }
        if profile.browser == .safari {
            guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { return nil }
            return [
                BookmarkTreeNode(
                    title: "Imported From Safari", url: nil, isFolder: true, children: safariNodes(in: plist, top: true)
                )
            ]
        }
        guard let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let roots = file["roots"] as? [String: Any]
        else { return nil }
        let folders = ["bookmark_bar", "other"].compactMap { key -> BookmarkTreeNode? in
            guard let root = roots[key] as? [String: Any], let name = root["name"] as? String else { return nil }
            let nodes = children(of: root)
            return nodes.isEmpty ? nil : BookmarkTreeNode(title: name, url: nil, isFolder: true, children: nodes)
        }
        // As ArcCore: Dia's folder names no browser.
        let name = [.chrome: "Chrome", .edge: "Edge", .brave: "Brave"][profile.browser]
        let title = name.map { "Imported From \($0)" } ?? "Imported"
        return [BookmarkTreeNode(title: title, url: nil, isFolder: true, children: folders)]
    }

    /// Firefox's roots as the engine's reader leaves them: the toolbar's as "Bookmarks Bar", the menu's items loose,
    /// the unfiled ones as "Other Bookmarks", and no separator, no bookmark the engine passes over, no folder left
    /// with nothing but those. Read from a copy with its write-ahead log, as the engine reads.
    private static func firefoxNodes(in places: URL) -> [BookmarkTreeNode]? {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: directory) }
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        let copy = directory.appendingPathComponent("places.sqlite")
        guard (try? manager.createDirectory(at: directory, withIntermediateDirectories: true)) != nil,
            (try? manager.copyItem(at: places, to: copy)) != nil,
            !manager.fileExists(atPath: places.path + "-wal")
                || (try? manager.copyItem(atPath: places.path + "-wal", toPath: copy.path + "-wal")) != nil,
            sqlite3_open_v2(copy.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK
        else { return nil }

        func rows(_ query: String) -> [[String?]]? {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(statement) }
            var rows: [[String?]] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                rows.append(
                    (0..<sqlite3_column_count(statement)).map { column in
                        sqlite3_column_text(statement, column).map { String(cString: $0) }
                    })
            }
            return rows
        }
        // A bookmark whose keyword posts a form.
        let posting = Set(
            rows(
                """
                SELECT b.id FROM moz_bookmarks b INNER JOIN moz_items_annos ia ON ia.item_id = b.id \
                INNER JOIN moz_anno_attributes aa ON ia.anno_attribute_id = aa.id \
                WHERE aa.name = 'bookmarkProperties/POSTData'
                """)?.compactMap { $0[0] } ?? [])
        func children(of folder: String) -> [BookmarkTreeNode]? {
            let found =
                rows(
                    """
                    SELECT b.id, h.url, COALESCE(b.title, h.title), b.type FROM moz_bookmarks b \
                    LEFT JOIN moz_places h ON b.fk = h.id WHERE b.type IN (1,2) AND b.parent = \(folder) \
                    ORDER BY b.position
                    """) ?? []
            let nodes = found.compactMap { row -> BookmarkTreeNode? in
                guard let id = row[0] else { return nil }
                let title = row[2] ?? ""
                if row[3] == "2" {
                    return children(of: id).map {
                        BookmarkTreeNode(title: title, url: nil, isFolder: true, children: $0)
                    }
                }
                guard let url = row[1].flatMap(URL.init(string:)), !posting.contains(id),
                    !["wyciwyg", "place", "about", "chrome"].contains(url.scheme)
                else { return nil }
                return BookmarkTreeNode(title: title, url: url, isFolder: false, children: [])
            }
            return found.isEmpty || !nodes.isEmpty ? nodes : nil
        }
        func root(_ guid: String) -> [BookmarkTreeNode]? {
            guard let id = rows("SELECT id FROM moz_bookmarks WHERE guid = '\(guid)'")?.first?[0] else { return nil }
            return children(of: id) ?? []
        }
        guard let bar = root("toolbar_____"), let menu = root("menu________"), let other = root("unfiled_____") else {
            return nil
        }
        func folder(_ title: String, _ nodes: [BookmarkTreeNode]) -> [BookmarkTreeNode] {
            nodes.isEmpty ? [] : [BookmarkTreeNode(title: title, url: nil, isFolder: true, children: nodes)]
        }
        return folder("Bookmarks Bar", bar) + menu + folder("Other Bookmarks", other)
    }

    /// Safari's lists as the engine's reader leaves them: the bar as "Bookmarks Bar", the menu's items loose, the
    /// other top lists under their titles, and no bookmark without a title.
    private static func safariNodes(in list: [String: Any], top: Bool = false) -> [BookmarkTreeNode] {
        (list["Children"] as? [[String: Any]] ?? []).flatMap { child -> [BookmarkTreeNode] in
            switch child["WebBookmarkType"] as? String {
            case "WebBookmarkTypeLeaf":
                guard let url = (child["URLString"] as? String).flatMap(URL.init(string:)),
                    let title = (child["URIDictionary"] as? [String: Any])?["title"] as? String
                else { return [] }
                return [BookmarkTreeNode(title: title, url: url, isFolder: false, children: [])]
            case "WebBookmarkTypeList":
                guard let title = child["Title"] as? String else { return [] }
                let nodes = safariNodes(in: child)
                if top, title == "BookmarksMenu" { return nodes }
                guard child["Children"] == nil || !nodes.isEmpty else { return [] }
                let name = top && title == "BookmarksBar" ? "Bookmarks Bar" : title
                return [BookmarkTreeNode(title: name, url: nil, isFolder: true, children: nodes)]
            default: return []
            }
        }
    }

    private static func children(of folder: [String: Any]?) -> [BookmarkTreeNode] {
        (folder?["children"] as? [[String: Any]] ?? []).compactMap { child in
            guard let name = child["name"] as? String else { return nil }
            if child["type"] as? String == "folder" {
                return BookmarkTreeNode(title: name, url: nil, isFolder: true, children: children(of: child))
            }
            guard let url = (child["url"] as? String).flatMap(URL.init(string:)) else { return nil }
            return BookmarkTreeNode(title: name, url: url, isFolder: false, children: [])
        }
    }
}
