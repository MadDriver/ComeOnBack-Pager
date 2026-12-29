//
//  RefusedLoginTests.swift
//  ComeOnBackPagerTests
//
//  A workstation whose access token is refused renews it once before it gives up its
//  enrollment, and a write goes out again only if it was refused, so that no page is
//  lost or sent twice. The real `AuthManager` does the renewing here.
//

import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class RefusedLoginTests: XCTestCase {
    private let old = StubTokens.make("old")
    private let new = StubTokens.make("new")
    private let unknown = StubResponse.error(401, code: "token_invalid", message: "No.")

    private var server: StubServer!
    private var signIn: StubSignIn!
    private var store: MemoryTokenStore!
    private var signedOut: Counter!
    private var viewModel: PagingViewModel!
    /// How long the network has taken so far.
    private var delay: Counter!
    /// Half an hour from now, whenever the tests run: a time already past is not sent again.
    private var pagedTime = ""

    override func setUp() async throws {
        server = StubServer()
        server.board = BoardJSON.board(controllers: [BoardJSON.controller("CD", "AVAILABLE")], version: 1)
        signIn = StubSignIn(answer: .success(RawTokens(accessToken: new, refreshToken: "R2", expiresIn: 3600)))
        store = MemoryTokenStore(StoredTokens(accessToken: old, refreshToken: "R1"))
        signedOut = Counter()
        delay = Counter()
        let client = server.makeClient(
            auth: AuthManager(oauth: signIn, store: store),
            onForceLogout: { [signedOut] in signedOut!.add() },
            now: { [delay] in Date().addingTimeInterval(TimeInterval(delay!.count)) }
        )
        viewModel = PagingViewModel(api: client)
        await viewModel.refresh()
        pagedTime = viewModel.clock.time(at: Date().addingTimeInterval(30 * 60)).stringValue
    }

    private func pageCD() async -> Bool {
        let person = viewModel.getController(withInitials: "CD")!
        return await viewModel.perform(.page(.controller(person), BeBack(timeString: pagedTime, forPosition: "LC1")))
    }

    func testARefusedPageIsSentAgainWithARenewedLogin() async {
        server.refusals = [old: unknown]

        let sent = await pageCD()

        XCTAssertTrue(sent)
        XCTAssertEqual(server.writes.map(\.token), [old, new])
        XCTAssertEqual(server.writes.map(\.line), Array(repeating: "POST controllers/CD/beback", count: 2))
        XCTAssertEqual(server.writes.map(\.body), Array(repeating: ["time": pagedTime, "forPosition": "LC1"], count: 2))
        XCTAssertEqual(signIn.used, ["R1"])
        XCTAssertEqual(try store.load(), StoredTokens(accessToken: new, refreshToken: "R2"))
        XCTAssertEqual(signedOut.count, 0)
    }

    func testTheBoardStaysUpWhileTheLoginIsRenewed() async {
        server.refusals = [old: unknown]
        server.board = .http(304, "")

        await viewModel.refresh()

        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNotNil(viewModel.getController(withInitials: "CD"))
        XCTAssertEqual(server.boardFetches.suffix(2).map(\.token), [old, new])
        XCTAssertEqual(server.boardFetches.suffix(2).map(\.ifNoneMatch), ["\"1\"", "\"1\""])
        XCTAssertEqual(signedOut.count, 0)
    }

    func testALoginThatIsRefusedOnceRenewedIsSignedOutWithoutALoop() async {
        server.refusals = [old: unknown, new: unknown]

        let sent = await pageCD()

        XCTAssertFalse(sent)
        XCTAssertEqual(server.writes.map(\.token), [old, new])
        XCTAssertEqual(signIn.used, ["R1"])
        XCTAssertEqual(signedOut.count, 1)
    }

    func testALoginThatWillNotBeRenewedIsSignedOut() async {
        server.refusals = [old: unknown]
        signIn.answer = .failure(.refused)

        let sent = await pageCD()

        XCTAssertFalse(sent)
        XCTAssertEqual(server.writes.count, 1)
        XCTAssertNil(try store.load())
        XCTAssertEqual(signedOut.count, 1)
    }

    func testTheLoginIsKeptWhileItCannotBeRenewed() async throws {
        server.refusals = [old: unknown]
        for reason in [OAuthError.network, .server(status: 503), .server(status: 429), .malformedResponse] {
            signIn.answer = .failure(reason)
            let before = server.writes.count

            let sent = await pageCD()

            XCTAssertFalse(sent, "\(reason)")
            XCTAssertEqual(server.writes.count, before + 1, "\(reason)")
            XCTAssertEqual(try store.load()?.refreshToken, "R1", "\(reason)")
            XCTAssertEqual(signedOut.count, 0, "\(reason)")
            let failure = try XCTUnwrap(viewModel.failures.first, "\(reason)")
            XCTAssertFalse(failure.outcomeUnknown, "It was refused, so it did not go out. \(reason)")
        }
    }

    // MARK: - Which answers to a renewal end the enrollment

    /// The real sign-in client reads the answer here.
    private func renewal(answeredWith answer: StubResponse) async throws -> TokenRefreshResult {
        try store.save(StoredTokens(accessToken: old, refreshToken: "R1"))
        let signInServer = StubServer()
        signInServer.write = answer
        let session = signInServer.makeSession(host: OAuthConfig.tokenEndpoint.host!)
        let result = await AuthManager(oauth: URLSessionOAuthClient(session: session), store: store)
            .validAccessToken(previous: old)
        XCTAssertEqual(signInServer.requests.count, 1)
        return result
    }

    private func refusal(_ code: String) -> String { #"{"error":"\#(code)","error_description":"x"}"# }

    func testEveryFinalRefusalOfARenewalEndsTheEnrollment() async throws {
        for status in [400, 401] {
            for code in ["invalid_grant", "invalid_client", "access_denied", "unauthorized_client"] {
                let result = try await renewal(answeredWith: .http(status, refusal(code)))
                guard case .loggedOut = result else { XCTFail("\(status) \(code): \(result)"); continue }
                XCTAssertNil(try store.load(), "\(status) \(code)")
            }
        }
    }

    /// Not even a proxy that says "access denied", or a server that breaks while it refuses.
    func testNoOtherAnswerToARenewalEndsTheEnrollment() async throws {
        let page = "<html><body>access_denied</body></html>"
        let answers: [StubResponse] = [
            .http(400, refusal("server_error")), .http(400, refusal("temporarily_unavailable")),
            .http(400, page), .http(400, ""), .http(401, page), .http(403, page),
            .http(403, refusal("access_denied")), .http(404, page), .http(429, refusal("access_denied")),
            .http(429, refusal("rate_limited")), .http(500, refusal("server_error")),
            .http(500, refusal("invalid_grant")), .http(502, page),
            .http(503, refusal("temporarily_unavailable")), .http(503, "busy"), .http(200, page),
            .http(200, "{}"), .http(200, refusal("invalid_grant")), .offline,
        ]
        for answer in answers {
            let result = try await renewal(answeredWith: answer)
            guard case .failed = result else { XCTFail("\(answer): \(result)"); continue }
            XCTAssertEqual(try store.load()?.refreshToken, "R1", "\(answer)")
        }
    }

    func testARepeatedPageWithoutAnAnswerIsNotSentAThirdTime() async {
        server.refusals = [old: unknown]
        server.write = .offline

        let sent = await pageCD()

        XCTAssertFalse(sent)
        XCTAssertEqual(server.writes.map(\.token), [old, new])
        XCTAssertEqual(viewModel.failures.first?.outcomeUnknown, true)
        XCTAssertEqual(signedOut.count, 0)
    }

    func testRequestsRefusedAtTheSameTimeShareOneRenewal() async {
        server.refusals = [old: unknown]
        let viewModel = viewModel!

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<4 { group.addTask { await viewModel.refresh() } }
        }

        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(signIn.used, ["R1"])
        XCTAssertEqual(signedOut.count, 0)
    }

    func testAnyOtherRefusalIsRenewedToo() async {
        server.refusals = [old: .error(401, code: "token_missing", message: "No.")]

        await viewModel.refresh()

        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(signIn.used, ["R1"])
        XCTAssertEqual(signedOut.count, 0)
    }

    /// Every token looks expired to it, a new one too.
    func testAWorkstationWhoseClockIsAheadDoesNotRenewForTheRepeatedPageAgain() async throws {
        let first = StubTokens.make("first", expiresIn: -60)
        let second = StubTokens.make("second", expiresIn: -60)
        try store.save(StoredTokens(accessToken: first, refreshToken: "R1"))
        signIn.answer = .success(RawTokens(accessToken: second, refreshToken: "R2", expiresIn: 3600))
        server.refusals = [second: unknown]

        _ = await pageCD()

        XCTAssertEqual(server.writes.count, 2)
        XCTAssertEqual(signIn.used, ["R1", "R2"], "Before the page, and once it was refused.")
    }

    // MARK: - An answer that takes long

    /// Another console may have cancelled the page by then, and it would go out again.
    func testAPageIsNotRepeatedOnceTheBoardItWasSentFromIsOld() async throws {
        server.refusals = [old: unknown]
        server.onRefusal = { [delay] _ in delay!.add(11) }

        let sent = await pageCD()

        XCTAssertFalse(sent)
        XCTAssertEqual(server.writes.map(\.token), [old])
        XCTAssertEqual(try store.load()?.refreshToken, "R2", "The login itself is renewed.")
        XCTAssertEqual(signedOut.count, 0)
        let failure = try XCTUnwrap(viewModel.failures.first)
        XCTAssertFalse(failure.outcomeUnknown, "It was refused, so it did not go out.")
        XCTAssertEqual(viewModel.advice(for: failure), .retry)
    }

    func testTheBoardIsFetchedAgainHoweverLongItTook() async {
        server.refusals = [old: unknown]
        server.onRefusal = { [delay] _ in delay!.add(11) }

        await viewModel.refresh()

        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(server.boardFetches.suffix(2).map(\.token), [old, new])
    }

    func testARenewalDoesNotKeepThePersonWaitingLongerThanAnyOtherRequest() async throws {
        let signInServer = StubServer()
        let session = signInServer.makeSession(host: OAuthConfig.tokenEndpoint.host!)
        _ = try? await URLSessionOAuthClient(session: session).refresh(refreshToken: "R1")
        XCTAssertEqual(signInServer.requests.map(\.timeout), [APIConfig.requestTimeout])
    }

    // MARK: - Enrolled as another console while a request is under way

    private let next = StoredTokens(accessToken: StubTokens.make("next", account: "2"), refreshToken: "R9")

    func testTheNextEnrollmentIsNeitherUsedNorEnded() async throws {
        for (refused, sent) in [(old, [old]), (new, [old, new])] {
            try store.save(StoredTokens(accessToken: old, refreshToken: "R1"))
            server.refusals = [old: unknown, new: unknown]
            server.onRefusal = { [store, next] in if $0.token == refused { try? store!.save(next) } }
            let before = server.writes.count

            let done = await pageCD()

            XCTAssertFalse(done)
            XCTAssertEqual(server.writes.dropFirst(before).map(\.token), sent)
            XCTAssertEqual(signedOut.count, 0)
            XCTAssertEqual(try store.load(), next)
            XCTAssertEqual(viewModel.failures.last?.outcomeUnknown, false, "It was refused, so it did not go out.")
        }
    }

    func testARevokedConsoleDoesNotEndTheNextEnrollment() async throws {
        server.refusals = [old: .error(403, code: "forbidden", message: "No.")]
        server.onRefusal = { [store, next] _ in try? store!.save(next) }

        let sent = await pageCD()

        XCTAssertFalse(sent)
        XCTAssertEqual(signedOut.count, 0)
        XCTAssertEqual(try store.load(), next)
        XCTAssertEqual(server.boardFetches.last?.token, next.accessToken, "The board goes on.")
    }

    func testARenewalThatOutlivesItsEnrollmentLeavesTheNextOneAlone() async throws {
        let renewed = signIn.answer
        for answer in [renewed, .failure(.refused)] {
            try store.save(StoredTokens(accessToken: old, refreshToken: "R1"))
            signIn.answer = answer
            signIn.enrollment = RawTokens(accessToken: next.accessToken, refreshToken: next.refreshToken, expiresIn: 3600)
            let ended = Counter()
            let auth = AuthManager(oauth: signIn, store: store, onInvalidated: { ended.add() })
            let before = signIn.used.count
            let renewal = Task { [old] in await auth.validAccessToken(previous: old) }
            while signIn.used.count == before { try await Task.sleep(nanoseconds: 1_000_000) }

            await auth.revokeAndClear()
            _ = await auth.exchange(code: "c", verifier: "v")

            guard case .failed = await renewal.value else { return XCTFail("\(answer)") }
            XCTAssertEqual(try store.load(), next, "\(answer)")
            XCTAssertEqual(ended.count, 0, "\(answer)")
        }
    }

    /// The connection hangs. The page isn't sent, and the renewal still ends well, once.
    func testALongRenewalIsNotWaitedForButFinishes() async throws {
        signIn.takes = 1
        let client = server.makeClient(
            auth: AuthManager(oauth: signIn, store: store), onForceLogout: { [signedOut] in signedOut!.add() }, renewalLimit: 0.2
        )
        viewModel = PagingViewModel(api: client)
        await viewModel.refresh()
        server.refusals = [old: unknown]
        let started = Date()

        let sent = await pageCD()

        XCTAssertFalse(sent)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.9)
        XCTAssertEqual(viewModel.failures.map(\.outcomeUnknown), [false])
        XCTAssertEqual(viewModel.failures.map(\.reason), ["No answer from the server, so nothing was sent."])
        XCTAssertEqual(try store.load()?.accessToken, old)

        while try store.load()?.accessToken == old, Date().timeIntervalSince(started) < 5 {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let sentNow = await pageCD()
        XCTAssertTrue(sentNow)
        XCTAssertEqual(server.writes.map(\.token), [old, new])
        XCTAssertEqual(signIn.used, ["R1"])
        XCTAssertEqual(signedOut.count, 0)
    }

    /// Renewed ahead of time, so the old token still works while that hangs.
    func testAPageGoesOutWhileALoginIsRenewedAheadOfTime() async throws {
        signIn.takes = 1
        let soon = StubTokens.make("soon", expiresIn: 20)
        try store.save(StoredTokens(accessToken: soon, refreshToken: "R1"))
        let client = server.makeClient(auth: AuthManager(oauth: signIn, store: store), renewalLimit: 0.2)
        viewModel = PagingViewModel(api: client)
        await viewModel.refresh()
        let sent = await pageCD()
        XCTAssertTrue(sent)
        XCTAssertEqual(server.writes.map(\.token), [soon])
    }

    /// The sign-in is renewed ahead of time, so the old token would still be accepted.
    func testNothingGoesOutOnceSignedOutDuringTheWait() async throws {
        let soon = StubTokens.make("soon", expiresIn: 20)
        for enrollsAgain in [false, true] {
            signIn.takes = 1
            signIn.enrollment = RawTokens(accessToken: next.accessToken, refreshToken: next.refreshToken, expiresIn: 3600)
            try store.save(StoredTokens(accessToken: soon, refreshToken: "R1"))
            let auth = AuthManager(oauth: signIn, store: store)
            viewModel = PagingViewModel(api: server.makeClient(auth: auth, renewalLimit: 0.6))
            await viewModel.refresh()
            // The renewal that the board asked for hangs, and the page waits for it as well.
            let page = Task { await pageCD() }
            try await Task.sleep(nanoseconds: 100_000_000)
            await auth.revokeAndClear()
            if enrollsAgain { _ = await auth.exchange(code: "c", verifier: "v") }
            let sent = await page.value
            XCTAssertFalse(sent)
            XCTAssertEqual(server.writes.map(\.token), [], "Enrolls again: \(enrollsAgain)")
        }
    }

    func testARenewalDoesNotUndoASignOut() async throws {
        let auth = AuthManager(oauth: signIn, store: store)
        let renewal = Task { [old] in await auth.validAccessToken(previous: old) }
        while signIn.used.isEmpty { try await Task.sleep(nanoseconds: 1_000_000) }

        await auth.revokeAndClear()
        _ = await renewal.value

        XCTAssertNil(try store.load())
    }
}

/// The sign-in server: remembers the refresh tokens it was shown, and takes a moment.
private final class StubSignIn: OAuthTokenClient, @unchecked Sendable {
    private let lock = NSLock()
    private var shown: [String] = []
    private var result: Result<RawTokens, OAuthError>
    private var enrolled: RawTokens?
    private var duration = 0.1

    init(answer: Result<RawTokens, OAuthError>) { result = answer }

    var used: [String] { lock.withLock { shown } }
    var answer: Result<RawTokens, OAuthError> {
        get { lock.withLock { result } }
        set { lock.withLock { result = newValue } }
    }

    /// In seconds.
    var takes: TimeInterval {
        get { lock.withLock { duration } }
        set { lock.withLock { duration = newValue } }
    }

    /// What enrolling gives; nil fails it.
    var enrollment: RawTokens? {
        get { lock.withLock { enrolled } }
        set { lock.withLock { enrolled = newValue } }
    }

    func refresh(refreshToken: String) async throws -> RawTokens {
        lock.withLock { shown.append(refreshToken) }
        try await Task.sleep(nanoseconds: UInt64(takes * 1_000_000_000))
        return try answer.get()
    }
    func exchangeCode(code: String, verifier: String) async throws -> RawTokens {
        guard let enrollment else { throw OAuthError.network }
        return enrollment
    }
    func revoke(refreshToken: String) async throws {}
}

private final class MemoryTokenStore: TokenStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: StoredTokens?

    init(_ tokens: StoredTokens) { self.tokens = tokens }

    func load() throws -> StoredTokens? { lock.withLock { tokens } }
    func save(_ tokens: StoredTokens) throws { lock.withLock { self.tokens = tokens } }
    func clear() throws { lock.withLock { tokens = nil } }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int { lock.withLock { value } }
    func add(_ amount: Int = 1) { lock.withLock { value += amount } }
}
