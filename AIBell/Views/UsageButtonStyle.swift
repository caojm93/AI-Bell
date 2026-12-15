import SwiftUI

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
    @State private var hovered = false

    private var emphasized: Bool { !destructive && (kind == .primary || selected) }

    private var foreground: Color {
        if destructive { return UsagePalette.warning }
        if emphasized { return UsagePalette.accentInk }
        if enabled && hovered { return UsagePalette.accent }
        return kind == .icon ? UsagePalette.muted : UsagePalette.ink
    }

    func body(content: Content) -> some View {
        let compact = kind == .compact
        let icon = kind == .icon
        let height: CGFloat = compact ? 20 : 28
        let highlight = enabled && (hovered || pressed)
        let shape = Capsule(style: .circular)
        content
            .font(.system(size: icon ? 14 : compact ? 11 : 12, weight: kind == .primary ? .semibold : .medium))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .padding(.horizontal, icon ? 0 : compact ? 7 : 11)
            .frame(width: icon ? height : nil)
            .frame(minHeight: height)
            .background {
                let tint = destructive ? UsagePalette.warning : UsagePalette.accent
                let feedback = emphasized ? UsagePalette.accentInk : tint
                shape
                    .fill(emphasized ? UsagePalette.accent : UsagePalette.surfaceSoft)
                    .overlay(shape.fill(feedback.opacity(highlight ? (pressed ? 0.15 : 0.07) : 0)))
                    .overlay {
                        if !emphasized { shape.strokeBorder(UsagePalette.line) }
                    }
            }
            .contentShape(shape)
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
                    .foregroundStyle(active ? UsagePalette.accentInk : UsagePalette.muted)
                    .lineLimit(1)
                    .frame(minWidth: 50, maxWidth: expand ? .infinity : nil, minHeight: large ? 30 : 22)
                    .padding(.horizontal, 9)
                    .background {
                        if active {
                            tile.fill(UsagePalette.accent)
                                .matchedGeometryEffect(id: "selection", in: namespace)
                        } else if enabled && hovered == option {
                            tile.fill(UsagePalette.track)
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
        .background(UsagePalette.surfaceSoft, in: track)
        .overlay(track.strokeBorder(UsagePalette.line))
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: selection)
        .opacity(enabled ? 1 : 0.55)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}
