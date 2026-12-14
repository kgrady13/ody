@preconcurrency import DomainParser
import Foundation

extension URL {
    private static let signInLabels: Set = [
        "myaccount", "profile", "account", "accounts", "signin", "user", "email", "secure", "login", "id", "auth",
    ]
    /// As Arc, which bundles this package at 1.0.0 and reads its list in full.
    private static let domainParser = try? DomainParser(quickParsing: false)

    private var hostLabels: [String] { host?.split(separator: ".").map(String.init) ?? [] }
    private var registrableDomain: String? { host.flatMap { Self.domainParser?.parse(host: $0)?.domain } }

    /// Arc's `URL.isKnownAuthFlowURL(from:)`: its nine rules, any of which is enough.
    func isKnownAuthFlowURL(from source: URL) -> Bool {
        let path = pathComponents
        let labels = hostLabels
        let domain = registrableDomain
        let hasOAuthPath = path.contains { $0.hasPrefix("oauth") }
        let rules = [
            domain != nil && domain == source.registrableDomain
                && (path.contains("login") || !Self.signInLabels.isDisjoint(with: labels)),
            source.host != nil && labels.first == "console" && labels.dropFirst().elementsEqual(source.hostLabels),
            host == "accounts.google.com",
            host == "appleid.apple.com" && path.dropFirst().first == "auth",
            host?.contains("oauth") == true || hasOAuthPath,
            domain == "okta.com",
            domain == "google.com" && path.last == "acs",
            host == "login.microsoftonline.com" && hasOAuthPath || host == "login.live.com" && path.last == "post.srf",
            source.host?.hasSuffix(".atlassian.net") == true
                && absoluteString.hasPrefix("https://id.atlassian.com/login"),
        ]
        return rules.contains(true)
    }
}
