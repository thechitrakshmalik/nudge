import UIKit
import UserNotifications
import UserNotificationsUI
import Security

/// Custom lock-screen UI for a question.
///
/// Plain APNs categories can only carry action buttons registered at launch,
/// so their titles are fixed — "Option 1", "Option 2" — and a question's real
/// choices never appear where people actually are. This extension draws the
/// options from the push payload instead, so "Ship it" / "Hold" is tappable
/// without unlocking or opening the app.
final class NotificationViewController: UIViewController, UNNotificationContentExtension {

    // Modernist tokens, duplicated rather than shared: an extension is its own
    // binary and pulling the app's Theme in would mean compiling SwiftUI and
    // the whole model layer into a process that must launch in milliseconds.
    private enum Ink {
        static let bg = UIColor(red: 0.953, green: 0.949, blue: 0.949, alpha: 1)
        static let ink = UIColor(red: 0.125, green: 0.118, blue: 0.114, alpha: 1)
        static let accent = UIColor(red: 0.925, green: 0.188, blue: 0.075, alpha: 1)
        static let muted = UIColor(white: 0.42, alpha: 1)
    }

    private let stack = UIStackView()
    private let questionLabel = UILabel()
    private let contextLabel = UILabel()
    private let statusLabel = UILabel()

    private var questionId: String?
    private var answering = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Ink.bg

        questionLabel.numberOfLines = 0
        questionLabel.font = .systemFont(ofSize: 20, weight: .heavy)
        questionLabel.textColor = Ink.ink

        contextLabel.numberOfLines = 0
        contextLabel.font = .systemFont(ofSize: 14, weight: .regular)
        contextLabel.textColor = Ink.muted

        statusLabel.numberOfLines = 0
        statusLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        statusLabel.textColor = Ink.accent
        statusLabel.isHidden = true

        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -18),
        ])
    }

    func didReceive(_ notification: UNNotification) {
        let info = notification.request.content.userInfo
        questionId = info["questionId"] as? String
        let options = (info["options"] as? [String]) ?? []

        questionLabel.text = notification.request.content.body
        stack.addArrangedSubview(questionLabel)

        if let reason = info["reason"] as? String, !reason.isEmpty {
            contextLabel.text = reason
            stack.addArrangedSubview(contextLabel)
        }

        for (index, option) in options.enumerated() {
            stack.addArrangedSubview(optionButton(title: option, index: index))
        }

        stack.addArrangedSubview(statusLabel)

        if questionId == nil || options.isEmpty {
            // Still readable, just not actionable — better than a broken sheet.
            show(status: "Open Nudge to answer.", failed: true)
        }
    }

    private func optionButton(title: String, index: Int) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 17, weight: .bold)
        button.contentHorizontalAlignment = .leading
        button.contentEdgeInsets = UIEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        button.layer.cornerRadius = 0          // Modernist: no rounded corners.
        button.tag = index

        // First option carries the accent, the rest are outlined — same
        // hierarchy the in-app card uses.
        if index == 0 {
            button.backgroundColor = Ink.accent
            button.setTitleColor(.white, for: .normal)
        } else {
            button.backgroundColor = .clear
            button.setTitleColor(Ink.ink, for: .normal)
            button.layer.borderWidth = 1.5
            button.layer.borderColor = Ink.ink.cgColor
        }

        button.addTarget(self, action: #selector(optionTapped(_:)), for: .touchUpInside)
        return button
    }

    @objc private func optionTapped(_ sender: UIButton) {
        guard !answering, let title = sender.title(for: .normal) else { return }
        answering = true
        setButtons(enabled: false)
        show(status: "Sending…", failed: false)
        Task { await submit(answer: title) }
    }

    private func submit(answer: String) async {
        guard let questionId,
              let device = SharedDeviceStore.load(),
              let url = URL(string: "\(SharedDeviceStore.serverURL)/api/devices/\(device.deviceId)/questions/\(questionId)/answer")
        else {
            await MainActor.run { self.show(status: "Couldn't reach Nudge.", failed: true) }
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(device.deviceSecret, forHTTPHeaderField: "x-device-secret")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["answer": answer])

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            await MainActor.run {
                switch code {
                case 200..<300:
                    self.show(status: "Sent — \(answer)", failed: false)
                    self.dismissSoon()
                case 409:
                    self.show(status: "Already answered.", failed: true)
                    self.dismissSoon()
                case 403:
                    self.show(status: "This one went to someone else.", failed: true)
                default:
                    self.failed()
                }
            }
        } catch {
            await MainActor.run { self.failed() }
        }
    }

    private func failed() {
        show(status: "Didn't send. Open Nudge to answer.", failed: true)
        answering = false
        setButtons(enabled: true)
    }

    private func dismissSoon() {
        if let questionId {
            UNUserNotificationCenter.current()
                .removeDeliveredNotifications(withIdentifiers: [questionId])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.extensionContext?.dismissNotificationContentExtension()
        }
    }

    private func show(status: String, failed: Bool) {
        statusLabel.text = status
        statusLabel.textColor = failed ? Ink.accent : Ink.ink
        statusLabel.isHidden = false
    }

    private func setButtons(enabled: Bool) {
        for case let button as UIButton in stack.arrangedSubviews {
            button.isEnabled = enabled
            button.alpha = enabled ? 1 : 0.5
        }
    }
}

/// Reads the credentials the app wrote. Shared by Keychain access group, which
/// needs no App Group and so no capability registered on the portal.
///
/// Deliberately a copy of the few lines it needs from DeviceStore rather than
/// a shared module: the app's version lives beside SwiftUI code this process
/// has no business loading.
enum SharedDeviceStore {
    struct Device: Decodable {
        let deviceId: String
        let deviceSecret: String
    }

    /// Must match DeviceStore in the app, and the entitlement in both targets.
    private static let service = "com.chitrakshmalik.nudge"
    private static let account = "device"
    private static let accessGroup = "QP26WL6GCC.com.chitrakshmalik.nudge"

    /// The extension has its own UserDefaults, so an in-app server override
    /// does not reach here. Self-hosters answer from the app.
    static let serverURL = "https://nudge-production-80eca261.up.railway.app"

    static func load() -> Device? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: accessGroup,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }

        return try? JSONDecoder().decode(Device.self, from: data)
    }
}
