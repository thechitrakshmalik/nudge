import SwiftUI

struct InboxView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.questions.isEmpty {
                EmptyInbox()
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(model.questions) { question in
                            QuestionCard(
                                question: question,
                                isAnswering: model.answering.contains(question.id)
                            ) { answer in
                                Task { await model.answer(question, with: answer) }
                            }
                            .transition(.asymmetric(
                                insertion: .move(edge: .top).combined(with: .opacity),
                                removal: .scale(scale: 0.96).combined(with: .opacity)
                            ))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 32)
                    .animation(.snappy(duration: 0.28), value: model.questions)
                }
                .refreshable { await model.refresh() }
            }
        }
    }
}

private struct EmptyInbox: View {
    @State private var breathing = false

    var body: some View {
        VStack(spacing: 10) {
            Circle()
                .stroke(Theme.secondaryText.opacity(0.3), lineWidth: 2)
                .frame(width: 46, height: 46)
                .overlay {
                    Circle()
                        .fill(Theme.secondaryText)
                        .frame(width: 14, height: 14)
                        .opacity(breathing ? 0.25 : 1)
                }
                .padding(.bottom, 14)

            Text("No pages")
                .font(.title3.weight(.semibold))

            Text("Your agents are running unblocked.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 3).repeatForever(autoreverses: true)) {
                breathing = true
            }
        }
    }
}
