import SwiftUI
import UserNotifications
import UniformTypeIdentifiers

extension UTType {
    static let ipa = UTType(filenameExtension: "ipa") ?? .zip
    static let p12 = UTType(filenameExtension: "p12") ?? .data
    static let mobileProvision = UTType(filenameExtension: "mobileprovision") ?? .data
}

// MARK: - المكتبة

struct LibraryView: View {
    @EnvironmentObject var model: AppModel
    enum Tab: String, CaseIterable { case apps = "التطبيقات", certs = "الشهادات", jobs = "العمليات" }
    @State private var tab: Tab = .apps
    @State private var importing = false
    @State private var addURL = false
    @State private var addCert = false
    @State private var signTarget: LocalApp?
    @State private var settings = false
    @State private var filter = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    quickActions
                    Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 20)
                    switch tab {
                    case .apps: appsList
                    case .certs: certsList
                    case .jobs: jobsList
                    }
                }
                .padding(.vertical, 10)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("المكتبة")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { importing = true } label: { Label("استيراد IPA من الملفات", systemImage: "folder") }
                        Button { addURL = true } label: { Label("إضافة من رابط", systemImage: "link") }
                        Divider()
                        Button { addCert = true } label: { Label("إضافة شهادة", systemImage: "checkmark.seal") }
                    } label: { Image(systemName: "plus.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.ink) }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { settings = true } label: { Image(systemName: "gearshape").foregroundStyle(Theme.ink) }
                }
            }
            .sheet(isPresented: $importing) {
                DocumentPicker(types: [.item], multiple: true) { urls in model.importFiles(urls); tab = .apps }.ignoresSafeArea()
            }
            .sheet(isPresented: $addURL) { AddURLSheet().environmentObject(model) }
            .sheet(isPresented: $addCert) { AddCertificateSheet().environmentObject(model) }
            .sheet(item: $signTarget) { SignSheet(target: .local($0)).environmentObject(model).environmentObject(model.transfers) }
            .sheet(isPresented: $settings) { SettingsView().environmentObject(model) }
        }
    }

    // أزرار سريعة
    private var quickActions: some View {
        HStack(spacing: 10) {
            quick("استيراد", "square.and.arrow.down.fill", Theme.accent) { importing = true }
            quick("رابط", "link", Theme.social) { addURL = true }
            quick("شهادة", "checkmark.seal.fill", Theme.gold) { addCert = true }
        }
        .padding(.horizontal, 20)
    }
    private func quick(_ t: String, _ s: String, _ c: Color, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            VStack(spacing: 8) {
                Image(systemName: s).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(c, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                Text(t).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14).card(radius: 18)
        }
        .buttonStyle(.plain)
    }

    // التطبيقات
    @ViewBuilder private var appsList: some View {
        if model.library.isEmpty {
            EmptyState(symbol: "shippingbox", title: "المكتبة فارغة", message: "استورد ملف IPA من الملفات، أو نزّل أي تطبيق من المتجر.")
        } else {
            let items = model.library.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.ink3)
                    TextField("ابحث في المكتبة", text: $filter)
                }
                .padding(12).background(Theme.paper2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.bottom, 8)
                ForEach(items) { a in
                    HStack(spacing: 12) {
                        AppIcon(url: nil, image: model.iconImage(a), size: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.name).font(.system(size: 15.5, weight: .semibold)).lineLimit(1)
                            Text("\(a.version) · \(Format.size(a.size))").font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
                            Text(a.bundleID).font(.system(size: 11)).foregroundStyle(Theme.ink3).lineLimit(1)
                        }
                        Spacer()
                        Button("توقيع") { signTarget = a }
                            .font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 16).padding(.vertical, 7).background(Theme.paper2, in: Capsule())
                            .buttonStyle(.plain)
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button { signTarget = a } label: { Label("توقيع وتثبيت", systemImage: "signature") }
                        ShareLink(item: model.fileURL(a)) { Label("مشاركة ملف IPA", systemImage: "square.and.arrow.up") }
                        Button(role: .destructive) { withAnimation { model.remove(a) } } label: { Label("حذف", systemImage: "trash") }
                    }
                    Divider().padding(.leading, 68)
                }
                Text("\(model.library.count) تطبيق · \(Format.size(model.librarySize))")
                    .font(.system(size: 12)).foregroundStyle(Theme.ink3).padding(.top, 10)
            }
            .padding(16).card().padding(.horizontal, 20)
        }
    }

    // الشهادات
    @ViewBuilder private var certsList: some View {
        if model.certificates.isEmpty {
            VStack(spacing: 14) {
                EmptyState(symbol: "checkmark.seal", title: "لا توجد شهادة", message: "أضف ملف p12 وملف mobileprovision وكلمة المرور لتوقيع التطبيقات.")
                Button("إضافة شهادة") { addCert = true }.buttonStyle(InkButtonStyle()).padding(.horizontal, 40)
            }
        } else {
            VStack(spacing: 12) {
                ForEach(model.certificates) { c in CertificateCard(cert: c) }
            }
            .padding(.horizontal, 20)
        }
    }

    // العمليات
    @ViewBuilder private var jobsList: some View { JobsList() }
}

struct JobsList: View {
    @EnvironmentObject var transfers: TransferCenter
    var body: some View {
        if transfers.jobs.isEmpty {
            EmptyState(symbol: "clock.arrow.circlepath", title: "لا توجد عمليات", message: "تظهر التنزيلات وعمليات التوقيع هنا.")
        } else {
            VStack(spacing: 10) {
                ForEach(transfers.jobs) { JobBanner(job: $0) }
                if transfers.jobs.contains(where: { !$0.isRunning }) {
                    Button("مسح المنتهية") { withAnimation { transfers.clearFinished() } }.font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 20)
        }
    }
}

struct CertificateCard: View {
    @EnvironmentObject var model: AppModel
    let cert: Certificate
    @State private var confirmDelete = false
    @State private var checking = false

    var body: some View {
        let isDefault = model.defaultCertificate?.id == cert.id
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 22)).foregroundStyle(cert.isUsable ? Theme.ok : Theme.danger)
                VStack(alignment: .leading, spacing: 2) {
                    Text(cert.name).font(.system(size: 16, weight: .bold)).lineLimit(2)
                    Text(cert.team.isEmpty ? cert.kind : "\(cert.team) · \(cert.kind)").font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
                }
                Spacer()
                if isDefault {
                    Text("الافتراضية").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.onSolid)
                        .padding(.horizontal, 10).padding(.vertical, 4).background(Theme.solid, in: Capsule())
                }
            }
            HStack(spacing: 8) {
                badge(statusText, cert.isUsable ? (cert.ocsp == "valid" ? Theme.ok : Theme.gold) : Theme.danger, cert.isUsable ? "checkmark.circle" : "xmark.octagon")
                badge(cert.daysLeft.map { "\($0) يومًا" } ?? "—", cert.isExpired ? Theme.danger : Theme.ok, "clock")
                badge(cert.allDevices ? "كل الأجهزة" : "\(cert.devices) أجهزة", Theme.ink2, "iphone")
            }
            HStack(spacing: 16) {
                Button {
                    checking = true
                    Task { await model.checkCertificate(cert); checking = false }
                } label: {
                    if checking { ProgressView() } else { Label("فحص الإلغاء", systemImage: "arrow.clockwise") }
                }
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
                if !isDefault, cert.isUsable {
                    Button("اجعلها الافتراضية") { model.defaultCertID = cert.id }.font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
                }
                Spacer()
                Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }.foregroundStyle(Theme.danger)
            }
            if let d = cert.checkedAt {
                Text("آخر فحص \(Format.ago(d)) · تنتهي \(Format.date(cert.expires))").font(.system(size: 11.5)).foregroundStyle(Theme.ink3)
            }
        }
        .padding(16)
        .card()
        .confirmationDialog("حذف الشهادة؟", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("حذف", role: .destructive) { withAnimation { model.removeCertificate(cert) } }
        }
    }

    private var statusText: String { cert.isExpired ? "منتهية" : cert.isRevoked ? "ملغاة" : cert.ocsp == "valid" ? "Valid" : "لم تُفحص" }
    private func badge(_ t: String, _ c: Color, _ s: String) -> some View {
        Label(t, systemImage: s).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(c).lineLimit(1)
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .background(c.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - إضافة شهادة

struct AddCertificateSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var initial: [URL] = []
    @State private var picker = false
    @State private var files = CertFiles()
    @State private var password = ""
    @State private var showPassword = false
    @State private var error: String?
    @State private var note: String?
    @State private var consumed = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { picker = true } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "folder.badge.plus").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 46, height: 46).background(Theme.accent, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("اختيار ملفات الشهادة").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.ink)
                                Text("اختر ملفَي p12 و mobileprovision معًا، أو ملف zip الخاص بالشهادة").font(.system(size: 12.5)).foregroundStyle(Theme.ink3)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                Section {
                    status("ملف الشهادة (.p12)", files.p12)
                    status("ملف البروفايل (.mobileprovision)", files.profile)
                    HStack {
                        Group {
                            if showPassword { TextField("كلمة مرور p12", text: $password) }
                            else { SecureField("كلمة مرور p12", text: $password) }
                        }
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button { showPassword.toggle() } label: { Image(systemName: showPassword ? "eye.slash" : "eye").foregroundStyle(Theme.ink3) }
                            .buttonStyle(.plain)
                    }
                } header: { Text("الملفات") }
                if let note { Section { Label(note, systemImage: "info.circle.fill").foregroundStyle(Theme.accent) } }
                if let error { Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger) } }
                Section {
                    Button {
                        guard let p12 = files.p12, let profile = files.profile else { return }
                        do {
                            try model.addCertificate(p12: p12, profile: profile, password: password)
                            model.flash("تمت إضافة الشهادة")
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    } label: { Text("حفظ الشهادة").frame(maxWidth: .infinity).font(.system(size: 16, weight: .bold)) }
                    .disabled(files.p12 == nil || files.profile == nil)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("إضافة شهادة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } } }
            .sheet(isPresented: $picker) {
                DocumentPicker(types: [.item], multiple: true) { take($0) }.ignoresSafeArea()
            }
            .onAppear { if !initial.isEmpty { take(initial); consumed = model.pendingCertFiles.count } }
            .onChange(of: model.pendingCertFiles) { list in
                // ملف ثاني انفتح من تطبيق ثاني والورقة مفتوحة
                if list.count > consumed { take(Array(list[consumed...])); consumed = list.count }
            }
        }
    }

    private func take(_ urls: [URL]) {
        error = nil
        CertImporter.collect(urls, into: &files)
        if let pw = files.password, password.isEmpty { password = pw; note = "عُثر على كلمة المرور وأُدخلت تلقائيًا." }
        var missing: [String] = []
        if files.p12 == nil { missing.append("p12") }
        if files.profile == nil { missing.append("mobileprovision") }
        if !missing.isEmpty { note = "بقي اختيار ملف: " + missing.joined(separator: " و ") }
        else if files.password == nil { note = "الملفان جاهزان. أدخل كلمة المرور ثم احفظ." }
        if !files.skipped.isEmpty { error = "ملفات غير مدعومة: " + files.skipped.joined(separator: "، ") ; files.skipped = [] }
    }

    private func status(_ title: String, _ url: URL?) -> some View {
        HStack {
            Image(systemName: url == nil ? "circle.dashed" : "checkmark.circle.fill")
                .foregroundStyle(url == nil ? Theme.ink3 : Theme.ok).font(.system(size: 20))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Theme.ink)
                Text(url?.lastPathComponent ?? "لم يُختر").font(.system(size: 12)).foregroundStyle(Theme.ink3).lineLimit(1).truncationMode(.middle)
            }
        }
    }
}

// MARK: - إضافة من رابط

struct AddURLSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://example.com/app.ipa", text: $link)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("لصق من الحافظة") { link = UIPasteboard.general.string ?? link }
                }
                Section {
                    Button {
                        guard let u = URL.httpURL(link) else { model.flash("الرابط غير صالح"); return }
                        model.download(u, title: u.lastPathComponent, icon: nil, key: "url-" + u.absoluteString)
                        dismiss()
                    } label: { Text("تنزيل للمكتبة").frame(maxWidth: .infinity).font(.system(size: 16, weight: .bold)) }
                    .disabled(URL.httpURL(link) == nil)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("إضافة من رابط")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - الإعدادات

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var newSource = ""
    @State private var checking = false
    @State private var confirmClear = false
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue
    @State private var notifyNew = UpdateWatcher.notifyNew
    @State private var notifyUpd = UpdateWatcher.notifyUpdates
    @State private var auth: UNAuthorizationStatus = .notDetermined
    private var authText: String {
        switch auth {
        case .authorized, .provisional, .ephemeral: return "مسموحة"
        case .denied: return "مرفوضة"
        default: return "لم تُطلب بعد"
        }
    }

    private func addSource(_ raw: String) {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard URL.httpURL(s) != nil, !model.allSources.contains(s) else { if !s.isEmpty { model.flash("المصدر مضاف مسبقًا أو الرابط غير صالح") }; return }
        model.sources.append(s); newSource = ""
        model.flash("تمت إضافة المصدر")
        Task { await model.refresh() }
    }

    private var appVersion: String { (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image("Owner").resizable().scaledToFill().frame(width: 64, height: 64).clipShape(Circle())
                            .overlay(Circle().stroke(Theme.accent, lineWidth: 2))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("StrongStore").font(Theme.display(20))
                            Text("المتجر والتوقيع · \(Owner.handle)").font(.system(size: 13)).foregroundStyle(Theme.ink3)
                            Text("\(model.catalog.count) تطبيق · الإصدار \(appVersion)").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                        }
                    }
                    .padding(.vertical, 6)
                    Link(destination: Owner.telegram) { Label("تواصل مع المطوّر \(Owner.handle)", systemImage: "paperplane.fill") }
                }

                Section {
                    HStack(spacing: 12) {
                        Image("Brand").resizable().scaledToFill().frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("StrongStore").font(.system(size: 15, weight: .semibold))
                            Text("المصادر الرسمية · \(1 + Secrets.builtInSources.count) مصدر · \(model.catalog.count) تطبيق").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                        }
                        Spacer()
                        Image(systemName: "lock.fill").foregroundStyle(Theme.ink3).font(.system(size: 12))
                    }
                    ForEach(model.sources, id: \.self) { s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(SuggestedSource.all.first { $0.url == s }?.name ?? (URL(string: s)?.host ?? s)).font(.system(size: 15, weight: .semibold))
                            Text(s).font(.system(size: 11)).foregroundStyle(Theme.ink3).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .onDelete { idx in model.sources.remove(atOffsets: idx); Task { await model.refresh() } }
                    HStack {
                        TextField("رابط مصدر (AltStore / ESign JSON)", text: $newSource).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("إضافة") { addSource(newSource) }.disabled(URL.httpURL(newSource) == nil)
                    }
                    NavigationLink { SourcesDirectory(add: addSource) } label: { Label("اكتشف المصادر", systemImage: "sparkle.magnifyingglass") }
                    Button { Task { await model.refresh() } } label: {
                        HStack { Text("تحديث المصادر"); Spacer(); if model.loading { ProgressView() } else if let d = model.lastUpdated { Text(Format.ago(d)).foregroundStyle(Theme.ink3) } }
                    }
                } header: { Text("المصادر") }

                Section {
                    HStack {
                        Text("خدمة التوقيع")
                        Spacer()
                        if checking { ProgressView() }
                        else if let s = model.serverOnline {
                            Label(s ? (model.serverVersion >= 2 ? "متصل" : "متصل") : "غير متصل", systemImage: s ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(s ? (model.serverVersion >= 2 ? Theme.ok : Theme.gold) : Theme.danger)
                        }
                    }
                    Button("اختبار الاتصال") { checking = true; Task { await model.checkServer(); checking = false } }
                    Picker("الشهادة الافتراضية", selection: $model.defaultCertID) {
                        Text("بدون").tag(UUID?.none)
                        ForEach(model.certificates) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    Toggle("التثبيت تلقائيًا بعد التوقيع", isOn: $model.autoInstall)
                } header: { Text("التوقيع") }

                Section {
                    HStack {
                        Text("حالة الإشعارات")
                        Spacer()
                        Text(authText).foregroundStyle(auth == .denied ? Theme.danger : (auth == .authorized || auth == .provisional ? Theme.ok : Theme.ink3))
                    }
                    if auth == .denied {
                        Button("فتح إعدادات الآيفون للسماح بالإشعارات") {
                            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                        }
                    } else if auth == .notDetermined {
                        Button("السماح بالإشعارات") {
                            Task {
                                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                                auth = await UpdateWatcher.authorization()
                            }
                        }
                    }

                    Toggle("التطبيقات الجديدة", isOn: Binding(get: { notifyNew }, set: { notifyNew = $0; UpdateWatcher.notifyNew = $0; if $0 { Notifier.requestPermission() } }))
                    Toggle("تحديثات التطبيقات", isOn: Binding(get: { notifyUpd }, set: { notifyUpd = $0; UpdateWatcher.notifyUpdates = $0; if $0 { Notifier.requestPermission() } }))
                    Button("إرسال إشعار تجريبي") { UpdateWatcher.sendTest(); model.flash("سيصلك إشعار خلال ثانيتين") }
                    Button {
                        Task {
                            await model.refresh()
                            if let r = model.lastCheck {
                                model.flash(r.first ? "تم حفظ القائمة الحالية. ستصلك الإشعارات عند إضافة جديد." :
                                            (r.added + r.updated == 0 ? "لا توجد تطبيقات أو تحديثات جديدة الآن" : "جديد: \(r.added) تطبيق، \(r.updated) تحديث"))
                            }
                        }
                    } label: { HStack { Text("التحقق من التحديثات الآن"); Spacer(); if model.loading { ProgressView() } } }
                } header: { Text("الإشعارات") }

                Section("المظهر") {
                    Picker("المظهر", selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                }

                Section("التخزين") {
                    HStack { Text("حجم المكتبة"); Spacer(); Text(Format.size(model.librarySize)).foregroundStyle(Theme.ink3) }
                    Button("مسح كاش الصور") { URLCache.shared.removeAllCachedResponses(); model.flash("تم مسح الكاش") }
                    Button("حذف كل تطبيقات المكتبة", role: .destructive) { confirmClear = true }
                }

                Section("حول") {
                    Link(destination: Owner.channel) { Label("قناة المتجر على تيليجرام", systemImage: "paperplane.fill") }
                    Link(destination: Owner.telegram) { Label("المطوّر \(Owner.handle)", systemImage: "person.crop.circle") }
                    Link(destination: URL(string: "https://ipastrong.pages.dev")!) { Label("موقع StrongStore", systemImage: "globe") }
                    Link(destination: URL(string: "https://ipastrong.pages.dev/terms/")!) { Label("الشروط والأحكام", systemImage: "doc.text") }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("الإعدادات")
            .task { auth = await UpdateWatcher.authorization() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() }.fontWeight(.bold) } }
            .confirmationDialog("حذف كل تطبيقات المكتبة؟", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("حذف الكل", role: .destructive) { model.clearLibrary() }
            }
        }
        .tint(Theme.accent)
    }
}

/// دليل مصادر عامة مقترحة
struct SourcesDirectory: View {
    @EnvironmentObject var model: AppModel
    let add: (String) -> Void
    var body: some View {
        List {
            Section {
                ForEach(SuggestedSource.all) { s in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).font(.system(size: 15, weight: .semibold))
                            Text(s.note).font(.system(size: 12)).foregroundStyle(Theme.ink3)
                        }
                        Spacer()
                        if model.allSources.contains(s.url) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok)
                        } else {
                            Button("إضافة") { add(s.url) }.font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.accent)
                                .padding(.horizontal, 14).padding(.vertical, 6).background(Theme.paper2, in: Capsule()).buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle("اكتشف المصادر")
    }
}
