import DevKit
import DevKitLive
import Foundation

enum AppEngine {
    /// Chromium when the bundle carries its framework, else the stub. `ODY_ENGINE=stub` forces the stub.
    @MainActor
    static func make() -> any BrowserApplication {
        if environment("ENGINE") != "stub",
            let chromium = ChromiumBrowserApplication.bundled(
                userDataDirectory: dataDirectory.appendingPathComponent("Chromium", isDirectory: true),
                remoteDebugging: AgentAccess.isAllowed)
        {
            return chromium
        }
        return StubBrowserApplication(directory: dataDirectory)
    }

    static let dataDirectory: URL = {
        if let path = environment("DATA_DIRECTORY") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let current = support.appendingPathComponent("Ody", isDirectory: true)
        let legacy = support.appendingPathComponent("Oa", isDirectory: true)
        if !FileManager.default.fileExists(atPath: current.path),
            (try? legacy.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        {
            return legacy
        }
        return current
    }()

    static func environment(_ name: String) -> String? {
        let values = ProcessInfo.processInfo.environment
        return values["ODY_" + name] ?? values["OA_" + name]
    }

    @MainActor
    static func migrateDefaults() {
        guard let domain = Bundle.main.bundleIdentifier,
            let legacy = ["org.odybrowser.Ody": "org.oa.Oa", "org.odybrowser.Ody.stub": "org.oa.Oa.stub"][domain]
        else { return }
        let defaults = UserDefaults.standard
        let marker = "didImportOaDefaults"
        let existing = defaults.persistentDomain(forName: domain) ?? [:]
        guard existing[marker] == nil else { return }
        for (key, value) in defaults.persistentDomain(forName: legacy) ?? [:] {
            // AppKit starts a new restoration archive for the new bundle ID. Recover the first windows from windows.json.
            guard key != ApplicationDelegate.restoresWindowsThroughAppKitKey else { continue }
            let destination = key.replacingOccurrences(of: legacy, with: domain)
            if existing[destination] == nil { defaults.set(value, forKey: destination) }
        }
        defaults.set(true, forKey: marker)
    }
}
