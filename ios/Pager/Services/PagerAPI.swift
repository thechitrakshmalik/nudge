import Foundation

enum PagerError: LocalizedError {
    case notRegistered
    case http(Int)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .notRegistered: return "This device isn't registered yet."
        case .http(let code): return "Server returned \(code)."
        case .badResponse: return "Couldn't read the server's response."
        }
    }
}

/// Thin client over the same HTTP API the web app used — the backend did not
/// change when the client went native.
actor PagerAPI {
    static let shared = PagerAPI()

    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.waitsForConnectivity = true
        session = URLSession(configuration: config)
    }

    private var base: URL? { URL(string: ServerSettings.url) }

    private func request(
        _ path: String,
        method: String = "GET",
        body: [String: Any]? = nil,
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
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw PagerError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw PagerError.http(http.statusCode)
        }
        return data
    }

    // MARK: - Device lifecycle

    func register(name: String) async throws -> Device {
        let data = try await request("/api/devices", method: "POST", body: ["name": name])
        return try JSONDecoder().decode(Device.self, from: data)
    }

    func status(_ device: Device) async throws -> DeviceStatus {
        let data = try await request("/api/devices/\(device.deviceId)", device: device)
        return try JSONDecoder().decode(DeviceStatus.self, from: data)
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

    func answer(_ device: Device, questionId: String, answer: String) async throws {
        _ = try await request(
            "/api/devices/\(device.deviceId)/questions/\(questionId)/answer",
            method: "POST",
            body: ["answer": answer],
            device: device
        )
    }
}
