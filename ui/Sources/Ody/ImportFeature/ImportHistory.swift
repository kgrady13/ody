import DevKit
import Foundation
import Observation

@MainActor
@Observable
final class ImportHistory {
    struct Job: Codable, Identifiable {
        var id = UUID()
        /// An Arc profile, found again through its sidebar at each run.
        var source: ArcImport.History?
        /// Another browser's profile.
        var profile: ImportSourceProfile?
        let destination: UUID
        let name: String
        var categories: ImportCategories = [.recentHistory, .notRecentHistory]
        var awaitingSpace: UUID?

        var sourceProfile: ImportSourceProfile? {
            profile
                ?? source?.profile.map {
                    ImportSourceProfile(name: name, browser: .chrome, path: $0, supportedCategories: categories)
                }
        }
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
        let kept = kept(besides: jobs)
        try save(kept + staged)
        defer {
            needsSave = true
            flush()
        }
        try sidebar()
        pending = kept + jobs
    }

    /// For an import that leaves the sidebar as it is.
    func add(_ job: Job) throws {
        let kept = kept(besides: [job])
        try save(kept + [job])
        pending = kept + [job]
    }

    /// Ody's own: a new import of a browser profile into a destination takes the place of what an earlier one of the
    /// same two still owed, which a retry would then bring a second time. The profile is told by its browser and
    /// folder: its name and what it holds can change between the two.
    private func kept(besides jobs: [Job]) -> [Job] {
        pending.filter { old in
            !jobs.contains { new in
                guard let earlier = old.profile, let later = new.profile else { return false }
                return earlier.browser == later.browser && earlier.path == later.path
                    && old.destination == new.destination
            }
        }
    }

    /// Has the engine import `categories` into `destination` and returns those that ended without an error, and
    /// those the importer was kept from: a file of Safari's that macOS withholds, a profile Firefox holds the lock
    /// of. What `job` still owed is saved as each of its categories ends.
    func run(
        _ categories: ImportCategories, from source: ImportSourceProfile, to destination: UUID, job: Job?,
        engine: any BrowserApplication
    ) async -> (finished: ImportCategories, unreadable: ImportCategories) {
        var finished: ImportCategories = []
        var unreadable: ImportCategories = []
        var owed = job?.categories ?? []
        running.insert(destination)
        for await event in engine.browserContext(id: destination).importData(from: source, categories: categories) {
            guard case .categoryEnded(let category, let error) = event else { continue }
            if let error {
                // The Arc app's pattern for the engine's text about Safari's files, and the engine's text for a
                // locked Firefox profile.
                let pattern = #/Safari [a-z]+ database is unreadable for the importer. Database path: (.*)/#
                if error.contains(pattern) || error == "To finish importing, close all Firefox windows." {
                    unreadable.formUnion(category)
                }
                continue
            }
            finished.formUnion(category)
            if let job, !owed.isDisjoint(with: category) {
                owed.subtract(category)
                keep(owed, of: job)
            }
        }
        running.remove(destination)
        return (finished, unreadable)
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
