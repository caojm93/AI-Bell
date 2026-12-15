import SwiftUI

private enum ButtonPalette {
    // A restrained gradient keeps white labels legible at both ends.
    static let primary = LinearGradient(
        colors: [Color(red: 0.13, green: 0.43, blue: 0.89), Color(red: 0.09, green: 0.35, blue: 0.81)],
        startPoint: .top, endPoint: .bottom
    )

    static func ink(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.52, green: 0.78, blue: 1) : Color(red: 0.04, green: 0.32, blue: 0.72)
    }
}

/// Shared controls for the menu bar panel. Native menus keep their own item styling.
struct UsageButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, compact, icon }
    let kind: Kind
    let selected: Bool

    init(_ kind: Kind, selected: Bool = false) {
        self.kind = kind
        self.selected = selected
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(UsageButtonSurface(
                kind: kind, selected: selected, pressed: configuration.isPressed,
                destructive: configuration.role == .destructive
            ))
    }
}

struct UsageButtonSurface: ViewModifier {
    let kind: UsageButtonStyle.Kind
    var selected = false
    var pressed = false
    var destructive = false

    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    private var primary: Bool { kind == .primary && !destructive }

    private var foreground: Color {
        if destructive { return UsagePalette.critical }
        if kind == .primary { return .white }
        if selected || (enabled && hovered) { return ButtonPalette.ink(scheme) }
        return kind == .icon ? .secondary : .primary
    }

    func body(content: Content) -> some View {
        let compact = kind == .compact
        let icon = kind == .icon
        let height: CGFloat = compact ? 20 : 28
        let highlight = enabled && (hovered || pressed)
        content
            .font(.system(size: icon ? 14 : compact ? 11 : 12, weight: kind == .primary ? .semibold : .medium))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .padding(.horizontal, icon ? 0 : compact ? 7 : 11)
            .frame(width: icon ? height : nil)
            .frame(minHeight: height)
            .background {
                if primary {
                    Capsule().fill(ButtonPalette.primary)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.5))
                        .shadow(color: .blue.opacity(pressed || !enabled ? 0 : 0.18), radius: 2, y: 1)
                } else {
                    let tint = selected ? UsagePalette.accent : Color.primary
                    Capsule()
                        .fill(tint.opacity(selected ? 0.13 : scheme == .dark ? 0.09 : 0.045))
                        .overlay(Capsule().strokeBorder(tint.opacity(selected ? 0.4 : 0.15), lineWidth: 0.5))
                }
            }
            .overlay {
                let feedback = primary ? (pressed ? Color.black : .white) : (destructive ? .red : UsagePalette.accent)
                Capsule().fill(feedback.opacity(highlight ? (pressed ? 0.15 : 0.085) : 0))
                    .allowsHitTesting(false)
            }
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.55)
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: pressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .onHover { hovered = $0 }
    }
}

// Shared by the dashboard preferences and the cloud setup forms.
struct UsageSegments<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [Value]
    var expand = true
    var large = false
    var symbol: ((Value) -> String)? = nil
    let title: (Value) -> String

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @State private var hovered: Value?
    @Namespace private var namespace

    var body: some View {
        let track = RoundedRectangle(cornerRadius: large ? 12 : 10, style: .continuous)
        let tile = RoundedRectangle(cornerRadius: large ? 9 : 7, style: .continuous)
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let active = selection == option
                Button {
                    if !active { selection = option }
                } label: {
                    HStack(spacing: 5) {
                        if let symbol {
                            Image(systemName: symbol(option)).imageScale(.small).accessibilityHidden(true)
                        }
                        Text(title(option))
                    }
                    .font(.system(size: large ? 14 : 12, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? (large ? Color.white : ButtonPalette.ink(scheme)) : Color.primary)
                    .lineLimit(1)
                    .frame(minWidth: 50, maxWidth: expand ? .infinity : nil, minHeight: large ? 30 : 22)
                    .padding(.horizontal, 9)
                    .background {
                        if active {
                            tile.fill(large ? AnyShapeStyle(ButtonPalette.primary) : AnyShapeStyle(UsagePalette.accent.opacity(scheme == .dark ? 0.22 : 0.12)))
                                .overlay(tile.strokeBorder(UsagePalette.accent.opacity(0.35), lineWidth: 0.7))
                                .matchedGeometryEffect(id: "selection", in: namespace)
                        } else if enabled && hovered == option {
                            tile.fill(Color.primary.opacity(0.06))
                        }
                    }
                    .contentShape(tile)
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hovered = option }
                    else if hovered == option { hovered = nil }
                }
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.primary.opacity(scheme == .dark ? 0.09 : 0.04), in: track)
        .overlay(track.strokeBorder(.primary.opacity(0.10), lineWidth: 0.5))
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: selection)
        .opacity(enabled ? 1 : 0.55)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}
