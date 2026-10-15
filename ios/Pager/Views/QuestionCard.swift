import SwiftUI

/// A question is *content*, not navigation — so per Apple's Liquid Glass rules
/// it gets an opaque surface, not glass. Glass here would be "glass on glass"
/// against the header and would hurt legibility of the thing that matters most.
struct QuestionCard: View {
    let question: Question
    let isAnswering: Bool
    let onAnswer: (String) -> Void

    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if question.wasEscalated {
                escalationNote
            }

            Text(question.question)
                .font(.system(size: 17, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)

            if let context = question.context, !context.isEmpty {
                Text(context)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !question.options.isEmpty {
                VStack(spacing: 8) {
                    ForEach(question.options, id: \.self) { option in
                        OptionButton(label: option) { onAnswer(option) }
                    }
                }
                .padding(.top, 2)
            }

            if question.allowText {
                replyField
            }
        }
        .padding(16)
        .background(Theme.surface, in: .rect(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        }
        .opacity(isAnswering ? 0.45 : 1)
        .allowsHitTesting(!isAnswering)
        .overlay {
            if isAnswering {
                ProgressView().tint(Theme.accent)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 7) {
            Text(question.agent)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Theme.accent.opacity(0.12), in: .rect(cornerRadius: 6))
                .lineLimit(1)

            if let tag = question.tag {
                Text(tag)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.07), in: .capsule)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            // Question is Equatable and never changes once polled, so the age
            // would freeze at render time. A timeline re-renders it on its own.
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                Text(question.age)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
            }
        }
    }

    /// Being second in line changes how urgent this is — say so rather than
    /// letting it look like a fresh question.
    private var escalationNote: some View {
        Label(
            "Passed to you — nobody before you answered",
            systemImage: "arrow.turn.down.right"
        )
        .font(.caption)
        .foregroundStyle(Theme.accent.opacity(0.9))
    }

    private var replyField: some View {
        HStack(spacing: 8) {
            TextField(
                question.options.isEmpty ? "Type an answer…" : "Or type an answer…",
                text: $typed
            )
            .textFieldStyle(.plain)
            .focused($typing)
            .submitLabel(.send)
            .onSubmit(send)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.05), in: .rect(cornerRadius: 12))

            Button("Send", action: send)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(typed.isEmpty ? Theme.secondaryText : Theme.accent)
                .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func send() {
        let value = typed.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        typing = false
        onAnswer(value)
        typed = ""
    }
}

private struct OptionButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(label)
                    .font(.system(size: 15, weight: .medium))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.07), in: .rect(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .stroke(Color.white.opacity(0.09), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }
}
