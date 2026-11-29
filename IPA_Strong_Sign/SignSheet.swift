import SwiftUI

/// ورقة التوقيع والتثبيت — لتطبيق من السورس أو من المكتبة
struct SignSheet: View {
    enum Target { case catalog(CatalogApp), local(LocalApp) }

    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let target: Target
    @State private var certID: UUID?
    @State private var addCert = false

    private var key: String { if case .catalog(let a) = target { return a.id }; if case .local(let a) = target { return a.id.uuidString }; return "" }
    private var title: String { switch target { case .catalog(let a): return a.name; case .local(let a): return a.name } }
    private var version: String { switch target { case .catalog(let a): return a.version; case .local(let a): return a.version } }
    private var bundleID: String { switch target { case .catalog(let a): return a.bundleID; case .local(let a): return a.bundleID } }
    private var cert: Certificate? { model.certificates.first { $0.id == certID } ?? model.defaultCertificate }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    header
                    if let job = model.job(key) { JobBanner(job: job) }
                    certificateBox
                    infoBox
                    actions
                    Text("التوقيع يصير على سيرفر IPA Strong بشهادتك. الشهادة وكلمة المرور تنحذف من السيرفر فور انتهاء التوقيع.")
                        .font(.system(size: 12)).foregroundStyle(Theme.ink3).multilineTextAlignment(.center).padding(.horizontal)
                }
                .padding(20)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("توقيع وتثبيت")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } } }
            .sheet(isPresented: $addCert) { AddCertificateSheet().environmentObject(model) }
        }
        .presentationDetents([.large])
        .onAppear { certID = model.defaultCertificate?.id }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Group {
                switch target {
                case .catalog(let a): AppIcon(url: a.iconURL, size: 96)
                case .local(let a): AppIcon(url: nil, image: model.iconImage(a), size: 96)
                }
            }
            .shadow(color: .black.opacity(0.18), radius: 16, y: 10)
            Text(title).font(Theme.display(22)).multilineTextAlignment(.center)
            Text("الإصدار \(version)").font(.system(size: 13)).foregroundStyle(Theme.ink3)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    private var certificateBox: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("الشهادة").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink3)
            if model.certificates.isEmpty {
                Button { addCert = true } label: { Label("أضف شهادة (p12 + mobileprovision)", systemImage: "plus.circle.fill") }
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
            } else {
                ForEach(model.certificates) { c in
                    Button { certID = c.id } label: {
                        HStack {
                            Image(systemName: cert?.id == c.id ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(cert?.id == c.id ? Theme.accent : Theme.ink3).font(.system(size: 20))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                Text("\(c.kind) · \(c.isExpired ? "منتهية" : "تنتهي \(Format.date(c.expires))")")
                                    .font(.system(size: 12)).foregroundStyle(c.isExpired ? Theme.danger : Theme.ink3)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var infoBox: some View {
        VStack(spacing: 0) {
            row("Bundle ID", bundleID.isEmpty ? "غير معروف" : bundleID)
            Divider()
            row("المصدر", { if case .catalog = target { return "السورس (يسحبه السيرفر مباشرةً)" }; return "ملف بالمكتبة (يُرفع من جهازك)" }())
            Divider()
            row("السيرفر", URL(string: model.server)?.host ?? model.server)
        }
        .padding(.horizontal, 16)
        .card()
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundStyle(Theme.ink3)
            Spacer()
            Text(v).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
        }
        .font(.system(size: 14))
        .padding(.vertical, 12)
    }

    @ViewBuilder private var actions: some View {
        let running = model.job(key)?.isRunning == true
        VStack(spacing: 10) {
            Button {
                guard let cert else { addCert = true; return }
                switch target {
                case .catalog(let a): model.signCatalog(a, cert: cert)
                case .local(let a): model.signLocal(a, cert: cert)
                }
            } label: {
                Label(running ? "جارٍ العمل…" : "توقيع وتثبيت", systemImage: "signature")
            }
            .buttonStyle(InkButtonStyle())
            .disabled(running || cert?.isExpired == true)
            .opacity(running ? 0.6 : 1)

            if case .catalog(let a) = target, let url = a.downloadURL {
                Button {
                    model.download(url, title: a.name, icon: a.iconURL, key: a.id + "-dl")
                    dismiss()
                } label: { Label(model.isInLibrary(a) ? "تنزيل نسخة ثانية للمكتبة" : "تنزيل للمكتبة فقط", systemImage: "arrow.down.circle") }
                .buttonStyle(SoftButtonStyle())
            }
            if cert?.isExpired == true {
                Text("الشهادة المختارة منتهية. اختار شهادة ثانية.").font(.system(size: 13)).foregroundStyle(Theme.danger)
            }
        }
    }
}
