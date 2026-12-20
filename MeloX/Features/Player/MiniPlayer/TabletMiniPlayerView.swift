import SwiftUI

/// Keep transport and seek controls separate from the artwork's expand button.
struct TabletMiniPlayerView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    let onExpand: (NowPlayingPage?) -> Void

    var body: some View {
        #if CLARIA_PAD18
        let _ = PadMonitor.count("mini")
        #endif
        if let song = player.currentSong {
            HStack(spacing: 0) {
                artworkButton(song: song)

                Spacer(minLength: 8)

                transportControls
                    .padding(.trailing, 14)
            }
            .padding(.leading, 10)
            .frame(height: 64)
            .frame(maxWidth: 818)
            .frame(maxWidth: .infinity)
            .buttonStyle(.plain)
        }
    }

    private func artworkButton(song: Song) -> some View {
        Button {
            onExpand(nil)
        } label: {
            HStack(spacing: 8) {
                ArtworkImage(url: song.album?.artworkURL, cornerRadius: 10)
                    .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: -1) {
                    PlayerMarquee(text: song.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    PlayerMarquee(text: song.artistText)
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .accessibilityLabel(Text(verbatim: song.name))
        .accessibilityValue(Text(verbatim: song.artistText))
        .accessibilityIdentifier("tablet-mini-open")
    }

    private var transportControls: some View {
        HStack(spacing: 15) {
            Button(action: player.toggleShuffle) {
                Image(systemName: "shuffle")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(player.isShuffled ? settings.accent.color : Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .accessibilityLabel("随机播放")
            .accessibilityAddTraits(player.isShuffled ? .isSelected : [])

            Button {
                Task { await player.previous() }
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .accessibilityLabel("ui.player.previous")

            Button(action: player.togglePlayback) {
                Group {
                    if player.isWaitingToPlay {
                        ProgressView()
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(.primary)
                            .contentTransition(reducesMotion ? .identity : .symbolEffect(.replace))
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(.circle)
            }
            .accessibilityLabel(
                player.isPlaying
                    ? L10n.string("ui.player.pause")
                    : L10n.string("ui.common.play")
            )

            Button {
                Task { await player.next() }
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .accessibilityLabel("ui.player.next")

            Button(action: player.cycleRepeatMode) {
                Image(systemName: player.repeatMode.systemImage)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(player.repeatMode == .off ? Color.secondary : settings.accent.color)
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .accessibilityLabel("循环播放")
            .accessibilityAddTraits(player.repeatMode == .off ? [] : .isSelected)
        }
    }
}