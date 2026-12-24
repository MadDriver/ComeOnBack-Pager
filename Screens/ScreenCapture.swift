//
//  ScreenCapture.swift
//
//  Shows each screen of the app full screen with invented data and asks the host to take
//  a picture (Screens/capture.sh). Real screen pixels, because drawing a view into an
//  image leaves out system materials. Uses only what every version of the app has, so the
//  same file captures any commit named in Screens/app-ref.
//

import SwiftUI
import XCTest
@testable import ComeOnBack_Pager

@MainActor
final class ScreenCapture: XCTestCase {
    private let folder = URL(fileURLWithPath: "/tmp/pager-screens")

    func testCapture() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeAPI.self]
        let api = APIClient(
            baseURL: URL(string: "https://screens.test")!,
            session: URLSession(configuration: configuration),
            auth: FakeToken()
        )
        let board = PagingViewModel(api: api)
        await board.refresh()
        let person = try XCTUnwrap(board.getController(withInitials: "XD"))

        for theme in ["Light", "Dark"] {
            UserDefaults.standard.set(theme, forKey: "user_theme")
            func capture(_ screen: String, _ view: some View) async throws {
                try await take("\(screen)-\(theme.lowercased())", view, dark: theme == "Dark")
            }
            try await capture("enrollment", EnrollmentScreen().environmentObject(SessionStore()))
            try await capture("board", HomeScreen(api: api).environmentObject(SessionStore()))
            try await capture("page", NavigationStack { PagingView(target: .controller(person)) }.environmentObject(board))
            try await capture("plan", PlanView().environmentObject(board))
            try await capture("signin", SignInScreen().environmentObject(board))
            try await capture("signout", SignOutScreen().environmentObject(board))
            try await capture("teams", PairTeamView().environmentObject(board))
            try await capture("messages", MessagesView().environmentObject(board))
        }
    }

    private func take(_ name: String, _ view: some View, dark: Bool) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = try XCTUnwrap(scene.windows.first)
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = UIHostingController(rootView: view.preferredColorScheme(dark ? .dark : .light))
        window.makeKeyAndVisible()
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let screen = scene.screen.nativeBounds.size, scale = scene.screen.nativeScale
        XCTAssertEqual(window.bounds.width, max(screen.width, screen.height) / scale, "\(name) is not full screen")

        try Data().write(to: folder.appendingPathComponent("\(name).request"))
        let picture = folder.appendingPathComponent("\(name).done").path
        // Moving on before the picture is taken would put the next screen under this name.
        for _ in 0..<1800 where !FileManager.default.fileExists(atPath: picture) {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard FileManager.default.fileExists(atPath: picture) else { throw NoPicture(screen: name) }
    }
}

private struct NoPicture: Error { let screen: String }

// MARK: - Invented data

private struct FakeToken: AccessTokenProviding {
    func currentAccessToken() async -> String? {
        let expiry = Int(Date().timeIntervalSince1970) + 86_400
        let payload = Data(#"{"roles":["console:TST"],"exp":\#(expiry)}"#.utf8).base64EncodedString()
        return "e30.\(payload.replacingOccurrences(of: "=", with: "")).sig"
    }
    func validAccessToken(previous: String?) async -> TokenRefreshResult { .failed(message: "") }
}

private final class FakeAPI: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let body = url.lastPathComponent == "messages" ? Self.messages : Self.board
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static let messages: Any = [
        ["id": 1, "text": "Please call the desk", "phoneNumber": "555-0100", "sortOrder": 0],
        ["id": 2, "text": "Briefing in the conference room", "phoneNumber": NSNull(), "sortOrder": 1],
        ["id": 3, "text": "Shift change delayed 15 minutes", "phoneNumber": NSNull(), "sortOrder": 2],
    ]

    private static let started = Date()

    private static func clock(in minutes: Double) -> String {
        let rounded = (started.addingTimeInterval(minutes * 60).timeIntervalSince1970 / 300).rounded(.up) * 300
        let time = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: rounded))
        return String(format: "%02d:%02d", time.hour!, time.minute!)
    }

    private static func person(
        _ initials: String, _ name: String, _ status: String, minutes: Double = 0, onPosition: String? = nil,
        page: String? = nil, for position: String? = nil, acknowledged: Bool = false, registered: Bool = true
    ) -> [String: Any] {
        var fields: [String: Any] = [
            "initials": initials, "name": name, "status": status, "registered": registered, "area": "North",
        ]
        if status != "NOT_SIGNED_IN" {
            let format = ISO8601DateFormatter()
            fields["atTime"] = format.string(from: started.addingTimeInterval(-minutes * 60))
            fields["signInTime"] = format.string(from: started.addingTimeInterval(-(minutes + 95) * 60))
        }
        if let onPosition { fields["position"] = onPosition }
        if let page {
            var beBack: [String: Any] = ["time": page, "acknowledged": acknowledged]
            if let position { beBack["forPosition"] = position }
            fields["beBack"] = beBack
        }
        return fields
    }

    private static let board: Any = [
        "name": "Test Facility",
        "areas": [
            [
                "name": "North",
                "positions": ["LC1", "LC2", "GC", "CD", "TMU", "FD"],
                "controllers": [
                    person("XA", "Alex Example", "ON_POSITION", minutes: 84, onPosition: "LC1"),
                    person("XB", "Blair Sample", "ON_POSITION", minutes: 41, onPosition: "GC"),
                    person("ZQ", "Quinn Demo", "ON_POSITION", minutes: 22, onPosition: "LC2"),
                    person("ZR", "Robin Demo", "ON_POSITION", minutes: 22, onPosition: "LC2"),
                    person("XC", "Casey Placeholder", "PAGED_BACK", minutes: 25, page: "ASAP", for: "TMU"),
                    person("XE", "Emery Fictional", "PAGED_BACK", minutes: 33, page: clock(in: 10), for: "LC1", acknowledged: true),
                    person("XF", "Finley Invented", "PAGED_BACK", minutes: 18, page: clock(in: 20), for: "CD", registered: false),
                    person("QX", "Harper Sample", "PAGED_BACK", minutes: 12, page: clock(in: 30), for: "FD"),
                    person("QZ", "Jordan Sample", "PAGED_BACK", minutes: 12, page: clock(in: 30), for: "FD"),
                    person("XD", "Drew Imaginary", "AVAILABLE", minutes: 47),
                    person("XG", "Gray Madeup", "AVAILABLE", minutes: 15),
                    person("XH", "Hollis Nobody", "AVAILABLE", minutes: 6, registered: false),
                    person("XJ", "Jules Example", "NOT_SIGNED_IN"),
                    person("XK", "Kit Example", "NOT_SIGNED_IN"),
                    person("XL", "Lee Example", "NOT_SIGNED_IN"),
                    person("XM", "Max Example", "NOT_SIGNED_IN"),
                    person("XN", "Noel Example", "NOT_SIGNED_IN"),
                    person("XP", "Pat Example", "NOT_SIGNED_IN"),
                    person("XR", "Ray Example", "NOT_SIGNED_IN"),
                ],
            ],
        ],
        "trainingTeams": [
            ["id": 1, "ojti": "ZQ", "trainee": "ZR"],
            ["id": 2, "ojti": "QX", "trainee": "QZ"],
        ],
        "plannedPositions": [
            ["id": 1, "position": "GC", "time": clock(in: 25), "status": "planned"],
            ["id": 2, "position": "LC1", "time": clock(in: 10), "status": "paged", "controllerInitials": "XE"],
        ],
    ]
}
