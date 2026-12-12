import DevKit
import Foundation

@MainActor
final class ImportProfiles {
    private let file: URL
    private let otherFile: URL
    private let engine: any BrowserApplication
    private(set) var pending: Set<UUID> = []

    init(directory: URL, engine: any BrowserApplication) {
        self.engine = engine
        // The stub can share a sidebar with Chromium, but each owns a separate profile store.
        let stub = directory.appendingPathComponent("StubPendingImport.json")
        let live = directory.appendingPathComponent("PendingImport.json")
        (file, otherFile) = engine is StubBrowserApplication ? (stub, live) : (live, stub)
    }

    private func read(_ url: URL) -> Set<UUID> {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return try JSONDecoder().decode(Set<UUID>.self, from: Data(contentsOf: url))
        } catch {
            NSLog("Ody could not read %@: %@", url.lastPathComponent, "\(error)")
            return []
        }
    }

    func recover(keeping state: SidebarState?) {
        pending = read(file)
        guard let state else { return }
        do {
            try rollback(keeping: state)
        } catch {
            NSLog("Ody could not recover an interrupted profile import: %@", "\(error)")
        }
    }

    func reserve(_ ids: [UUID]) throws {
        guard pending.isEmpty else { throw ImportError.cleanup }
        guard !ids.isEmpty else { return }
        guard Set(ids).isDisjoint(with: engine.allProfiles()) else { throw ImportError.destination }
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(ids).write(to: file, options: .atomic)
            pending = Set(ids)
        } catch {
            throw ImportError.save
        }
    }

    // The atomic sidebar write decides ownership, even if the app stopped before removing the record.
    func rollback(keeping state: SidebarState) throws {
        guard !pending.isEmpty else { return }
        let listed = Set(engine.allProfiles())
        var failed = false
        for id in pending where id != SidebarProfile.defaultID && state.profile(id) == nil && listed.contains(id) {
            if !engine.deleteBrowserContext(id: id) { failed = true }
        }
        guard !failed else { throw ImportError.cleanup }
        try clear()
    }

    // Restoring can remove the only evidence of a committed import, even when switching engines.
    func prepareForRestore(replacing state: SidebarState?) throws {
        let adopted = state.map { Set($0.profiles.map(\.id)) }
        if adopted?.isDisjoint(with: pending) != true { try clear() }
        let other = read(otherFile)
        if !other.isEmpty, adopted?.isDisjoint(with: other) != true {
            try FileManager.default.removeItem(at: otherFile)
        }
    }

    func clear() throws {
        guard !pending.isEmpty else { return }
        try FileManager.default.removeItem(at: file)
        pending = []
    }
}
