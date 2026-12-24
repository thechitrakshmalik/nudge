import SwiftUI
import UIKit

/// Modernist — the tokens from the design system, one-to-one.
/// Paper ground, ink rules, a single hot accent, and no rounded corners
/// anywhere: the squareness is the identity, so there is no radius token.
enum Theme {
    static let bg = Color(hex: 0xF3F2F2)
    static let surface = Color(hex: 0xEAE9E9)
    static let ink = Color(hex: 0x201E1D)
    static let accent = Color(hex: 0xEC3013)
    static let accentDeep = Color(hex: 0xAE1800)   // accent-700, for text on paper
    static let accentPale = Color(hex: 0xFFE0D9)   // accent-200

    static let neutral200 = Color(hex: 0xEAE7E7)
    static let neutral300 = Color(hex: 0xD7D3D3)
    static let neutral400 = Color(hex: 0xBAB6B6)
    static let neutral700 = Color(hex: 0x605D5D)
    static let neutral800 = Color(hex: 0x444141)

    static let divider = Color(hex: 0x201E1D).opacity(0.4)

    /// Every rule in the system is one of these two weights.
    static let rule: CGFloat = 2
    static let hairline: CGFloat = 1
}

// MARK: - Type

/// Archivo is the system's typeface, bundled with the app; each role falls
/// back to the nearest system configuration if it ever fails to load.
///
/// Every role here scales with the reader's text size. A custom font only
/// does that when it is built `relativeTo:` a text style — `fixedSize:`,
/// which this used to pass everywhere, opts out — and at the default size it
/// still renders at exactly `size`, so nothing in the design moves until
/// somebody moves the slider.
enum Font2 {
    private static let archivoAvailable: Bool = {
        UIFont(name: "Archivo-ExtraBold", size: 12) != nil
            && UIFont(name: "Archivo-Regular", size: 12) != nil
    }()

    /// The text style each point size borrows its scaling curve from: the
    /// nearest one, so a 13pt line grows like a footnote and a 40pt line
    /// grows like a large title.
    private static func curve(for size: CGFloat) -> Font.TextStyle {
        switch size {
        case ..<12: .caption2
        case ..<13: .caption
        case ..<14: .footnote
        case ..<16: .subheadline
        case ..<18: .callout
        case ..<20: .body
        case ..<22: .title3
        case ..<28: .title2
        default: .largeTitle
        }
    }

    /// Display and headings — 800 weight, tight.
    static func heading(_ size: CGFloat) -> Font {
        archivoAvailable
            ? .custom("Archivo-ExtraBold", size: size, relativeTo: curve(for: size))
            : .system(curve(for: size), weight: .heavy)
    }

    static func body(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        guard archivoAvailable else { return .system(curve(for: size), weight: weight) }
        // Font.Weight isn't Comparable, so match the two faces the system
        // actually ships rather than trying to order them.
        let heavier: Set<Font.Weight> = [.semibold, .bold, .heavy, .black]
        let face = heavier.contains(weight) ? "Archivo-SemiBold" : "Archivo-Regular"
        return .custom(face, size: size, relativeTo: curve(for: size))
    }

    /// Codes, agent names, timings — anything read aloud or retyped.
    /// SwiftUI has no `.system(size:relativeTo:)`, so this scales a
    /// monospaced UIFont and hands the result over. That reads the device's
    /// text size directly rather than the view's, so `.displayType()` does
    /// not reach it — pass `max:` to cap a code that would otherwise run off
    /// the side of its box.
    static func mono(
        _ size: CGFloat,
        weight: Font.Weight = .medium,
        max ceiling: CGFloat? = nil
    ) -> Font {
        let base = UIFont.monospacedSystemFont(ofSize: size, weight: uiWeight(weight))
        let metrics = UIFontMetrics(forTextStyle: uiStyle(curve(for: size)))
        let scaled = ceiling.map { metrics.scaledFont(for: base, maximumPointSize: $0) }
            ?? metrics.scaledFont(for: base)
        return Font(scaled)
    }

    private static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        default: .regular
        }
    }

    private static func uiStyle(_ style: Font.TextStyle) -> UIFont.TextStyle {
        switch style {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        @unknown default: .body
        }
    }

    /// The small uppercase section labels the system uses everywhere.
    static func label(_ size: CGFloat = 12) -> Font {
        body(size, weight: .semibold)
    }
}

extension View {
    /// Section label: uppercase, tracked out, muted.
    func sectionLabel() -> some View {
        self.font(Font2.label())
            .tracking(0.96)
            .textCase(.uppercase)
            .foregroundStyle(Theme.neutral700)
    }

    /// Display type scales, but only two steps. A 40pt headline at the
    /// largest accessibility size would fill the screen on its own and push
    /// what you came to do off the bottom; the text you have to *read* —
    /// questions, options, status, answers — carries no cap at all.
    func displayType() -> some View {
        self.dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// A full-width ink rule, the system's main structural device.
    func ruleBelow(_ weight: CGFloat = Theme.rule) -> some View {
        self.overlay(alignment: .bottom) {
            Rectangle().fill(Theme.ink).frame(height: weight)
        }
    }
}

struct InkRule: View {
    var weight: CGFloat = Theme.rule
    var color: Color = Theme.ink
    var body: some View {
        Rectangle().fill(color).frame(height: weight)
    }
}

// MARK: - Buttons

/// Solid accent block. One per screen — the system tints only the primary.
struct PrimaryBlock: ButtonStyle {
    var height: CGFloat = 52
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Font2.body(16, weight: .semibold))
            .foregroundStyle(Theme.bg)
            // Padding inside the minimum height, so the block keeps its 52pt
            // at the default text size and grows past it at the large ones.
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: height)
            .padding(.horizontal, 16)
            .background(configuration.isPressed ? Theme.accentDeep : Theme.accent)
            .contentShape(Rectangle())
    }
}

/// Paper with an ink rule around it.
struct SecondaryBlock: ButtonStyle {
    var height: CGFloat = 52
    var bordered = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Font2.body(16, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: height)
            .padding(.horizontal, 16)
            .background(configuration.isPressed ? Theme.neutral300 : Theme.bg)
            .overlay {
                if bordered {
                    Rectangle().stroke(Theme.ink, lineWidth: Theme.rule)
                }
            }
            .contentShape(Rectangle())
    }
}

/// Text only, no chrome.
struct GhostButton: ButtonStyle {
    var size: CGFloat = 15
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Font2.body(size, weight: .semibold))
            .foregroundStyle(configuration.isPressed ? Theme.neutral700 : Theme.ink)
            .contentShape(Rectangle())
    }
}

// MARK: - Tag

struct Tag: View {
    enum Kind { case outline, neutral, accent }
    let text: String
    var kind: Kind = .neutral

    var body: some View {
        Text(text)
            .font(Font2.body(12, weight: .semibold))
            .tracking(0.3)
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(background)
            .overlay {
                if kind == .outline {
                    Rectangle().stroke(Theme.ink, lineWidth: 1.5)
                }
            }
            .fixedSize()
    }

    private var foreground: Color {
        switch kind {
        case .outline: Theme.ink
        case .neutral: Theme.neutral700
        case .accent: Theme.bg
        }
    }

    private var background: Color {
        switch kind {
        case .outline: .clear
        case .neutral: Theme.neutral200
        case .accent: Theme.accent
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// The app's own mark — the signal lamp, at interface scale.
/// A bare accent square said nothing on an error screen; this at least
/// says *this app*, and greys its arcs when there's no signal.
struct SignalMark: View {
    var size: CGFloat = 56
    /// Arcs are muted when the app can't reach anything.
    var active = true

    var body: some View {
        let lamp = size * 0.18
        let stroke = size * 0.0625

        ZStack {
            ForEach(Array([0.3125, 0.5078].enumerated()), id: \.offset) { index, factor in
                let radius = size * factor
                ForEach([0.0, 180.0], id: \.self) { rotation in
                    Arc(start: -45, end: 45)
                        .stroke(
                            (active ? Theme.ink : Theme.neutral400)
                                .opacity(index == 0 ? 0.85 : 0.4),
                            style: StrokeStyle(lineWidth: stroke, lineCap: .butt)
                        )
                        .frame(width: radius * 2, height: radius * 2)
                        .rotationEffect(.degrees(rotation))
                }
            }

            Circle()
                .fill(active ? Theme.accent : Theme.neutral400)
                .frame(width: lamp * 2, height: lamp * 2)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct Arc: Shape {
    let start: Double
    let end: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: rect.width / 2,
            startAngle: .degrees(start),
            endAngle: .degrees(end),
            clockwise: false
        )
        return path
    }
}
