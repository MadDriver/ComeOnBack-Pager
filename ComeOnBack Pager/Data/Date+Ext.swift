import Foundation

let ONEDAY = 60 * 60 * 24
let ONEHOUR = 60 * 60
let ONEMINUTE = 60

/// Lenient ISO-8601 parsing for the v3 `atTime`/`signInTime` wire strings (the API
/// emits `2026-07-09T07:13:27+00:00`). A malformed / absent string yields nil rather
/// than throwing, so one bad timestamp never wedges the board decode.
enum ISO8601Time {
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func date(from string: String?) -> Date? {
        guard let string else { return nil }
        return plain.date(from: string) ?? fractional.date(from: string)
    }

    static func string(from date: Date) -> String { plain.string(from: date) }
}

/// The `Date` header of an answer: "Thu, 24 Dec 2026 10:00:16 GMT".
enum HTTPTime {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f
    }()

    static func date(from string: String?) -> Date? { string.flatMap(formatter.date) }
}

extension Date {
    func relative(to now: Date = Date()) -> String {
        let delta = Int(now.timeIntervalSince(self))
        let days = delta / ONEDAY
        let hours = delta / ONEHOUR
        let minutes = (delta - (hours * ONEHOUR)) / 60

        if days > 0 {
            return ("\(days)d \(hours % 24)h")
        }

        if hours > 0 {
            return String(format: "%dh %02dm", hours, minutes)
        }

        if minutes > 0 {
            return ("\(minutes)m")
        }

        if delta >= 0 {
            return ("<1m")
        }
        
        return ("Unknown")

    }
}
