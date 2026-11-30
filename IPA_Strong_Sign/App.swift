import SwiftUI
import UniformTypeIdentifiers

@main
struct IPAStrongApp: App {
    @StateObject private var store = LocalStore()
    var body: some Scene {
        WindowGroup {
            MainView().environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}

struct ImportedFile: Identifiable, Codable {
    var id = UUID()
    var name: String
    var size: Int64
    var kind: String
    var storedName: String
}

@MainActor final class LocalStore: ObservableObject {
    @Published var files: [ImportedFile] = []
    @Published var certificates: [ImportedFile] = []
    @Published var lastError: String?
    @Published var search = ""
    private var directory: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    init() { load() }
    private func load() {
        let url = directory.appendingPathComponent("library.json")
        guard let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([ImportedFile].self, from: data) else { return }
        files = items.filter { $0.kind == "IPA" }
        certificates = items.filter { $0.kind != "IPA" }
    }
    private func save() {
        let all = files + certificates
        if let data = try? JSONEncoder().encode(all) {
            try? data.write(to: directory.appendingPathComponent("library.json"), options: .atomic)
        }
    }
    func add(_ urls: [URL]) {
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let ext = url.pathExtension.lowercased()
                guard ["ipa", "p12", "mobileprovision", "cer", "crt", "pem"].contains(ext) else {
                    lastError = "نوع الملف غير مدعوم: \(url.lastPathComponent)"; continue
                }
                let stored = UUID().uuidString + "." + ext
                let target = directory.appendingPathComponent(stored)
                try FileManager.default.copyItem(at: url, to: target)
                let size = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                let item = ImportedFile(name: url.lastPathComponent, size: size,
                                        kind: ext == "ipa" ? "IPA" : ext.uppercased(), storedName: stored)
                if ext == "ipa" { files.insert(item, at: 0) }
                else { certificates.insert(item, at: 0) }
                save()
            } catch { lastError = "تعذّر استيراد \(url.lastPathComponent): \(error.localizedDescription)" }
        }
    }
    func remove(_ item: ImportedFile) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(item.storedName))
        files.removeAll { $0.id == item.id }
        certificates.removeAll { $0.id == item.id }
        save()
    }
    func url(for item: ImportedFile) -> URL { directory.appendingPathComponent(item.storedName) }
}

private enum Theme {
    static let bg = Color(red: 0.055, green: 0.074, blue: 0.12)
    static let surface = Color(red: 0.095, green: 0.125, blue: 0.19)
    static let blue = Color(red: 0.23, green: 0.65, blue: 1)
    static let muted = Color(red: 0.61, green: 0.68, blue: 0.78)
}

struct MainView: View {
    @EnvironmentObject private var store: LocalStore
    @State private var tab = 0
    var body: some View {
        TabView(selection: $tab) {
            HomeView(tab: $tab).tabItem { Label("الرئيسية", systemImage: "house.fill") }.tag(0)
            LibraryView().tabItem { Label("ملفاتي", systemImage: "square.stack.fill") }.tag(1)
            SigningView().tabItem { Label("التوقيع", systemImage: "checkmark.seal.fill") }.tag(2)
            CertificatesView().tabItem { Label("الشهادات", systemImage: "person.text.rectangle") }.tag(3)
            SettingsView().tabItem { Label("الإعدادات", systemImage: "gearshape.fill") }.tag(4)
        }
        .tint(Theme.blue)
        .environment(\.layoutDirection, .rightToLeft)
        .alert("تنبيه", isPresented: Binding(get: { store.lastError != nil }, set: { if !$0 { store.lastError = nil } })) {
            Button("حسناً") { store.lastError = nil }
        } message: { Text(store.lastError ?? "") }
    }
}

struct Page<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        NavigationStack {
            ScrollView { VStack(alignment: .leading, spacing: 18) { content }.padding(18) }
                .background(Theme.bg.ignoresSafeArea())
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.large)
        }
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).background(Theme.surface, in: RoundedRectangle(cornerRadius: 18))
    }
}

struct HomeView: View {
    @EnvironmentObject private var store: LocalStore
    @Binding var tab: Int
    var body: some View {
        Page(title: "IPA Strong") {
            HStack(spacing: 14) {
                Image("Brand").resizable().scaledToFill().frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 5) {
                    Text("IPA Strong Sign").font(.title2.bold())
                    Text("إدارة تطبيقاتك وشهاداتك بمكان واحد").font(.subheadline).foregroundStyle(Theme.muted)
                }
                Spacer()
            }.padding(.vertical, 6)
            Panel {
                Label("مكتبتك", systemImage: "square.stack.3d.up.fill").font(.headline)
                HStack {
                    metric("ملفات IPA", value: store.files.count)
                    Spacer()
                    metric("ملفات الشهادات", value: store.certificates.count)
                }
            }
            Text("الوصول السريع").font(.title3.bold())
            HStack(spacing: 12) {
                quick("استيراد الملفات", icon: "square.and.arrow.down", tab: 1)
                quick("التوقيع", icon: "checkmark.seal", tab: 2)
                quick("الشهادات", icon: "person.text.rectangle", tab: 3)
            }
            Panel {
                Label("حالة محرك التوقيع", systemImage: "info.circle").font(.headline)
                Text("لم يتم ربط محرك توقيع بعد. الواجهة واستيراد الملفات يعملان محلياً، لكن إنشاء IPA موقّع غير متاح في هذا الإصدار.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            Link(destination: URL(string: "https://t.me/ipastrong")!) {
                Label("قناة IPA Strong", systemImage: "paperplane.fill")
                    .frame(maxWidth: .infinity).padding(15)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }
    func metric(_ name: String, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(value)").font(.system(size: 28, weight: .bold, design: .rounded)).foregroundStyle(Theme.blue)
            Text(name).font(.caption).foregroundStyle(Theme.muted)
        }
    }
    func quick(_ name: String, icon: String, tab target: Int) -> some View {
        Button { tab = target } label: {
            VStack(spacing: 9) { Image(systemName: icon).font(.title2); Text(name).font(.caption).multilineTextAlignment(.center) }
                .frame(maxWidth: .infinity).frame(height: 88)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 15))
        }.buttonStyle(.plain)
    }
}

struct ImportButton: View {
    @EnvironmentObject private var store: LocalStore
    @State private var picker = false
    var body: some View {
        Button { picker = true } label: {
            Label("استيراد ملف", systemImage: "plus.circle.fill")
                .frame(maxWidth: .infinity).padding(14)
                .background(Theme.blue, in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.white).fontWeight(.semibold)
        }
        .fileImporter(isPresented: $picker, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): store.add(urls)
            case .failure(let error): store.lastError = error.localizedDescription
            }
        }
    }
}

struct FileRow: View {
    @EnvironmentObject private var store: LocalStore
    let item: ImportedFile
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.kind == "IPA" ? "shippingbox.fill" : "lock.shield.fill")
                .foregroundStyle(Theme.blue).frame(width: 32)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.name).font(.subheadline.bold()).lineLimit(2)
                Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            Spacer()
            ShareLink(item: store.url(for: item)) { Image(systemName: "square.and.arrow.up") }
            Button(role: .destructive) { store.remove(item) } label: { Image(systemName: "trash") }
        }
        .padding(14).background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct LibraryView: View {
    @EnvironmentObject private var store: LocalStore
    var body: some View {
        Page(title: "ملفاتي") {
            ImportButton()
            TextField("ابحث عن ملف IPA", text: $store.search)
                .textFieldStyle(.roundedBorder)
            let items = store.files.filter { store.search.isEmpty || $0.name.localizedCaseInsensitiveContains(store.search) }
            if items.isEmpty { empty("ماكو ملفات IPA بعد", "استورد ملفات IPA من تطبيق الملفات") }
            ForEach(items) { FileRow(item: $0) }
        }
    }
}

struct CertificatesView: View {
    @EnvironmentObject private var store: LocalStore
    var body: some View {
        Page(title: "الشهادات") {
            ImportButton()
            Panel {
                Label("ملفات الشهادات", systemImage: "lock.shield").font(.headline)
                Text("يمكن استيراد P12 وMobileprovision وحفظها محلياً. لم تُنفّذ بعد قراءة الشهادات أو التحقق منها أو استخدامها بالتوقيع.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            if store.certificates.isEmpty { empty("ماكو شهادات بعد", "استورد ملفات شهادتك من تطبيق الملفات") }
            ForEach(store.certificates) { FileRow(item: $0) }
        }
    }
}

struct SigningView: View {
    @EnvironmentObject private var store: LocalStore
    @State private var selectedID: UUID?
    var body: some View {
        Page(title: "التوقيع") {
            Panel {
                Label("اختيار التطبيق", systemImage: "app.badge").font(.headline)
                Picker("ملف IPA", selection: $selectedID) {
                    Text("اختر ملفاً").tag(nil as UUID?)
                    ForEach(store.files) { item in Text(item.name).tag(Optional(item.id)) }
                }
                .pickerStyle(.menu)
            }
            Panel {
                Label("الشهادة", systemImage: "checkmark.shield").font(.headline)
                Text("ملفات الشهادات المستوردة: \(store.certificates.count)")
                    .foregroundStyle(Theme.muted)
            }
            Button {} label: {
                Label("توقيع التطبيق — غير متاح حالياً", systemImage: "checkmark.seal.fill")
                    .frame(maxWidth: .infinity).padding(16)
            }
            .buttonStyle(.bordered).disabled(true)
            Text("هذه النسخة لا تحتوي محرك توقيع ولا تتصل بسيرفر Zsign. لن تُرسل ملفاتك لأي خادم.")
                .font(.footnote).foregroundStyle(Theme.muted)
            Panel {
                Label("التثبيت (Semi-Local)", systemImage: "arrow.down.app").font(.headline)
                Text("يُثبّت ملف IPA موقّعاً مسبقاً مباشرة من جهازك عبر 127.0.0.1:8080. الملف لا يغادر الآيفون؛ فقط اسم التطبيق والمعرّف والإصدار يُرسلون لـ api.palera.in لتوليد الـ manifest.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                InstallPanel(signedIPA: store.files.first { $0.id == selectedID }.map { store.url(for: $0) })
            }
        }
    }
}

struct SettingsView: View {
    var body: some View {
        Page(title: "الإعدادات") {
            Panel {
                HStack(spacing: 12) {
                    Image("Brand").resizable().frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading) {
                        Text("IPA Strong Sign").font(.headline)
                        Text("إصدار تطويري 0.1").font(.caption).foregroundStyle(Theme.muted)
                    }
                }
            }
            Panel {
                Label("الخصوصية", systemImage: "hand.raised.fill").font(.headline)
                Text("الملفات المستوردة تُحفظ محلياً داخل مستندات التطبيق. لا يوجد رفع للسيرفر أو تخزين لكلمات مرور P12 في هذا الإصدار.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            Link(destination: URL(string: "https://t.me/ipastrong")!) {
                Label("تواصل معنا على تيليجرام", systemImage: "paperplane")
            }
        }
    }
}

@ViewBuilder func empty(_ title: String, _ subtitle: String) -> some View {
    VStack(spacing: 10) {
        Image(systemName: "tray").font(.largeTitle).foregroundStyle(Theme.muted)
        Text(title).font(.headline)
        Text(subtitle).font(.subheadline).foregroundStyle(Theme.muted)
    }.frame(maxWidth: .infinity).padding(.vertical, 44)
}
