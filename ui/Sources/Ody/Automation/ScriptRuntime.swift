import Foundation
import JavaScriptCore

/// Runs model-written JavaScript against the `arcy` API, as Cloudflare's Code Mode does: one fresh context per
/// script, whose only reach outside is the modules' handlers.
@MainActor
final class ScriptRuntime {
    private let modules: [ScriptModule]
    private let handlers: [String: ScriptHandler]

    init(modules: [ScriptModule]) {
        self.modules = modules
        handlers = modules.reduce(into: [:]) { $0.merge($1.handlers) { $1 } }
    }

    // MARK: Search

    var sections: [(title: String, body: String)] {
        var sections: [(title: String, body: String)] = []
        for line in ([Self.declarations] + modules.map(\.declarations)).joined(separator: "\n").split(
            separator: "\n", omittingEmptySubsequences: false)
        {
            if line.hasPrefix("// # ") {
                sections.append((String(line.dropFirst(5)), String(line)))
            } else if !sections.isEmpty {
                sections[sections.count - 1].body += "\n" + line
            }
        }
        return sections.map { ($0.title, $0.body.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    func search(_ query: String) -> String {
        let all = sections
        let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let matches =
            words.isEmpty
            ? all
            : all.filter { section in
                words.contains { section.body.lowercased().contains($0) }
            }
        guard !matches.isEmpty else {
            return "No section matches \"\(query)\". Sections: " + all.map(\.title).joined(separator: ", ")
        }
        return matches.map(\.body).joined(separator: "\n\n")
    }

    // MARK: Execute

    struct Outcome {
        let text: String
        let isError: Bool
    }

    /// `progress` gets each console line as it's logged, for a client watching a long script.
    func execute(_ code: String, timeout: TimeInterval, progress: ((String) -> Void)? = nil) async -> Outcome {
        let context = JSContext()!
        let logs = Logs(progress: progress)
        let calls = Calls()
        var setupError: String?
        context.exceptionHandler = { _, exception in setupError = exception?.toString() }
        Self.limitSynchronousRuns(of: context)
        install(in: context, logs: logs, calls: calls)
        for prelude in [Self.prelude] + modules.map(\.prelude) {
            context.evaluateScript(prelude)
            if let setupError { return Outcome(text: "The arcy API failed to load: \(setupError)", isError: true) }
        }

        let finish = Finish()
        let done: @convention(block) (Bool, JSValue) -> Void = { succeeded, value in
            finish.resume(Outcome(text: value.isUndefined ? "undefined" : value.toString(), isError: !succeeded))
        }
        context.setObject(done, forKeyedSubscript: "__done" as NSString)
        context.exceptionHandler = { _, exception in
            finish.resume(Outcome(text: exception?.toString() ?? "Script failed", isError: true))
        }
        let outcome = await withCheckedContinuation { continuation in
            finish.continuation = continuation
            context.evaluateScript(
                """
                (async () => {
                \(code)
                })().then(
                  (value) => __done(true, __format(value)),
                  (error) => __done(false, error instanceof Error ? `${error.name}: ${error.message}` : String(error)))
                """)
            Task {
                try? await Task.sleep(for: .seconds(timeout))
                let waiting = calls.pending.isEmpty ? "" : " while waiting on " + calls.pending.joined(separator: ", ")
                finish.resume(
                    Outcome(
                        text: "Timed out after \(Int(timeout)) s\(waiting). Its console output so far is below; "
                            + "pass a longer timeout or split the work across runs.",
                        isError: true))
            }
        }
        // The context lives on until its promises settle; a timed-out script must not keep acting.
        calls.ended = true
        return Outcome(text: Self.truncated(outcome.text + logs.text), isError: outcome.isError)
    }

    private func install(in context: JSContext, logs: Logs, calls: Calls) {
        let handlers = handlers
        let call: @convention(block) (String, String) -> JSValue = { name, json in
            let context = JSContext.current()!
            return JSValue(newPromiseIn: context) { resolve, reject in
                guard let handler = handlers[name] else {
                    reject?.call(withArguments: ["\(name) is not part of the arcy API"])
                    return
                }
                guard !calls.ended else {
                    reject?.call(withArguments: ["the script has already ended"])
                    return
                }
                let arguments =
                    (try? JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)) as? [Any]
                    ?? []
                let call = calls.begin(name)
                Task { @MainActor in
                    defer { calls.end(call) }
                    do {
                        let value = try await handler(arguments)
                        if let value, !(value is Void) {
                            let data = try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
                            resolve?.call(withArguments: [String(decoding: data, as: UTF8.self)])
                        } else {
                            resolve?.call(withArguments: [])
                        }
                    } catch {
                        reject?.call(withArguments: [error.localizedDescription])
                    }
                }
            }
        }
        let log: @convention(block) (String, String) -> Void = { level, text in logs.append(level, text) }
        let sleep: @convention(block) (Double) -> JSValue = { milliseconds in
            JSValue(newPromiseIn: JSContext.current()!) { resolve, _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(max(0, milliseconds)))
                    resolve?.call(withArguments: [])
                }
            }
        }
        context.setObject(call, forKeyedSubscript: "__native_call" as NSString)
        context.setObject(log, forKeyedSubscript: "__log" as NSString)
        context.setObject(sleep, forKeyedSubscript: "__sleep" as NSString)
    }

    /// A loop that never awaits would hold the main thread; JavaScriptCore can end it, though only through SPI.
    private static func limitSynchronousRuns(of context: JSContext) {
        typealias SetLimit =
            @convention(c) (
                JSContextGroupRef, Double, (@convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool)?,
                UnsafeMutableRawPointer?
            ) -> Void
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit")
        else { return }
        let group = JSContextGetGroup(context.jsGlobalContextRef)!
        unsafeBitCast(symbol, to: SetLimit.self)(group, 10, { _, _ in true }, nil)
    }

    private static func truncated(_ text: String) -> String {
        let limit = 60_000
        guard text.count > limit else { return text }
        return text.prefix(limit) + "\n… \(text.count - limit) more characters cut; return less, or slice it."
    }

    private static let prelude = """
        globalThis.__call = async (name, ...args) => {
          let text
          try { text = await __native_call(name, JSON.stringify(args)) } catch (message) { throw new Error(message) }
          return text === undefined ? undefined : JSON.parse(text)
        }
        globalThis.__format = (value) => {
          if (value === undefined) return undefined
          if (typeof value === "string") return value
          try { return JSON.stringify(value, null, 2) } catch { return String(value) }
        }
        const __text = (args) => args.map((a) => typeof a === "string" ? a : __format(a)).join(" ")
        globalThis.console = Object.fromEntries(
          ["log", "info", "warn", "error", "debug"].map((level) => [level, (...args) => __log(level, __text(args))]))
        // JavaScriptCore has no URL; enough of one for the parts scripts read.
        globalThis.URL ??= class URL {
          constructor(href, base) {
            if (base && !/^[a-z][\\w+.-]*:/i.test(href)) href = String(base).replace(/[?#].*$/, '').replace(/[^/]*$/, '') + href
            const m = /^([a-z][\\w+.-]*:)(?:\\/\\/([^/?#]*))?([^?#]*)(\\?[^#]*)?(#.*)?$/i.exec(href)
            if (!m) throw new TypeError(`Invalid URL: ${href}`)
            ;[this.href, this.protocol, this.host, this.pathname, this.search, this.hash] =
              [href, m[1], m[2] || '', m[3] || '/', m[4] || '', m[5] || '']
            this.hostname = this.host.replace(/:\\d+$/, '')
            this.port = (/:(\\d+)$/.exec(this.host) || [])[1] || ''
            this.origin = this.host ? `${this.protocol}//${this.host}` : 'null'
          }
          toString() { return this.href }
        }
        globalThis.setTimeout = (fn, ms, ...args) => { __sleep(ms || 0).then(() => fn(...args)); return 0 }
        """

    private static let declarations = """
        // # overview
        // `execute` runs your code as the body of an async function in a sandbox: no fetch, require, files or
        // network; only the global `arcy` API below and console.log. `return` a value to see it (JSON); keep results
        // small by filtering in the script. Every call is async: await it. Each run starts fresh.
        // Typical page loop: const t = await arcy.tabs.active(); const s = await t.snapshot({interactive: true});
        // then act on refs like "@e3" with t.click("@e3") / t.fill("@e5", "text"), and snapshot again after the
        // page changes. Use `screenshot` (the MCP tool) to look at a tab.
        declare const console: { log(...values: any[]): void }
        """

    private final class Logs {
        private var lines: [String] = []
        private let progress: ((String) -> Void)?
        init(progress: ((String) -> Void)?) { self.progress = progress }
        func append(_ level: String, _ text: String) {
            let line = level == "log" || level == "info" ? text : "[\(level)] \(text)"
            lines.append(line)
            progress?(line)
        }
        var text: String { lines.isEmpty ? "" : "\n--- console ---\n" + lines.joined(separator: "\n") }
    }

    private final class Calls {
        private var next = 0
        private var running: [Int: String] = [:]
        var ended = false
        func begin(_ name: String) -> Int {
            next += 1
            running[next] = name
            return next
        }
        func end(_ id: Int) { running[id] = nil }
        var pending: [String] { running.sorted { $0.key < $1.key }.map { $0.value + "()" } }
    }

    private final class Finish {
        var continuation: CheckedContinuation<Outcome, Never>?
        func resume(_ outcome: Outcome) {
            continuation?.resume(returning: outcome)
            continuation = nil
        }
    }
}
