import Foundation
import Observation
import UIKit
import UserNotifications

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
    /// An app whose only job is to buzz has to say so when it can't.
    private(set) var pushAuthorization: UNAuthorizationStatus = .notDetermined
    var joinError: String?

    private var device: Device?
    private var pollTask: Task<Void, Never>?
    private var pendingToken: String?

    /// Whether the team already had an agent when the pairing screen opened.
    ///
    /// `paired` describes the *team*, not the code on screen: the server sets
    /// it the first time any agent pairs and it is true forever after. So
    /// advancing to the inbox the moment it reads true worked exactly once —
    /// the first pairing. Every visit after that, including every "Pair
    /// another agent", was evicted by the first poll tick three seconds in,
    /// before the code could be read, let alone typed into a terminal.
    private var pairedWhenPairingOpened = false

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

    /// Ask for notifications at the first moment the answer means something.
    ///
    /// This used to run at launch, so the system prompt landed on the welcome
    /// screen before the person had typed their name — asking permission to
    /// interrupt them on behalf of a team they had not joined yet, for agents
    /// they had not connected. There is one prompt per install and no way to
    /// re-ask, and a "Don't Allow" is the whole product dead, so it is worth
    /// waiting the fifteen seconds until they are inside and the question
    /// answers itself.
    func requestNotificationsIfNeeded() async {
        guard pushAuthorization == .notDetermined else { return }
        await PushService.shared.requestAuthorization()
        pushAuthorization = PushService.shared.authorization
    }

    /// Re-read on every return to the foreground: the switch lives in
    /// Settings, so it can change while the app is in the background.
    func refreshPushAuthorization() async {
        await PushService.shared.refreshAuthorization()
        pushAuthorization = PushService.shared.authorization
    }

    /// True once we have asked and been told no — not merely "not yet asked".
    var pushBlocked: Bool {
        pushAuthorization == .denied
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
    ///
    /// The system can launch the app *because* of the reply, so this may run
    /// before `start()` has loaded the credential — in which case the answer
    /// was being dropped on the floor, silently, which is the one failure this
    /// product cannot have. Read the Keychain directly rather than wait.
    private func answerById(_ questionId: String, with value: String) async {
        guard let device = device ?? DeviceStore.load() else { return }
        if self.device == nil { self.device = device }
        try? await PagerAPI.shared.answer(
            device, questionId: questionId, answer: value
        )
        questions.removeAll { $0.id == questionId }
        await PushService.shared.clearDelivered(questionId: questionId)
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
            // Demo data is for someone who has never registered and is only
            // looking around. This device *has* a team, so filling the inbox
            // with invented questions during a dropped connection would be a
            // lie told at exactly the wrong moment — the user cannot tell a
            // fabricated page from a real one at a glance, and the whole
            // product is "this is real, answer it". Say we can't reach the
            // server, and offer to try again.
            screen = .error(error.localizedDescription)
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
        // Read before the screen appears, so the poll can tell a first pairing
        // — where landing in the inbox is the reward — from adding a second
        // machine, where it is an eviction.
        pairedWhenPairingOpened = status?.paired ?? false
        screen = .pairing(code)
        startPolling(interval: pairingInterval, tick: pollPairing)
    }

    private func pollPairing() async {
        guard let device else { return }

        // A pairing code is good for ten minutes, and this screen is one people
        // sit on — they open it, go to find their terminal, get pulled into
        // something else. It used to leave a dead code on screen with no way to
        // get another but to leave the screen and come back, which nobody would
        // guess. Anyone reviewing the app would hit the same wall, and "could
        // not finish setup" is how an App Store submission fails.
        //
        // Renewing invalidates the old code, so this never runs while a code is
        // comfortably alive — only once it is about to stop working anyway.
        if case .pairing(let shown) = screen, shown.isDying() {
            if let fresh = try? await PagerAPI.shared.pairingCode(device) {
                screen = .pairing(fresh)
            }
            // A failed renewal keeps the old code up and tries again on the
            // next tick; three seconds later is soon enough.
        }

        guard let latest = try? await PagerAPI.shared.status(device) else { return }
        status = latest
        // Only a first pairing leaves on its own. A team that was already
        // paired holds the code until "Done" is tapped, because `paired` is
        // true from the instant this screen opens and would otherwise bounce
        // it straight back.
        if latest.paired && !pairedWhenPairingOpened { await showInbox() }
    }

    // MARK: - Inbox

    func showInbox() async {
        screen = .inbox
        await refresh()
        startPolling(interval: inboxInterval, tick: refresh)
        // Inside, with a team: now the prompt is a sentence they can answer.
        await requestNotificationsIfNeeded()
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

    /// Returning to the app: pick up where we left off, and retry if the
    /// last attempt failed.
    func resumeFromForeground() async {
        switch screen {
        case .error:
            await start()
        case .pairing:
            // Most codes die while the app is in the background. Check on the
            // way back in rather than making someone look at a dead code until
            // the next poll tick.
            await pollPairing()
        default:
            await refresh()
        }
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
            await PushService.shared.clearDelivered(questionId: question.id)
        } catch PagerError.notAssignedToYou {
            // It escalated while this card was on screen. Drop it rather than
            // leaving a button that can never work. The notification goes too:
            // it is now someone else's question.
            questions.removeAll { $0.id == question.id }
            await PushService.shared.clearDelivered(questionId: question.id)
        } catch {
            // Leave the card in place — a failed answer that silently vanished
            // would be worse than one the user can retry.
        }
    }

    // MARK: - Account deletion

    /// Delete this account, then forget it on this phone.
    ///
    /// Apple requires an in-app route to this for any app that creates an
    /// account (5.1.1(v)), and Nudge creates one the moment you type a name.
    ///
    /// Order matters. The server goes first, and the local credentials are
    /// cleared only once it has confirmed — a failure the other way round
    /// would leave an account nobody can reach, still holding a name and
    /// still being paged, with no way back in to delete it.
    ///
    /// Returns false if the server refused, so the screen can say so and the
    /// person can try again.
    func deleteAccount() async -> Bool {
        guard let device else { return false }
        busy = true
        defer { busy = false }

        do {
            try await PagerAPI.shared.deleteAccount(device)
        } catch PagerError.staleCredentials {
            // The server has already forgotten this phone. Nothing to delete,
            // so fall through and clear this side rather than trapping anyone
            // on an account that no longer exists.
        } catch {
            joinError = error.localizedDescription
            return false
        }

        stopPolling()
        DeviceStore.clear()
        self.device = nil
        status = nil
        questions = []
        answering = []
        joinError = nil
        screen = .welcome
        return true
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

    /// `tick` is always a method on this model, so the closure holds the model
    /// for as long as the task runs. That is intended — the model is owned by
    /// the scene and outlives every poll — but it means a `[weak self]` here
    /// would be decoration, not a guard, so it is left out rather than
    /// implying a weakness the capture does not have. `stopPolling`, and the
    /// cancel on the line below, are what actually end it.
    private func startPolling(interval: Duration, tick: @escaping () async -> Void) {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                if Task.isCancelled { return }
                await tick()
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }
}
