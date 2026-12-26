import SwiftUI

/// Who has been asked, in order, and where it stands.
///
/// Routing is the thing that makes Pager different and the thing nobody can
/// see. This screen is the product made visible: the chain, the clock, and
/// why each person is where they are.
struct RoutingView: View {
    let question: Question
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var status: RouteStatus?
    @State private var failed: String?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Who's been asked").font(Font2.heading(22)).tracking(-0.44)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(GhostButton())
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)
            .ruleBelow()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    summary

                    Text("Order · one person at a time")
                        .sectionLabel()
                        .padding(.horizontal, 24)
                        .padding(.top, 20)
                        .padding(.bottom, 8)

                    if let stops = status?.stops {
                        ForEach(stops) { stop in
                            StopRow(stop: stop, tag: question.tag)
                        }
                    } else if let failed {
                        Text(failed)
                            .font(Font2.body(14))
                            .foregroundStyle(Theme.neutral700)
                            .padding(.horizontal, 24)
                    } else {
                        Text("Loading…")
                            .font(Font2.body(14))
                            .foregroundStyle(Theme.neutral700)
                            .padding(.horizontal, 24)
                    }
                }
                .padding(.bottom, 32)
            }
        }
        .background(Theme.bg)
        .task { await load() }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Same reflow as the card: the agent's name is an identifier,
            // and breaking it mid-word to make room for two chips is worse
            // than putting the chips on the next line.
            let heading = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
            heading {
                Text(question.agent)
                    .font(Font2.mono(14, weight: .bold))
                    .foregroundStyle(Theme.accentDeep)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if !typeSize.isAccessibilitySize { Spacer() }
                HStack(spacing: 8) {
                    if let tag = question.tag { Tag(text: tag, kind: .outline) }
                    TimelineView(.periodic(from: .now, by: 15)) { _ in
                        Tag(text: question.age, kind: .neutral)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(question.question)
                .font(Font2.heading(22))
                .tracking(-0.33)
                .fixedSize(horizontal: false, vertical: true)

            // Ticks, like the one on the pairing screen. A countdown that is
            // drawn once and then sits still is worse than no countdown: it
            // reads as live, and it quietly becomes wrong within a second.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(expiryLine(at: context.date))
                    .font(Font2.body(14, weight: .medium))
                    .foregroundStyle(Theme.neutral700)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .overlay(alignment: .bottom) { InkRule(weight: Theme.hairline, color: Theme.divider) }
    }

    private func expiryLine(at now: Date) -> String {
        let remaining = Int((question.expiresAt / 1000) - now.timeIntervalSince1970)
        guard remaining > 0 else { return "Expired · the agent has stopped waiting" }
        let minutes = remaining / 60
        let seconds = remaining % 60
        return "Expires in \(minutes):\(String(format: "%02d", seconds)) · then the agent stops and waits"
    }

    private func load() async {
        do {
            status = try await model.routeStatus(for: question.id)
        } catch {
            failed = "Couldn't load the routing order."
        }
    }
}

private struct StopRow: View {
    let stop: RouteStop
    let tag: String?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(String(format: "%02d", stop.position))
                .font(Font2.mono(14, weight: .bold))
                .foregroundStyle(stop.isCurrent ? Theme.ink : Theme.neutral700)
                .fixedSize()
                .frame(minWidth: 28, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(stop.name)
                    .font(Font2.body(16, weight: stop.isCurrent ? .bold : .semibold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(stop.summary(tag: tag))
                    .font(Font2.body(13))
                    .foregroundStyle(stop.isCurrent ? Theme.neutral800 : Theme.neutral700)
                    .fixedSize(horizontal: false, vertical: true)

                // The status chip never wraps, so at large text sizes it takes
                // the row and leaves the name one letter per line. Under the
                // name it costs a line and stays readable.
                if typeSize.isAccessibilitySize { statusTag.padding(.top, 4) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 8)
                statusTag
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(stop.isCurrent ? Theme.accentPale.opacity(0.45) : .clear)
        // The live row is marked with a bar in the margin, the system's way
        // of saying "here" without a box.
        .overlay(alignment: .leading) {
            if stop.isCurrent {
                Rectangle().fill(Theme.accent).frame(width: 4)
            }
        }
        .overlay(alignment: .top) {
            InkRule(
                weight: stop.isCurrent ? Theme.rule : Theme.hairline,
                color: stop.isCurrent ? Theme.ink : Theme.divider
            )
        }
    }

    @ViewBuilder
    private var statusTag: some View {
        switch stop.state {
        case "current":   Tag(text: "Buzzing now", kind: .accent)
        case "asked":     Tag(text: "No answer", kind: .neutral)
        case "answered":  Tag(text: "Answered", kind: .outline)
        default:
            Text(stop.awake ? "Next up" : "Asleep")
                .font(Font2.mono(13))
                .foregroundStyle(Theme.neutral700)
        }
    }
}
