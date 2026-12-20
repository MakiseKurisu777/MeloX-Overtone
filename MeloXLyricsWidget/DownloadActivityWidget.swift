import ActivityKit
import SwiftUI
import WidgetKit

struct TransferDial: View {
    let state: TransferSnapshot
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.18), lineWidth: size * 0.095)
            Circle()
                .trim(from: 0, to: state.fraction ?? 0)
                .stroke(state.failed > 0 ? Color.orange : Color.mint, style: .init(lineWidth: size * 0.095, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: state.finished ? (state.failed > 0 ? "exclamationmark" : state.cancelled > 0 ? "minus" : "checkmark") : "arrow.down")
                .font(.system(size: size * 0.48, weight: .bold))
        }.frame(width: size, height: size)
    }
}

struct DownloadActivityWidget: Widget {
    private let route = URL(string: "claria-player://downloads")
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TransferAttributes.self) { context in
            let state = context.state
            HStack(spacing: 16) {
                TransferDial(state: state, size: 44)
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(context.isStale ? "等待更新" : state.status).font(.headline)
                        Spacer()
                        Text(value(state, stale: context.isStale)).font(.headline.monospacedDigit()).foregroundStyle(.mint)
                    }
                    if !state.finished {
                        Text(state.title).font(.subheadline).lineLimit(1).privacySensitive()
                        if let fraction = state.fraction {
                            ProgressView(value: fraction).tint(.mint)
                        }
                    }
                    HStack {
                        Text(state.detail)
                        Spacer()
                        if !state.finished && !context.isStale { Text(state.speed) }
                    }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(18).foregroundStyle(.white)
            .activityBackgroundTint(Color(red: 0.055, green: 0.10, blue: 0.13).opacity(0.96))
            .activitySystemActionForegroundColor(.mint)
            .widgetURL(route)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 9) {
                        TransferDial(state: state, size: 26)
                        Text(context.isStale ? "等待更新" : state.status).font(.headline)
                    }.padding(.leading, 5)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(value(state, stale: context.isStale)).font(.title3.monospacedDigit().bold())
                        .foregroundStyle(.mint).padding(.trailing, 5)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 7) {
                        if !state.finished {
                            Text(state.title).font(.subheadline).lineLimit(1).privacySensitive()
                            if let fraction = state.fraction { ProgressView(value: fraction).tint(.mint) }
                        }
                        HStack {
                            Text(state.detail)
                            Spacer()
                            if !state.finished && !context.isStale { Text(state.speed) }
                        }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }.padding(.horizontal, 5)
                }
            } compactLeading: {
                TransferDial(state: state, size: 17)
            } compactTrailing: {
                Text(value(state, stale: context.isStale))
                    .font(.caption2.bold().monospacedDigit()).foregroundStyle(.mint)
            } minimal: {
                TransferDial(state: state, size: 17)
            }
            .widgetURL(route)
            .keylineTint(.mint)
        }
    }

    private func value(_ state: TransferSnapshot, stale: Bool) -> String {
        if stale { return "···" }
        if state.finished && (state.failed > 0 || state.cancelled > 0) { return "\(state.completed)/\(state.total)" }
        return state.percent.map { "\($0)%" } ?? "\(state.remaining)首"
    }
}
