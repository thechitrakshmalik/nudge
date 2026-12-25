import Foundation

struct Question: Identifiable, Decodable, Equatable {
    let id: String
    let agent: String
    let context: String?
    let question: String
    let options: [String]
    let allowText: Bool
    let status: String
    let tag: String?
    let assignedTo: String?
    let escalationStep: Int
    let createdAt: Double  // epoch milliseconds
    let expiresAt: Double

    var created: Date { Date(timeIntervalSince1970: createdAt / 1000) }

    /// True once this has been passed along from whoever held it first.
    var wasEscalated: Bool { escalationStep > 0 }

    /// "45s" / "12m" / "3h" — deliberately terse; the card has little room.
    var age: String {
        let seconds = max(0, Int(Date().timeIntervalSince(created)))
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h"
    }
}

struct QuestionList: Decodable {
    let questions: [Question]
}

struct Device: Codable {
    let deviceId: String
    let deviceSecret: String
    let teamId: String?
}

struct TeamInfo: Decodable, Equatable {
    let id: String
    let name: String
    let inviteCode: String?
    let size: Int
}

struct UserInfo: Decodable, Equatable {
    let id: String
    let name: String
    let timezone: String
    let hoursStart: Int
    let hoursEnd: Int
    let tags: [String]
}

struct DeviceStatus: Decodable, Equatable {
    let deviceId: String
    let name: String
    let paired: Bool
    let team: TeamInfo
    let user: UserInfo
}

struct PairingCode: Decodable, Equatable {
    let code: String
    let expiresAt: Double
    let pairCommand: String?

    /// The moment the server stops accepting this code. After it, `/api/pair`
    /// answers "invalid or expired code" — so a code shown past this point is
    /// not merely stale, it is a dead end.
    var expiry: Date { Date(timeIntervalSince1970: expiresAt / 1000) }

    /// Whole seconds left, floored at zero.
    ///
    /// Takes `now` rather than reading the clock so the view can drive it from
    /// a timeline and the tests can drive it from a fixture.
    func secondsRemaining(at now: Date = .now) -> Int {
        max(0, Int(expiry.timeIntervalSince(now)))
    }

    /// True once the code would be refused.
    func isExpired(at now: Date = .now) -> Bool {
        secondsRemaining(at: now) == 0
    }

    /// Close enough to death that it is worth replacing before anyone types it.
    ///
    /// Renewing early costs nothing — somebody typing a code with ten seconds
    /// left was going to fail anyway — and it means the screen never shows a
    /// number counting down to zero.
    func isDying(at now: Date = .now) -> Bool {
        secondsRemaining(at: now) <= 20
    }
}

/// Edits made on the profile screen, sent back as one patch.
struct ProfileEdit: Encodable {
    var name: String
    var timezone: String
    var hoursStart: Int
    var hoursEnd: Int
    var tags: [String]
}

extension UserInfo {
    var edit: ProfileEdit {
        ProfileEdit(
            name: name,
            timezone: timezone,
            hoursStart: hoursStart,
            hoursEnd: hoursEnd,
            tags: tags
        )
    }

    /// Mirrors the server's availability rule, including windows that wrap
    /// past midnight, so the screen can show your own status honestly.
    var isAwakeNow: Bool {
        guard let zone = TimeZone(identifier: timezone) else { return true }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let hour = calendar.component(.hour, from: Date())
        if hoursStart == hoursEnd { return true }
        if hoursStart < hoursEnd { return hour >= hoursStart && hour < hoursEnd }
        return hour >= hoursStart || hour < hoursEnd
    }

    var localTimeDescription: String {
        guard let zone = TimeZone(identifier: timezone) else { return "—" }
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: Date())
    }
}

// MARK: - Routing visibility

/// One person's place in a question's escalation order.
struct RouteStop: Decodable, Identifiable, Equatable {
    let position: Int
    let userId: String
    let name: String
    let tier: String
    let hasTag: Bool
    let awake: Bool
    let timezone: String
    let localTime: String?
    /// asked · current · waiting · answered
    let state: String

    var id: String { userId }

    var isCurrent: Bool { state == "current" }

    var zoneName: String {
        timezone.split(separator: "/").last.map {
            $0.replacingOccurrences(of: "_", with: " ")
        } ?? timezone
    }

    /// "infra · awake · Lisbon 14:06"
    func summary(tag: String?) -> String {
        var parts: [String] = []
        if hasTag, let tag { parts.append(tag) }
        parts.append(awake ? "awake" : "asleep")
        if let localTime { parts.append("\(zoneName) \(localTime)") }
        return parts.joined(separator: " · ")
    }
}

struct RouteStatus: Decodable, Equatable {
    let question: Question
    let askedAt: Double
    let expiresAt: Double
    let now: Double
    let stops: [RouteStop]
}

// MARK: - History

struct HistoryEntry: Decodable, Identifiable, Equatable {
    let id: String
    let question: String
    let answer: String?
    let agent: String
    let tag: String?
    let answeredBy: String?
    let answeredAt: Double?
    let tookSeconds: Int?

    /// "0:09" — the number the whole product is judged on.
    var took: String {
        guard let tookSeconds else { return "—" }
        return tookSeconds < 60
            ? "0:\(String(format: "%02d", tookSeconds))"
            : "\(tookSeconds / 60):\(String(format: "%02d", tookSeconds % 60))"
    }
}

struct History: Decodable, Equatable {
    let entries: [HistoryEntry]
    let tags: [String]
    let medianSeconds: Int?

    var median: String {
        guard let medianSeconds else { return "—" }
        return medianSeconds < 60
            ? "0:\(String(format: "%02d", medianSeconds))"
            : "\(medianSeconds / 60):\(String(format: "%02d", medianSeconds % 60))"
    }
}
