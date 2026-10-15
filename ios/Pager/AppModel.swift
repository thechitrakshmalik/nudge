import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class AppModel {
    enum Screen: Equatable {
        case loading
        case error(String)
        case pairing(PairingCode)
        case inbox
    }

    private(set) var screen: Screen = .loading
    private(set) var questions: [Question] = []
    private(set) var answering: Set<String> = []

    private var device: Device?
    private var pollTask: Task<Void, Never>?

    private let inboxInterval: Duration = .seconds(5)
    private let pairingInterval: Duration = .seconds(3)

    // MARK: - Lifecycle

    func start() async {
        do {
            let device = try await resolveDevice()
            self.device = device

            let status = try await PagerAPI.shared.status(device)
            if status.paired {
                await showInbox()
            } else {
                try await showPairing()
            }
        } catch {
            screen = .error(error.localizedDescription)
        }
    }

    private func resolveDevice() async throws -> Device {
        if let stored = DeviceStore.load() { return stored }
        let created = try await PagerAPI.shared.register(name: UIDevice.current.name)
        DeviceStore.save(created)
        return created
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
        guard let status = try? await PagerAPI.shared.status(device) else { return }
        if status.paired { await showInbox() }
    }

    // MARK: - Inbox

    func showInbox() async {
        screen = .inbox
        await refresh()
        startPolling(interval: inboxInterval, tick: refresh)
    }

    func refresh() async {
        guard let device, case .inbox = screen else { return }
        guard let latest = try? await PagerAPI.shared.questions(device) else { return }
        questions = latest
    }

    func answer(_ question: Question, with value: String) async {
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
        } catch {
            // Leave the card in place — a failed answer that silently vanished
            // would be worse than one the user can retry.
        }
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
