import SwiftUI

/// The audit trail: what was asked, who decided, and how long it took.
struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var history: History?
    @State private var filter: String? = nil      // nil = All
    @State private var mineOnly = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("History").font(Font2.heading(22)).tracking(-0.44)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(GhostButton())
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)
            .ruleBelow()

            filters

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let history {
                        Text(headline(history))
                            .sectionLabel()
                            .padding(.horizontal, 24)
                            .padding(.top, 16)
                            .padding(.bottom, 8)

                        if history.entries.isEmpty {
                            Text("Nothing answered yet.")
                                .font(Font2.body(16))
                                .foregroundStyle(Theme.neutral700)
                                .padding(.horizontal, 24)
                                .padding(.top, 8)
                        } else {
                            ForEach(history.entries) { entry in
                                EntryRow(entry: entry)
                            }
                        }
                    } else {
                        Text("Loading…")
                            .font(Font2.body(14))
                            .foregroundStyle(Theme.neutral700)
                            .padding(24)
                    }
                }
                .padding(.bottom, 32)
            }
        }
        .background(Theme.bg)
        .task { await load() }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", active: filter == nil && !mineOnly) {
                    filter = nil; mineOnly = false
                }
                chip("Mine", active: mineOnly) {
                    mineOnly.toggle()
                }
                ForEach(history?.tags ?? [], id: \.self) { tag in
                    chip(tag, active: filter == tag) {
                        filter = filter == tag ? nil : tag
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .overlay(alignment: .bottom) {
            InkRule(weight: Theme.hairline, color: Theme.divider)
        }
        .onChange(of: filter) { _, _ in Task { await load() } }
        .onChange(of: mineOnly) { _, _ in Task { await load() } }
    }

    private func chip(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(Font2.body(14, weight: .semibold))
                .foregroundStyle(active ? Theme.bg : Theme.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minHeight: 36)
                .background(active ? Theme.ink : Theme.bg)
                .overlay { Rectangle().stroke(Theme.ink, lineWidth: 1.5) }
        }
        .buttonStyle(.plain)
    }

    private func headline(_ history: History) -> String {
        let count = history.entries.count
        let noun = count == 1 ? "question" : "questions"
        return "\(count) \(noun) · median \(history.median)"
    }

    private func load() async {
        history = try? await model.history(tag: filter, mine: mineOnly)
    }
}

private struct EntryRow: View {
    let entry: HistoryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.question)
                    .font(Font2.body(15, weight: .semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(entry.took)
                    .font(Font2.mono(13))
                    .foregroundStyle(Theme.neutral700)
            }

            Text(detail)
                .font(Font2.body(13))
                .foregroundStyle(Theme.neutral700)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            InkRule(weight: Theme.hairline, color: Theme.divider)
        }
    }

    private var detail: String {
        var parts = [entry.agent]
        if let answer = entry.answer { parts.append(answer) }
        if let by = entry.answeredBy { parts.append(by) }
        return parts.joined(separator: " · ")
    }
}
