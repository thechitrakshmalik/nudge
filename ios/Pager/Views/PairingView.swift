import SwiftUI

struct PairingView: View {
    let code: PairingCode
    @Environment(AppModel.self) private var model
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Pair an agent").font(Font2.heading(22)).tracking(-0.44)
                Spacer()
                Button("Done") { Task { await model.showInbox() } }
                    .font(Font2.body(15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .accessibilityLabel("Back to inbox")
            }
            .padding(.top, 24)
            .padding(.bottom, 16)
            .ruleBelow()

            VStack(alignment: .leading, spacing: 8) {
                Text("Pairing code").sectionLabel()

                // Six cells divided by rules, not six boxes — one object.
                HStack(spacing: 0) {
                    ForEach(Array(code.code.enumerated()), id: \.offset) { index, character in
                        if index > 0 {
                            Rectangle().fill(Theme.ink).frame(width: Theme.rule)
                        }
                        Text(String(character))
                            .font(Font2.mono(34, weight: .bold, max: 44))
                            .foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(minHeight: 72)
                .overlay { Rectangle().stroke(Theme.ink, lineWidth: Theme.rule) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(code.code.map(String.init).joined(separator: " "))

                Text("Expires in \(code.expiresInMinutes) minutes")
                    .font(Font2.body(14))
                    .foregroundStyle(Theme.neutral700)
            }
            .padding(.top, 32)

            VStack(alignment: .leading, spacing: 8) {
                Text("Run in your agent's terminal").sectionLabel()

                Text(command)
                    .font(Font2.mono(13))
                    .foregroundStyle(Theme.bg)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Theme.ink)

                Button {
                    UIPasteboard.general.string = command
                    withAnimation { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(1.6))
                        withAnimation { copied = false }
                    }
                } label: {
                    HStack {
                        Text(copied ? "Copied" : "Copy command")
                        Spacer()
                        Text("⧉")
                    }
                }
                .buttonStyle(SecondaryBlock(height: 48))
            }
            .padding(.top, 32)

            Spacer(minLength: 24)

            HStack(spacing: 12) {
                Rectangle().fill(Theme.accent).frame(width: 10, height: 10)
                Text("Waiting for agent…")
                    .font(Font2.body(15, weight: .medium))
                Spacer()
            }
            .padding(.top, 16)
            .overlay(alignment: .top) { InkRule() }
            .padding(.bottom, 32)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var command: String {
        "\(code.pairCommand ?? "npx agent-nudge") pair \(code.code)"
    }
}
