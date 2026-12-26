import Foundation
import UIKit
import UserNotifications

/// Permission, APNs registration, and answering straight from a notification.
///
/// Unlike Web Push, APNs action buttons belong to a *category* registered by
/// the app, not to the individual notification — so arbitrary option labels
/// can't be painted onto the lock screen. A text reply covers the general
/// case; tapping opens the inbox where the real buttons live.
@MainActor
final class PushService: NSObject {
    static let shared = PushService()

    static let categoryIdentifier = "PAGER_QUESTION"
    private static let replyAction = "PAGER_REPLY"

    /// Set by AppModel so a notification reply can be sent without the
    /// service knowing anything about the API.
    var onReply: ((_ questionId: String, _ answer: String) async -> Void)?
    var onOpenQuestion: ((_ questionId: String) -> Void)?

    private(set) var authorization: UNAuthorizationStatus = .notDetermined

    func start() {
        UNUserNotificationCenter.current().delegate = self
        registerCategories()
        Task { await refreshAuthorization() }
    }

    private func registerCategories() {
        let reply = UNTextInputNotificationAction(
            identifier: Self.replyAction,
            title: "Reply",
            options: [],
            textInputButtonTitle: "Send",
            textInputPlaceholder: "Your answer"
        )

        let category = UNNotificationCategory(
            identifier: Self.categoryIdentifier,
            actions: [reply],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )

        // The server tags pages PAGER_1 / PAGER_2 by option count; both map to
        // the same category today, and registering all three keeps older
        // payloads from arriving without actions.
        let variants = ["PAGER_1", "PAGER_2"].map {
            UNNotificationCategory(
                identifier: $0,
                actions: [reply],
                intentIdentifiers: [],
                options: [.customDismissAction]
            )
        }

        UNUserNotificationCenter.current()
            .setNotificationCategories(Set([category] + variants))
    }

    /// Clear any delivered notification still asking a question that has
    /// now been answered.
    ///
    /// The notification cannot be looked up by question id: iOS files it
    /// under an identifier APNs assigned on arrival, and the question id
    /// lives only inside the payload. So the delivered list is searched for
    /// the ones carrying this question and removed by their real identifiers.
    ///
    /// Without this, answering inside the app left the lock-screen
    /// notification in place, still asking, with buttons that would answer a
    /// question that is already closed.
    func clearDelivered(questionId: String) async {
        let center = UNUserNotificationCenter.current()
        let identifiers = await center.deliveredNotifications()
            .filter { ($0.request.content.userInfo["questionId"] as? String) == questionId }
            .map(\.request.identifier)
        guard !identifiers.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
            await refreshAuthorization()
            if granted { UIApplication.shared.registerForRemoteNotifications() }
            return granted
        } catch {
            return false
        }
    }

    func refreshAuthorization() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorization = settings.authorizationStatus
        if settings.authorizationStatus == .authorized {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }
}

extension PushService: UNUserNotificationCenterDelegate {
    /// Show the banner even while the app is open — the inbox may be scrolled
    /// away, and a page is the one thing that should always interrupt.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        guard let questionId = info["questionId"] as? String else { return }

        if let text = response as? UNTextInputNotificationResponse {
            let answer = text.userText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty else { return }
            await MainActor.run { _ = PushService.shared }
            await PushService.shared.onReply?(questionId, answer)
            return
        }

        await MainActor.run {
            PushService.shared.onOpenQuestion?(questionId)
        }
    }
}

/// SwiftUI has no hook for the APNs token callbacks, so a delegate is needed.
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Set by the app so the token can be handed to the server.
    static var onToken: ((String) async -> Void)?

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { await AppDelegate.onToken?(token) }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        // Normal on the simulator without a paired Apple ID, and on a device
        // whose provisioning profile lacks the push capability.
        print("[push] APNs registration failed: \(error.localizedDescription)")
    }
}
