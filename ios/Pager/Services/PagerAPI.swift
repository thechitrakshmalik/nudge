import Foundation

enum PagerError: LocalizedError {
    case notRegistered
    case staleCredentials
    case unknownInviteCode
    case notAssignedToYou
    case http(Int)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .notRegistered: return "This device isn't registered yet."
        case .staleCredentials:
            return "This phone is no longer registered on that server."
        case .unknownInviteCode: return "That invite code doesn't match any team."
        case .notAssignedToYou: return "This question has moved on to someone else."
        case .http(let code): return "Server returned \(code)."
        case .badResponse: return "Couldn't read the server's response."
        }
    }
}

/// Thin client over the same HTTP API the web app used — the backend did not
/// change shape when the client went native, only when it gained teams.
actor PagerAPI {
    static let shared = PagerAPI()

    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        // Deliberately NOT waitsForConnectivity: it parks the request until a
        // route appears instead of failing, which showed up as a spinner that
        // never resolved when the server was simply down. An app whose whole
        // job is reaching a server has to say so quickly when it can't.
        config.waitsForConnectivity = false
        config.timeoutIntervalForResource = 20
        session = URLSession(configuration: config)
    }

    private var base: URL? { URL(string: ServerSettings.url) }

    private func request(
        _ path: String,
        method: String = "GET",
        body: Encodable? = nil,
        device: Device? = nil
    ) async throws -> Data {
        guard let base, let url = URL(string: path, relativeTo: base) else {
            throw PagerError.badResponse
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let device {
            req.setValue(device.deviceSecret, forHTTPHeaderField: "x-device-secret")
        }
        if let body {
            req.httpBody = try JSONEncoder().encode(body)
        }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw PagerError.badResponse }

        switch http.statusCode {
        case 200..<300: return data
        case 401: throw PagerError.staleCredentials
        case 403: throw PagerError.notAssignedToYou
        case 404 where path == "/api/devices": throw PagerError.unknownInviteCode
        default: throw PagerError.http(http.statusCode)
        }
    }

    // MARK: - Device lifecycle

    private struct Registration: Encodable {
        let name: String
        let timezone: String
        let inviteCode: String?
    }

    func register(
        name: String,
        timezone: String,
        inviteCode: String? = nil
    ) async throws -> Device {
        let data = try await request(
            "/api/devices",
            method: "POST",
            body: Registration(name: name, timezone: timezone, inviteCode: inviteCode)
        )
        return try JSONDecoder().decode(Device.self, from: data)
    }

    func status(_ device: Device) async throws -> DeviceStatus {
        let data = try await request("/api/devices/\(device.deviceId)", device: device)
        return try JSONDecoder().decode(DeviceStatus.self, from: data)
    }

    func updateProfile(_ device: Device, _ edit: ProfileEdit) async throws {
        _ = try await request(
            "/api/devices/\(device.deviceId)/profile",
            method: "PATCH",
            body: edit,
            device: device
        )
    }

    private struct ApnsToken: Encodable {
        let token: String
        let environment: String
    }

    func registerApnsToken(_ device: Device, token: String) async throws {
        // Read from the signing profile, not from `#if DEBUG`: see
        // ApnsEnvironment for what the build-type guess cost.
        _ = try await request(
            "/api/devices/\(device.deviceId)/apns-token",
            method: "POST",
            body: ApnsToken(token: token, environment: ApnsEnvironment.current),
            device: device
        )
    }

    func pairingCode(_ device: Device) async throws -> PairingCode {
        let data = try await request(
            "/api/devices/\(device.deviceId)/pairing-code",
            method: "POST",
            device: device
        )
        return try JSONDecoder().decode(PairingCode.self, from: data)
    }

    // MARK: - Questions

    func questions(_ device: Device) async throws -> [Question] {
        let data = try await request("/api/devices/\(device.deviceId)/questions", device: device)
        return try JSONDecoder().decode(QuestionList.self, from: data).questions
    }

    func route(_ device: Device, questionId: String) async throws -> RouteStatus {
        let data = try await request(
            "/api/devices/\(device.deviceId)/questions/\(questionId)/route",
            device: device
        )
        return try JSONDecoder().decode(RouteStatus.self, from: data)
    }

    func history(
        _ device: Device,
        tag: String? = nil,
        mine: Bool = false
    ) async throws -> History {
        var query = "?limit=100"
        if let tag { query += "&tag=\(tag)" }
        if mine { query += "&mine=1" }
        let data = try await request(
            "/api/devices/\(device.deviceId)/history\(query)",
            device: device
        )
        return try JSONDecoder().decode(History.self, from: data)
    }

    /// Delete this account on the server: the person, their phone, their
    /// push tokens and their routing settings.
    ///
    /// Answers already given stay with the team, with the name stripped off —
    /// see the endpoint for why. Nothing is cleared on this device here; the
    /// caller does that, so a failed request leaves the app still signed in
    /// rather than stranded with credentials the server still honours.
    func deleteAccount(_ device: Device) async throws {
        _ = try await request(
            "/api/devices/\(device.deviceId)",
            method: "DELETE",
            device: device
        )
    }

    private struct AnswerBody: Encodable { let answer: String }

    /// Every answer leaves through here — the card, the reply field and the
    /// lock screen alike — which is why the smart-punctuation fix lives at
    /// this line rather than on any one text field.
    func answer(_ device: Device, questionId: String, answer: String) async throws {
        _ = try await request(
            "/api/devices/\(device.deviceId)/questions/\(questionId)/answer",
            method: "POST",
            body: AnswerBody(answer: PlainText.forAgent(answer)),
            device: device
        )
    }
}
