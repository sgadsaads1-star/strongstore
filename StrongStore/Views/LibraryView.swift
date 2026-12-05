import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var nav: StoreNavigation

    @State private var segment = 0
    @State private var query = ""
    @State private var importIPA = false
    @State private var showLink = false
    @State private var showCert = false
    @State private var signing: LibraryItem?

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Button { importIPA = true } label: { Image(systemName: "plus.circle.fill").font(.title2) }
                        Spacer()
                        Button { nav.showSettings = true } label: { Image(systemName: "gearshape").font(.title3) }
                    }
                    .foregroundColor(.white)
                    Text("المكتبة").font(.system(size: 32, weight: .heavy))

                    HStack(spacing: 10) {
                        tile("استيراد", "square.and.arrow.down.fill", .blue) { importIPA = true }
                        tile("رابط", "link", .green) { showLink = true }
                        tile("شهادة", "checkmark.seal.fill", .orange) { showCert = true }
                    }

                    Picker("", selection: $segment) {
                        Text("التطبيقات").tag(0)
                        Text("الشهادات").tag(1)
                        Text("العمليات").tag(2)
                    }
                    .pickerStyle(.segmented)

                    switch segment {
                    case 0: appsList
                    case 1: certsList
                    default: operationsList
                    }
                }
                .padding(16).padding(.bottom, 120)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationBarHidden(true)
            .fileImporter(isPresented: $importIPA, allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data, .zip, .data]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do { try library.add(file: url, move: false); nav.show("تمت إضافة التطبيق للمكتبة") }
                catch { nav.show((error as? LocalizedError)?.errorDescription ?? "Info.plist غير صالح.") }
            }
            .sheet(isPresented: $showLink) { AddFromLinkView() }
            .sheet(isPresented: $showCert) { ImportCertificateView() }
            .sheet(item: $signing) { SignSheet(item: $0) }
        }
        .navigationViewStyle(.stack)
    }

    private func tile(_ title: String, _ symbol: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 11).fill(color))
                Text(title).font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 16).fill(Theme.card))
        }.buttonStyle(.plain)
    }

    private var filtered: [LibraryItem] {
        query.isEmpty ? library.items : library.items.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    @ViewBuilder private var appsList: some View {
        RowsCard {
            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(Theme.secondary)
                TextField("ابحث في المكتبة", text: $query)
            }
            .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Theme.cardHigh))

            if filtered.isEmpty {
                VStack(spacing: 6) {
                    Text("المكتبة فارغة").font(.headline)
                    Text("استورد ملف IPA من الملفات، أو نزّل أي تطبيق من المتجر.")
                        .font(.caption).foregroundColor(Theme.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).padding(.vertical, 24)
            }
            ForEach(filtered) { item in
                HStack(spacing: 12) {
                    Group {
                        if let img = library.icon(item) { Image(uiImage: img).resizable() } else { Theme.cardHigh }
                    }
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("\(item.version) · \(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))")
                            .font(.caption2).foregroundColor(Theme.secondary)
                        Text(item.bundleID).font(.caption2).foregroundColor(Theme.secondary).lineLimit(1)
                    }
                    Spacer()
                    GetPill(title: "توقيع") { signing = item }
                }
                .contextMenu {
                    Button(role: .destructive) { library.delete(item) } label: { Label("حذف", systemImage: "trash") }
                }
            }
        }
    }

    @ViewBuilder private var certsList: some View {
        RowsCard {
            if certificates.certificates.isEmpty {
                VStack(spacing: 6) {
                    Text("لا توجد شهادة").font(.headline)
                    Text("أضف ملف p12 وملف mobileprovision وكلمة المرور لتوقيع التطبيقات.")
                        .font(.caption).foregroundColor(Theme.secondary).multilineTextAlignment(.center)
                    Button("إضافة شهادة") { showCert = true }.padding(.top, 4)
                }.frame(maxWidth: .infinity).padding(.vertical, 24)
            }
            ForEach(certificates.certificates) { c in
                CertificateRow(cert: c, isDefault: certificates.defaultID == c.id)
                    .contentShape(Rectangle())
                    .onTapGesture { certificates.defaultID = c.id }
                    .contextMenu {
                        Button { Task { await certificates.checkRevocation(c) } } label: { Label("فحص الإلغاء", systemImage: "checkmark.shield") }
                        Button(role: .destructive) { certificates.delete(c) } label: { Label("حذف", systemImage: "trash") }
                    }
            }
        }
    }

    @ViewBuilder private var operationsList: some View {
        RowsCard {
            if library.operations.isEmpty {
                Text("ما أكو عمليات شغّالة.").foregroundColor(Theme.secondary).frame(maxWidth: .infinity).padding(.vertical, 24)
            }
            ForEach(library.operations) { op in
                VStack(alignment: .leading, spacing: 6) {
                    Text(op.title).font(.subheadline.weight(.semibold))
                    Text(op.detail).font(.caption).foregroundColor(Theme.secondary)
                    if let p = op.progress { ProgressView(value: p) }
                }
            }
        }
    }
}

struct AddFromLinkView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var nav: StoreNavigation
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField("https://…/app.ipa", text: $link)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("لصق من الحافظة") { link = UIPasteboard.general.string ?? "" }
                }
            }
            .navigationTitle("إضافة من رابط")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("تنزيل للمكتبة") {
                        guard let url = URL(string: link.trimmingCharacters(in: .whitespaces)), url.scheme == "https" else {
                            nav.show("الرابط غير صالح"); return
                        }
                        dismiss()
                        Task {
                            do { try await library.download(url, title: url.lastPathComponent); nav.show("تمت إضافة التطبيق للمكتبة") }
                            catch { nav.show((error as? LocalizedError)?.errorDescription ?? "تعذّر التحميل") }
                        }
                    }
                }
            }
        }
    }
}

/// Signing sheet for a library item (matches the old "بدء التوقيع" screen).
struct SignSheet: View {
    let item: LibraryItem
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var certificates: CertificateStore
    @EnvironmentObject private var installer: InstallCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var version = ""
    @State private var bundleID = ""
    @State private var removeProvision = false
    @AppStorage("deleteAfterSign") private var deleteAfterSign = false
    @AppStorage("autoInstall") private var installAfterSign = true

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    card("معلومات التطبيق", "info.circle.fill") {
                        field("الاسم", $name, item.name)
                        field("الإصدار", $version, item.version)
                        field("المعرّف", $bundleID, item.bundleID)
                    }
                    card("التوقيع", "checkmark.seal.fill") {
                        if let c = certificates.defaultCertificate {
                            Menu {
                                ForEach(certificates.certificates) { x in
                                    Button(x.teamName.isEmpty ? x.name : x.teamName) { certificates.defaultID = x.id }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(c.teamName.isEmpty ? c.name : c.teamName).font(.headline).foregroundColor(.white)
                                    Text(c.name).font(.caption).foregroundColor(Theme.secondary)
                                    HStack {
                                        badge(c.isExpired || c.revoked == true ? "غير صالحة" : "Valid", c.isExpired || c.revoked == true ? .red : .green)
                                        badge("\(max(0, Calendar.current.dateComponents([.day], from: Date(), to: c.expiration).day ?? 0)) يوماً", .green)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else {
                            Text("لا توجد شهادة. أضفها من المكتبة ← شهادة.").foregroundColor(.orange)
                        }
                    }
                    card("إعدادات المشروع", "slider.horizontal.3") {
                        Toggle(isOn: $removeProvision) { label("إزالة ملف التضمين", "عدم وضع ملف البروفايل داخل التطبيق الموقّع") }
                    }
                    card("إعدادات متقدمة", "sparkles") {
                        Toggle(isOn: $deleteAfterSign) { label("حذف التطبيق بعد التوقيع", "يحذف ملف IPA من المكتبة بعد نجاح التوقيع") }
                        Toggle(isOn: $installAfterSign) { label("تثبيت بعد التوقيع", "يفتح نافذة التثبيت تلقائياً بعد نجاح التوقيع") }
                    }
                }
                .padding(16).padding(.bottom, 90)
            }
            .background(Theme.bg.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                Button { start() } label: {
                    Label("بدء التوقيع", systemImage: "signature")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(Capsule().fill(Theme.accent)).foregroundColor(.white)
                }
                .disabled(certificates.defaultCertificate == nil || installer.isBusy)
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إغلاق") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("إعادة تعيين") { name = ""; version = ""; bundleID = ""; removeProvision = false } }
            }
        }
    }

    private func start() {
        let options = SignOptions(bundleID: bundleID, name: name, version: version, removeProvision: removeProvision)
        let ipa = library.ipaURL(item)
        let install = installAfterSign
        let deleteSource = deleteAfterSign
        dismiss()
        Task {
            await installer.signLocal(title: item.name, ipa: ipa, options: options, install: install,
                                      certificates: certificates) { pkg in
                if !install { try? library.add(file: pkg.ipaURL, move: false) }
                if deleteSource { library.delete(item) } else { library.markSigned(item) }
            }
        }
    }

    private func card<C: View>(_ title: String, _ symbol: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text(title).font(.headline); Image(systemName: symbol).foregroundColor(Theme.accent) }
            content()
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.card))
    }

    private func field(_ title: String, _ value: Binding<String>, _ placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundColor(Theme.secondary)
            TextField(placeholder, text: value).textInputAutocapitalization(.never).autocorrectionDisabled()
        }
    }

    private func label(_ title: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(caption).font(.caption2).foregroundColor(Theme.secondary)
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption.weight(.bold)).foregroundColor(color)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(color.opacity(0.15)))
    }
}
