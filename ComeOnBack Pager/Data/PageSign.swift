//
//  PageSign.swift
//  ComeOnBack Pager
//
//  Whether a page went out, for whoever still has to acknowledge it. Only bad news gets a
//  sign: "accepted" means that Apple or Google took it, not that a phone rang. The same rules
//  and words as on the website.
//

import Foundation

/// What the server knows about the page it sent. All on its own clock.
struct PageStatus: Hashable {
    let sentAt: Date
    var acceptedAt: Date?
    var refusedAt: Date?
}

extension PageStatus: Decodable {
    enum CodingKeys: String, CodingKey { case sentAt, acceptedAt, refusedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func date(_ key: CodingKeys) -> Date? { ISO8601Time.date(from: try? c.decode(String.self, forKey: key)) }
        guard let sentAt = date(.sentAt) else {
            throw DecodingError.dataCorruptedError(forKey: .sentAt, in: c, debugDescription: "Not a time")
        }
        self.sentAt = sentAt
        (acceptedAt, refusedAt) = (date(.acceptedAt), date(.refusedAt))
    }
}

enum PageSign: CaseIterable {
    /// Refused for every phone.
    case unsent
    /// No result where one should have come by now.
    case unsure

    static let resultWithin: TimeInterval = 15

    /// `serverTime` is the server's clock, nil if it didn't say.
    init?(for person: Controller, serverTime: Date?) {
        guard person.status == .PAGED_BACK, let beBack = person.beBack, let page = person.page,
              person.registered, // the crossed phone says already that nothing reached them
              beBack.acknowledgement != .all else { return nil }
        if page.refusedAt != nil {
            self = .unsent
            return
        }
        guard page.acceptedAt == nil, let serverTime,
              serverTime.timeIntervalSince(page.sentAt) > Self.resultWithin else { return nil }
        self = .unsure
    }

    var words: String {
        switch self {
        case .unsent: return "Not sent"
        case .unsure: return "May not have gone out"
        }
    }

    /// The same picture as on a banner that says so.
    var icon: String {
        switch self {
        case .unsent: return "exclamationmark.triangle.fill"
        case .unsure: return "questionmark.circle.fill"
        }
    }
}

/// "Not sent. Call WM and HD."
struct PageNotice: Hashable {
    let sign: PageSign
    let whom: [String]

    var text: String { "\(sign.words). Call \(whom.joined(separator: " and "))." }

    static func all(for people: [Controller], serverTime: Date?) -> [PageNotice] {
        PageSign.allCases.compactMap { sign in
            let whom = people.filter { PageSign(for: $0, serverTime: serverTime) == sign }.map(\.initials)
            return whom.isEmpty ? nil : PageNotice(sign: sign, whom: whom)
        }
    }
}
