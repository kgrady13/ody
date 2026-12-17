import AppKit
import DevKit

/// Arcy's own: agents script the browser over MCP, through the `arcy-mcp` helper in the bundle.
enum AgentAccess {
    static let key = "allowsAgentControl"

    /// On unless turned off in Settings; the DevTools protocol server follows it at the next launch.
    static var isAllowed: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    /// The helper finds the app here; Unix socket paths are limited to 104 bytes.
    static var socketURL: URL {
        AppEngine.dataDirectory.appendingPathComponent("mcp.sock")
    }
}

/// What scripts reach the browser through. The browser module fills `tab`; the page module reads it.
@MainActor
final class AutomationContext {
    let engine: any BrowserApplication
    /// A tab's page by the ID the browser API gives it, or the frontmost window's selected tab's for nil.
    var page: (_ tabID: String?) -> (any Page)? = { _ in nil }
    /// A tab's ID by the browser API's string, or the frontmost window's selected tab's for nil.
    var tab: (_ tabID: String?) -> UUID? = { _ in nil }
    /// A PNG of a tab's page from the engine, for when its view has nothing drawn.
    var capture: (_ tabID: String?) async -> Data? = { _ in nil }

    func touch(_ tabID: String?) {
        AgentActivity.shared.touch(tab: tab(tabID), page: page(tabID)?.id)
    }

    init(engine: any BrowserApplication) {
        self.engine = engine
    }
}

/// Arcy's own: which tabs and pages an agent touched in the last few seconds, so the sidebar and the page can show
/// where it works.
@MainActor
@Observable
final class AgentActivity {
    static let shared = AgentActivity()
    private(set) var tabIDs: Set<UUID> = []
    private(set) var pageIDs: Set<UUID> = []
    /// The connected client's name, from its MCP `initialize`.
    var clientName = "Agent"
    @ObservationIgnored private var expiries: [UUID: Task<Void, Never>] = [:]

    func touch(tab: UUID?, page: UUID?) {
        if let tab, !tabIDs.contains(tab) { tabIDs.insert(tab) }
        if let page, !pageIDs.contains(page) { pageIDs.insert(page) }
        for id in [tab, page].compactMap({ $0 }) {
            expiries[id]?.cancel()
            expiries[id] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, let self else { return }
                tabIDs.remove(id)
                pageIDs.remove(id)
                expiries[id] = nil
            }
        }
    }
}
