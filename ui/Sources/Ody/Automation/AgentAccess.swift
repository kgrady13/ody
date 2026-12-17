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

    init(engine: any BrowserApplication) {
        self.engine = engine
    }
}
