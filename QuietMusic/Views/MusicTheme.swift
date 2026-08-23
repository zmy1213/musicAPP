import SwiftUI
import UIKit

enum MusicTheme {
    static let accent = Color(red: 0.91, green: 0.29, blue: 0.35)
    static let accentSoft = accent.opacity(0.075)
    static let indigo = Color(red: 0.32, green: 0.39, blue: 0.78)
    static let teal = Color(red: 0.08, green: 0.55, blue: 0.57)
    static let amber = Color(red: 0.86, green: 0.56, blue: 0.18)
    static let accentGradient = LinearGradient(
        colors: [accent, Color(red: 0.95, green: 0.43, blue: 0.28)],
        startPoint: .leading,
        endPoint: .trailing
    )
    static let searchGradient = LinearGradient(
        colors: [accent.opacity(0.16), indigo.opacity(0.12), teal.opacity(0.10)],
        startPoint: .leading,
        endPoint: .trailing
    )
    static let sidebar = Color(
        uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor.secondarySystemBackground
                : UIColor(red: 0.952, green: 0.958, blue: 0.970, alpha: 1)
        }
    )
    static let canvas = Color(uiColor: .systemBackground)
    static let surface = Color(
        uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor.tertiarySystemBackground
                : UIColor(red: 0.975, green: 0.978, blue: 0.985, alpha: 1)
        }
    )
    static let separator = Color.primary.opacity(0.07)
    static let muted = Color.secondary.opacity(0.78)
}

enum QuietLayout {
    static let wideLayoutBreakpoint: CGFloat = 840
    static let maximumContentWidth: CGFloat = 1_220

    static func sidebarWidth(for availableWidth: CGFloat) -> CGFloat {
        min(max(availableWidth * 0.19, 214), 252)
    }

    static func contentPadding(for availableWidth: CGFloat) -> CGFloat {
        switch availableWidth {
        case ..<900: return 22
        case ..<1_180: return 28
        default: return 36
        }
    }

    static func playerBarHeight(for availableHeight: CGFloat) -> CGFloat {
        availableHeight >= 900 ? 98 : 90
    }
}

enum QuietMotion {
    static let quick = Animation.easeOut(duration: 0.18)
    static let standard = Animation.spring(response: 0.42, dampingFraction: 0.88)
    static let navigation = Animation.spring(response: 0.5, dampingFraction: 0.9)

    static func whenAllowed(
        _ animation: Animation = standard,
        reduceMotion: Bool
    ) -> Animation? {
        reduceMotion ? nil : animation
    }
}

struct QuietPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var pressedScale: CGFloat = 0.975

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(
                QuietMotion.whenAllowed(.easeOut(duration: 0.14), reduceMotion: reduceMotion),
                value: configuration.isPressed
            )
    }
}

struct QuietCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .background(
                MusicTheme.surface.opacity(0.72),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.045), lineWidth: 0.5)
            }
    }
}

extension View {
    func quietCard(cornerRadius: CGFloat = 18) -> some View {
        modifier(QuietCardModifier(cornerRadius: cornerRadius))
    }
}
