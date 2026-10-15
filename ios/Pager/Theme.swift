import SwiftUI

enum Theme {
    static let background = Color(red: 0.043, green: 0.051, blue: 0.063)
    static let surface = Color(red: 0.078, green: 0.094, blue: 0.114)
    static let accent = Color(red: 1.0, green: 0.690, blue: 0.125)
    static let accentInk = Color(red: 0.165, green: 0.102, blue: 0.0)
    static let secondaryText = Color(red: 0.545, green: 0.592, blue: 0.651)
}

/// The app sits on a dark, slowly shifting field rather than flat black.
/// Liquid Glass needs something behind it — glass over a flat fill reads as
/// a grey rectangle, because there's nothing for it to refract.
struct AmbientBackground: View {
    var body: some View {
        ZStack {
            Theme.background

            Circle()
                .fill(Theme.accent.opacity(0.16))
                .frame(width: 380, height: 380)
                .blur(radius: 110)
                .offset(x: -120, y: -260)

            Circle()
                .fill(Color(red: 0.16, green: 0.36, blue: 0.85).opacity(0.20))
                .frame(width: 460, height: 460)
                .blur(radius: 130)
                .offset(x: 150, y: 320)
        }
        .ignoresSafeArea()
    }
}
