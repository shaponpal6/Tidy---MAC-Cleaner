import SwiftUI

/// Tidy's buttons: big, coloured, and clearly ringed when the keyboard is on them.
struct TidyButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger }
    var kind: Kind = .primary
    var tint: Color = Tokens.Palette.accent
    var large = false
    var wide = false

    func makeBody(configuration: Configuration) -> some View {
        ButtonBody(configuration: configuration, style: self)
    }

    struct ButtonBody: View {
        let configuration: Configuration
        let style: TidyButtonStyle
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovering = false

        var body: some View {
            let color = style.kind == .danger ? Tokens.Palette.danger : style.tint
            let filled = style.kind != .secondary
            let shape = RoundedRectangle(cornerRadius: style.large ? 14 : 10, style: .continuous)
            configuration.label
                .font(.system(size: style.large ? 17 : 13, weight: .semibold, design: .rounded))
                .foregroundStyle(filled ? Color.white : color)
                .padding(.horizontal, style.large ? 26 : 14)
                .frame(maxWidth: style.wide ? .infinity : nil, minHeight: style.large ? 48 : 32)
                .background {
                    if filled {
                        shape.fill(LinearGradient(colors: [color.opacity(0.88), color], startPoint: .top, endPoint: .bottom))
                            .shadow(color: color.opacity(enabled ? 0.35 : 0), radius: hovering ? 9 : 5, y: 2)
                    } else {
                        shape.fill(color.opacity(hovering ? 0.22 : 0.13))
                    }
                }
                .overlay(shape.strokeBorder(color.opacity(filled ? 0 : 0.35)))
                .overlay(shape.inset(by: -3).stroke(color, lineWidth: focused ? 3 : 0))
                .brightness(hovering && enabled && filled ? 0.06 : 0)
                .opacity(enabled ? 1 : 0.4)
                .scaleEffect(reduceMotion || !enabled ? 1 : configuration.isPressed ? 0.95 : hovering ? 1.03 : 1)
                .contentShape(shape)
                .focusEffectDisabled()
                .onHover { hovering = $0 }
                .animation(.spring(response: 0.28, dampingFraction: 0.6), value: hovering)
                .animation(.spring(response: 0.22, dampingFraction: 0.55), value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == TidyButtonStyle {
    static var tidy: TidyButtonStyle { TidyButtonStyle() }
    static var tidySecondary: TidyButtonStyle { TidyButtonStyle(kind: .secondary) }
    static func tidy(_ kind: TidyButtonStyle.Kind = .primary, tint: Color = Tokens.Palette.accent,
                     large: Bool = false, wide: Bool = false) -> TidyButtonStyle {
        TidyButtonStyle(kind: kind, tint: tint, large: large, wide: wide)
    }
}

/// A round coloured button holding one icon, for the end of a row.
struct IconButtonStyle: ButtonStyle {
    var tint: Color = Tokens.Palette.accent

    func makeBody(configuration: Configuration) -> some View {
        IconBody(configuration: configuration, tint: tint)
    }

    private struct IconBody: View {
        let configuration: Configuration
        let tint: Color
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovering = false

        var body: some View {
            let color = enabled ? tint : Color.secondary
            configuration.label
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(hovering && enabled ? Color.white : color)
                .frame(width: 30, height: 30)
                .background(Circle().fill(color.opacity(hovering && enabled ? 1 : 0.14)))
                .overlay(Circle().inset(by: -3).stroke(color, lineWidth: focused ? 3 : 0))
                .scaleEffect(reduceMotion || !enabled ? 1 : configuration.isPressed ? 0.88 : hovering ? 1.14 : 1)
                .contentShape(Circle())
                .focusEffectDisabled()
                .onHover { hovering = $0 }
                .animation(.spring(response: 0.3, dampingFraction: 0.55), value: hovering)
                .animation(.spring(response: 0.2, dampingFraction: 0.5), value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == IconButtonStyle {
    static var tidyIcon: IconButtonStyle { IconButtonStyle() }
    static func tidyIcon(_ tint: Color) -> IconButtonStyle { IconButtonStyle(tint: tint) }
}
