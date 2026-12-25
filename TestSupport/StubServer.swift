//
//  StubServer.swift
//  Shared by the unit tests and the UI tests
//
//  The stand-in for the v3 API: it records every request and gives the answers a test has
//  set. It has no rules of its own. `StubProtocol` puts it inside the app's process for the
//  unit tests, `LocalServer` behind a real port for the UI tests.
//

import Foundation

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

    func answer(_ request: RecordedRequest) -> StubResponse {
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
        return response
    }
}

/// An unsigned token for the made-up facility TST, valid for an hour.
let stubAccessToken = makeStubToken("1")

func makeStubToken(_ id: String, account: String = "1", expiresIn: Int = 3600) -> String {
    let expiry = Int(Date().timeIntervalSince1970) + expiresIn
    let payload = Data(#"{"roles":["console:TST"],"exp":\#(expiry),"jti":"\#(id)","sub":"\#(account)"}"#.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    return "e30.\(payload).sig"
}
