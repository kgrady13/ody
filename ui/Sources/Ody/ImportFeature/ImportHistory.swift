import DevKit
import Foundation
import Observation

@MainActor
@Observable
final class ImportHistory {
    struct Job: Codable, Identifiable {
        var id = UUID()
        let source: ArcImport.History
        let destination: UUID
        let name: String
        var categories: ImportCategories = [.recentHistory, .notRecentHistory]
        var awaitingSpace: UUID?
    }

    private let file: URL
    private(set) var pending: [Job] = []
    /// Destinations the engine is writing history into, which must not be deleted meanwhile.
    @ObservationIgnored var running = Set<UUID>()
    private var needsSave = false

    init(directory: URL, engine: any BrowserApplication) {
        let name = engine is StubBrowserApplication ? "StubPendingHistory.json" : "PendingHistory.json"
        file = directory.appendingPathComponent(name)
    }

    func recover(keeping state: SidebarState?) {
        guard let state, FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let saved = try JSONDecoder().decode([Job].self, from: Data(contentsOf: file))
            pending = saved.filter { job in
                if let id = job.awaitingSpace, state.space(id) == nil { return false }
                return state.profile(job.destination) != nil
            }
            if saved.contains(where: { $0.awaitingSpace != nil }) || saved.count != pending.count {
                for index in pending.indices { pending[index].awaitingSpace = nil }
                needsSave = true
                flush()
            }
        } catch {
            NSLog("Ody could not recover an interrupted history import.")
        }
    }

    // A new Space's UUID proves that the atomic sidebar write happened, even for an existing destination.
    func commit(_ jobs: [Job], firstSpace: UUID, sidebar: () throws -> Void) throws {
        guard !jobs.isEmpty else { return try sidebar() }
        var staged = jobs
        for index in staged.indices { staged[index].awaitingSpace = firstSpace }
        try save(pending + staged)
        defer {
            needsSave = true
            flush()
        }
        try sidebar()
        pending += jobs
    }

    // A marker left on disk would drop a committed job once its Space is deleted, so try again before the next
    // sidebar save.
    func flush() {
        guard needsSave else { return }
        needsSave = (try? save(pending)) == nil
    }

    // The engine adds every visit it reads, so a finished category must never run again, even if this save fails.
    func keep(_ categories: ImportCategories, of job: Job) {
        guard let index = pending.firstIndex(where: { $0.id == job.id }) else { return }
        pending[index].categories = categories
        if categories.isEmpty { pending.remove(at: index) }
        needsSave = true
        flush()
    }

    func remove(_ jobs: [Job]) throws {
        let ids = Set(jobs.map(\.id))
        let remaining = pending.filter { !ids.contains($0.id) }
        try save(remaining)
        pending = remaining
        needsSave = false
    }

    private func save(_ jobs: [Job]) throws {
        let manager = FileManager.default
        if jobs.isEmpty {
            if manager.fileExists(atPath: file.path) { try manager.removeItem(at: file) }
            return
        }
        try manager.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(jobs).write(to: file, options: .atomic)
    }
}
