import AppKit

/// What the engine's source catalogue and bookmark importer read, for the stub.
@MainActor
enum StubImportSources {
    private static let rows: [(id: Int, browser: ImportSource.Browser, bundleID: String, folder: String)] = [
        (0, .chrome, "com.google.Chrome", "Google/Chrome"),
        (2, .brave, "com.brave.Browser", "BraveSoftware/Brave-Browser"),
        (3, .edge, "com.microsoft.edgemac", "Microsoft Edge"),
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
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(row.folder, isDirectory: true)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("Local State")),
            let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let cache = (state["profile"] as? [String: Any])?["info_cache"] as? [String: [String: Any]]
        else { return [] }
        return cache.sorted { $0.key < $1.key }.compactMap { key, info in
            guard let name = info["name"] as? String, !key.isEmpty, key != ".", key != "..", !key.contains("/") else {
                return nil
            }
            let path = folder.appendingPathComponent(key, isDirectory: true)
            var categories: ImportCategories = []
            if FileManager.default.fileExists(atPath: path.appendingPathComponent("History").path) {
                categories.formUnion([.recentHistory, .notRecentHistory])
            }
            if FileManager.default.fileExists(atPath: path.appendingPathComponent("Bookmarks").path) {
                categories.insert(.bookmarks)
            }
            guard !categories.isEmpty else { return nil }
            return ImportSourceProfile(
                name: name, accountName: info["user_name"] as? String ?? "", browser: row.browser, path: path,
                supportedCategories: categories)
        }
    }

    /// As the engine leaves an import: one folder named after the source, holding the source's root folders.
    static func bookmarks(in profile: URL, from browser: ImportSource.Browser) -> [BookmarkTreeNode]? {
        guard let data = try? Data(contentsOf: profile.appendingPathComponent("Bookmarks")),
            let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let roots = file["roots"] as? [String: Any]
        else { return nil }
        let folders = ["bookmark_bar", "other"].compactMap { key -> BookmarkTreeNode? in
            guard let root = roots[key] as? [String: Any], let name = root["name"] as? String else { return nil }
            let nodes = children(of: root)
            return nodes.isEmpty ? nil : BookmarkTreeNode(title: name, url: nil, isFolder: true, children: nodes)
        }
        // As ArcCore: Dia's folder names no browser.
        let name = [.chrome: "Chrome", .edge: "Edge", .brave: "Brave"][browser]
        let title = name.map { "Imported From \($0)" } ?? "Imported"
        return [BookmarkTreeNode(title: title, url: nil, isFolder: true, children: folders)]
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
