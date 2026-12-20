import SwiftUI
import AppIntents
import WidgetKit

struct TransportKey: View {
    let action: TransportAction
    let side: CGFloat

    private var symbol: String {
        switch action {
        case .previous: "backward.fill"
        case .next: "forward.fill"
        case .play: "play.fill"
        case .pause: "pause.fill"
        case .back: "gobackward.15"
        case .forward: "goforward.15"
        }
    }

    private var name: String {
        switch action {
        case .previous: "上一首"
        case .next: "下一首"
        case .play: "播放"
        case .pause: "暂停"
        case .back: "后退十五秒"
        case .forward: "前进十五秒"
        }
    }

    var body: some View {
        let isCenter = action == .play || action == .pause
        Button(intent: ControlClariaIntent(action)) {
            Image(systemName: symbol)
                .font(.system(size: side * (isCenter ? 0.44 : 0.5), weight: .semibold))
                .foregroundStyle(isCenter ? Color.black : .white)
                .frame(maxWidth: .infinity, minHeight: side, maxHeight: side)
                .background {
                    if isCenter { Circle().fill(.white).frame(width: side, height: side) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

struct MusicControls: View {
    let playing: Bool
    var includeSeek = true
    var size: CGFloat = 34
    var body: some View {
        HStack(spacing: 0) {
            if includeSeek { TransportKey(action: .back, side: size) }
            TransportKey(action: .previous, side: size)
            TransportKey(action: playing ? .pause : .play, side: size)
            TransportKey(action: .next, side: size)
            if includeSeek { TransportKey(action: .forward, side: size) }
        }.frame(height: size)
    }
}
