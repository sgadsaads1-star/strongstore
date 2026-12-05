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

    @State private var files: [URL] = []
    @State private var password = ""
    @State private var picking = false
    @State private var error: String?
    @State private var working = false

    private var hasP12: Bool { files.contains { ["p12", "pfx", "zip"].contains($0.pathExtension.lowercased()) } }
    private var hasProv: Bool { files.contains { ["mobileprovision", "zip"].contains($0.pathExtension.lowercased()) } }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Button { picking = true } label: {
                        Label("اختيار ملفات الشهادة", systemImage: "doc.badge.plus")
                    }
                    Text("اختر ملفَي p12 و mobileprovision معًا، أو ملف zip الخاص بالشهادة")
                        .font(.caption).foregroundColor(Theme.secondary)
                }
                Section {
                    row("ملف الشهادة (.p12)", hasP12)
                    row("ملف البروفايل (.mobileprovision)", hasProv)
                }
                Section("كلمة مرور p12") {
                    SecureField("كلمة المرور", text: $password)
                        .textContentType(.password)
                        .autocorrectionDisabled()
                }
                if let error { Section { Text(error).foregroundColor(Theme.games) } }
                Section {
                    Text("الشهادة تبقى على جهازك بس. كلمة المرور تنحفظ بالـ Keychain، وما ترسل لأي سيرفر.")
                        .font(.footnote).foregroundColor(Theme.secondary)
                }
            }
            .navigationTitle("إضافة شهادة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() } else {
                        Button("حفظ الشهادة") { save() }.disabled(!hasP12 || !hasProv)
                    }
                }
            }
            .sheet(isPresented: $picking) {
                DocumentPicker(types: FileTypes.certificateSet, multiple: true) { urls in
                    // Merge with earlier picks; a new file of the same type replaces the old one.
                    for u in urls {
                        files.removeAll { $0.pathExtension.lowercased() == u.pathExtension.lowercased() }
                        files.append(u)
                    }
                    error = nil
                }
            }
        }
    }

    private func row(_ title: String, _ done: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundColor(done ? Theme.ok : Theme.secondary)
        }
    }

    private func save() {
        working = true
        Task {
            defer { working = false }
            do {
                _ = try await store.importFiles(files, password: password)
                dismiss()
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}
