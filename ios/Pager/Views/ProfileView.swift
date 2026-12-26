import SwiftUI

/// Everything routing runs on: who you are, when you're reachable, and what
/// you're the right person for.
struct ProfileView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var edit: ProfileEdit
    @State private var newTag = ""
    @State private var copied = false
    @State private var confirmingDelete = false

    // Widths that have to grow with the text they hold. A minWidth beside a
    // SecondaryBlock — which asks for maxWidth: .infinity — only makes the
    // two share the row evenly, which is not what any of these are.
    // Clamped as well as scaled: these sit beside things that need the rest
    // of the row, and a width that only ever grows pushes the whole sheet
    // wider than the screen.
    @ScaledMetric(relativeTo: .title3) private var stepWidth: CGFloat = 46
    @ScaledMetric(relativeTo: .subheadline) private var addWidth: CGFloat = 80
    @ScaledMetric(relativeTo: .callout) private var copyWidth: CGFloat = 100
    @FocusState private var nameFocused: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    private let suggested = ["security", "infra", "db", "backend", "frontend",
                             "billing", "design", "legal", "data", "mobile"]

    init(user: UserInfo) {
        _edit = State(initialValue: user.edit)
    }

    var body: some View {
        NavigationStack {
            content
        }
        .preferredColorScheme(.light)
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Profile").font(Font2.heading(22)).tracking(-0.44)
                Spacer()
                Button(model.busy ? "Saving…" : "Done") { save() }
                    .buttonStyle(GhostButton())
                    .disabled(model.busy)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 16)
            .ruleBelow()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    identity
                    hours
                    expertise
                    team
                    dangerZone
                }
                .padding(.bottom, 32)
            }
        }
        .background(Theme.bg)
        .alert("Delete your account?", isPresented: $confirmingDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { deleteAccount() }
        } message: {
            Text(deleteWarning)
        }
    }

    /// Says what actually happens, including the part people do not expect:
    /// on a team of one there is nobody left to read the history, so it goes
    /// with them. Being vague here would be the kind of surprise that is only
    /// discovered when it is too late to undo.
    private var deleteWarning: String {
        let base = "Your name, this phone and your working hours are removed from the server. "
        let solo = (model.team?.size ?? 1) <= 1
        let rest = solo
            ? "You are the only member, so your team and everything it has answered is deleted too."
            : "Answers you have already given stay with your team, but your name is removed from them."
        return base + rest + " This cannot be undone."
    }

    // MARK: Identity

    private var identity: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Name").sectionLabel()
                // Boxed, so it reads as something you can type in. Plain text
                // on a line looked like a label and nobody tried tapping it.
                TextField("Your name", text: $edit.name)
                    .font(Font2.body(16, weight: .semibold))
                    .textInputAutocapitalization(.words)
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(minHeight: 48)
                    .overlay {
                        Rectangle().stroke(
                            nameFocused ? Theme.accent : Theme.ink,
                            lineWidth: Theme.rule
                        )
                    }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Timezone").sectionLabel()
                NavigationLink {
                    TimeZonePicker(selection: $edit.timezone)
                } label: {
                    HStack {
                        Text(zoneLabel)
                            .font(Font2.body(16, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        Text("Change")
                            .font(Font2.body(14, weight: .semibold))
                            .foregroundStyle(Theme.accentDeep)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(minHeight: 48)
                    .overlay { Rectangle().stroke(Theme.ink, lineWidth: Theme.rule) }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) {
            InkRule(weight: Theme.hairline, color: Theme.divider)
        }
    }

    private var zoneLabel: String {
        let short = edit.timezone.split(separator: "/").last
            .map { $0.replacingOccurrences(of: "_", with: " ") } ?? edit.timezone
        return "\(short) · \(localNow)"
    }

    private var localNow: String {
        guard let zone = TimeZone(identifier: edit.timezone) else { return "—" }
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: Date())
    }

    // MARK: Hours

    private var hours: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Working hours").sectionLabel()

            HStack(alignment: .firstTextBaseline) {
                Text("\(pad(edit.hoursStart)):00 — \(pad(edit.hoursEnd)):00")
                    .font(Font2.mono(20, weight: .bold, max: 26))
                Spacer()
                Tag(text: awakeNow ? "Awake" : "Asleep",
                    kind: awakeNow ? .accent : .neutral)
            }

            // A day as a bar: the dark band is your window, the accent line
            // is now. Faster to read than two pickers.
            dayBar

            HStack {
                ForEach(["00", "06", "12", "18", "24"], id: \.self) { mark in
                    Text(mark)
                        .font(Font2.mono(11))
                        .foregroundStyle(Theme.neutral700)
                    if mark != "24" { Spacer() }
                }
            }

            // Two steppers fit across the screen until the plus and minus
            // grow; past that they go one above the other rather than
            // dragging the sheet off the side.
            let steppers = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            steppers {
                stepper("Start", hour: $edit.hoursStart)
                stepper("End", hour: $edit.hoursEnd)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) {
            InkRule(weight: Theme.hairline, color: Theme.divider)
        }
    }

    private var dayBar: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let nowX = nowFraction * width

            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.neutral200)

                // An overnight window wraps, so it draws as two bands.
                ForEach(Array(bands.enumerated()), id: \.offset) { _, band in
                    Rectangle()
                        .fill(Theme.ink)
                        .frame(width: max(0, (band.1 - band.0) / 24 * width))
                        .offset(x: band.0 / 24 * width)
                }

                Rectangle()
                    .fill(Theme.accent)
                    .frame(width: 2)
                    .offset(x: nowX - 1)
            }
        }
        .frame(height: 16)
    }

    /// How far through the day it is *where this person is* — not on the
    /// device, or the marker contradicts the time printed above it.
    private var nowFraction: Double {
        var calendar = Calendar(identifier: .gregorian)
        if let zone = TimeZone(identifier: edit.timezone) { calendar.timeZone = zone }
        let parts = calendar.dateComponents([.hour, .minute], from: Date())
        let hour = Double(parts.hour ?? 0)
        let minute = Double(parts.minute ?? 0)
        return (hour + minute / 60) / 24
    }

    /// Working window expressed as one or two spans across a 24-hour day.
    private var bands: [(Double, Double)] {
        let start = Double(edit.hoursStart)
        let end = Double(edit.hoursEnd)
        if start == end { return [(0, 24)] }
        if start < end { return [(start, end)] }
        return [(start, 24), (0, end)]
    }

    /// One box holding the value and both directions, divided by rules —
    /// a plus on its own could only ever wrap the whole way round.
    private func stepper(_ label: String, hour: Binding<Int>) -> some View {
        HStack(spacing: 0) {
            Text("\(label) \(pad(hour.wrappedValue)):00")
                .font(Font2.body(15, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .padding(.leading, 10)
                .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle().fill(Theme.ink).frame(width: 1.5)

            Button {
                hour.wrappedValue = (hour.wrappedValue + 23) % 24
            } label: {
                Text("−")
                    .font(Font2.body(18, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryBlock(height: 44, bordered: false))
            .frame(width: min(stepWidth, 68))
            .accessibilityLabel("Decrease \(label.lowercased()) hour")

            Rectangle().fill(Theme.ink).frame(width: 1.5)

            Button {
                hour.wrappedValue = (hour.wrappedValue + 1) % 24
            } label: {
                Text("+")
                    .font(Font2.body(18, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryBlock(height: 44, bordered: false))
            .frame(width: min(stepWidth, 68))
            .accessibilityLabel("Increase \(label.lowercased()) hour")
        }
        .frame(minHeight: 44)
        .overlay { Rectangle().stroke(Theme.ink, lineWidth: Theme.rule) }
        .accessibilityElement(children: .contain)
        .accessibilityValue("\(hour.wrappedValue) hundred hours")
    }

    private var awakeNow: Bool {
        UserInfo(id: "", name: "", timezone: edit.timezone,
                 hoursStart: edit.hoursStart, hoursEnd: edit.hoursEnd,
                 tags: []).isAwakeNow
    }

    // MARK: Expertise

    private var expertise: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Expertise · asked first for these").sectionLabel()

            FlowTags(
                tags: suggested + edit.tags.filter { !suggested.contains($0) },
                selected: Set(edit.tags)
            ) { tag in
                withAnimation(.snappy(duration: 0.15)) {
                    if edit.tags.contains(tag) {
                        edit.tags.removeAll { $0 == tag }
                    } else if edit.tags.count < 10 {
                        edit.tags.append(tag)
                    }
                }
            }

            HStack(spacing: 0) {
                TextField("Add another area", text: $newTag)
                    .font(Font2.body(15))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(addTag)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 44)
                Rectangle().fill(Theme.ink).frame(width: Theme.rule)
                Button("Add", action: addTag)
                    .buttonStyle(SecondaryBlock(height: 44, bordered: false))
                    .frame(width: min(addWidth, 120))
                    .disabled(cleaned(newTag).isEmpty)
            }
            .overlay { Rectangle().stroke(Theme.ink, lineWidth: Theme.rule) }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) {
            InkRule(weight: Theme.hairline, color: Theme.divider)
        }
    }

    private func cleaned(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespaces).lowercased()
            .filter { $0.isLetter || $0.isNumber || $0 == "-" }
    }

    private func addTag() {
        let tag = cleaned(newTag)
        guard !tag.isEmpty, !edit.tags.contains(tag), edit.tags.count < 10 else { return }
        withAnimation(.snappy(duration: 0.15)) { edit.tags.append(tag) }
        newTag = ""
    }

    // MARK: Team

    @ViewBuilder
    private var team: some View {
        if let team = model.team, let code = team.inviteCode {
            VStack(alignment: .leading, spacing: 8) {
                Text("Team invite code · \(team.size) \(team.size == 1 ? "member" : "members")")
                    .sectionLabel()

                HStack(spacing: 0) {
                    Text(code)
                        .font(Font2.mono(22, weight: .bold, max: 28))
                        .tracking(2.6)
                        .padding(.leading, 16)
                    Spacer(minLength: 8)
                    Button {
                        UIPasteboard.general.string = code
                        withAnimation { copied = true }
                        Task {
                            try? await Task.sleep(for: .seconds(1.6))
                            withAnimation { copied = false }
                        }
                    } label: {
                        Text(copied ? "Copied" : "Copy")
                    }
                    .buttonStyle(SecondaryBlock(height: 48, bordered: false))
                    .frame(width: min(copyWidth, 150))
                }
                .overlay { Rectangle().stroke(Theme.ink, lineWidth: Theme.rule) }

                ShareLink(item: "Join me on Nudge. Install the app and use invite code \(code)") {
                    Text("Share invite")
                        .font(Font2.body(16, weight: .semibold))
                        .foregroundStyle(Theme.bg)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Theme.accent)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }

    // MARK: Leaving

    private var dangerZone: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Account").sectionLabel()

            Text(deleteWarning)
                .font(Font2.body(14))
                .foregroundStyle(Theme.neutral700)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 4)

            Button(model.busy ? "Deleting…" : "Delete account") {
                confirmingDelete = true
            }
            .font(Font2.body(16, weight: .semibold))
            .foregroundStyle(Theme.accentDeep)
            .frame(maxWidth: .infinity, minHeight: 52)
            .overlay { Rectangle().stroke(Theme.accentDeep, lineWidth: Theme.rule) }
            .disabled(model.busy)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private func deleteAccount() {
        Task {
            // Closing only on success keeps any error visible on this screen
            // rather than flashing it behind a sheet on its way out.
            if await model.deleteAccount() { dismiss() }
        }
    }

    private func save() {
        Task {
            if await model.saveProfile(edit) { dismiss() }
        }
    }
}

private func pad(_ hour: Int) -> String { String(format: "%02d", hour) }

/// Wrapping row of selectable area tags.
private struct FlowTags: View {
    let tags: [String]
    let selected: Set<String>
    let onTap: (String) -> Void

    @ScaledMetric(relativeTo: .subheadline) private var columnMin: CGFloat = 92

    var body: some View {
        let columns = [GridItem(.adaptive(minimum: min(columnMin, 180)), spacing: 8)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(tags, id: \.self) { tag in
                let on = selected.contains(tag)
                Button { onTap(tag) } label: {
                    Text(tag)
                        .font(Font2.body(14, weight: .semibold))
                        .foregroundStyle(on ? Theme.bg : Theme.ink)
                        .lineLimit(2)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(on ? Theme.ink : Theme.bg)
                        .overlay { Rectangle().stroke(Theme.ink, lineWidth: 1.5) }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Searchable timezone list. Every zone iOS knows, filtered as you type.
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
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(identifiers, id: \.self) { identifier in
                    Button {
                        selection = identifier
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(shortZone(identifier))
                                    .font(Font2.body(16, weight: .semibold))
                                    .foregroundStyle(Theme.ink)
                                Text(identifier)
                                    .font(Font2.mono(12))
                                    .foregroundStyle(Theme.neutral700)
                            }
                            Spacer()
                            if identifier == selection {
                                Rectangle().fill(Theme.accent).frame(width: 12, height: 12)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .overlay(alignment: .top) {
                            InkRule(weight: Theme.hairline, color: Theme.divider)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .background(Theme.bg)
        .searchable(text: $query, prompt: "Search time zones")
        .navigationTitle("Timezone")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private func shortZone(_ identifier: String) -> String {
    identifier.split(separator: "/").last
        .map { $0.replacingOccurrences(of: "_", with: " ") } ?? identifier
}
