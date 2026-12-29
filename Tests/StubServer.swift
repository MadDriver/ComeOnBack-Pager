//
//  StubServer.swift
//  ComeOnBackPagerTests
//
//  An in-process stand-in for the v3 API: a `URLProtocol` that records every request and
//  answers from a handler, so tests exercise the real `APIClient` without a network.
//

import Foundation
@testable import ComeOnBack_Pager

struct RecordedRequest: Equatable {
    let method: String
    /// Path below `/api/v3/TST`, e.g. `controllers/AB/beback`; empty for the board itself.
    let path: String
    let body: NSDictionary
    let ifNoneMatch: String?
    let timeout: TimeInterval
    let token: String?

    /// "POST controllers/AB/beback"
    var line: String { "\(method) \(path)" }
}

enum StubResponse {
    case http(Int, String, headers: [String: String] = [:])
    case offline

    static func error(_ status: Int, code: String, message: String) -> StubResponse {
        .http(status, #"{"error":{"code":"\#(code)","message":"\#(message)"}}"#)
    }
    static let ok = StubResponse.http(200, "{}")
}

final class StubServer: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [RecordedRequest] = []
    private var boardResponse: StubResponse = .http(200, #"{"name":"Test","areas":[]}"#)
    private var writeResponse: StubResponse = .ok
    private var gate: DispatchSemaphore?
    private var boardGateValue: DispatchSemaphore?
    private var writeAnswer: (@Sendable (RecordedRequest) -> StubResponse)?
    private var writeHook: (@Sendable () -> Void)?
    private var refusedTokens: [String: StubResponse] = [:]
    private var refusalHook: (@Sendable (RecordedRequest) -> Void)?

    /// The answer to `GET /api/v3/TST`.
    var board: StubResponse {
        get { lock.withLock { boardResponse } }
        set { lock.withLock { boardResponse = newValue } }
    }
    /// The answer to every other request.
    var write: StubResponse {
        get { lock.withLock { writeResponse } }
        set { lock.withLock { writeResponse = newValue } }
    }
    /// When set, the answer to a write depends on what it says; `write` counts no more.
    var answerWrite: (@Sendable (RecordedRequest) -> StubResponse)? {
        get { lock.withLock { writeAnswer } }
        set { lock.withLock { writeAnswer = newValue } }
    }
    /// When set, a write waits for a signal before it is answered.
    var writeGate: DispatchSemaphore? {
        get { lock.withLock { gate } }
        set { lock.withLock { gate = newValue } }
    }

    /// When set, a board fetch is answered with the board as it was when the fetch
    /// arrived, but only after a signal.
    var boardGate: DispatchSemaphore? {
        get { lock.withLock { boardGateValue } }
        set { lock.withLock { boardGateValue = newValue } }
    }
    /// Runs when a write arrives, to change the board as the real server would even if
    /// its reply is then lost.
    var onWrite: (@Sendable () -> Void)? {
        get { lock.withLock { writeHook } }
        set { lock.withLock { writeHook = newValue } }
    }

    /// The answers to requests with these tokens, given before anything is carried out.
    var refusals: [String: StubResponse] {
        get { lock.withLock { refusedTokens } }
        set { lock.withLock { refusedTokens = newValue } }
    }
    /// Runs before a refusal is sent, for what happens while the request is under way.
    var onRefusal: (@Sendable (RecordedRequest) -> Void)? {
        get { lock.withLock { refusalHook } }
        set { lock.withLock { refusalHook = newValue } }
    }

    var requests: [RecordedRequest] { lock.withLock { recorded } }
    var writes: [RecordedRequest] { requests.filter { !$0.path.isEmpty } }
    var boardFetches: [RecordedRequest] { requests.filter { $0.path.isEmpty } }

    fileprivate func answer(_ request: RecordedRequest) -> StubResponse {
        if let refusal = request.token.flatMap({ refusals[$0] }) {
            lock.withLock { recorded.append(request) }
            onRefusal?(request)
            return refusal
        }
        if request.path.isEmpty {
            let (response, gate) = lock.withLock {
                recorded.append(request)
                return (boardResponse, boardGateValue)
            }
            gate?.wait()
            return response
        }
        onWrite?()
        let (response, gate) = lock.withLock {
            recorded.append(request)
            return (writeResponse, self.gate)
        }
        gate?.wait()
        return answerWrite?(request) ?? response
    }

    func makeClient(
        auth: AccessTokenProviding = StubTokens(),
        onForceLogout: @escaping @Sendable () -> Void = {},
        now: @escaping @Sendable () -> Date = { Date() },
        renewalLimit: TimeInterval = 10
    ) -> APIClient {
        let host = UUID().uuidString.lowercased() + ".test"
        return APIClient(
            baseURL: URL(string: "https://\(host)")!,
            session: makeSession(host: host),
            auth: auth,
            onForceLogout: { _ in onForceLogout() },
            now: now,
            renewalLimit: renewalLimit
        )
    }

    /// A session in which this server answers for `host`.
    func makeSession(host: String) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        // The protocol class is instantiated by URLSession, so the server is found by host.
        StubProtocol.register(self, host: host)
        return URLSession(configuration: configuration)
    }
}

final class StubProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var servers: [String: StubServer] = [:]

    static func register(_ server: StubServer, host: String) {
        lock.withLock { servers[host] = server }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let server = Self.lock.withLock { Self.servers[url.host!]! }
        let prefix = "/api/v3/TST"
        let path = url.path.hasPrefix(prefix)
            ? String(url.path.dropFirst(prefix.count).drop { $0 == "/" })
            : url.path
        let body = (try? JSONSerialization.jsonObject(with: Self.bodyData(of: request))) as? NSDictionary
        let recorded = RecordedRequest(
            method: request.httpMethod ?? "",
            path: path,
            body: body ?? [:],
            ifNoneMatch: request.value(forHTTPHeaderField: "If-None-Match"),
            timeout: request.timeoutInterval,
            token: request.value(forHTTPHeaderField: "Authorization").map { String($0.dropFirst("Bearer ".count)) }
        )

        // Off URLSession's loading thread, because a gated answer blocks.
        DispatchQueue.global().async { [self] in
            switch server.answer(recorded) {
            case .offline:
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            case .http(let status, let text, let headers):
                let response = HTTPURLResponse(
                    url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers
                )!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(text.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
        }
    }

    /// URLSession hands a protocol the body as a stream, never as `httpBody`.
    private static func bodyData(of request: URLRequest) -> Data {
        guard let stream = request.httpBodyStream else { return request.httpBody ?? Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(buffer, count: count)
        }
        return data
    }
}

/// An unsigned token for the made-up facility TST, valid for an hour.
struct StubTokens: AccessTokenProviding {
    var refresh: TokenRefreshResult = .failed(message: "No refresh in this test.")

    static let token = make("1")

    static func make(_ id: String, account: String = "1", expiresIn: Int = 3600) -> String {
        let expiry = Int(Date().timeIntervalSince1970) + expiresIn
        let payload = Data(#"{"roles":["console:TST"],"exp":\#(expiry),"jti":"\#(id)","sub":"\#(account)"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "e30.\(payload).sig"
    }

    func currentAccessToken() async -> String? { Self.token }
    func validAccessToken(previous: String?) async -> TokenRefreshResult { refresh }
}
