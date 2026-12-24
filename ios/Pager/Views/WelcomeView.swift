import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    @State private var name = ""
    @State private var invite = ""

    // A plain minWidth isn't enough beside a button style that already asks
    // for maxWidth: .infinity — the two just split the row. The width has to
    // scale on its own instead.
    @ScaledMetric(relativeTo: .callout) private var joinWidth: CGFloat = 92
    @FocusState private var focused: Field?

    private enum Field { case name, invite }

    var body: some View {
        // The masthead is pinned and only the body scrolls. Keeping it inside
        // the ScrollView meant that once the keyboard shortened the viewport,
        // the content could be pushed up far enough to pass behind the status
        // bar — the accent square ended up sitting over the clock.
        VStack(alignment: .leading, spacing: 0) {
            masthead

            GeometryReader { proxy in
                ScrollView {
                    content
                        .padding(.horizontal, 24)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: proxy.size.height,
                            alignment: .topLeading
                        )
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
        }
    }

    private var masthead: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("NUDGE")
                .font(Font2.heading(22))
                .tracking(-0.44)
                .displayType()
            Spacer()
            // Read from the bundle: the hardcoded "v1.0" here disagreed
            // with the version actually being built.
            Text(Bundle.main.shortVersion)
                .font(Font2.mono(12, max: 15))
                .foregroundStyle(Theme.neutral700)
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 16)
        // Opaque, or the scrolling headline reads straight through the
        // masthead and collides with the wordmark and its rule.
        .background(Theme.bg)
        .ruleBelow()
        .zIndex(1)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 24)

            VStack(alignment: .leading, spacing: 16) {
                Rectangle().fill(Theme.accent).frame(width: 56, height: 56)

                Text("When an agent needs a decision, one person gets asked.")
                    .font(Font2.heading(40))
                    .tracking(-1.2)
                    .lineSpacing(-6)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .displayType()

                Text("Nudge routes your agents' questions to whoever on the team can answer them, and records who did.")
                    .font(Font2.body(16))
                    .foregroundStyle(Theme.neutral800)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 24)

            VStack(alignment: .leading, spacing: 12) {
                TextField("Your name", text: $name)
                    .font(Font2.body(16, weight: .semibold))
                    .textInputAutocapitalization(.words)
                    .focused($focused, equals: .name)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .frame(minHeight: 52)
                    .overlay { Rectangle().stroke(Theme.ink, lineWidth: Theme.rule) }

                Button {
                    focused = nil
                    Task { await model.createTeam(name: name) }
                } label: {
                    HStack {
                        Text("Create a team")
                        Spacer()
                        Text("→")
                    }
                }
                .buttonStyle(PrimaryBlock())
                .disabled(model.busy)

                // Join is one row: a code field butted against its button, a
                // single ink box divided by a rule rather than two controls.
                HStack(spacing: 0) {
                    TextField("Invite code", text: $invite)
                        .font(Font2.mono(16, weight: .semibold, max: 22))
                        .tracking(1.6)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .focused($focused, equals: .invite)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .onChange(of: invite) { _, new in
                            invite = String(
                                new.uppercased()
                                    .filter { $0.isLetter || $0.isNumber }
                                    .prefix(8)
                            )
                        }

                    Rectangle().fill(Theme.ink).frame(width: Theme.rule)

                    Button("Join") {
                        focused = nil
                        Task { await model.joinTeam(name: name, inviteCode: invite) }
                    }
                    .buttonStyle(SecondaryBlock(height: 48, bordered: false))
                    // Capped: past this the button starts eating the field
                    // it sits beside, and the code becomes unreadable — which
                    // is the one thing this row exists to show.
                    .frame(width: min(joinWidth, 140))
                    .disabled(invite.count < 4 || model.busy)
                    .opacity(invite.count < 4 ? 0.4 : 1)
                }
                // A minimum alone is not enough: the row is still flexible,
                // so the VStack hands it the leftover vertical space and it
                // becomes a tall empty box. fixedSize pins it to its ideal
                // height, which is 48 until the text size pushes it past.
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 48)
                .overlay { Rectangle().stroke(Theme.ink, lineWidth: Theme.rule) }

                if let error = model.joinError {
                    Text(error)
                        .font(Font2.body(14, weight: .medium))
                        .foregroundStyle(Theme.accentDeep)
                }
            }
            .padding(.bottom, 32)
        }
    }
}

extension Bundle {
    /// "v1.0" — the marketing version, as the App Store shows it.
    var shortVersion: String {
        let version = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return "v\(version ?? "—")"
    }
}
