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
    /// The identifier iOS filed this notification under, which is not the
    /// question id. `questionId` comes from our own payload and means
    /// something only to the server; the delivered notification is keyed by
    /// an identifier APNs assigned on arrival. Asking to remove the former
    /// matches nothing, fails silently, and leaves an answered question
    /// sitting on the lock screen as though it still needed a decision.
    private var requestIdentifier: String?
    private var answering = false
    /// The exact strings the agent offered, by button tag. The answer sent
    /// is this, never the button's rendered title — a title can be
    /// truncated or transformed, and the agent is matching on the string.
    private var options: [String] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Ink.bg

        // Scaled, and told to keep scaling: a label built from a plain
        // systemFont ignores the reader's text size, and this sheet is read
        // off a lock screen at arm's length. The question is capped, since a
        // notification gets a fixed slice of the screen and its buttons have
        // to stay on it.
        questionLabel.numberOfLines = 0
        questionLabel.font = Self.scaled(20, weight: .heavy, style: .title3, max: 30)
        questionLabel.adjustsFontForContentSizeCategory = true
        questionLabel.textColor = Ink.ink

        contextLabel.numberOfLines = 0
        contextLabel.font = Self.scaled(14, weight: .regular, style: .subheadline)
        contextLabel.adjustsFontForContentSizeCategory = true
        contextLabel.textColor = Ink.muted

        statusLabel.numberOfLines = 0
        statusLabel.font = Self.scaled(14, weight: .semibold, style: .subheadline)
        statusLabel.adjustsFontForContentSizeCategory = true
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
        // The system may hand us the same notification again — an update, or
        // a re-presentation. Building the stack twice stacked two copies of
        // the question and two sets of buttons on top of each other.
        stack.arrangedSubviews.forEach {
            stack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let info = notification.request.content.userInfo
        requestIdentifier = notification.request.identifier
        questionId = info["questionId"] as? String
        options = (info["options"] as? [String]) ?? []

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

    /// A system font at a given point size that tracks the reader's text
    /// size, which `UIFont.systemFont(ofSize:)` on its own never does.
    private static func scaled(
        _ size: CGFloat,
        weight: UIFont.Weight,
        style: UIFont.TextStyle,
        max ceiling: CGFloat? = nil
    ) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        let metrics = UIFontMetrics(forTextStyle: style)
        if let ceiling {
            return metrics.scaledFont(for: base, maximumPointSize: ceiling)
        }
        return metrics.scaledFont(for: base)
    }

    private func optionButton(title: String, index: Int) -> UIButton {
        // UIButton.Configuration rather than contentEdgeInsets: the latter is
        // deprecated and is ignored outright on a button that has a
        // configuration, which would have left the labels flush to the edge.
        var config = UIButton.Configuration.plain()
        config.contentInsets = NSDirectionalEdgeInsets(
            top: 14, leading: 16, bottom: 14, trailing: 16
        )
        config.background.cornerRadius = 0     // Modernist: no rounded corners.
        config.title = title
        config.titleTextAttributesTransformer = .init { attributes in
            var updated = attributes
            updated.font = Self.scaled(17, weight: .bold, style: .body)
            return updated
        }

        // First option carries the accent, the rest are outlined — same
        // hierarchy the in-app card uses.
        if index == 0 {
            config.background.backgroundColor = Ink.accent
            config.baseForegroundColor = .white
        } else {
            config.background.backgroundColor = .clear
            config.background.strokeColor = Ink.ink
            config.background.strokeWidth = 1.5
            config.baseForegroundColor = Ink.ink
        }

        let button = UIButton(configuration: config)
        button.contentHorizontalAlignment = .leading
        button.tag = index
        button.addTarget(self, action: #selector(optionTapped(_:)), for: .touchUpInside)
        return button
    }

    @objc private func optionTapped(_ sender: UIButton) {
        guard !answering, options.indices.contains(sender.tag) else { return }
        let answer = options[sender.tag]
        answering = true
        setButtons(enabled: false)
        show(status: "Sending…", failed: false)
        Task { await submit(answer: answer) }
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
        if let requestIdentifier {
            UNUserNotificationCenter.current()
                .removeDeliveredNotifications(withIdentifiers: [requestIdentifier])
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
