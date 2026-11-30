import SwiftUI
import PhotosUI

/// شاشة التوقيع (على طريقة ESign): معلومات التطبيق، الشهادة، أدوات التعديل، إعدادات المشروع
struct SignSheet: View {
    enum Target { case catalog(CatalogApp), local(LocalApp) }

    @EnvironmentObject var model: AppModel
    @EnvironmentObject var transfers: TransferCenter
    @Environment(\.dismiss) private var dismiss
    let target: Target

    @State private var o = SignOptions()
    @State private var name = ""
    @State private var version = ""
    @State private var bundle = ""
    @State private var clones = 0
    @State private var install = true
    @State private var certID: UUID?
    @State private var addCert = false
    @State private var pickInject = false
    @State private var photo: PhotosPickerItem?
    @State private var iconPreview: UIImage?
    @State private var started = false

    private var key: String { switch target { case .catalog(let a): return a.id; case .local(let a): return a.id.uuidString } }
    private var origName: String { switch target { case .catalog(let a): return a.name; case .local(let a): return a.name } }
    private var origVersion: String { switch target { case .catalog(let a): return a.version; case .local(let a): return a.version } }
    private var origBundle: String { switch target { case .catalog(let a): return a.bundleID; case .local(let a): return a.bundleID } }
    private var isLocal: Bool { if case .local = target { return true }; return false }
    private var cert: Certificate? { model.certificates.first { $0.id == certID } ?? model.defaultCertificate }
    private var jobs: [Job] { transfers.jobs.filter { $0.id == key || $0.id.hasPrefix(key + "#") } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    header
                    ForEach(jobs) { JobBanner(job: $0) }
                    appInfo
                    signing
                    tools
                    project
                    advanced
                    Color.clear.frame(height: 90)
                }
                .padding(.horizontal, 18).padding(.top, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { startButton }
            .navigationTitle(origName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("إعادة تعيين") { reset() } }
            }
            .sheet(isPresented: $addCert) { AddCertificateSheet().environmentObject(model) }
            .sheet(isPresented: $pickInject) {
                DocumentPicker(types: [.item], multiple: true) { urls in
                    let ok = urls.filter { ["dylib", "deb"].contains($0.pathExtension.lowercased()) }
                    o.injections += ok.compactMap { CertImporter.localCopy($0) ?? $0 }
                    if ok.count < urls.count { model.flash("يجب أن تكون ملفات الحقن dylib أو deb") }
                }.ignoresSafeArea()
            }
            .onChange(of: photo) { item in loadIcon(item) }
        }
        .onAppear { if name.isEmpty { reset() } }
    }

    private func reset() {
        name = origName; version = origVersion; bundle = origBundle; clones = 0
        o = SignDefaults.current; iconPreview = nil; photo = nil
        install = model.autoInstall
        certID = model.defaultCertificate?.id
    }

    // MARK: أقسام

    private var header: some View {
        HStack(spacing: 14) {
            Group {
                if let iconPreview { AppIcon(url: nil, image: iconPreview, size: 72) }
                else {
                    switch target {
                    case .catalog(let a): AppIcon(url: a.iconURL, size: 72)
                    case .local(let a): AppIcon(url: nil, image: model.iconImage(a), size: 72)
                    }
                }
            }
            .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(name.isEmpty ? origName : name).font(Theme.display(20)).lineLimit(2)
                Text(isLocal ? "ملف من المكتبة" : "من المتجر").font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
            }
            Spacer()
        }
        .padding(.top, 6)
    }

    private var appInfo: some View {
        Box(title: "معلومات التطبيق", symbol: "info.circle.fill", tint: Theme.accent) {
            field("الاسم", $name, placeholder: origName)
            Divider()
            field("الإصدار", $version, placeholder: origVersion, keyboard: .numbersAndPunctuation)
            Divider()
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("المعرّف").font(.system(size: 15, weight: .semibold))
                    TextField(origBundle, text: $bundle).font(.system(size: 14)).foregroundStyle(Theme.ink2)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().environment(\.layoutDirection, .leftToRight)
                }
                Button("تكرار التطبيق") { bundle = AppModel.duplicateID(origBundle) }
                    .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.accent, lineWidth: 1))
            }
            .padding(.vertical, 10)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("استنساخ").font(.system(size: 15, weight: .semibold))
                    Text("نسخ إضافية بمعرّف مختلف لكل نسخة").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                }
                Spacer()
                HStack(spacing: 14) {
                    Button { if clones > 0 { clones -= 1 } } label: { Image(systemName: "minus.circle.fill").font(.system(size: 26)).foregroundStyle(clones > 0 ? Theme.ink3 : Theme.paper2) }
                    Text("\(clones)").font(Theme.display(18)).frame(minWidth: 18)
                    Button { if clones < 5 { clones += 1 } } label: { Image(systemName: "plus.circle.fill").font(.system(size: 26)).foregroundStyle(Theme.accent) }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10).padding(.vertical, 5).background(Theme.paper, in: Capsule())
            }
            .padding(.vertical, 10)
        }
    }

    private var signing: some View {
        Box(title: "التوقيع", symbol: "checkmark.seal.fill", tint: Theme.ok) {
            if model.certificates.isEmpty {
                Button { addCert = true } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("إضافة شهادة").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                                Text("لم تقم بإضافة شهادة").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.danger)
                                    .padding(.horizontal, 7).padding(.vertical, 2).background(Theme.danger.opacity(0.1), in: Capsule())
                            }
                            Text("استيراد ملفات شهادة جديدة (p12 و mobileprovision)").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                        }
                        Spacer()
                        Label("إضافة", systemImage: "plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
                    }
                    .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
            } else {
                Menu {
                    ForEach(model.certificates) { c in
                        Button { certID = c.id } label: { Label(c.name, systemImage: cert?.id == c.id ? "checkmark" : "seal") }
                    }
                    Divider()
                    Button { addCert = true } label: { Label("إضافة شهادة", systemImage: "plus") }
                } label: {
                    if let c = cert { CertSummary(cert: c).padding(.vertical, 10) }
                    else { Text("اختر شهادة").padding(.vertical, 12) }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var tools: some View {
        Box(title: "أدوات التعديل", symbol: "wand.and.stars", tint: Theme.purple) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("إضافة dylib أو deb").font(.system(size: 15, weight: .semibold))
                    Text("حقن ملفات وأدوات خارجية داخل التطبيق").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                }
                Spacer()
                Button { pickInject = true } label: { Label("إضافة", systemImage: "plus").font(.system(size: 14, weight: .semibold)) }
                    .foregroundStyle(Theme.accent)
            }
            .padding(.vertical, 10)
            ForEach(o.injections, id: \.self) { u in
                HStack {
                    Image(systemName: u.pathExtension.lowercased() == "deb" ? "shippingbox.fill" : "puzzlepiece.extension.fill").foregroundStyle(Theme.purple)
                    Text(u.lastPathComponent.replacingOccurrences(of: #"^[0-9A-F-]{36}-"#, with: "", options: .regularExpression))
                        .font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { o.injections.removeAll { $0 == u } } label: { Image(systemName: "minus.circle.fill").foregroundStyle(Theme.danger) }
                        .buttonStyle(.plain)
                }
                .padding(.vertical, 4)
            }
            if !o.injections.isEmpty {
                Divider()
                toggle("حقن ضعيف (weak)", "يعمل التطبيق حتى لو تعذّر تحميل الملف", $o.weak)
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("تغيير الأيقونة").font(.system(size: 15, weight: .semibold))
                    Text("اختر صورة").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                }
                Spacer()
                if iconPreview != nil {
                    Button { iconPreview = nil; o.icon = nil; photo = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.ink3) }
                        .buttonStyle(.plain)
                }
                PhotosPicker(selection: $photo, matching: .images) {
                    Label(iconPreview == nil ? "اختيار" : "تغيير", systemImage: "photo").font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(Theme.accent)
            }
            .padding(.vertical, 10)
        }
    }

    private var project: some View {
        Box(title: "إعدادات المشروع", symbol: "slider.horizontal.3", tint: Theme.games) {
            toggle("تفعيل مشاركة الملفات", "الوصول لملفات التطبيق من تطبيق الملفات", $o.enableDocs)
            Divider()
            toggle("إزالة الإضافات", "حذف PlugIns (الأدوات والإشعارات المخصصة)", $o.rmExtensions)
            Divider()
            toggle("إزالة تطبيق الساعة", "حذف تطبيق Apple Watch لتقليل أخطاء التثبيت", $o.rmWatch)
            Divider()
            toggle("إزالة قيود الأجهزة", "حذف UISupportedDevices لدعم أجهزة أكثر", $o.rmUISD)
            Divider()
            toggle("إزالة ملف التضمين", "عدم وضع ملف البروفايل داخل التطبيق الموقّع", $o.rmProvision)
            Divider()
            toggle("إزالة URL Scheme", "حذف روابط فتح التطبيق من تطبيقات ثانية", $o.rmURLSchemes)
            Divider()
            toggle("ProMotion و GameMode", "120Hz ووضع الألعاب", Binding(get: { o.proMotion && o.gameMode }, set: { o.proMotion = $0; o.gameMode = $0 }))
            Divider()
            toggle("حماية PPQ", "لاحقة عشوائية للمعرّف (نسخة منفصلة)", $o.ppq)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("أقل إصدار iOS").font(.system(size: 15, weight: .semibold))
                    Text("مثلاً 14.0 — فارغ = بدون تغيير").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                }
                Spacer()
                TextField("—", text: $o.minOS).keyboardType(.decimalPad).multilineTextAlignment(.center).frame(width: 70)
                    .padding(.vertical, 6).background(Theme.paper, in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(.vertical, 10)
        }
    }

    private var advanced: some View {
        Box(title: "إعدادات متقدمة", symbol: "sparkles", tint: Theme.gold) {
            if isLocal {
                toggle("حذف التطبيق بعد التوقيع", "يحذف ملف IPA من المكتبة بعد نجاح التوقيع", $o.deleteAfter)
                Divider()
            }
            toggle("تثبيت بعد التوقيع", "يفتح نافذة التثبيت تلقائيًا بعد نجاح التوقيع", $install)
        }
    }

    @ViewBuilder private var startButton: some View {
        let running = jobs.contains { $0.isRunning }
        let blocked = cert == nil || cert?.isUsable == false
        VStack(spacing: 6) {
            if let c = cert, !c.isUsable {
                Text(c.isRevoked ? "الشهادة ملغاة من Apple. اختر شهادة أخرى." : "الشهادة منتهية. اختر شهادة أخرى.")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.danger)
            }
            Button(action: start) {
                Label(running ? "جارٍ التوقيع…" : (clones > 0 ? "بدء التوقيع (\(clones + 1) نسخ)" : "بدء التوقيع"), systemImage: "signature")
            }
            .buttonStyle(InkButtonStyle(color: Theme.accent))
            .disabled(running || blocked)
            .opacity(running || blocked ? 0.55 : 1)
        }
        .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 8)
        .background(.ultraThinMaterial)
    }

    private func start() {
        guard let c = cert else { addCert = true; return }
        var opts = o
        let n = name.trimmingCharacters(in: .whitespaces), v = version.trimmingCharacters(in: .whitespaces), b = bundle.trimmingCharacters(in: .whitespaces)
        opts.name = n == origName ? "" : n
        opts.version = v == origVersion ? "" : v
        opts.bundleID = b == origBundle ? "" : b
        switch target {
        case .catalog(let a): model.signCatalog(a, cert: c, options: opts, clones: clones, install: install)
        case .local(let a): model.signLocal(a, cert: c, options: opts, clones: clones, install: install)
        }
        started = true
    }

    private func loadIcon(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return }
            // مربع 1024 PNG
            let size = CGSize(width: 1024, height: 1024)
            let r = UIGraphicsImageRenderer(size: size)
            let png = r.pngData { _ in
                let s = max(size.width / img.size.width, size.height / img.size.height)
                let w = img.size.width * s, h = img.size.height * s
                img.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("icon-\(UUID().uuidString).png")
            try? png.write(to: url)
            await MainActor.run { o.icon = url; iconPreview = UIImage(data: png) }
        }
    }

    // MARK: أدوات صغيرة

    private func field(_ title: String, _ text: Binding<String>, placeholder: String, keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 15, weight: .semibold))
            TextField(placeholder, text: text).font(.system(size: 14)).foregroundStyle(Theme.ink2).keyboardType(keyboard)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggle(_ title: String, _ sub: String, _ v: Binding<Bool>) -> some View {
        Toggle(isOn: v) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                Text(sub).font(.system(size: 12)).foregroundStyle(Theme.ink3)
            }
        }
        .tint(Theme.accent)
        .padding(.vertical, 8)
    }
}

/// صندوق بعنوان وأيقونة (مثل بطاقات ESign)
struct Box<Content: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label { Text(title).font(Theme.display(17)) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
                .padding(.bottom, 4)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 24)
    }
}

/// ملخص شهادة: الاسم + فعّالة/ملغية + الأيام الباقية
struct CertSummary: View {
    let cert: Certificate
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(cert.name).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(cert.team.isEmpty ? cert.kind : "\(cert.team) · \(cert.kind)").font(.system(size: 12)).foregroundStyle(Theme.ink3).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12)).foregroundStyle(Theme.ink3)
            }
            HStack(spacing: 8) {
                badge(statusText, statusIcon, statusColor)
                badge(cert.daysLeft.map { "\($0) يومًا" } ?? "—", "clock", cert.isExpired ? Theme.danger : Theme.ok)
            }
        }
    }
    private var statusText: String { cert.isExpired ? "منتهية" : cert.isRevoked ? "ملغاة" : cert.ocsp == "valid" ? "Valid" : "لم تُفحص" }
    private var statusIcon: String { cert.isUsable ? (cert.ocsp == "valid" ? "checkmark.circle" : "questionmark.circle") : "xmark.octagon" }
    private var statusColor: Color { cert.isUsable ? (cert.ocsp == "valid" ? Theme.ok : Theme.gold) : Theme.danger }
    private func badge(_ t: String, _ s: String, _ c: Color) -> some View {
        Label(t, systemImage: s).font(.system(size: 13, weight: .semibold)).foregroundStyle(c)
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .background(c.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
