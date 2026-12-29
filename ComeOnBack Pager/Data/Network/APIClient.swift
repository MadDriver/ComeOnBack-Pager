//
//  APIClient.swift
//  ComeOnBack Pager
//
//  The v3 **console** network client — one authenticated request choke point over
//  `URLSession` on `{baseURL}/api/v3/{facility}[/…]`, plus the typed console surface
//  (facility status, sign in/out, page, position, acknowledge-on-behalf). Replaces
//  the v1 `API` class (hardcoded host, initials-in-body auth, stringly errors).
//
//  Design mirrors the iOS app's network layer, adapted for the console:
//
//  - **Bearer inject + proactive refresh.** Every request carries
//    `Authorization: Bearer <token>` from `AuthManager`; when the access token is
//    within `proactiveRefreshWindow` of `exp` we rotate first (single-flight) so the
//    request rarely races a 401.
//  - **401 refresh-retry-once.** On any 401 the login is renewed (`AuthManager`'s
//    single-flight refresh) and the request repeated, once. That includes
//    `token_invalid`: a new token may be accepted where the old one wasn't. A write can
//    be repeated, because the token is checked before anything is done. The workstation
//    has to enroll again if the renewal is refused, or if the renewed login is refused
//    as well. A renewal that fails for any other reason keeps the login.
//  - **Choke point.** Non-401 errors decode the envelope once and map centrally:
//    410 → `.upgradeRequired` (raises `AppLockState.upgradeRequired`); 403 → console
//    revoked (the kill switch) → force re-enroll (mirrors the web console's "a 403
//    won't heal by retrying"); 404/409 → typed refetch errors.
//  - **Conditional status GET.** `getStatus(etag:)` sends `If-None-Match`; a **304
//    is a normal `.notModified` result, not an error**, so a fast poll costs almost
//    nothing.
//  - **Facility from the token.** The `{facility}` segment is the console role's
//    facility, decoded from the JWT — never user input.
//

import Foundation

/// The token surface `APIClient` consumes. A protocol so the client is unit-testable
/// with a lightweight fake, while the app injects the real `AuthManager` actor (whose
/// single-flight rotating refresh already ships and must not be duplicated).
protocol AccessTokenProviding: Sendable {
    /// The stored access token, if any, without refreshing.
    func currentAccessToken() async -> String?
    /// A valid access token, refreshing under single-flight if needed. `previous` is
    /// the token that was found stale/rejected (so a concurrent rotation is detected).
    func validAccessToken(previous: String?) async -> TokenRefreshResult
}

// `AuthManager`'s synchronous `currentAccessToken()` witnesses the async requirement
// (cross-actor access adds the `await`); `validAccessToken(previous:)` matches directly.
extension AuthManager: AccessTokenProviding {}

/// The `{"results": […]}` wrapper the send-message route returns.
private struct SendResultsEnvelope: Decodable {
    let results: [SendResult]
}

/// The new marks in the answer to a write that sent `seen`.
private struct SeenEnvelope: Decodable {
    let seen: Seen
}

/// The answer to a pairing that sent `seen`.
struct NewTeam: Decodable {
    let id: Int
    let seen: Seen
}

/// The result of a conditional facility-status GET.
enum StatusResult {
    /// A 200: the fresh facility payload and its new ETag (nil if the server sent none).
    /// `serverTime` is the server's clock, nil if it didn't say.
    case modified(Facility, etag: String?, serverTime: Date?)
    /// A 304: nothing changed since the sent ETag — keep the cached board.
    case notModified(serverTime: Date?)
}

final class APIClient: @unchecked Sendable {
    private let baseURL: URL
    private let session: URLSession
    private let auth: AccessTokenProviding
    /// Raise a terminal, app-wide lock (410 upgrade). Hops to the main actor in the
    /// app; records in tests.
    private let onLock: @Sendable (AppLockState) -> Void
    /// Force re-enroll on an unrecoverable 401 or a revoked console (403). Gets the access
    /// token that was refused, nil if there was none.
    private let onForceLogout: @Sendable (String?) -> Void
    private let now: @Sendable () -> Date
    private let renewalLimit: TimeInterval

    // `@unchecked Sendable` is sound: every stored property is a `let` of a
    // concurrency-safe type (URL, URLSession, the `AuthManager` actor, `@Sendable`
    // closures). Decoding uses a fresh `JSONDecoder` per call.

    init(
        baseURL: URL = APIConfig.baseURL,
        session: URLSession = .shared,
        auth: AccessTokenProviding,
        onLock: @escaping @Sendable (AppLockState) -> Void = { _ in },
        onForceLogout: @escaping @Sendable (String?) -> Void = { _ in },
        now: @escaping @Sendable () -> Date = { Date() },
        renewalLimit: TimeInterval = APIConfig.renewalLimit
    ) {
        self.baseURL = baseURL
        self.session = session
        self.auth = auth
        self.onLock = onLock
        self.onForceLogout = onForceLogout
        self.now = now
        self.renewalLimit = renewalLimit
    }

    // MARK: - Console surface (all initials/team-explicit — the token has no identity)

    /// `GET /api/v3/{fac}` with conditional `If-None-Match`. 200 → decode the facility
    /// board; 304 → `.notModified` (not an error).
    func getStatus(etag: String?) async throws -> StatusResult {
        var headers: [String: String] = [:]
        if let etag { headers["If-None-Match"] = etag }
        let (data, http) = try await perform(path: "", method: "GET", extraHeaders: headers)
        let serverTime = HTTPTime.date(from: http.value(forHTTPHeaderField: "Date"))
        if http.statusCode == 304 { return .notModified(serverTime: serverTime) }
        if (200..<300).contains(http.statusCode) {
            let facility = try decodeFacility(data)
            return .modified(facility, etag: http.value(forHTTPHeaderField: "Etag"), serverTime: serverTime)
        }
        throw mapError(status: http.statusCode, data: data)
    }

    // Every write below takes `seen`, what was on screen when it was decided: 409 `changed` if
    // something in it is different by now. It returns the new marks of what it touched and what
    // was as seen. Nil without `seen`, or from an older server, which ignores it.

    /// `POST /controllers/signin {"initials":[…]}` — batch; per-initials results
    /// ignored (the board refetch reflects the truth).
    func signIn(initials: [String], seen: Seen? = nil) async throws -> Seen? {
        try await write(path: "controllers/signin", method: "POST", body: ["initials": initials], seen: seen)
    }

    /// `POST /controllers/signout {"initials":[…]}` — batch.
    func signOut(initials: [String], seen: Seen? = nil) async throws -> Seen? {
        try await write(path: "controllers/signout", method: "POST", body: ["initials": initials], seen: seen)
    }

    /// `POST /controllers/{initials}/beback {time, forPosition?}` — page (201).
    func submitBeBack(initials: String, time: String, forPosition: String?, seen: Seen? = nil) async throws -> Seen? {
        try await write(
            path: "controllers/\(pathSafe(initials))/beback", method: "POST", body: pageBody(time, forPosition), seen: seen
        )
    }

    /// `DELETE /controllers/{initials}/beback` — cancel a page.
    func removeBeBack(initials: String, seen: Seen? = nil) async throws -> Seen? {
        try await write(path: "controllers/\(pathSafe(initials))/beback", method: "DELETE", seen: seen)
    }

    /// `POST /controllers/{initials}/position {position?, since?}` — move on position. With
    /// `since`, their time there counts from then instead of now; older servers ignore it.
    func moveOnPosition(
        initials: String, position: String?, seen: Seen? = nil, since: Date? = nil
    ) async throws -> Seen? {
        let body = positionBody(position, since: since.map(ISO8601Time.string))
        return try await write(path: "controllers/\(pathSafe(initials))/position", method: "POST", body: body, seen: seen)
    }

    /// `DELETE /controllers/{initials}/position` — move off position. Somebody who was off
    /// already isn't in the answer.
    func moveOffPosition(initials: String, seen: Seen? = nil) async throws -> Seen? {
        try await write(path: "controllers/\(pathSafe(initials))/position", method: "DELETE", seen: seen)
    }

    /// `POST /controllers/{initials}/beback/acknowledge {time, forPosition?}` — acknowledge
    /// on behalf of an unregistered controller (M0 console route). The body is the page that
    /// was on screen: 409 `recall_changed` if its time is no longer the current one. Older
    /// servers ignore the body.
    func ackBeBack(initials: String, time: String, forPosition: String?, seen: Seen? = nil) async throws -> Seen? {
        try await write(
            path: "controllers/\(pathSafe(initials))/beback/acknowledge", method: "POST",
            body: pageBody(time, forPosition), seen: seen
        )
    }

    private func pageBody(_ time: String, _ forPosition: String?) -> [String: Any] {
        var body: [String: Any] = ["time": time]
        if let forPosition { body["forPosition"] = forPosition }
        return body
    }

    private func positionBody(_ position: String?, since: Any?) -> [String: Any] {
        var body: [String: Any] = [:]
        if let position { body["position"] = position }
        if let since { body["since"] = since }
        return body
    }

    // MARK: - R2 console surface: canned messages

    /// `GET /messages` — the canned-message definitions for the send UI.
    func listMessages() async throws -> [CannedMessage] {
        let data = try await send(path: "messages", method: "GET")
        return try decode([CannedMessage].self, from: data)
    }

    /// `POST /messages/send {"messageId", "initials":[…]}` — fire-and-forget; returns
    /// the per-recipient outcomes (`sent` / `no_devices`).
    func sendMessage(messageId: Int, initials: [String]) async throws -> [SendResult] {
        let data = try await send(
            path: "messages/send", method: "POST",
            body: ["messageId": messageId, "initials": initials]
        )
        return try decode(SendResultsEnvelope.self, from: data).results
    }

    // MARK: - R2 console surface: training teams

    /// `POST /teams {"ojti","trainee"}` — pair a team (201). 409 if either isn't
    /// signed in / already teamed. The trainee goes wherever the instructor is, and is paged if
    /// the instructor is. Returns the team only if `seen` was sent and understood.
    func createTeam(ojti: String, trainee: String, seen: Seen? = nil) async throws -> NewTeam? {
        let body = ["ojti": ojti, "trainee": trainee]
        let data = try await send(path: "teams", method: "POST", body: with(seen, body))
        return try? JSONDecoder().decode(NewTeam.self, from: data)
    }

    /// `POST /teams/{id}/since {since}` — when their time where they are now started, by
    /// initials. Nothing else changes, and no phone is told.
    func changeTeamSince(id: Int, since: [String: Date], seen: Seen) async throws -> Seen? {
        try await write(
            path: "teams/\(id)/since", method: "POST", body: ["since": since.mapValues(ISO8601Time.string)], seen: seen
        )
    }

    /// `DELETE /teams/{id}` — split. A trainee on position also goes off it, and a paged
    /// one's page is cancelled; the instructor stays as they are. Older servers move nobody.
    func splitTeam(id: Int, seen: Seen? = nil) async throws -> Seen? {
        try await write(path: "teams/\(id)", method: "DELETE", seen: seen)
    }

    /// `POST /teams/{id}/beback {time, forPosition?}` — page both members (201).
    func pageTeam(id: Int, time: String, forPosition: String?, seen: Seen? = nil) async throws -> Seen? {
        try await write(path: "teams/\(id)/beback", method: "POST", body: pageBody(time, forPosition), seen: seen)
    }

    /// `DELETE /teams/{id}/beback` — cancel the team's page.
    func cancelTeamPage(id: Int, seen: Seen? = nil) async throws -> Seen? {
        try await write(path: "teams/\(id)/beback", method: "DELETE", seen: seen)
    }

    /// `POST /teams/{id}/position {position?, since?}` — move both members on position.
    /// `since` is by initials: they may have been paired while on position already.
    func moveTeamOnPosition(
        id: Int, position: String?, seen: Seen? = nil, since: [String: Date]? = nil
    ) async throws -> Seen? {
        let body = positionBody(position, since: since?.mapValues(ISO8601Time.string))
        return try await write(path: "teams/\(id)/position", method: "POST", body: body, seen: seen)
    }

    /// `DELETE /teams/{id}/position` — move both members off position.
    func moveTeamOffPosition(id: Int, seen: Seen? = nil) async throws -> Seen? {
        try await write(path: "teams/\(id)/position", method: "DELETE", seen: seen)
    }

    // MARK: - R2 console surface: planned positions

    /// `POST /positions/planned {position, time, overwrite?}` — create (201). A 409
    /// (`.conflict`) means one already exists for the position — retry with overwrite.
    func createPlanned(position: String, time: String, overwrite: Bool, seen: Seen? = nil) async throws -> Seen? {
        var body: [String: Any] = ["position": position, "time": time]
        if overwrite { body["overwrite"] = true }
        return try await write(path: "positions/planned", method: "POST", body: body, seen: seen)
    }

    /// `POST /positions/planned/{id}/assign` — assign a controller **or** a team (exactly
    /// one) and page them in one action; `adoptExistingBeBack` reconciles a direct page.
    func assignPlanned(
        id: Int, controllerInitials: String? = nil, teamId: Int? = nil,
        adoptExistingBeBack: Bool = false, seen: Seen? = nil
    ) async throws -> Seen? {
        var body: [String: Any] = [:]
        if let controllerInitials { body["controllerInitials"] = controllerInitials }
        if let teamId { body["teamId"] = teamId }
        if adoptExistingBeBack { body["adoptExistingBeBack"] = true }
        return try await write(path: "positions/planned/\(id)/assign", method: "POST", body: body, seen: seen)
    }

    /// `DELETE /positions/planned/{id}` — cancel the entry (cascades any page it made).
    func cancelPlanned(id: Int, seen: Seen? = nil) async throws -> Seen? {
        try await write(path: "positions/planned/\(id)", method: "DELETE", seen: seen)
    }

    // MARK: - Authenticated request choke point

    /// A write to the board, and the new marks from its answer.
    private func write(path: String, method: String, body: [String: Any]? = nil, seen: Seen?) async throws -> Seen? {
        let data = try await send(path: path, method: method, body: with(seen, body))
        return (try? JSONDecoder().decode(SeenEnvelope.self, from: data))?.seen
    }

    private func with(_ seen: Seen?, _ body: [String: Any]?) -> [String: Any]? {
        guard let seen else { return body }
        return (body ?? [:]).merging(["seen": seen.json]) { own, _ in own }
    }

    /// The mutation flavor: run through `perform`, return the 2xx body or map the
    /// error. Empty-body POSTs send `{}` (contract §3).
    @discardableResult
    private func send(
        path: String,
        method: String,
        body: [String: Any]? = nil
    ) async throws -> Data {
        let (data, http) = try await perform(path: path, method: method, body: body)
        if (200..<300).contains(http.statusCode) { return data }
        throw mapError(status: http.statusCode, data: data)
    }

    /// Attach the Bearer token, proactively refresh near expiry, execute, and on a 401
    /// refresh + retry **once**, a write only if it hasn't taken too long by then.
    /// Returns `(data, response)` for any status the caller must interpret (2xx, 304,
    /// 4xx/5xx); only the 401 handshake and the end of a refused login are resolved here.
    private func perform(
        path: String,
        method: String,
        body: [String: Any]? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> (Data, HTTPURLResponse) {
        let started = now()
        var token = try await currentToken()

        // Proactive refresh: rotate ahead of a near-expiry 401 (single-flight). A
        // transient failure keeps the stale token — the reactive 401 path handles it.
        if let expiry = JWTDecoder.claims(from: token)?.expiry,
           expiry.timeIntervalSinceNow < APIConfig.proactiveRefreshWindow {
            // Half the time: the token still works, and what is asked for has to go out as well.
            switch await renewal(of: token, within: renewalLimit / 2) {
            case .refreshed(let fresh): token = try sameEnrollment(fresh, as: token)
            case .loggedOut: onForceLogout(token); throw APIError.unauthorized
            case .failed:
                // Signed out during the wait, or enrolled as another console: nothing may go out.
                guard let current = await auth.currentAccessToken() else { throw Self.enrollmentChanged }
                token = try sameEnrollment(current, as: token)
            }
        }

        var answer = try await execute(path: path, method: method, body: body, extraHeaders: extraHeaders, token: token)
        if answer.1.statusCode == 401 {
            token = try await renew(refused: token, within: renewalLimit)
            // By now another console may have undone what this write is about.
            guard method == "GET" || now().timeIntervalSince(started) <= APIConfig.boardMaxAge else {
                throw APIError.transient("No answer from the server, so nothing was sent.")
            }
            answer = try await execute(path: path, method: method, body: body, extraHeaders: extraHeaders, token: token)
        }

        let status = answer.1.statusCode
        if status == 401 || status == 403 {
            guard try await currentToken() == token else { throw Self.enrollmentChanged }
            onForceLogout(token)
        }
        if status == 401 { throw APIError.unauthorized }
        return answer
    }

    /// The workstation may have been enrolled again while a request was under way. The
    /// request must neither go out for another console nor end its enrollment.
    private static let enrollmentChanged = APIError.transient("Could not refresh session.")

    private func currentToken() async throws -> String {
        guard let token = await auth.currentAccessToken() else {
            onForceLogout(nil)
            throw APIError.unauthorized
        }
        return token
    }

    private func sameEnrollment(_ token: String, as before: String) throws -> String {
        guard JWTDecoder.claims(from: token)?.subject == JWTDecoder.claims(from: before)?.subject else {
            throw Self.enrollmentChanged
        }
        return token
    }

    private func renew(refused token: String, within limit: TimeInterval) async throws -> String {
        switch await renewal(of: token, within: limit) {
        case .refreshed(let fresh):
            return try sameEnrollment(fresh, as: token)
        case .loggedOut:
            onForceLogout(token)
            throw APIError.unauthorized
        case .failed(let message):
            throw APIError.transient(message)
        }
    }

    /// Waits no longer than `limit`, but never stops the renewal itself: the server may have
    /// replaced the refresh token already, and then the answer is the only way to the next one.
    private func renewal(of token: String, within limit: TimeInterval) async -> TokenRefreshResult {
        let (answers, answer) = AsyncStream.makeStream(of: TokenRefreshResult.self)
        Task { [auth] in answer.yield(await auth.validAccessToken(previous: token)) }
        let timeout = Task {
            try await Task.sleep(nanoseconds: UInt64(max(0, limit) * 1_000_000_000))
            answer.yield(.failed(message: "No answer from the server, so nothing was sent."))
        }
        defer { timeout.cancel() }
        for await first in answers { return first }
        return .failed(message: "Could not refresh session.") // cancelled
    }

    /// Resolve the facility from the token and send the request once.
    private func execute(
        path: String,
        method: String,
        body: [String: Any]?,
        extraHeaders: [String: String],
        token: String
    ) async throws -> (Data, HTTPURLResponse) {
        guard let facility = facility(from: token) else {
            onForceLogout(token)
            throw APIError.unauthorized
        }

        let request = buildRequest(
            facility: facility, path: path, method: method,
            body: body, token: token, extraHeaders: extraHeaders
        )

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse else { throw APIError.transport }
        return (data, http)
    }

    // MARK: - Choke point

    /// Decode the envelope once, raise any terminal side effect, and return the typed
    /// error. 410 → upgrade lock; a 403 has already ended the login in `perform`.
    private func mapError(status: Int, data: Data) -> APIError {
        let body = APIErrorEnvelope.body(from: data)
        let code = body?.code
        let message = body?.message

        if status == 410 { onLock(.upgradeRequired) }

        switch status {
        case 403: return .forbidden(code: code, message: message)
        case 404: return .notFound(message: message)
        case 409: return .conflict(code: code, message: message, current: body?.current)
        case 410: return .upgradeRequired
        default: return .server(status: status, code: code, message: message)
        }
    }

    // MARK: - Plumbing

    /// The console role's facility, decoded from the JWT (never user input).
    private func facility(from token: String) -> String? {
        guard let claims = JWTDecoder.claims(from: token) else { return nil }
        return consoleFacility(from: claims)
    }

    private func buildRequest(
        facility: String,
        path: String,
        method: String,
        body: [String: Any]?,
        token: String,
        extraHeaders: [String: String]
    ) -> URLRequest {
        // The status endpoint is `/api/v3/{facility}` with NO trailing slash (Flask
        // 404s the slashed form); sub-resources append `/{path}`.
        let base = "\(baseURL.absoluteString)/api/v3/\(facility)"
        let url = URL(string: path.isEmpty ? base : "\(base)/\(path)")!
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = APIConfig.requestTimeout
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (field, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: field)
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        } else if method == "POST" {
            // Empty-body POSTs send `{}` (contract §3).
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("{}".utf8)
        }
        return request
    }

    private func decodeFacility(_ data: Data) throws -> Facility {
        try decode(Facility.self, from: data)
    }

    /// Decode a 2xx body into `T`, mapping any failure to `.decoding`. Fresh decoder
    /// per call: `APIClient` is concurrency-safe and a shared `JSONDecoder` is NOT safe
    /// across concurrent `.decode()`. Dates parse leniently inside the models, so no
    /// date strategy is set here.
    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding
        }
    }

    /// Percent-encode an initials path segment (defensive — initials are A–Z, but a
    /// stray character must not break the path or inject a segment).
    private func pathSafe(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: .cobURLPathSegment) ?? segment
    }
}

private extension CharacterSet {
    /// Unreserved path-segment characters (percent-encode `/`, `?`, `#`, etc.).
    static let cobURLPathSegment: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()
}
