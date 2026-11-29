import SwiftUI
import UIKit

/// حركة الشعار عند فتح التطبيق:
/// دائرة تصغر لنقطة ← النقطة تقفز ← الخلفية تنقلب داكنة ← النقطة ترسم حرف S ← تظهر حروف trongStore ← نقطة ذهبية تسقط بالنهاية.
struct IntroSplash: View {
    var onFinish: () -> Void
    @State private var start = Date()
    @State private var finished = false
    @State private var firedBounce = false
    @State private var firedDot = false

    private let word = Array("trongStore")
    private let total: Double = 3.25
    private let fontSize: CGFloat = 46

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSince(start)
            frame(t)
                .onChange(of: t >= 0.85) { if $0 { haptic(.light, &firedBounce) } }
                .onChange(of: t >= 2.42) { if $0 { haptic(.soft, &firedDot) } }
                .onChange(of: t >= total) { if $0 { finish() } }
        }
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .ignoresSafeArea()
        .accessibilityLabel("StrongStore")
    }

    // MARK: - الإطار حسب الزمن

    @ViewBuilder private func frame(_ t: Double) -> some View {
        let flip = smooth(clamp((t - 0.95) / 0.18))                 // الخلفية تنقلب
        let shrink = easeIn(clamp(t / 0.45))                         // الدائرة تصغر
        let drawS = easeInOut(clamp((t - 1.05) / 0.55))             // رسم S
        let fadeOut = smooth(clamp((t - 2.9) / 0.35))
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                // الخلفية: كريمي ← داكن
                Color(hex: 0xF1ECE4)
                Color(hex: 0x05090E).opacity(flip)
                RadialGradient(colors: [Color(hex: 0x2FC7FF).opacity(0.28 * flip), .clear], center: .center, startRadius: 10, endRadius: 320)

                // 1-2) الدائرة ثم النقطة القافزة
                if t < 1.15 {
                    let d = lerp(260, 16, shrink)
                    let bounce = t > 0.45 ? -sin(Double.pi * clamp((t - 0.45) / 0.45)) * 90 : 0
                    let squash = (t > 0.86 && t < 0.98) ? 1.25 : 1.0
                    Circle()
                        .fill(t < 0.95 ? Color(hex: 0x0B1118) : Color(hex: 0x4FD6FF))
                        .frame(width: d * squash, height: d / squash)
                        .position(x: center.x - (t > 1.0 ? wordOffset * smooth(clamp((t - 1.0) / 0.15)) : 0),
                                  y: center.y + bounce)
                        .shadow(color: Color(hex: 0x4FD6FF).opacity(flip * 0.8), radius: 12)
                }

                // 3-5) الكلمة
                if t >= 1.0 {
                    word(t: t, drawS: drawS)
                        .position(center)
                }
            }
            .opacity(1 - fadeOut)
            .scaleEffect(1 + 0.08 * fadeOut)
        }
    }

    /// إزاحة حرف S عن المنتصف (حتى النقطة تروح لمكانه)
    private var wordOffset: CGFloat { fontSize * 2.9 }

    private func word(t: Double, drawS: Double) -> some View {
        let h = fontSize * 0.74
        return HStack(alignment: .lastTextBaseline, spacing: 0) {
            SLetter()
                .trim(from: 0, to: drawS)
                .stroke(LinearGradient(colors: [Color(hex: 0xE9FBFF), Color(hex: 0x4FD6FF), Color(hex: 0x0889B6)], startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: h * 0.2, lineCap: .round, lineJoin: .round))
                .frame(width: h * 0.68, height: h)
                .shadow(color: Color(hex: 0x4FD6FF).opacity(0.7), radius: 10)
                .padding(.trailing, 2)
                .alignmentGuide(.lastTextBaseline) { d in d[.bottom] }
            ForEach(Array(word.enumerated()), id: \.offset) { i, ch in
                let p = easeOut(clamp((t - 1.5 - Double(i) * 0.055) / 0.32))
                Text(String(ch))
                    .font(.system(size: fontSize, weight: .heavy, design: .rounded))
                    .foregroundStyle(i >= 5 ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xFFF3C4), Color(hex: 0xF2C96A), Color(hex: 0xB9842C)], startPoint: .top, endPoint: .bottom))
                                            : AnyShapeStyle(Color.white))
                    .opacity(p)
                    .offset(y: (1 - p) * 26)
                    .blur(radius: (1 - p) * 6)
            }
            // النقطة الذهبية بالنهاية
            let dp = clamp((t - 2.2) / 0.3)
            Circle()
                .fill(Color(hex: 0xF2C96A))
                .frame(width: fontSize * 0.2, height: fontSize * 0.2)
                .offset(y: dp < 1 ? -(1 - easeOutBounce(dp)) * 120 : 0)
                .opacity(t >= 2.2 ? 1 : 0)
                .padding(.leading, 3)
                .alignmentGuide(.lastTextBaseline) { d in d[.bottom] }
        }
        .environment(\.layoutDirection, .leftToRight)
        .fixedSize()
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onFinish()
    }
    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle, _ flag: inout Bool) {
        guard !flag else { return }
        flag = true
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    // MARK: - منحنيات
    private func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat { a + (b - a) * CGFloat(t) }
    private func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
    private func easeIn(_ x: Double) -> Double { x * x * x }
    private func easeOut(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
    private func easeInOut(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
    private func easeOutBounce(_ x: Double) -> Double {
        let n1 = 7.5625, d1 = 2.75
        if x < 1 / d1 { return n1 * x * x }
        if x < 2 / d1 { let y = x - 1.5 / d1; return n1 * y * y + 0.75 }
        if x < 2.5 / d1 { let y = x - 2.25 / d1; return n1 * y * y + 0.9375 }
        let y = x - 2.625 / d1; return n1 * y * y + 0.984375
    }
}

/// حرف S هندسي من قوسين (يرتسم بالتدريج عبر trim)
struct SLetter: Shape {
    func path(in r: CGRect) -> Path {
        // صندوق مرجعي 30×46
        let sx = r.width / 30, sy = r.height / 46
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + x * sx, y: r.minY + y * sy) }
        var p = Path()
        let rad = 10.5
        // القوس العلوي: من يمين-أعلى، فوق، يسار، إلى المنتصف
        let top = stride(from: -30.0, through: -270.0, by: -6.0).map { a -> CGPoint in
            let q = a * .pi / 180; return pt(15 + rad * cos(q), 12.5 + rad * sin(q))
        }
        // القوس السفلي: من المنتصف، يمين، تحت، إلى يسار-أسفل
        let bottom = stride(from: -90.0, through: 150.0, by: 6.0).map { a -> CGPoint in
            let q = a * .pi / 180; return pt(15 + rad * cos(q), 33.5 + rad * sin(q))
        }
        p.move(to: top[0])
        top.dropFirst().forEach { p.addLine(to: $0) }
        bottom.dropFirst().forEach { p.addLine(to: $0) }
        return p
    }
}
