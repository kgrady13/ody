import Foundation

/// Takes the script's arguments as JSON values and returns one, or nil for undefined.
typealias ScriptHandler = @MainActor ([Any]) async throws -> Any?

struct ScriptError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// A slice of the `arcy` API: Swift handlers, the JavaScript that wraps them, and the TypeScript `search` shows.
/// A prelude calls a handler with `await __call("name", ...args)`.
@MainActor
struct ScriptModule {
    let handlers: [String: ScriptHandler]
    let prelude: String
    /// Sections start with a `// #` line naming them; `search` returns the ones that match.
    let declarations: String
}

extension Array where Element == Any {
    func string(_ index: Int) throws -> String {
        guard index < count, let value = self[index] as? String else {
            throw ScriptError("argument \(index + 1) must be a string")
        }
        return value
    }

    func optionalString(_ index: Int) -> String? {
        index < count ? self[index] as? String : nil
    }

    func object(_ index: Int) -> [String: Any] {
        index < count ? self[index] as? [String: Any] ?? [:] : [:]
    }

    func number(_ index: Int) -> Double? {
        index < count ? (self[index] as? NSNumber)?.doubleValue : nil
    }
}
