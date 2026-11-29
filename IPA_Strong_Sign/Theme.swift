import SwiftUI

/// ألوان IPA Strong — نفس ألوان الموقع (ورق كريمي + حبر داكن + سماوي)
enum Theme {
    static let paper = Color(hex: 0xF1ECE4)
    static let paper2 = Color(hex: 0xE9E2D7)
    static let card = Color(hex: 0xFBF9F5)
    static let ink = Color(hex: 0x0B1118)
    static let ink2 = Color(hex: 0x46505C)
    static let ink3 = Color(hex: 0x7A838E)
    static let line = Color(hex: 0x0B1118).opacity(0.09)
    static let accent = Color(hex: 0x0889B6)
    static let accentLight = Color(hex: 0x4FD6FF)
    static let games = Color(hex: 0xD8202F)
    static let social = Color(hex: 0x0A8F78)
    static let gold = Color(hex: 0xC48A16)
    static let purple = Color(hex: 0x8A3FFC)
    static let blue = Color(hex: 0x2F6FDE)
    static let danger = Color(hex: 0xD8202F)
    static let ok = Color(hex: 0x0A8F78)

    static func display(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// بطاقة بخلفية فاتحة وحدّ خفيف
struct CardBackground: ViewModifier {
    var radius: CGFloat = 22
    func body(content: Content) -> some View {
        content
            .background(Theme.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }
}

extension View {
    func card(radius: CGFloat = 22) -> some View { modifier(CardBackground(radius: radius)) }
}

/// زر أساسي بلون الحبر
struct InkButtonStyle: ButtonStyle {
    var color: Color = Theme.ink
    var foreground: Color = .white
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold, design: .rounded))
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(color.opacity(configuration.isPressed ? 0.85 : 1), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.25), value: configuration.isPressed)
    }
}

/// زر ثانوي فاتح
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Color.white.opacity(configuration.isPressed ? 0.7 : 1), in: Capsule())
            .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
    }
}
