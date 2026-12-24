import SwiftUI

struct InboxView: View {
    @Environment(AppModel.self) private var model
    let onShowRoute: (Question) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if model.questions.isEmpty {
                    EmptyInbox()
                } else {
                    ForEach(model.questions) { question in
                        QuestionCard(
                            question: question,
                            isAnswering: model.answering.contains(question.id),
                            onAnswer: { answer in
                                Task { await model.answer(question, with: answer) }
                            },
                            onShowRoute: { onShowRoute(question) }
                        )
                        .transition(.opacity)
                    }
                    .animation(.snappy(duration: 0.25), value: model.questions)
                }
            }
        }
        .refreshable { await model.refresh() }
        .background(Theme.bg)
    }
}

/// The normal state. It should read as reassurance, not absence.
private struct EmptyInbox: View {
    @Environment(AppModel.self) private var model

    private var paired: Bool { model.status?.paired ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // A fading rank of blocks: quiet, not empty.
            HStack(spacing: 4) {
                ForEach(0..<4) { index in
                    Rectangle()
                        .fill([Theme.ink, Theme.neutral400, Theme.neutral300, Theme.neutral200][index])
                        .frame(width: 12, height: 12)
                }
            }

            Text(paired ? "Nothing needs you." : "No agent yet.")
                .font(Font2.heading(40))
                .tracking(-1.2)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .displayType()

            Text(paired
                 ? "Your agents are running. If one gets stuck on something only you can answer, your phone will buzz once."
                 : "Pair an agent and it can reach you here when it needs a decision it can't make.")
                .font(Font2.body(16))
                .foregroundStyle(Theme.neutral800)
                .fixedSize(horizontal: false, vertical: true)

            // The only route to a pairing code. Without it an unpaired team
            // had nowhere to go, and a paired one could never add a second
            // machine.
            Group {
                if paired {
                    Button("Pair another agent") { pair() }
                        .buttonStyle(SecondaryBlock(height: 48))
                } else {
                    Button("Pair an agent") { pair() }
                        .buttonStyle(PrimaryBlock())
                }
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, 24)
        .padding(.top, 48)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .ruleBelow()
    }

    private func pair() {
        Task { try? await model.showPairing() }
    }
}
