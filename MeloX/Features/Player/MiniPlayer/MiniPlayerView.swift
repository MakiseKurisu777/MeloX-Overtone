import SwiftUI

struct MiniPlayerView: View {
    let onExpand: () -> Void

    var body: some View {
        if #available(iOS 26, *) {
            AccessoryPlayer(onExpand: onExpand)
        } else {
            MiniPlayerContent(isInline: false, onExpand: onExpand)
        }
    }
}

@available(iOS 26, *)
private struct AccessoryPlayer: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let onExpand: () -> Void

    var body: some View {
        MiniPlayerContent(isInline: placement == .inline, onExpand: onExpand)
    }
}

struct MiniPlayerContent: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(PlayerStore.self) private var player
    var replica = false
    var titleShift: CGFloat = 0
    let isInline: Bool
    let onExpand: () -> Void

    var body: some View {
        if let song = player.currentSong {
            HStack(spacing: isInline ? 8 : 10) {
                Button(action: onExpand) {
                    HStack(spacing: 8) {
                        if replica {
                            Color.clear.frame(width: 32, height: 32)
                        } else {
                            ArtworkImage(url: song.album?.artworkURL, cornerRadius: 6, rowSize: 32)
                                .frame(width: 32, height: 32)
                        }

                        VStack(alignment: .leading, spacing: 0) {
                            PlayerMarquee(text: song.name)
                                .font(.footnote.weight(.semibold))
                                .lineLimit(1)

                            PlayerMarquee(text: song.artistText)
                                .font(.footnote)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .offset(x: titleShift)
                        .clipped()
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: song.name))
                .accessibilityValue(Text(verbatim: song.artistText))

                if player.isWaitingToPlay {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 36, height: 36)
                } else {
                    Button {
                        player.togglePlayback()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3.weight(.semibold))
                            .contentTransition(
                                accessibilityReduceMotion
                                    ? .identity
                                    : .symbolEffect(
                                        .replace.downUp.wholeSymbol,
                                        options: .speed(1.6)
                                    )
                            )
                            .animation(
                                accessibilityReduceMotion
                                    ? nil
                                    : .snappy(duration: 0.2, extraBounce: 0),
                                value: player.isPlaying
                            )
                            .frame(width: 36, height: 36)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        player.isPlaying
                            ? L10n.string("ui.player.pause")
                            : L10n.string("ui.common.play")
                    )
                }

                if !isInline {
                    Button {
                        Task { await player.next() }
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title3.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("ui.player.next")
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 14)
            .padding(.vertical, isInline ? 3 : 6)
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
            .simultaneousGesture(trackSwipeGesture)
            .accessibilityAction(named: L10n.string("ui.player.previous")) {
                Task { await player.previous() }
            }
            .accessibilityAction(named: L10n.string("ui.player.next")) {
                Task { await player.next() }
            }
        }
    }

    private var trackSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 28)
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                if value.translation.width < 0 {
                    Task { await player.next() }
                } else {
                    Task { await player.previous() }
                }
            }
    }
}
