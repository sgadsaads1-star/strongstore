import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// بيانات شريط التنزيل (الجزيرة الديناميكية وشاشة القفل) — مشتركة بين التطبيق والإضافة
@available(iOS 16.1, *)
struct DownloadActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// 0…1، أو سالب = غير معروف (مثل التوقيع)
        var progress: Double
        /// النص تحت الاسم: "جارٍ التنزيل"، "جارٍ التوقيع"…
        var status: String
        /// انتهت (نجحت أو فشلت)
        var finished: Bool
        var failed: Bool
    }
    var key: String
    var title: String
}
#endif
