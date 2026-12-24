import SwiftUI
import UIKit

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var showingProfile = false
    @State private var showingHistory = false
    @State private var routingFor: Question?

    var body: some View {
        VStack(spacing: 0) {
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
                if model.isDemo { DemoBanner() }
                if model.pushBlocked { NotificationsOffBanner() }
                InboxHeader(
                    user: model.user,
                    statusLine: statusLine,
                    onProfile: { showingProfile = true },
                    onHistory: { showingHistory = true }
                )
                InboxView(onShowRoute: { routingFor = $0 })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
        .sheet(isPresented: $showingProfile) {
            if let user = model.user {
                ProfileView(user: user).environment(model)
            }
        }
        .sheet(isPresented: $showingHistory) {
            HistoryView().environment(model)
        }
        .sheet(item: $routingFor) { question in
            RoutingView(question: question).environment(model)
        }
    }

    private var statusLine: String {
        guard let team = model.team else { return "" }
        let people = team.size == 1 ? "1 person" : "\(team.size) people"
        let waiting = model.questions.count
        return waiting == 0
            ? "\(people) · nothing waiting"
            : "\(people) · \(waiting) waiting on you"
    }
}

/// The masthead. Everything in the system hangs off a 2px rule, and this is
/// the first one.
private struct InboxHeader: View {
    let user: UserInfo?
    let statusLine: String
    let onProfile: () -> Void
    let onHistory: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Title beside the actions until the text is large enough that the
        // two start squeezing each other into two-line buttons; then the row
        // becomes a column and everything gets its full width back.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))

        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text("NUDGE")
                    .font(Font2.heading(22))
                    .tracking(-0.44)
                    .foregroundStyle(Theme.ink)
                    .displayType()

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Rectangle()
                        .fill(user?.isAwakeNow == true ? Theme.accent : Theme.neutral400)
                        .frame(width: 8, height: 8)
                        .alignmentGuide(.firstTextBaseline) { $0.height }
                    Text(statusLine)
                        .font(Font2.body(13, weight: .medium))
                        .foregroundStyle(Theme.neutral700)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Only in the row: a Spacer in the column is greedy and opens a
            // chasm between the title and the buttons.
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }

            // Both actions get the same treatment and height. Bare text
            // beside a bordered box read as two unrelated things.
            HStack(spacing: 8) {
                Button(action: onHistory) {
                    Text("History")
                        .font(Font2.body(14, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        // One word: it grows, it never wraps.
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .frame(minHeight: 40)
                        .overlay { Rectangle().stroke(Theme.ink, lineWidth: 1.5) }
                }
                .buttonStyle(.plain)

                Button(action: onProfile) {
                    Text(initials)
                        .font(Font2.body(14, weight: .semibold))
                        .foregroundStyle(Theme.bg)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(8)
                        .frame(minWidth: 40, minHeight: 40)
                        .background(Theme.ink)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Your profile")
            }
        }
        // Without a Spacer the column only takes the width of its widest
        // line, and the header — rule and all — drifts into the middle.
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 14)
        .ruleBelow()
    }

    private var initials: String {
        let parts = (user?.name ?? "?").split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }
}

/// Demo data is a convenience, not a lie: say so on every screen it backs.
private struct DemoBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(Theme.bg).frame(width: 8, height: 8)
            Text("Demo data · no server connected")
                .font(Font2.body(13, weight: .semibold))
            Spacer(minLength: 8)
            Button("Connect") { Task { await model.leaveDemo() } }
                .font(Font2.body(13, weight: .semibold))
                .foregroundStyle(Theme.bg)
                .underline()
        }
        .foregroundStyle(Theme.bg)
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Theme.accent)
    }
}

/// Notifications off is not a degraded state — it is the product not working.
/// Every question would sit unseen in an app nobody has a reason to open.
private struct NotificationsOffBanner: View {
    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(Theme.ink).frame(width: 8, height: 8)
            Text("Notifications are off — nothing will reach you")
                .font(Font2.body(13, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Turn on") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            }
            .font(Font2.body(13, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .underline()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Theme.accentPale)
        .ruleBelow()
    }
}

private struct LoadingView: View {
    var body: some View {
        VStack(spacing: 14) {
            Rectangle().fill(Theme.accent).frame(width: 40, height: 40)
            Text("Connecting…")
                .font(Font2.body(15, weight: .medium))
                .foregroundStyle(Theme.neutral700)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ErrorView: View {
    let message: String
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SignalMark(size: 56, active: false)

            Text("Can't reach the server.")
                .font(Font2.heading(40))
                .tracking(-1.2)
                .lineSpacing(-4)
                .foregroundStyle(Theme.ink)
                .displayType()

            Text(message)
                .font(Font2.body(16))
                .foregroundStyle(Theme.neutral800)

            Text(ServerSettings.url)
                .font(Font2.mono(13))
                .foregroundStyle(Theme.bg)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.ink)

            Button("Try again") { Task { await model.start() } }
                .buttonStyle(PrimaryBlock())
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}
