import SwiftUI

struct AppDetailView: View {
    let app: AppEntry
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var installer: InstallCoordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        AppIcon(url: app.iconURL, size: 84)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(app.name).font(.title3.bold())
                            if let d = app.developerName { Text(d).foregroundColor(.secondary) }
                            if let v = app.latest?.version { Text("الإصدار \(v)").font(.caption).foregroundColor(.secondary) }
                        }
                    }

                    installButton

                    if certificates.defaultCertificate == nil {
                        Label("استورد شهادتك من تبويب الشهادات حتى تگدر تثبّت.", systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundColor(.orange)
                    }

                    if let desc = app.localizedDescription, !desc.isEmpty {
                        Text(desc).font(.body)
                    }
                }
                .padding()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } } }
        }
    }

    private var installButton: some View {
        Button {
            guard let v = app.latest, let url = URL(string: v.downloadURL) else { return }
            Task { await installer.install(title: app.name, url: url, sha256: v.sha256, size: v.size, certificates: certificates) }
        } label: {
            Text(installer.isBusy ? "جاري العمل…" : "تثبيت")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .buttonStyle(.borderedProminent)
        .disabled(installer.isBusy || certificates.defaultCertificate == nil || app.latest == nil)
    }
}
