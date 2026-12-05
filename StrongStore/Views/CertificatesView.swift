import SwiftUI
import UniformTypeIdentifiers

struct CertificatesView: View {
    @EnvironmentObject private var store: CertificateStore
    @State private var showImport = false

    var body: some View {
        NavigationView {
            List {
                if store.certificates.isEmpty {
                    Text("ما عندك شهادات. اضغط + واستورد ملف p12 والبروفايل.")
                        .foregroundColor(.secondary)
                }
                ForEach(store.certificates) { c in
                    CertificateRow(cert: c, isDefault: store.defaultID == c.id)
                        .contentShape(Rectangle())
                        .onTapGesture { store.defaultID = c.id }
                        .swipeActions {
                            Button(role: .destructive) { store.delete(c) } label: { Label("حذف", systemImage: "trash") }
                            Button { Task { await store.checkRevocation(c) } } label: {
                                Label("فحص", systemImage: "checkmark.shield")
                            }.tint(.blue)
                        }
                }
            }
            .navigationTitle("الشهادات")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showImport = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showImport) { ImportCertificateView() }
        }
        .navigationViewStyle(.stack)
    }
}

struct CertificateRow: View {
    let cert: Certificate
    let isDefault: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(cert.teamName.isEmpty ? cert.name : cert.teamName).font(.headline)
                if isDefault { Image(systemName: "star.fill").foregroundColor(.yellow).font(.caption) }
            }
            Text(cert.name).font(.caption).foregroundColor(.secondary)
            HStack(spacing: 8) {
                Text("ينتهي \(cert.expiration.formatted(date: .abbreviated, time: .omitted))")
                if cert.isExpired { Text("منتهية").foregroundColor(.red) }
                switch cert.revoked {
                case .some(true): Text("ملغية").foregroundColor(.red)
                case .some(false): Text("فعّالة").foregroundColor(.green)
                case .none: EmptyView()
                }
            }
            .font(.caption)
        }
        .padding(.vertical, 4)
    }
}

struct ImportCertificateView: View {
    @EnvironmentObject private var store: CertificateStore
    @Environment(\.dismiss) private var dismiss

    @State private var p12: URL?
    @State private var provision: URL?
    @State private var password = ""
    @State private var picking: Kind?
    @State private var error: String?
    @State private var working = false

    enum Kind: Identifiable { case p12, provision; var id: Self { self } }

    private static let p12Type = UTType(filenameExtension: "p12") ?? .data
    private static let provType = UTType(filenameExtension: "mobileprovision") ?? .data

    var body: some View {
        NavigationView {
            Form {
                Section("الملفات") {
                    Button { picking = .p12 } label: {
                        row("ملف الشهادة (p12)", p12?.lastPathComponent)
                    }
                    Button { picking = .provision } label: {
                        row("البروفايل (mobileprovision)", provision?.lastPathComponent)
                    }
                }
                Section("كلمة المرور") {
                    SecureField("كلمة مرور الشهادة", text: $password)
                        .textContentType(.password)
                        .autocorrectionDisabled()
                }
                if let error { Section { Text(error).foregroundColor(.red) } }
                Section {
                    Text("الشهادة تبقى على جهازك بس. كلمة المرور تنحفظ بالـ Keychain، وما ترسل لأي سيرفر.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            .navigationTitle("استيراد شهادة")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") { save() }.disabled(p12 == nil || provision == nil || working)
                }
            }
            .fileImporter(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }),
                          allowedContentTypes: picking == .p12 ? [Self.p12Type, .data] : [Self.provType, .data]) { result in
                guard case .success(let url) = result else { return }
                if picking == .p12 { p12 = url } else { provision = url }
                picking = nil
            }
        }
    }

    private func row(_ title: String, _ value: String?) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value ?? "اختيار").foregroundColor(value == nil ? .accentColor : .secondary).lineLimit(1)
        }
    }

    private func save() {
        guard let p12, let provision else { return }
        working = true
        defer { working = false }
        do {
            _ = try store.importCertificate(p12: p12, provision: provision, password: password)
            dismiss()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
