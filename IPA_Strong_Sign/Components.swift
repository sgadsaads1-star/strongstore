import SwiftUI
import Combine

// MARK: - أيقونة التطبيق

struct AppIcon: View {
    var url: URL?
    var image: UIImage? = nil
    var size: CGFloat = 60

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let url {
                CachedImage(url: url, points: size) { placeholder }
            } else { placeholder }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.stroke(Color.black.opacity(0.08), lineWidth: 0.5))
    }

    private var placeholder: some View {
        ZStack {
            Theme.paper2
            Image(systemName: "app.dashed").font(.system(size: size * 0.38, weight: .medium)).foregroundStyle(Theme.ink3)
        }
    }
}

/// خلفية ضبابية من الأيقونة (للبطاقات الكبيرة)
struct BlurredIcon: View {
    var url: URL?
    var body: some View {
        Color.clear
            .overlay(
                // صورة صغيرة (48 نقطة) تتمدد وتتضبّب: نفس الشكل وبكلفة أقل بكثير من تضبيب أيقونة كاملة
                CachedImage(url: url, points: 48) { Theme.paper2 }
                    .blur(radius: 30).saturation(1.5).opacity(0.75)
            )
            .clipped()
    }
}

// MARK: - زر "احصل" مثل آب ستور

struct GetButton: View {
    @EnvironmentObject var model: AppModel
    /// ما نراقب كل TransferCenter: تقدّم أي تنزيل جان يعيد رسم كل أزرار "احصل" بالشاشة (ثقل وتقطيع).
    /// كل زر يتابع مهمته هو بس.
    @State private var job: Job?
    private var transfers: TransferCenter { .shared }
    let app: CatalogApp
    var big = false
    /// فوق صورة (البطاقات الكبيرة): كبسولة زجاجية فاتحة ونص أبيض
    var onMedia = false
    @State private var menu = false
    @State private var advanced = false
    @State private var addCert = false
    @ObservedObject private var registry = InstalledRegistry.shared

    /// تحديث تطبيق مثبّت: نفس المعرّف اللي انثبّت بيه، حتى يستبدل النسخة القديمة بدل ما يضيف وحدة جديدة
    private func update(_ e: InstalledRegistry.Entry) {
        guard let c = model.defaultCertificate else { addCert = true; return }
        var o = SignDefaults.current
        if e.installedID != app.bundleID { o.bundleID = e.installedID }
        model.signCatalog(app, cert: c, options: o)
    }

    var body: some View {
        let status = registry.status(of: app)
        let label: String = {
            if job?.signedFile != nil { return "تثبيت" }
            switch status {
            case .update: return "تحديث"
            case .installed: return "مثبّت"
            case .none: return "احصل"
            }
        }()
        Group {
            if let job, job.isRunning {
                Button { transfers.cancel(job.id) } label: {
                    ProgressRing(progress: job.progress, size: big ? 34 : 28)
                        .frame(width: big ? 120 : 76, height: big ? 36 : 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("إيقاف")
            } else {
                Button {
                    if let f = job?.signedFile, let job { Task { await InstallCenter.shared.install(key: job.id, signedIPA: f) } }
                    else if model.defaultCertificate == nil { addCert = true }
                    else { menu = true }
                } label: {
                    Text(label)
                        .font(.system(size: big ? 16 : 14, weight: .bold, design: .rounded))
                        .foregroundStyle(big || onMedia ? .white : Theme.accent)
                        .frame(minWidth: big ? 120 : 76, minHeight: big ? 36 : 30)
                        .padding(.horizontal, 4)
                        .background(big ? AnyShapeStyle(Theme.accent) : onMedia ? AnyShapeStyle(Color.white.opacity(0.24)) : AnyShapeStyle(Theme.paper2), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .confirmationDialog({
            switch status {
            case .update(let from): return "تحديث من \(from) إلى \(app.version)"
            case .installed: return "مثبّت عندك (\(app.version))"
            case .none: return "اختر طريقة التثبيت"
            }
        }(), isPresented: $menu, titleVisibility: .visible) {
            if case .update = status, let e = registry.entry(for: app) { Button("تحديث") { update(e) } }
            if case .installed = status, let e = registry.entry(for: app) { Button("إعادة التثبيت") { update(e) } }
            Button(status.isNone ? "تحميل وتثبيت مباشر" : "تثبيت كنسخة جديدة") { if let c = model.defaultCertificate { model.signCatalog(app, cert: c, options: SignDefaults.current) } }
            Button("تحميل وتثبيت مكرر") {
                if let c = model.defaultCertificate {
                    var o = SignDefaults.current; o.bundleID = AppModel.duplicateID(app.bundleID)
                    model.signCatalog(app, cert: c, options: o)
                }
            }
            if let u = app.downloadURL { Button("تنزيل للمكتبة فقط") { model.download(u, title: app.name, icon: app.iconURL, key: app.id + "-dl") } }
            Button("خيارات متقدمة…") { advanced = true }
            Button("إلغاء", role: .cancel) {}
        }
        .sheet(isPresented: $advanced) { SignSheet(target: .catalog(app)).environmentObject(model).environmentObject(transfers) }
        .sheet(isPresented: $addCert) { AddCertificateSheet().environmentObject(model) }
        .onReceive(TransferCenter.shared.$jobs.map { [id = app.id] jobs in
            jobs.first { $0.id == id } ?? jobs.first { $0.id == id + "-dl" }
        }.removeDuplicates()) { job = $0 }
    }
}

struct ProgressRing: View {
    var progress: Double
    var size: CGFloat = 28
    var body: some View {
        ZStack {
            Circle().stroke(Theme.paper2, lineWidth: 3)
            Circle().trim(from: 0, to: max(0.04, progress))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: progress)
            RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: size * 0.28, height: size * 0.28)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - صف تطبيق

struct AppRow: View {
    let app: CatalogApp
    var rank: Int? = nil
    var iconSize: CGFloat = 56

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink(value: app) {
                HStack(spacing: 12) {
                    if let rank {
                        Text("\(rank)").font(Theme.display(16)).foregroundStyle(Theme.ink3).frame(width: 18)
                    }
                    AppIcon(url: app.iconURL, size: iconSize)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(app.subtitle).font(.system(size: 12.5)).foregroundStyle(Theme.ink3).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            GetButton(app: app)
        }
        .frame(height: iconSize + 14)
    }
}

// MARK: - عنوان قسم

struct SectionHeader: View {
    var title: String
    var subtitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.display(22)).foregroundStyle(Theme.ink)
                if let subtitle { Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.ink3) }
            }
            Spacer()
            if let action {
                Button("عرض الكل", action: action).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, 20)
    }
}

// MARK: - زر الحساب (يفتح الإعدادات) مثل آب ستور

struct AccountButton: View {
    @State private var show = false
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button { show = true } label: {
            Image("Brand").resizable().scaledToFill().frame(width: 34, height: 34).clipShape(Circle())
                .overlay(Circle().stroke(Theme.line, lineWidth: 1))
        }
        .accessibilityLabel("الإعدادات")
        .sheet(isPresented: $show) { SettingsView().environmentObject(model) }
    }
}

// MARK: - شريط المهام (تنزيل / توقيع)

struct JobBanner: View {
    @EnvironmentObject var transfers: TransferCenter
    let job: Job
    var body: some View {
        HStack(spacing: 12) {
            AppIcon(url: job.iconURL, size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(job.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(job.label).font(.system(size: 12)).foregroundStyle(isFailed ? Theme.danger : Theme.ink3).lineLimit(2)
                if job.isRunning {
                    if job.stage == .signing || job.stage == .waiting || job.stage == .preparing { ProgressView().progressViewStyle(.linear).tint(Theme.accent) }
                    else { ProgressView(value: job.progress).tint(Theme.accent) }
                } else if job.isInstalling {
                    ProgressView(value: job.progress).tint(Theme.accent)
                }
            }
            Spacer(minLength: 0)
            if let f = job.signedFile, !job.isInstalling {
                Button(job.stage == .done ? "تثبيت" : "إعادة") { Task { await InstallCenter.shared.install(key: job.id, signedIPA: f) } }
                    .font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 7).background(Theme.accent, in: Capsule())
            }
            Button {
                withAnimation {
                    if job.isRunning { transfers.cancel(job.id) }
                    else { InstallCenter.shared.cancel(job.id); transfers.dismiss(job.id) }
                }
            } label: {
                Image(systemName: job.isRunning ? "stop.fill" : "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.ink3)
                    .frame(width: 28, height: 28).background(Theme.paper2, in: Circle())
            }
            .accessibilityLabel(job.isRunning ? "إيقاف" : "إغلاق")
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
    }
    var isFailed: Bool {
        switch job.stage { case .failed, .installFailed: return true; default: return false }
    }
}

struct Toast: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.onSolid)
            .padding(.horizontal, 18).padding(.vertical, 11)
            .background(Theme.solid, in: Capsule())
            .shadow(color: .black.opacity(0.2), radius: 14, y: 6)
    }
}

// MARK: - حالة فارغة

struct EmptyState: View {
    var symbol: String
    var title: String
    var message: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 40, weight: .light)).foregroundStyle(Theme.ink3)
            Text(title).font(Theme.display(19)).foregroundStyle(Theme.ink)
            Text(message).font(.system(size: 14)).foregroundStyle(Theme.ink2).multilineTextAlignment(.center)
        }
        .padding(30)
        .frame(maxWidth: .infinity)
    }
}
