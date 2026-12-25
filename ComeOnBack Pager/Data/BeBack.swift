import Foundation

struct BeBack: Identifiable, Hashable {
    var id = UUID()
    /// The parsed clock time, set ONLY when the server sent `HH:MM`. Nil for a
    /// sentinel (`ASAP`, `SOON`, or anything unrecognized).
    var atTime: BasicTime?
    /// The raw server text for a non-`HH:MM` time (`ASAP`/`SOON`/unknown), kept opaque
    /// and rendered as-is. Nil when `atTime` is set.
    var sentinel: String?
    var forPosition: String?
    /// Each part is acknowledged on its own: a page for another position at the same time
    /// keeps the time acknowledged.
    var timeAcknowledged: Bool
    var positionAcknowledged: Bool
    /// The moment `atTime` means. Nil for a sentinel, and if the server doesn't say.
    var dueAt: Date?
    /// Training-team context, stamped on a paged-back team member's be-back
    /// (contract §6). Decoded for R1; the board renders it in R2.
    var training: Bool?
    var role: String?
    var partnerInitials: String?

    /// Non-throwing sentinel rule: `HH:MM` parses to a clock time; `ASAP`, `SOON`, and
    /// any unrecognized value are kept opaque and rendered verbatim — the board never
    /// crashes on an unfamiliar time.
    init(
        timeString: String,
        dueAt: Date? = nil,
        forPosition: String? = nil,
        acknowledged: Bool = false,
        training: Bool? = nil,
        role: String? = nil,
        partnerInitials: String? = nil
    ) {
        self.forPosition = forPosition
        self.timeAcknowledged = acknowledged
        self.positionAcknowledged = acknowledged
        self.training = training
        self.role = role
        self.partnerInitials = partnerInitials

        if let basicTime = try? BasicTime(timeString) {
            self.atTime = basicTime
            self.sentinel = nil
            self.dueAt = dueAt
        } else {
            self.atTime = nil
            self.sentinel = timeString
            self.dueAt = nil
        }
    }

    /// The value to page with / render: the clock string for a timed be-back, else the
    /// opaque sentinel text.
    var stringValue: String {
        atTime?.stringValue ?? sentinel ?? "Undefined"
    }

    /// True only for the ASAP sentinel (kept for `description`).
    var asap: Bool { sentinel == "ASAP" }

    /// Both parts. Setting it sets both.
    var acknowledged: Bool {
        get { timeAcknowledged && positionAcknowledged }
        set { (timeAcknowledged, positionAcknowledged) = (newValue, newValue) }
    }

    var acknowledgement: Acknowledgement {
        guard timeAcknowledged else { return .nothing }
        return positionAcknowledged ? .all : .timeOnly
    }
}

/// How much of a page its person has acknowledged.
enum Acknowledgement: Comparable {
    case nothing
    /// The time, but not the position that replaced the one they had seen.
    case timeOnly
    case all
}

// Content equality (the stored `id` is a fresh UUID per decode, so it is excluded: an
// unchanged be-back compares equal across the 4s refetch and SwiftUI can skip untouched rows).
extension BeBack {
    static func == (lhs: BeBack, rhs: BeBack) -> Bool {
        lhs.atTime == rhs.atTime
            && lhs.sentinel == rhs.sentinel
            && lhs.dueAt == rhs.dueAt
            && lhs.forPosition == rhs.forPosition
            && lhs.timeAcknowledged == rhs.timeAcknowledged
            && lhs.positionAcknowledged == rhs.positionAcknowledged
            && lhs.training == rhs.training
            && lhs.role == rhs.role
            && lhs.partnerInitials == rhs.partnerInitials
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(atTime)
        hasher.combine(sentinel)
        hasher.combine(dueAt)
        hasher.combine(forPosition)
        hasher.combine(timeAcknowledged)
        hasher.combine(positionAcknowledged)
        hasher.combine(training)
        hasher.combine(role)
        hasher.combine(partnerInitials)
    }
}

extension BeBack: CustomStringConvertible {
    var description: String {
        let position = forPosition.map { " for \($0)" } ?? ""
        return "\(stringValue)\(position) - Ack? \(acknowledged)"
    }
}

extension BeBack: Decodable {
    enum CodingKeys: String, CodingKey {
        case dueAt
        case forPosition
        case acknowledged
        case timeAcknowledged
        case positionAcknowledged
        case training
        case role
        case partnerInitials
        case timeString = "time"
    }

    /// Never throws on value shape (uses the non-throwing `init(timeString:)`); only a
    /// non-object body would throw at `container(keyedBy:)`, which the caller's `try?`
    /// turns into a nil be-back.
    init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        let timeString = (try? v.decode(String.self, forKey: .timeString)) ?? "Undefined"
        let position = try? v.decode(String.self, forKey: .forPosition)
        let ack = (try? v.decode(Bool.self, forKey: .acknowledged)) ?? false
        let training = try? v.decode(Bool.self, forKey: .training)
        let role = try? v.decode(String.self, forKey: .role)
        let partner = try? v.decode(String.self, forKey: .partnerInitials)
        self.init(
            timeString: timeString,
            dueAt: ISO8601Time.date(from: try? v.decode(String.self, forKey: .dueAt)),
            forPosition: position,
            acknowledged: ack,
            training: training,
            role: role,
            partnerInitials: partner
        )
        // An older server sends neither part: then both follow `acknowledged`.
        if let time = try? v.decode(Bool.self, forKey: .timeAcknowledged),
           let position = try? v.decode(Bool.self, forKey: .positionAcknowledged) {
            timeAcknowledged = time
            positionAcknowledged = time && position
        }
    }
}

extension Acknowledgement {
    var spoken: String {
        switch self {
        case .nothing: return "Not acknowledged"
        case .timeOnly: return "Time acknowledged, position new and not acknowledged"
        case .all: return "Acknowledged"
        }
    }
}
