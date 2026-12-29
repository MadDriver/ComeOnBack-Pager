//
//  APIError.swift
//  ComeOnBack Pager
//
//  The typed v3 error envelope + the terminal, app-wide lock state — the two things
//  the `APIClient` choke point produces from a non-2xx response.
//
//  Every non-2xx on `/api/v3` is `{"error": {"code": "<machine_code>", "message":
//  "<human text>"}}` (contract §5). Behaviour is driven by `code`; `message` is
//  server-built and display-safe. Replaces the v1 stringly `APIError`.
//

import Foundation

/// Typed failure surfaced from `APIClient`. 401 refresh-retry is handled inside the
/// client (never surfaced as a case a caller retries). 410 raises the terminal
/// `AppLockState.upgradeRequired`; a 403 (console role revoked — the kill switch)
/// forces a re-enroll before the `.forbidden` case is thrown.
enum APIError: Error, Equatable {
    /// Unrecoverable 401 (bad/absent token, or a failed refresh) — force re-enroll.
    case unauthorized
    /// 403 — the console role was revoked (or facility mismatch); terminal. The
    /// client has already cleared the session (drop to the enrollment screen).
    case forbidden(code: String?, message: String?)
    /// 404 — resource gone (e.g. acknowledging a cancelled be-back); refetch state.
    case notFound(message: String?)
    /// 409 — server truth wins; refetch state.
    /// `current` is what the write is about as it is now, if the write said what it had seen.
    case conflict(code: String?, message: String?, current: BoardPart? = nil)
    /// 410 — this build is past the sunset; the blocking upgrade screen is shown.
    case upgradeRequired
    /// Any other non-2xx (incl. 5xx).
    case server(status: Int, code: String?, message: String?)
    /// A transient connectivity failure carrying a user-facing message (from a failed
    /// refresh); the action can be retried later.
    case transient(String)
    /// A low-level transport failure (URLSession threw / no HTTP response).
    case transport
    /// A 2xx body that could not be decoded into the expected type.
    case decoding
}

extension APIError {
    /// The server may have applied the write even though this came back.
    var outcomeUnknown: Bool {
        switch self {
        case .transport, .decoding: return true
        case .server(let status, _, _): return status >= 500
        default: return false
        }
    }

    /// The session or the app itself is finished; the screen is being replaced.
    var isTerminal: Bool {
        switch self {
        case .unauthorized, .forbidden, .upgradeRequired: return true
        default: return false
        }
    }

    var code: String? {
        switch self {
        case .conflict(let code, _, _), .server(_, let code, _), .forbidden(let code, _): return code
        default: return nil
        }
    }

    var current: BoardPart? {
        guard case .conflict(_, _, let current) = self else { return nil }
        return current
    }

    /// Why a write failed, in words for the person at the console. Says nothing about what
    /// to do next: that depends on the board (`FailureAdvice`).
    var userMessage: String {
        switch self {
        case .transport:
            return "No answer from the server, so it may or may not have gone through."
        case .transient(let message):
            return message
        case .conflict(code: "already_assigned", message: _, current: _):
            // The server's own text advises cancelling, which would cancel a real page.
            return "Someone has already been paged for this plan."
        case .notFound(let message), .conflict(_, let message, _):
            return message ?? "The server refused it."
        case .server(let status, _, let message):
            return message ?? "The server reported an error (\(status))."
        case .decoding:
            return "The server's reply could not be read, so it may or may not have gone through."
        case .unauthorized, .forbidden:
            return "This iPad is no longer enrolled."
        case .upgradeRequired:
            return "This app needs an update."
        }
    }
}

/// The `{"error": {code, message}}` envelope. Decoded best-effort — a non-envelope /
/// unparseable error body maps to a status-only error, never a throw.
struct APIErrorEnvelope: Decodable, Equatable {
    struct Body: Decodable, Equatable {
        let code: String?
        let message: String?
        /// Lenient: a board part that can't be read must not hide the code.
        let current: BoardPart?

        enum CodingKeys: String, CodingKey { case code, message, current }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            code = try c.decodeIfPresent(String.self, forKey: .code)
            message = try c.decodeIfPresent(String.self, forKey: .message)
            current = try? c.decode(BoardPart.self, forKey: .current)
        }
    }
    let error: Body?

    /// Parse an error body, tolerating a missing/blank/non-JSON payload.
    static func body(from data: Data) -> Body? {
        guard !data.isEmpty,
              let envelope = try? JSONDecoder().decode(APIErrorEnvelope.self, from: data)
        else { return nil }
        return envelope.error
    }
}

/// Terminal, app-wide blocking state raised by the network choke point. `.none` is
/// the normal, unlocked app. Unlike the mobile app there is no `notRostered` lock:
/// a revoked console (403) simply clears the session and drops to enrollment.
enum AppLockState: Equatable {
    case none
    /// 410 sunset — a full-screen "this workstation needs an update" block.
    case upgradeRequired
}
