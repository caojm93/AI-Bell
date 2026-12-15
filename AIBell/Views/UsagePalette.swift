import AppKit
import SwiftUI

/// Mirrors the light and dark sRGB tokens in cloud-sync/public/style.css.
enum UsagePalette {
    static let background = adaptive(0xF5F7FC, 0x0D1525)
    static let surface = adaptive(0xFFFFFF, 0x162238)
    static let surfaceSoft = adaptive(0xF1F5FB, 0x1B2C47)
    static let ink = adaptive(0x14203B, 0xF0F5FF)
    static let muted = adaptive(0x52617E, 0xB5C4DF)
    static let line = adaptive(0xD7E0EE, 0x334866)
    static let accent = adaptive(0x2057BE, 0x9DC4FF)
    static let accentInk = adaptive(0xFFFFFF, 0x0D2040)
    static let fill = adaptive(0x3077D8, 0x7EB4FF)
    static let warning = adaptive(0x995200, 0xFFD079)
    static let track = adaptive(0xE2E9F4, 0x344866)

    /// The web meter uses the consumed percentage even in remaining mode.
    static func progress(usedPercent: Double) -> Color {
        usedPercent >= 85 ? warning : fill
    }

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

extension View {
    func usagePanelStyle() -> some View {
        foregroundStyle(UsagePalette.ink)
            .tint(UsagePalette.fill)
    }

    func usageField(isFocused: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return textFieldStyle(.plain)
            .foregroundStyle(UsagePalette.ink)
            .padding(.horizontal, 8)
            .frame(minHeight: 26)
            .background(UsagePalette.background, in: shape)
            .overlay {
                shape.strokeBorder(isFocused ? UsagePalette.fill : UsagePalette.line, lineWidth: isFocused ? 2 : 1)
                    .allowsHitTesting(false)
            }
    }

    func usageCard(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(UsagePalette.surface, in: shape)
            .overlay(shape.strokeBorder(UsagePalette.line).allowsHitTesting(false))
    }
}

struct UsageDivider: View {
    var body: some View {
        Divider().overlay(UsagePalette.line)
    }
}
