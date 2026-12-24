//
//  StubClient.swift
//  ComeOnBackPagerTests
//
//  Puts a `StubServer` behind the real `APIClient` with a `URLProtocol`, so the unit tests
//  need no network.
//

import Foundation
@testable import ComeOnBack_Pager

extension StubServer {
    func makeClient(
        auth: AccessTokenProviding = StubTokens(),
        onForceLogout: @escaping @Sendable () -> Void = {}
    ) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        // The protocol class is instantiated by URLSession, so the server is found by host.
        let host = UUID().uuidString.lowercased() + ".test"
        StubProtocol.register(self, host: host)
        return APIClient(
            baseURL: URL(string: "https://\(host)")!,
            session: URLSession(configuration: configuration),
            auth: auth,
            onForceLogout: onForceLogout
        )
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
        let path = String(url.path.dropFirst(prefix.count).drop { $0 == "/" })
        let body = (try? JSONSerialization.jsonObject(with: Self.bodyData(of: request))) as? NSDictionary
        let recorded = RecordedRequest(
            method: request.httpMethod ?? "",
            path: path,
            body: body ?? [:],
            ifNoneMatch: request.value(forHTTPHeaderField: "If-None-Match"),
            timeout: request.timeoutInterval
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

struct StubTokens: AccessTokenProviding {
    static let token = stubAccessToken

    var refresh: TokenRefreshResult = .failed(message: "No refresh in this test.")

    func currentAccessToken() async -> String? { Self.token }
    func validAccessToken(previous: String?) async -> TokenRefreshResult { refresh }
}
