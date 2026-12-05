import SwiftUI

/// Floating status for the current install session.
/// Never claims "installed": iOS does not tell us, so the last state is "handed to iOS".
struct InstallStatusBar: View {
    @EnvironmentObject private var installer: InstallCoordinator

    var body: some View {
        if installer.state != .idle {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(installer.currentTitle).font(.subheadline.bold()).lineLimit(1)
                    Spacer()
                    Button { installer.cancel() } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundColor(.secondary)
                }
                Text(message).font(.footnote)
                if let p = progress { ProgressView(value: p) }
                if installer.state == .readyToInstall || installer.state == .waitingForIOS {
                    Button("تثبيت الآن") { installer.openInstallPrompt() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal)
        }
    }

    private var message: String {
        switch installer.state {
        case .idle: return ""
        case .downloading: return "جاري التحميل…"
        case .verifying: return "جاري التحقق من الملف…"
        case .extracting: return "جاري فك الملف…"
        case .signing: return "جاري التوقيع بشهادتك…"
        case .packaging: return "جاري التجهيز…"
        case .preparingServer: return "جاري تجهيز التثبيت…"
        case .readyToInstall: return "جاهز للتثبيت."
        case .waitingForIOS: return "بانتظار iOS… وافق على رسالة التثبيت."
        case .sending: return "جاري إرسال التطبيق لـ iOS، لا تطلع من StrongStore."
        case .handedOff: return "تم تسليم التطبيق لـ iOS. تحقق من الشاشة الرئيسية."
        case .signedOnly: return "تم التوقيع، وانحفظت النسخة الموقّعة بالمكتبة."
        case .failed(let m): return m
        }
    }

    private var progress: Double? {
        switch installer.state {
        case .downloading(let p), .sending(let p): return p
        default: return nil
        }
    }
}
