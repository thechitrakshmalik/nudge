import SwiftUI

/// Everything routing runs on: who you are, when you're reachable, and what
/// you're the right person for.
struct ProfileView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var edit: ProfileEdit
    @State private var newTag = ""
    @State private var saved = false

    private let suggested = ["security", "infra", "db", "backend", "frontend",
                             "billing", "design", "legal", "data", "mobile"]

    init(user: UserInfo) {
        _edit = State(initialValue: user.edit)
    }

    var body: some View {
        NavigationStack {
            Form {
                identitySection
                hoursSection
                tagsSection
                teamSection
            }
            .scrollContentBackground(.hidden)
            .background { AmbientBackground() }
            .navigationTitle("You")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saved ? "Saved" : "Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(model.busy)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Sections

    private var identitySection: some View {
        Section {
            TextField("Your name", text: $edit.name)
                .textInputAutocapitalization(.words)

            NavigationLink {
                TimeZonePicker(selection: $edit.timezone)
            } label: {
                LabeledContent("Time zone") {
                    Text(shortZone(edit.timezone))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        } header: {
            Text("Identity")
        } footer: {
            Text("Your name is what teammates see on a question you answered.")
        }
    }

    private var hoursSection: some View {
        Section {
            HourPicker(label: "Start", hour: $edit.hoursStart)
            HourPicker(label: "End", hour: $edit.hoursEnd)

            LabeledContent("Right now") {
                HStack(spacing: 6) {
                    Circle()
                        .fill(awakeNow ? Theme.accent : Theme.secondaryText)
                        .frame(width: 7, height: 7)
                    Text(awakeNow ? "Awake" : "Asleep")
                        .foregroundStyle(awakeNow ? Theme.accent : Theme.secondaryText)
                }
                .font(.subheadline.weight(.medium))
            }
        } header: {
            Text("Working hours")
        } footer: {
            Text(hoursFooter)
        }
    }

    private var tagsSection: some View {
        Section {
            if !edit.tags.isEmpty {
                TagFlow(tags: edit.tags) { tag in
                    withAnimation(.snappy) { edit.tags.removeAll { $0 == tag } }
                }
                .padding(.vertical, 4)
            }

            HStack {
                TextField("Add an area, e.g. security", text: $newTag)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { addTag(newTag) }
                Button("Add") { addTag(newTag) }
                    .disabled(cleaned(newTag).isEmpty)
            }

            if !unusedSuggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(unusedSuggestions, id: \.self) { tag in
                            Button { addTag(tag) } label: {
                                Text(tag)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.white.opacity(0.07),
                                                in: .capsule)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listRowInsets(.init(top: 6, leading: 16, bottom: 6, trailing: 0))
            }
        } header: {
            Text("What you're the person for")
        } footer: {
            Text("A question tagged `security` goes to a security person who's awake before anyone else. With no tags you're still paged, just later in the order.")
        }
    }

    @ViewBuilder
    private var teamSection: some View {
        if let team = model.team {
            Section {
                LabeledContent("Members", value: "\(team.size)")

                if let code = team.inviteCode {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(code)
                            .font(.system(size: 30, weight: .bold, design: .monospaced))
                            .kerning(5)
                            .foregroundStyle(Theme.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .padding(.leading, 5)
                            .glassEffect(.regular, in: .rect(cornerRadius: 16))

                        ShareLink(
                            item: "Join me on Pager. Install the app and use invite code \(code)"
                        ) {
                            Label("Share invite", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Team")
            } footer: {
                Text("Anyone with this code can join and start receiving questions.")
            }
        }
    }

    // MARK: - Helpers

    private var awakeNow: Bool {
        UserInfo(id: "", name: "", timezone: edit.timezone,
                 hoursStart: edit.hoursStart, hoursEnd: edit.hoursEnd,
                 tags: []).isAwakeNow
    }

    private var hoursFooter: String {
        if edit.hoursStart == edit.hoursEnd {
            return "Start and end match, so you're treated as always on call."
        }
        if edit.hoursStart > edit.hoursEnd {
            return "This window runs overnight, from \(pad(edit.hoursStart)):00 to \(pad(edit.hoursEnd)):00 the next day."
        }
        return "You'll be treated as awake between \(pad(edit.hoursStart)):00 and \(pad(edit.hoursEnd)):00 in \(shortZone(edit.timezone))."
    }

    private var unusedSuggestions: [String] {
        suggested.filter { !edit.tags.contains($0) }
    }

    private func cleaned(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespaces).lowercased()
            .filter { $0.isLetter || $0.isNumber || $0 == "-" }
    }

    private func addTag(_ raw: String) {
        let tag = cleaned(raw)
        guard !tag.isEmpty, !edit.tags.contains(tag), edit.tags.count < 10 else { return }
        withAnimation(.snappy) { edit.tags.append(tag) }
        newTag = ""
    }

    private func save() {
        Task {
            if await model.saveProfile(edit) {
                saved = true
                try? await Task.sleep(for: .seconds(0.4))
                dismiss()
            }
        }
    }
}

private func pad(_ hour: Int) -> String { String(format: "%02d", hour) }

private func shortZone(_ identifier: String) -> String {
    identifier.split(separator: "/").last.map(String.init)?
        .replacingOccurrences(of: "_", with: " ") ?? identifier
}

// MARK: - Pieces

private struct HourPicker: View {
    let label: String
    @Binding var hour: Int

    var body: some View {
        Picker(label, selection: $hour) {
            ForEach(0..<24, id: \.self) { h in
                Text("\(pad(h)):00").tag(h)
            }
        }
    }
}

private struct TagFlow: View {
    let tags: [String]
    let onRemove: (String) -> Void

    private let columns = [GridItem(.adaptive(minimum: 90), spacing: 8)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(tags, id: \.self) { tag in
                Button { onRemove(tag) } label: {
                    HStack(spacing: 5) {
                        Text(tag)
                            .font(.footnote.weight(.medium))
                            .lineLimit(1)
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Theme.accent.opacity(0.15), in: .capsule)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .accessibilityLabel("Remove \(tag)")
            }
        }
    }
}

private struct TimeZonePicker: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var identifiers: [String] {
        let all = TimeZone.knownTimeZoneIdentifiers.sorted()
        guard !query.isEmpty else { return all }
        return all.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List(identifiers, id: \.self) { identifier in
            Button {
                selection = identifier
                dismiss()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shortZone(identifier))
                        Text(identifier)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    if identifier == selection {
                        Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .scrollContentBackground(.hidden)
        .background { AmbientBackground() }
        .searchable(text: $query, prompt: "Search time zones")
        .navigationTitle("Time zone")
        .navigationBarTitleDisplayMode(.inline)
    }
}
