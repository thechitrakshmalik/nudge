import SwiftUI

struct PairingView: View {
    let code: PairingCode

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Connect your agent")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                    Text("Run the command below on the machine your agent runs on.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }

                CodeDisplay(code: code.code)

                Text("Expires in \(code.expiresInMinutes) minutes")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)

                if let command = code.pairCommand {
                    CommandBox(command: "\(command) pair \(code.code)")
                }

                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.caption)
                    Text("This screen advances by itself once pairing lands.")
                        .font(.caption)
                }
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 2)
            }
            .padding(24)
        }
    }
}

/// The code is the one thing a user might read aloud or retype, so it gets
/// the largest type in the app.
private struct CodeDisplay: View {
    let code: String

    var body: some View {
        Text(code)
            .font(.system(size: 46, weight: .bold, design: .monospaced))
            .kerning(8)
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
            // Trailing kerning pushes the glyphs left of centre; nudge back.
            .padding(.leading, 8)
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
            .accessibilityLabel(
                Text(code.map(String.init).joined(separator: " "))
            )
    }
}

private struct CommandBox: View {
    let command: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Wrap rather than scroll horizontally: a horizontal ScrollView
            // propagates its content's intrinsic width and blows out the
            // parent layout, and long paths are easier to read wrapped anyway.
            Text(command)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.accent)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
                .background(Theme.surface, in: .rect(cornerRadius: 14))

            Button {
                UIPasteboard.general.string = command
                withAnimation { copied = true }
                Task {
                    try? await Task.sleep(for: .seconds(1.6))
                    withAnimation { copied = false }
                }
            } label: {
                Label(copied ? "Copied" : "Copy command",
                      systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.glass)
        }
    }
}
