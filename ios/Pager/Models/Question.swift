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

    var expiresInMinutes: Int {
        let seconds = expiresAt / 1000 - Date().timeIntervalSince1970
        return max(1, Int(seconds / 60))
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
