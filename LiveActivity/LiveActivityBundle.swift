import WidgetKit
import SwiftUI
import ActivityKit

@main
struct StrongStoreLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        DownloadLiveActivity()
    }
}

private let accent = Color(red: 0.23, green: 0.65, blue: 1)

/// حلقة تقدّم مثل KSign (مربع إيقاف بالوسط)
private struct Ring: View {
    let state: DownloadActivityAttributes.ContentState
    var size: CGFloat = 30
    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.25), lineWidth: size * 0.11)
            if state.progress >= 0 {
                Circle().trim(from: 0, to: max(0.02, state.progress))
                    .stroke(state.failed ? Color.red : accent, style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            } else {
                Circle().trim(from: 0, to: 0.3)
                    .stroke(accent, style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: state.finished ? (state.failed ? "xmark" : "checkmark") : "stop.fill")
                .font(.system(size: size * 0.32, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

private struct Logo: View {
    var size: CGFloat = 40
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(Color(white: 0.12))
            Text("S").font(.system(size: size * 0.62, weight: .black, design: .rounded)).foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

private func percent(_ s: DownloadActivityAttributes.ContentState) -> String {
    s.progress >= 0 && !s.finished ? "\(Int(s.progress * 100))%" : ""
}

struct DownloadLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadActivityAttributes.self) { ctx in
            // شاشة القفل والإشعار
            HStack(spacing: 12) {
                Logo(size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(ctx.attributes.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    HStack {
                        Text(ctx.state.status).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Text(percent(ctx.state)).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
                    }
                    if ctx.state.progress >= 0 && !ctx.state.finished {
                        ProgressView(value: ctx.state.progress).tint(accent)
                    }
                }
                Ring(state: ctx.state, size: 34)
            }
            .padding(16)
            .environment(\.layoutDirection, .rightToLeft)
            .activityBackgroundTint(Color.black.opacity(0.85))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Logo(size: 40).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.trailing) { Ring(state: ctx.state, size: 36).padding(.trailing, 4) }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ctx.attributes.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Text(ctx.state.progress >= 0 && !ctx.state.finished ? "\(ctx.state.status) · \(percent(ctx.state))" : ctx.state.status)
                            .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if ctx.state.progress >= 0 && !ctx.state.finished {
                        ProgressView(value: ctx.state.progress).tint(accent).padding(.horizontal, 6)
                    }
                }
            } compactLeading: {
                Logo(size: 22)
            } compactTrailing: {
                Ring(state: ctx.state, size: 20)
            } minimal: {
                Ring(state: ctx.state, size: 20)
            }
        }
    }
}
