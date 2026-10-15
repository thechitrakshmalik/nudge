import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var showingProfile = false

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(live: isLive, user: model.user) {
                showingProfile = true
            }

            Group {
                switch model.screen {
                case .welcome:
                    WelcomeView()
                case .loading:
                    LoadingView()
                case .error(let message):
                    ErrorView(message: message)
                case .pairing(let code):
                    PairingView(code: code)
                case .inbox:
                    InboxView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A .background never expands its host's size, so the oversized blur
        // circles can't push the layout wider than the screen.
        .background { AmbientBackground() }
        .sheet(isPresented: $showingProfile) {
            if let user = model.user {
                ProfileView(user: user)
                    .environment(model)
            }
        }
    }

    private var isLive: Bool {
        if case .inbox = model.screen { return true }
        return false
    }
}

/// The only glass that's always on screen. Liquid Glass belongs to the
/// navigation layer — bars and floating controls — never to content.
private struct HeaderBar: View {
    let live: Bool
    let user: UserInfo?
    let onProfile: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(live ? Theme.accent : Theme.secondaryText)
                .frame(width: 9, height: 9)
                .shadow(color: live ? Theme.accent.opacity(0.8) : .clear, radius: 6)

            Text("Pager")
                .font(.system(size: 17, weight: .semibold, design: .rounded))

            Spacer()

            if let user {
                Button(action: onProfile) {
                    HStack(spacing: 6) {
                        Image(systemName: user.isAwakeNow ? "sun.max.fill" : "moon.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(user.isAwakeNow ? Theme.accent : Theme.secondaryText)
                        Text(user.name)
                            .font(.footnote.weight(.medium))
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .accessibilityLabel("Your profile, \(user.isAwakeNow ? "awake" : "asleep")")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
}

private struct LoadingView: View {
    var body: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large).tint(Theme.accent)
            Text("Connecting…")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
        }
    }
}

private struct ErrorView: View {
    let message: String
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 36))
                .foregroundStyle(Theme.secondaryText)

            Text("Can't reach the server")
                .font(.title3.weight(.semibold))

            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)

            Text(ServerSettings.url)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .glassEffect(.regular, in: .rect(cornerRadius: 9))

            Button("Try again") {
                Task { await model.start() }
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accent)
            .padding(.top, 4)
        }
        .padding(32)
    }
}
