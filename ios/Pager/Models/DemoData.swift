import Foundation

/// A self-contained team so the app can be explored with no server running.
/// Everything here is fabricated and never leaves the device; the app shows
/// a banner whenever it is in use so demo data is never mistaken for real.
enum DemoData {
    static let teamName = "Northwind"

    static var team: TeamInfo {
        TeamInfo(id: "demo-team", name: teamName, inviteCode: "NW4PX9QS", size: 4)
    }

    static var user: UserInfo {
        UserInfo(
            id: "demo-maya",
            name: "Maya Okafor",
            timezone: "Europe/Lisbon",
            hoursStart: 9,
            hoursEnd: 22,
            tags: ["infra", "db"]
        )
    }

    static var status: DeviceStatus {
        DeviceStatus(
            deviceId: "demo-device",
            name: "Demo phone",
            paired: true,
            team: team,
            user: user
        )
    }

    private static func ago(_ seconds: Double) -> Double {
        (Date().timeIntervalSince1970 - seconds) * 1000
    }

    private static func ahead(_ seconds: Double) -> Double {
        (Date().timeIntervalSince1970 + seconds) * 1000
    }

    static var questions: [Question] {
        [
            Question(
                id: "demo-q1",
                agent: "claude-migrate-07",
                context: "2.1M rows, untouched for 94 days. Snapshot taken 14:02.",
                question: "Drop the legacy_sessions table?",
                options: ["Drop it", "Keep it", "Archive to S3 first"],
                allowText: true,
                status: "pending",
                tag: "db",
                assignedTo: user.name,
                escalationStep: 0,
                createdAt: ago(42),
                expiresAt: ahead(1500)
            ),
            Question(
                id: "demo-q2",
                agent: "deploy-bot",
                context: "Tests green. Three migrations pending, none reversible.",
                question: "Deploy build 4f2a91c to production?",
                options: ["Deploy", "Hold"],
                allowText: true,
                status: "pending",
                tag: "infra",
                assignedTo: user.name,
                escalationStep: 1,
                createdAt: ago(260),
                expiresAt: ahead(900)
            ),
        ]
    }

    static func route(for question: Question) -> RouteStatus {
        let stops = [
            RouteStop(position: 1, userId: "demo-maya", name: "Maya Okafor",
                      tier: "tagged-awake", hasTag: true, awake: true,
                      timezone: "Europe/Lisbon", localTime: "14:06", state: "current"),
            RouteStop(position: 2, userId: "demo-tomas", name: "Tomás Reyes",
                      tier: "tagged-awake", hasTag: true, awake: true,
                      timezone: "America/Sao_Paulo", localTime: "11:06", state: "waiting"),
            RouteStop(position: 3, userId: "demo-aiko", name: "Aiko Sato",
                      tier: "tagged-asleep", hasTag: true, awake: false,
                      timezone: "Asia/Tokyo", localTime: "23:06", state: "waiting"),
            RouteStop(position: 4, userId: "demo-lena", name: "Lena Fischer",
                      tier: "untagged-asleep", hasTag: false, awake: false,
                      timezone: "Europe/Berlin", localTime: "15:06", state: "waiting"),
        ]
        return RouteStatus(
            question: question,
            askedAt: question.createdAt,
            expiresAt: question.expiresAt,
            now: Date().timeIntervalSince1970 * 1000,
            stops: stops
        )
    }

    static func history(tag: String?, mine: Bool) -> History {
        let all = [
            HistoryEntry(id: "h1", question: "Retry the failed webhook batch?",
                         answer: "Retry", agent: "ops-bot", tag: "infra",
                         answeredBy: "Maya Okafor", answeredAt: ago(1800), tookSeconds: 9),
            HistoryEntry(id: "h2", question: "Rotate the leaked Stripe key now?",
                         answer: "Rotate now", agent: "secbot", tag: "security",
                         answeredBy: "Tomás Reyes", answeredAt: ago(5400), tookSeconds: 24),
            HistoryEntry(id: "h3", question: "Bump Node to 24 across services?",
                         answer: "Not this week", agent: "pager/api", tag: "infra",
                         answeredBy: "Maya Okafor", answeredAt: ago(9000), tookSeconds: 143),
            HistoryEntry(id: "h4", question: "Add the composite index on orders?",
                         answer: "Yes", agent: "claude-migrate-07", tag: "db",
                         answeredBy: "Aiko Sato", answeredAt: ago(16200), tookSeconds: 51),
        ]

        var entries = all
        if let tag { entries = entries.filter { $0.tag == tag } }
        if mine { entries = entries.filter { $0.answeredBy == user.name } }

        let times = entries.compactMap(\.tookSeconds).sorted()
        return History(
            entries: entries,
            tags: ["db", "infra", "security"],
            medianSeconds: times.isEmpty ? nil : times[times.count / 2]
        )
    }
}
