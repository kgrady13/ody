import AppKit

/// What the engine's source catalogue and bookmark importer read, for the stub.
@MainActor
enum StubImportSources {
    /// `folder` is a Chromium-family browser's data folder in Application Support.
    private static let rows: [(id: Int, browser: ImportSource.Browser, bundleID: String, folder: String?)] = [
        (0, .chrome, "com.google.Chrome", "Google/Chrome"),
        (2, .brave, "com.brave.Browser", "BraveSoftware/Brave-Browser"),
        (3, .edge, "com.microsoft.edgemac", "Microsoft Edge"),
        (8, .safari, "com.apple.Safari", nil),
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
        guard let relative = row.folder else {
            // As the engine: Safari is one profile, the user's Library.
            let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            return profile(.safari, name: "Safari", at: library).map { [$0] } ?? []
        }
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(relative, isDirectory: true)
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

    static func files(of browser: ImportSource.Browser, at path: URL) -> (history: URL, bookmarks: URL) {
        browser == .safari
            ? (path.appendingPathComponent("Safari/History.db"), path.appendingPathComponent("Safari/Bookmarks.plist"))
            : (path.appendingPathComponent("History"), path.appendingPathComponent("Bookmarks"))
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
        guard !categories.isEmpty else { return nil }
        return ImportSourceProfile(
            name: name, accountName: accountName, browser: browser, path: path, supportedCategories: categories)
    }

    /// As the engine leaves an import: one folder named after the source, holding the source's root folders.
    static func bookmarks(of profile: ImportSourceProfile) -> [BookmarkTreeNode]? {
        guard let data = try? Data(contentsOf: files(of: profile.browser, at: profile.path).bookmarks) else {
            return nil
        }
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
