import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    @State private var name = ""
    @State private var inviteCode = ""
    @State private var joining = false
    @FocusState private var focused: Field?

    private enum Field { case name, code }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(joining ? "Join your team" : "Set up Pager")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                    Text(joining
                         ? "Enter the invite code from someone already on the team."
                         : "Your agents will page you here when they need a decision.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                LabeledField(label: "Your name") {
                    TextField("e.g. Priya", text: $name)
                        .textInputAutocapitalization(.words)
                        .focused($focused, equals: .name)
                        .submitLabel(joining ? .next : .go)
                }

                if joining {
                    LabeledField(label: "Invite code") {
                        TextField("8 characters", text: $inviteCode)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(.system(.body, design: .monospaced))
                            .focused($focused, equals: .code)
                            .submitLabel(.go)
                            .onChange(of: inviteCode) { _, new in
                                inviteCode = String(
                                    new.uppercased()
                                        .filter { $0.isLetter || $0.isNumber }
                                        .prefix(8)
                                )
                            }
                    }
                }

                if let error = model.joinError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.42))
                }

                Button(action: submit) {
                    HStack {
                        if model.busy { ProgressView().tint(Theme.accentInk) }
                        Text(joining ? "Join team" : "Create my team")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accent)
                .disabled(model.busy || (joining && inviteCode.count < 4))

                Button(joining ? "I don't have a code" : "I have an invite code") {
                    withAnimation(.snappy) {
                        joining.toggle()
                        model.joinError = nil
                    }
                }
                .buttonStyle(.glass)
                .frame(maxWidth: .infinity)

                Text(joining
                     ? "Joining links this phone to an existing team. You'll start receiving the questions routed to you."
                     : "Creating a team gives you an invite code to share with teammates later.")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            .padding(24)
        }
        .onAppear { focused = .name }
    }

    private func submit() {
        focused = nil
        Task {
            if joining {
                await model.joinTeam(name: name, inviteCode: inviteCode)
            } else {
                await model.createTeam(name: name)
            }
        }
    }
}

struct LabeledField<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label.uppercased())
                .font(.caption2.weight(.semibold))
                .kerning(0.6)
                .foregroundStyle(Theme.secondaryText)
            content
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(Theme.surface, in: .rect(cornerRadius: 13))
                .overlay {
                    RoundedRectangle(cornerRadius: 13)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                }
        }
    }
}
