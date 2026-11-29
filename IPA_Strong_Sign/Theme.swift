import SwiftUI

/// ألوان IPA Strong — نفس ألوان الموقع (ورق كريمي + حبر داكن + سماوي)
enum Theme {
    /// لون يتغيّر حسب الوضع الفاتح/الداكن
    static func dyn(_ light: UInt32, _ dark: UInt32, _ la: CGFloat = 1, _ da: CGFloat = 1) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark, alpha: da) : UIColor(hex: light, alpha: la) }
    }
    static let uiPaper = dyn(0xF1ECE4, 0x0D1117)
    static let uiCard = dyn(0xFBF9F5, 0x151B23)
    static let uiInk = dyn(0x0B1118, 0xEEF2F6)

    static let paper = Color(uiColor: uiPaper)
    static let paper2 = Color(uiColor: dyn(0xE9E2D7, 0x1F2630))
    static let card = Color(uiColor: uiCard)
    static let elevated = Color(uiColor: dyn(0xFFFFFF, 0x1F2630))
    static let ink = Color(uiColor: uiInk)
    static let ink2 = Color(uiColor: dyn(0x46505C, 0xB3BDC8))
    static let ink3 = Color(uiColor: dyn(0x7A838E, 0x7D8894))
    static let line = Color(uiColor: dyn(0x0B1118, 0xFFFFFF, 0.09, 0.1))
    /// خلفية "صلبة" (أزرار وشارات) والنص اللي فوكها
    static let solid = ink
    static let onSolid = Color(uiColor: dyn(0xFFFFFF, 0x0B1118))
    /// بطاقة داكنة دائماً (بطاقة الاشتراك)
    static let night = Color(uiColor: dyn(0x0B1118, 0x1A2330))
    static let accent = Color(uiColor: dyn(0x0889B6, 0x3BB8E6))
    static let accentLight = Color(hex: 0x4FD6FF)
    static let games = Color(uiColor: dyn(0xD8202F, 0xFF4D5A))
    static let social = Color(uiColor: dyn(0x0A8F78, 0x2BC4A0))
    static let gold = Color(uiColor: dyn(0xC48A16, 0xE0A93A))
    static let purple = Color(uiColor: dyn(0x8A3FFC, 0xA77BFF))
    static let blue = Color(uiColor: dyn(0x2F6FDE, 0x5B93FF))
    static let danger = games
    static let ok = social

    static func display(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// المظهر من الإعدادات
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { switch self { case .system: return "تلقائي"; case .light: return "فاتح"; case .dark: return "داكن" } }
    var scheme: ColorScheme? { switch self { case .system: return nil; case .light: return .light; case .dark: return .dark } }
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
    var color: Color = Theme.solid
    var foreground: Color = Theme.onSolid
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
            .background(Theme.elevated.opacity(configuration.isPressed ? 0.7 : 1), in: Capsule())
            .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
    }
}
