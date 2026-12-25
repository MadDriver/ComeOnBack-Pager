//
//  LocalServer.swift
//  ComeOnBackPagerUITests
//
//  Puts a `StubServer` behind a real port. A simulator shares the Mac's network, so the app
//  reaches it at localhost, through its own `URLSession` and over a real connection. That is
//  also how an answer can get lost here: the connection closes without one.
//

import Foundation
import Network

final class LocalServer: @unchecked Sendable {
    let stub = StubServer()
    let url: URL

    private let listener: NWListener
    private let queue = DispatchQueue(label: "LocalServer")
    private let lock = NSLock()
    private var problems: [String] = []

    /// Requests the app should not have made, such as one without its sign-in.
    var unexpected: [String] { lock.withLock { problems } }

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters)

        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed: ready.signal()
            default: break
            }
        }
        // Nobody can know the port yet, so nothing is turned away by this.
        listener.newConnectionHandler = { $0.cancel() }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 10) == .success, let port = listener.port else {
            throw URLError(.cannotConnectToHost)
        }
        url = URL(string: "http://localhost:\(port.rawValue)")!
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return connection.cancel() }
            connection.start(queue: queue)
            receive(on: connection, after: Data())
        }
    }

    func stop() { listener.cancel() }

    private func receive(on connection: NWConnection, after earlier: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            let received = earlier + (data ?? Data())
            if let request = HTTPRequest(received) {
                // Off the network queue, because a held answer blocks.
                DispatchQueue.global().async { self.answer(request, on: connection) }
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                receive(on: connection, after: received)
            }
        }
    }

    private func answer(_ request: HTTPRequest, on connection: NWConnection) {
        let board = "/api/v3/TST"
        guard request.path == board || request.path.hasPrefix(board + "/"),
              request.headers["authorization"] == "Bearer \(stubAccessToken)" else {
            lock.withLock { problems.append("\(request.method) \(request.path)") }
            return send(404, "{}", [:], on: connection)
        }
        let body = (try? JSONSerialization.jsonObject(with: request.body)) as? NSDictionary
        let recorded = RecordedRequest(
            method: request.method,
            path: String(request.path.dropFirst(board.count + 1)),
            body: body ?? [:],
            ifNoneMatch: request.headers["if-none-match"],
            timeout: 0,
            token: stubAccessToken
        )
        switch stub.answer(recorded) {
        case .offline:
            connection.cancel()
        case .http(let status, let text, let headers):
            if recorded.path.isEmpty, let etag = headers["Etag"], etag == recorded.ifNoneMatch {
                send(304, "", headers, on: connection)
            } else {
                send(status, text, headers, on: connection)
            }
        }
    }

    private func send(_ status: Int, _ text: String, _ headers: [String: String], on connection: NWConnection) {
        var lines = ["HTTP/1.1 \(status) Stand-in", "Connection: close"]
        if status != 304 {
            lines += ["Content-Type: application/json", "Content-Length: \(text.utf8.count)"]
        }
        lines += headers.map { "\($0): \($1)" }
        let answer = Data((lines.joined(separator: "\r\n") + "\r\n\r\n" + text).utf8)
        connection.send(content: answer, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

/// As much of HTTP as `URLSession` sends for this API. Nil until all of it has arrived.
private struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    init?(_ data: Data) {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count == 3 else { return nil }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let body = data[end.upperBound...]
        guard body.count >= Int(headers["content-length"] ?? "0") ?? 0 else { return nil }

        method = String(start[0])
        path = String(start[1])
        self.headers = headers
        self.body = Data(body)
    }
}
