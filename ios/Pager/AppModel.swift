import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class AppModel {
    enum Screen: Equatable {
        case welcome
        case loading
        case error(String)
        case pairing(PairingCode)
        case inbox
    }

    private(set) var screen: Screen = .loading
    private(set) var questions: [Question] = []
    private(set) var answering: Set<String> = []
    private(set) var status: DeviceStatus?
    private(set) var busy = false
    /// Serving fabricated data because no server could be reached.
    private(set) var isDemo = false
    var joinError: String?

    private var device: Device?
    private var pollTask: Task<Void, Never>?
    private var pendingToken: String?

    private let inboxInterval: Duration = .seconds(5)
    private let pairingInterval: Duration = .seconds(3)

    var team: TeamInfo? { status?.team }
    var user: UserInfo? { status?.user }

    // MARK: - Push

    /// Wire the notification plumbing to this model once, at launch.
    func connectPush() {
        AppDelegate.onToken = { [weak self] token in
            await self?.submitApnsToken(token)
        }
        PushService.shared.onReply = { [weak self] questionId, answer in
            await self?.answerById(questionId, with: answer)
        }
        PushService.shared.onOpenQuestion = { [weak self] _ in
            Task { await self?.refresh() }
        }
        PushService.shared.start()
    }

    func requestNotifications() async {
        await PushService.shared.requestAuthorization()
    }

    private func submitApnsToken(_ token: String) async {
        // The token can arrive before registration finishes; hold it and
        // send once there is a device to attach it to.
        guard let device else {
            pendingToken = token
            return
        }
        try? await PagerAPI.shared.registerApnsToken(device, token: token)
    }

    private func flushPendingToken() async {
        guard let token = pendingToken, let device else { return }
        pendingToken = nil
        try? await PagerAPI.shared.registerApnsToken(device, token: token)
    }

    /// Answer straight from a notification, where there is no card on screen.
    private func answerById(_ questionId: String, with value: String) async {
        guard let device else { return }
        try? await PagerAPI.shared.answer(
            device, questionId: questionId, answer: value
        )
        questions.removeAll { $0.id == questionId }
    }

    // MARK: - Lifecycle

    func start() async {
        guard let stored = DeviceStore.load() else {
            // No device yet: offer the real setup, but reaching the server
            // is still what decides whether that setup can work.
            if await serverReachable() {
                screen = .welcome
            } else {
                enterDemo()
            }
            return
        }
        device = stored
        await refreshStatusAndRoute()
    }

    private func refreshStatusAndRoute() async {
        guard let device else { return }
        do {
            let latest = try await PagerAPI.shared.status(device)
            status = latest
            await flushPendingToken()
            // Always land in the inbox. Pairing used to be a gate here, which
            // trapped anyone who hadn't paired yet — including out of reach of
            // the invite code — and meant a paired team could never show a
            // second code for another machine. It is reachable from the inbox
            // now instead.
            await showInbox()
        } catch PagerError.staleCredentials {
            // The server doesn't know this phone any more — a reset, a wipe,
            // or a different server. Start over rather than dead-ending on an
            // error screen the user can't get past.
            DeviceStore.clear()
            self.device = nil
            status = nil
            screen = .welcome
        } catch {
            // A server you cannot reach is a dead end, and the app is worth
            // looking at without one. Fall into demo rather than stranding
            // the person on an error screen.
            enterDemo()
        }
    }

    // MARK: - Demo

    func enterDemo() {
        isDemo = true
        status = DemoData.status
        questions = DemoData.questions
        screen = .inbox
        stopPolling()
    }

    func leaveDemo() async {
        isDemo = false
        questions = []
        status = nil
        screen = .loading
        await start()
    }

    // MARK: - Joining or starting a team

    func createTeam(name: String) async {
        await registerDevice(name: name, inviteCode: nil)
    }

    func joinTeam(name: String, inviteCode: String) async {
        await registerDevice(name: name, inviteCode: inviteCode)
    }

    private func registerDevice(name: String, inviteCode: String?) async {
        busy = true
        joinError = nil
        defer { busy = false }

        do {
            let created = try await PagerAPI.shared.register(
                name: name.isEmpty ? UIDevice.current.name : name,
                timezone: TimeZone.current.identifier,
                inviteCode: inviteCode
            )
            DeviceStore.save(created)
            device = created
            screen = .loading
            await refreshStatusAndRoute()
        } catch {
            joinError = error.localizedDescription
        }
    }

    // MARK: - Profile

    func saveProfile(_ edit: ProfileEdit) async -> Bool {
        if isDemo {
            status = DeviceStatus(
                deviceId: "demo-device", name: "Demo phone", paired: true,
                team: DemoData.team,
                user: UserInfo(id: "demo-maya", name: edit.name,
                               timezone: edit.timezone, hoursStart: edit.hoursStart,
                               hoursEnd: edit.hoursEnd, tags: edit.tags)
            )
            return true
        }
        guard let device else { return false }
        busy = true
        defer { busy = false }

        do {
            try await PagerAPI.shared.updateProfile(device, edit)
            status = try await PagerAPI.shared.status(device)
            return true
        } catch {
            joinError = error.localizedDescription
            return false
        }
    }

    // MARK: - Pairing

    func showPairing() async throws {
        guard let device else { throw PagerError.notRegistered }
        let code = try await PagerAPI.shared.pairingCode(device)
        screen = .pairing(code)
        startPolling(interval: pairingInterval, tick: pollPairing)
    }

    private func pollPairing() async {
        guard let device else { return }
        guard let latest = try? await PagerAPI.shared.status(device) else { return }
        status = latest
        if latest.paired { await showInbox() }
    }

    // MARK: - Inbox

    func showInbox() async {
        screen = .inbox
        await refresh()
        startPolling(interval: inboxInterval, tick: refresh)
    }

    /// A cheap probe so the app can tell "no server" from "not set up yet".
    private func serverReachable() async -> Bool {
        guard let url = URL(string: "\(ServerSettings.url)/api/health") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 4
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse
        else { return false }
        return (200..<300).contains(http.statusCode)
    }

    func refresh() async {
        if isDemo { return }
        guard let device, case .inbox = screen else { return }
        if let latest = try? await PagerAPI.shared.questions(device) {
            questions = latest
        }
        // Team size and your own awake state drift without any action here,
        // so keep the header honest.
        if let latest = try? await PagerAPI.shared.status(device) {
            status = latest
        }
    }

    func answer(_ question: Question, with value: String) async {
        if isDemo {
            withAnimationRemoval(question)
            return
        }
        guard let device else { return }
        answering.insert(question.id)
        defer { answering.remove(question.id) }

        do {
            try await PagerAPI.shared.answer(
                device,
                questionId: question.id,
                answer: value
            )
            questions.removeAll { $0.id == question.id }
        } catch PagerError.notAssignedToYou {
            // It escalated while this card was on screen. Drop it rather than
            // leaving a button that can never work.
            questions.removeAll { $0.id == question.id }
        } catch {
            // Leave the card in place — a failed answer that silently vanished
            // would be worse than one the user can retry.
        }
    }

    // MARK: - Routing visibility and history

    private func withAnimationRemoval(_ question: Question) {
        questions.removeAll { $0.id == question.id }
    }

    func routeStatus(for questionId: String) async throws -> RouteStatus {
        if isDemo {
            guard let question = DemoData.questions.first(where: { $0.id == questionId })
                ?? questions.first
            else { throw PagerError.notRegistered }
            return DemoData.route(for: question)
        }
        guard let device else { throw PagerError.notRegistered }
        return try await PagerAPI.shared.route(device, questionId: questionId)
    }

    func history(tag: String?, mine: Bool) async throws -> History {
        if isDemo { return DemoData.history(tag: tag, mine: mine) }
        guard let device else { throw PagerError.notRegistered }
        return try await PagerAPI.shared.history(device, tag: tag, mine: mine)
    }

    // MARK: - Polling

    private func startPolling(interval: Duration, tick: @escaping () async -> Void) {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                if Task.isCancelled { return }
                await tick()
                _ = self
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }
}
