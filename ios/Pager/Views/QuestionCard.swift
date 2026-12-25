import SwiftUI

/// A question is a full-bleed row divided by ink rules, not a floating card.
/// The question itself is display type — it should be readable at arm's
/// length, because that is how it will be read.
struct QuestionCard: View {
    let question: Question
    let isAnswering: Bool
    let onAnswer: (String) -> Void
    let onShowRoute: () -> Void

    @State private var writing = false
    @State private var draft = ""
    @FocusState private var typing: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if question.wasEscalated {
                Text("Passed to you — nobody before you answered")
                    .font(Font2.body(13, weight: .semibold))
                    .foregroundStyle(Theme.accentDeep)
            }

            Text(question.question)
                .font(Font2.heading(24))
                .tracking(-0.36)
                .lineSpacing(-3)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)

            if let context = question.context, !context.isEmpty {
                Text(context)
                    .font(Font2.body(14))
                    .foregroundStyle(Theme.neutral800)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !question.options.isEmpty {
                optionStack
            }

            if writing {
                replyField
            } else if question.allowText {
                Button("Type an answer instead") {
                    withAnimation(.snappy(duration: 0.2)) { writing = true }
                    typing = true
                }
                .buttonStyle(GhostButton(size: 14))
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(question.wasEscalated ? Theme.accentPale.opacity(0.5) : Theme.bg)
        .opacity(isAnswering ? 0.4 : 1)
        .allowsHitTesting(!isAnswering)
        .ruleBelow()
    }

    private var header: some View {
        // The agent's name is an identifier people retype; breaking it across
        // two lines mid-word is worse than giving it a row of its own, which
        // is what happens once the tags beside it stop fitting.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))

        return layout {
            Button(action: onShowRoute) {
                Text(question.agent)
                    .font(Font2.mono(14, weight: .bold))
                    .foregroundStyle(Theme.accentDeep)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows who has been asked")

            if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }

            HStack(spacing: 8) {
                if let tag = question.tag {
                    Tag(text: tag, kind: .outline)
                }
                TimelineView(.periodic(from: .now, by: 15)) { _ in
                    Tag(text: question.age, kind: .neutral)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One ink box with the options stacked inside it, divided by rules.
    /// Each carries its position as a key, which is how people refer to them.
    private var optionStack: some View {
        VStack(spacing: 0) {
            ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                if index > 0 { InkRule() }
                Button { onAnswer(option) } label: {
                    HStack {
                        Text(option)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Text("\(index + 1)")
                            .font(Font2.mono(12))
                            .opacity(0.7)
                    }
                }
                .buttonStyle(index == 0
                    ? AnyButtonStyle(PrimaryBlock())
                    : AnyButtonStyle(SecondaryBlock(bordered: false)))
            }
        }
        .overlay { Rectangle().stroke(Theme.ink, lineWidth: Theme.rule) }
    }

    private var replyField: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Your answer goes straight to the agent", text: $draft, axis: .vertical)
                .font(Font2.body(16))
                .lineLimit(2...4)
                // Answers here are full of words no dictionary has — grep,
                // staging, a branch name, a container id. Left on,
                // autocorrect turns "grep" into "grip" and the agent runs
                // the wrong thing. Smart punctuation is handled on the way
                // out, in PlainText, because the lock screen's field is
                // iOS's own and takes no settings from us.
                .autocorrectionDisabled()
                .focused($typing)
                .padding(12)
                .overlay { Rectangle().stroke(Theme.ink, lineWidth: Theme.rule) }

            HStack(spacing: 8) {
                Button("Cancel") {
                    withAnimation(.snappy(duration: 0.2)) { writing = false }
                    draft = ""
                }
                .buttonStyle(GhostButton(size: 14))

                Spacer()

                Button {
                    let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !value.isEmpty else { return }
                    typing = false
                    onAnswer(value)
                } label: {
                    HStack(spacing: 8) { Text("Send to agent"); Text("→") }
                }
                .buttonStyle(PrimaryBlock(height: 44))
                .frame(width: 180)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}

/// Lets one ForEach pick between two concrete button styles.
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ style: S) {
        make = { AnyView(style.makeBody(configuration: $0)) }
    }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
