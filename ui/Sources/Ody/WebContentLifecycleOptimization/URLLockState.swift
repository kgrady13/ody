import Foundation

/// Arc's `URLLockState` of a web content: while a sign-in has it unlocked, a pinned tab's links all navigate in place.
enum URLLockState: Equatable {
    case intrinsic
    case unlockedForAuthenticationFlow(entryURL: URL)

    /// As Arc's `onWebContentURLUpdated` works it out, from the address the page leaves. `savedURL` is a pinned
    /// tab's or a Favorite's.
    func updated(from old: URL?, to new: URL?, savedURL: URL?) -> URLLockState {
        switch self {
        case .intrinsic:
            guard let old, let new, old.host != new.host, new.isKnownAuthFlowURL(from: old) else { return self }
            return .unlockedForAuthenticationFlow(entryURL: old)
        case .unlockedForAuthenticationFlow(let entryURL):
            guard let host = new?.host, host == entryURL.host || host == savedURL?.host else { return self }
            return .intrinsic
        }
    }
}
