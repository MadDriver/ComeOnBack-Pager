//
//  BoardJSON.swift
//  Shared by the unit tests and the UI tests
//
//  Builders for the `GET /api/v3/{facility}` payload. `StubAnswersTests` checks that the app
//  reads all of it.
//

import Foundation

enum BoardJSON {
    /// `version` becomes the ETag, which the server moves with every accepted write.
    static func board(
        controllers: [String], teams: [String] = [], plans: [String] = [], version: Int? = nil,
        timeZone: String? = nil
    ) -> StubResponse {
        .http(200, """
            {"name":"Test",\(timeZone.map { #""timeZone":"\#($0)","# } ?? "")"lat":null,"lon":null,"areas":[{"name":"A","facility":"TST","positions":["LC1","LC2"],
            "controllers":[\(controllers.joined(separator: ","))]}],
            "trainingTeams":[\(teams.joined(separator: ","))],
            "plannedPositions":[\(plans.joined(separator: ","))]}
            """, headers: version.map { ["Etag": "\"\($0)\""] } ?? [:])
    }

    /// `minute` sets how long they have been in this status, `signedIn` this sign-in.
    static func controller(
        _ initials: String, _ status: String, page: String? = nil, dueAt: String? = nil, for position: String? = nil,
        acknowledged: Bool = false, timeAcknowledged: Bool? = nil, positionAcknowledged: Bool? = nil,
        on at: String? = nil, minute: Int = 0, signedIn: Int = 0, name: String? = nil, hasApp: Bool = true
    ) -> String {
        var fields = [
            #""initials":"\#(initials)","facility":"TST","area":"A","isDev":false"#,
            #""status":"\#(status)","registered":\#(hasApp)"#,
        ]
        if status != "NOT_SIGNED_IN" {
            fields.append(String(format: #""atTime":"2026-01-01T10:%02d:00Z""#, minute))
            fields.append(String(format: #""signInTime":"2026-01-01T09:%02d:00Z""#, signedIn))
        } else {
            fields.append(#""atTime":null,"signInTime":null"#)
        }
        if let page {
            let forPosition = position.map { #","forPosition":"\#($0)""# } ?? #","forPosition":null"#
            let due = dueAt.map { #","dueAt":"\#($0)""# } ?? ""
            let parts = (timeAcknowledged.map { #","timeAcknowledged":\#($0)"# } ?? "")
                + (positionAcknowledged.map { #","positionAcknowledged":\#($0)"# } ?? "")
            fields.append(#""beBack":{"time":"\#(page)","acknowledged":\#(acknowledged)\#(parts)\#(forPosition)\#(due)}"#)
        } else {
            fields.append(#""beBack":null"#)
        }
        fields.append(at.map { #""position":"\#($0)""# } ?? #""position":null"#)
        if let name { fields.append(#""name":"\#(name)""#) }
        return "{\(fields.joined(separator: ","))}"
    }

    static func team(_ id: Int, _ ojti: String, _ trainee: String) -> String {
        #"{"id":\#(id),"ojti":"\#(ojti)","trainee":"\#(trainee)"}"#
    }

    static func plan(_ id: Int, _ position: String, _ time: String, controller: String? = nil, team: Int? = nil) -> String {
        let status = controller == nil && team == nil ? "planned" : "paged"
        let assignee = (controller.map { #","controllerInitials":"\#($0)""# } ?? #","controllerInitials":null"#)
            + (team.map { #","teamId":\#($0)"# } ?? #","teamId":null"#)
        return #"{"id":\#(id),"position":"\#(position)","time":"\#(time)","status":"\#(status)"\#(assignee)}"#
    }
}

/// A local wall-clock time on a fixed day.
func localTime(_ hour: Int, _ minute: Int, dayOffset: Int = 0) -> Date {
    Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 15 + dayOffset, hour: hour, minute: minute))!
}

/// A moment, whatever zone the test runs in: "2026-01-15T10:05:00-07:00".
func moment(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

/// Until `restoreIPadZone`, as if the iPad were set to another time zone.
func setIPadZone(_ name: String) { NSTimeZone.default = TimeZone(identifier: name)! }
func restoreIPadZone() { NSTimeZone.default = systemZone }
private let systemZone = NSTimeZone.system

/// A clock a test can move.
final class MovableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date

    init(_ date: Date) { self.date = date }

    var now: Date {
        get { lock.withLock { date } }
        set { lock.withLock { date = newValue } }
    }
}
