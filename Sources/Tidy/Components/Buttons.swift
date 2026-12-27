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
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .contentShape(shape)
                .focusEffectDisabled()
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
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
