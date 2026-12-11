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

/// Archivo is the system's typeface. It is not bundled yet, so each role
/// falls back to the nearest system configuration — heavy weights with the
/// tracking pulled in, which keeps the layout honest until the font ships.
enum Font2 {
    private static let archivoAvailable: Bool = {
        UIFont(name: "Archivo-ExtraBold", size: 12) != nil
            && UIFont(name: "Archivo-Regular", size: 12) != nil
    }()

    /// Display and headings — 800 weight, tight.
    static func heading(_ size: CGFloat) -> Font {
        archivoAvailable
            ? .custom("Archivo-ExtraBold", fixedSize: size)
            : .system(size: size, weight: .heavy)
    }

    static func body(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        guard archivoAvailable else { return .system(size: size, weight: weight) }
        // Font.Weight isn't Comparable, so match the two faces the system
        // actually ships rather than trying to order them.
        let heavier: Set<Font.Weight> = [.semibold, .bold, .heavy, .black]
        let face = heavier.contains(weight) ? "Archivo-SemiBold" : "Archivo-Regular"
        return .custom(face, fixedSize: size)
    }

    /// Codes, agent names, timings — anything read aloud or retyped.
    static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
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
