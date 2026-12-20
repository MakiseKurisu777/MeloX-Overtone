import SwiftUI

struct SongRowArtwork: View {
    let songID: Int
    let url: URL?
    var size: CGFloat = 48
    var cornerRadius: CGFloat = 6
    var representsCurrentEntry = true

    @Environment(PlayerStore.self) private var player

    var body: some View {
        #if CLARIA_PAD18
        let _ = PadMonitor.count("artRow")
        #endif
        ArtworkImage(url: url, cornerRadius: cornerRadius, rowSize: size)
            .frame(width: size, height: size)
            .overlay {
                if representsCurrentEntry && player.currentSong?.id == songID {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(.black.opacity(0.48))
                        .overlay { SongRowWaveform().foregroundStyle(.white) }
                        .allowsHitTesting(false)
                }
            }
    }
}

struct SongRowWaveform: View {
    @Environment(PlayerStore.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if !player.isPlaying {
                bars(.zero)
            } else if reduceMotion {
                playIcon
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                    if let levels = player.rowMeterLevels {
                        bars(levels)
                    } else {
                        playIcon
                    }
                }
            }
        }
        .frame(width: 20, height: 18)
        .accessibilityHidden(true)
    }

    private func bars(_ levels: SIMD8<Float>) -> some View {
        #if CLARIA_PAD18
        Pad18Waveform(levels: levels)
            .fill(.foreground)
            .animation(.linear(duration: 0.05), value: levels)
        #else
        HStack(spacing: 2) {
            ForEach(0..<5) { band in
                Capsule()
                    .frame(width: 2, height: 2 + 15 * CGFloat(levels[band]))
                    .animation(.linear(duration: 0.05), value: levels[band])
            }
        }
        #endif
    }

    private var playIcon: some View {
        Image(systemName: "play.fill").font(.system(size: 12, weight: .medium))
    }
}

#if CLARIA_PAD18
// Animate a single path without changing the layout of the list row.
private struct Pad18Waveform: Shape {
    var levels: SIMD8<Float>

    var animatableData: AnimatablePair<AnimatablePair<Float, Float>, AnimatablePair<AnimatablePair<Float, Float>, Float>> {
        get { .init(.init(levels[0], levels[1]), .init(.init(levels[2], levels[3]), levels[4])) }
        set {
            levels[0] = newValue.first.first
            levels[1] = newValue.first.second
            levels[2] = newValue.second.first.first
            levels[3] = newValue.second.first.second
            levels[4] = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for band in 0..<5 {
            let height = 2 + 15 * CGFloat(levels[band])
            let bar = CGRect(x: rect.midX - 9 + CGFloat(band * 4), y: rect.midY - height / 2,
                             width: 2, height: height)
            path.addRoundedRect(in: bar, cornerSize: CGSize(width: 1, height: 1))
        }
        return path
    }
}
#endif
