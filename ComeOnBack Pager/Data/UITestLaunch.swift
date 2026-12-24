//
//  UITestLaunch.swift
//  ComeOnBack Pager
//
//  What a UI test hands over when it starts the app: the address of its stand-in server, and
//  a sign-in that is only kept in memory, so that every start is a clean one.
//
//  Debug builds only. `scripts/check-release.sh` fails a release build that knows these names.
//

import Foundation

#if DEBUG
enum UITestLaunch {
    static let server: URL? = value("COB_UITEST_SERVER").flatMap { URL(string: $0) }
    static let tokenStore: TokenStoring? = value("COB_UITEST_TOKEN").map { MemoryTokenStore(token: $0) }

    private static func value(_ name: String) -> String? {
        ProcessInfo.processInfo.environment[name]
    }
}

private final class MemoryTokenStore: TokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: StoredTokens?

    init(token: String) { tokens = StoredTokens(accessToken: token, refreshToken: "ui-test") }

    func load() -> StoredTokens? { lock.withLock { tokens } }
    func save(_ tokens: StoredTokens) { lock.withLock { self.tokens = tokens } }
    func clear() { lock.withLock { tokens = nil } }
}
#endif
