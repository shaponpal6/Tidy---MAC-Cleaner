import AppKit
import SwiftUI
import TidyCore

/// Every colour, spacing, radius, shadow and motion value in one place.
enum Tokens {
    // 8 pt grid.
    enum Space {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let s: CGFloat = 16
        static let m: CGFloat = 24
        static let l: CGFloat = 32
        static let xl: CGFloat = 48
    }

    /// One corner radius for every card and control group.
    static let radius: CGFloat = 16
    static let smallRadius: CGFloat = 8

    enum Palette {
        /// The single accent colour.
        static let accent = Color(red: 0.16, green: 0.50, blue: 0.96)
        // Risk colours: only ever used with an icon and text.
        static let safe = Color(red: 0.20, green: 0.68, blue: 0.36)
        static let review = Color(red: 0.93, green: 0.62, blue: 0.10)
        static let danger = Color(red: 0.88, green: 0.24, blue: 0.22)
        static let neutral = Color.secondary

        static let cardBackground = Color(nsColor: .controlBackgroundColor)
        static let windowBackground = Color(nsColor: .windowBackgroundColor)
        static let separator = Color(nsColor: .separatorColor)
        static let ringTrack = Color.primary.opacity(0.08)
    }

    enum Shadow {
        static let color = Color.black.opacity(0.08)
        static let radius: CGFloat = 8
        static let y: CGFloat = 2
    }

    /// Motion: most transitions 200–400 ms. With Reduce Motion everything
    /// becomes a plain fade.
    enum Motion {
        static let quick: Double = 0.2
        static let standard: Double = 0.3
        static let slow: Double = 0.4

        static func spring(_ reduce: Bool) -> Animation {
            reduce ? .easeInOut(duration: quick) : .spring(duration: standard, bounce: 0.18)
        }
        static func ease(_ reduce: Bool, duration: Double = standard) -> Animation {
            .easeInOut(duration: reduce ? quick : duration)
        }
        static func fill(_ reduce: Bool) -> Animation {
            reduce ? .easeInOut(duration: quick) : .easeOut(duration: 1.0)
        }
        static func appear(_ reduce: Bool) -> AnyTransition {
            reduce ? .opacity : .scale(scale: 0.92).combined(with: .opacity)
        }
        static func slide(_ reduce: Bool) -> AnyTransition {
            reduce ? .opacity : .move(edge: .bottom).combined(with: .opacity)
        }
    }

    enum Font {
        static let hero = SwiftUI.Font.system(size: 44, weight: .semibold, design: .default).monospacedDigit()
        static let title = SwiftUI.Font.title2.weight(.semibold)
        static let number = SwiftUI.Font.title3.weight(.semibold).monospacedDigit()
        static let body = SwiftUI.Font.body
        static let caption = SwiftUI.Font.caption
    }
}

extension View {
    /// Solid content card: text stays crisp on top of Liquid Glass chrome.
    func tidyCard(padding: CGFloat = Tokens.Space.s) -> some View {
        modifier(CardModifier(padding: padding))
    }
}

struct CardModifier: ViewModifier {
    let padding: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Tokens.Palette.cardBackground, in: RoundedRectangle(cornerRadius: Tokens.radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Tokens.radius, style: .continuous)
                    .strokeBorder(contrast == .increased ? Color.primary.opacity(0.6) : Tokens.Palette.separator.opacity(0.5),
                                  lineWidth: contrast == .increased ? 1.5 : 0.5)
            }
            .shadow(color: Tokens.Shadow.color, radius: Tokens.Shadow.radius, y: Tokens.Shadow.y)
    }
}

extension Tier {
    var color: Color {
        switch self {
        case .safe: Tokens.Palette.safe
        case .review: Tokens.Palette.review
        case .guide: Tokens.Palette.neutral
        case .locked: Tokens.Palette.danger
        }
    }

    var symbol: String {
        switch self {
        case .safe: "checkmark.shield.fill"
        case .review: "eye.fill"
        case .guide: "book.fill"
        case .locked: "lock.fill"
        }
    }
}
