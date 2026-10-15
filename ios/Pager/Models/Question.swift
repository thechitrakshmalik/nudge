import Foundation

struct Question: Identifiable, Decodable, Equatable {
    let id: String
    let agent: String
    let context: String?
    let question: String
    let options: [String]
    let allowText: Bool
    let status: String
    let createdAt: Double  // epoch milliseconds
    let expiresAt: Double

    var created: Date { Date(timeIntervalSince1970: createdAt / 1000) }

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
}

struct DeviceStatus: Decodable {
    let deviceId: String
    let name: String
    let paired: Bool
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
