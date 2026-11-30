import SwiftUI

/// خيارات التوقيع الافتراضية — تنطبق على كل توقيع (السريع من زر "احصل"، وتكون البداية بشاشة التوقيع)
enum SignDefaults {
    private static let key = "signDefaults"

    static var current: SignOptions {
        get {
            guard let d = UserDefaults.standard.data(forKey: key),
                  let o = try? JSONDecoder().decode(SignOptions.self, from: d) else { return SignOptions() }
            return o
        }
        set {
            // ما نحفظ الأشياء الخاصة بتطبيق واحد
            var o = newValue
            o.name = ""; o.version = ""; o.bundleID = ""; o.minOS = ""; o.icon = nil; o.injections = []
            UserDefaults.standard.set(try? JSONEncoder().encode(o), forKey: key)
        }
    }
}

/// إعدادات الأرشفة
enum ArchiveSettings {
    /// ضغط IPA الموقّع (أصغر لكن أبطأ). الافتراضي بدون ضغط.
    static var compress: Bool {
        get { UserDefaults.standard.bool(forKey: "ipaCompress") }
        set { UserDefaults.standard.set(newValue, forKey: "ipaCompress") }
    }
}

/// الإعدادات ← خيارات التوقيع
struct SignDefaultsView: View {
    @State private var o = SignDefaults.current

    var body: some View {
        Form {
            Section {
                Toggle("حماية PPQ", isOn: $o.ppq)
            } header: { Text("الحماية") } footer: {
                Text("يضيف نص عشوائي لمعرّف كل تطبيق توقّعه، حتى يقل احتمال تتبّع Apple لحسابك. التطبيق ينثبت كنسخة منفصلة عن الأصلي.")
            }

            Section {
                HStack { Text("بادئة"); TextField("قبل الاسم", text: $o.namePrefix).multilineTextAlignment(.trailing) }
                HStack { Text("لاحقة"); TextField("بعد الاسم", text: $o.nameSuffix).multilineTextAlignment(.trailing) }
                Toggle("فرض الترجمة", isOn: $o.forceLocalize)
            } header: { Text("الاسم") } footer: {
                Text("البادئة واللاحقة تنضاف لاسم كل تطبيق. «فرض الترجمة» يخلي الاسم الجديد يبين بكل لغات الجهاز.")
            }

            Section {
                Toggle("مشاركة الملفات", isOn: $o.enableDocs)
                Toggle("ProMotion (120Hz)", isOn: $o.proMotion)
                Toggle("GameMode", isOn: $o.gameMode)
                Toggle("وضع ملء الشاشة على iPad", isOn: $o.iPadFullScreen)
                Picker("Liquid Glass", selection: $o.liquidGlass) {
                    Text("بدون تغيير").tag(0)
                    Text("تفعيل").tag(1)
                    Text("تعطيل").tag(2)
                }
            } header: { Text("ميزات التطبيق") } footer: {
                Text("هذي الخيارات تغيّر سلوك التطبيقات. Liquid Glass خاص بـ iOS 26 وقد لا يشتغل مع كل التطبيقات.")
            }

            Section {
                Toggle("إزالة الأجهزة المدعومة", isOn: $o.rmUISD)
                Toggle("إزالة URL Scheme", isOn: $o.rmURLSchemes)
                Toggle("إزالة الـ Provisioning", isOn: $o.rmProvision)
                Toggle("إزالة تطبيق الساعة", isOn: $o.rmWatch)
                Toggle("إزالة الإضافات (PlugIns)", isOn: $o.rmExtensions)
            } header: { Text("إزالة") }

            Section {
                Toggle("إزالة التطبيق من المكتبة بعد التوقيع", isOn: $o.deleteAfter)
                Toggle("توقيع Adhoc", isOn: $o.adhoc)
            } header: { Text("متقدم") } footer: {
                Text("Adhoc: توقيع بدون شهادة، يشتغل بس مع TrollStore أو الأجهزة المكسورة. لا تفعّله إذا تستخدم شهادة عادية.")
            }

            Section {
                Button("إعادة تعيين", role: .destructive) { o = SignOptions() }
            }
        }
        .navigationTitle("خيارات التوقيع")
        .onChange(of: o) { SignDefaults.current = $0 }
    }
}

/// الإعدادات ← الأرشفة والتثبيت
struct ArchiveSettingsView: View {
    @State private var compress = ArchiveSettings.compress

    var body: some View {
        Form {
            Section {
                Picker("مستوى الضغط", selection: $compress) {
                    Text("بدون (أسرع)").tag(false)
                    Text("عادي (ملف أصغر)").tag(true)
                }
            } footer: {
                Text("الضغط للملف الموقّع قبل التثبيت. «بدون» أسرع بكثير والتثبيت يشتغل عادي، والملف يبقى على جهازك.")
            }
            Section {
                LabeledContent("مكتبة الاستخراج", value: "ZIPFoundation")
                LabeledContent("طريقة التثبيت", value: "Semi-Local · 127.0.0.1:8080")
            } footer: {
                Text("التطبيق يستخدم ZIPFoundation، وهي المكتبة اللي تشتغل مع الملفات الكبيرة. إذا فشل فك ملف، التطبيق يعيد المحاولة تلقائياً بطريقة ثانية.")
            }
        }
        .navigationTitle("الأرشفة والتثبيت")
        .onChange(of: compress) { ArchiveSettings.compress = $0 }
    }
}
