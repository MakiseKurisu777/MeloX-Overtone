import SwiftUI

struct HeartModeNowPlayingBadge: View {
    var compact = false
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        Button {
            guard !busy else { return }
            busy = true
            Task { @MainActor in
                defer { busy = false }
                if player.isHeartModeActive {
                    await player.disableHeartMode()
                } else if !library.isLoggedIn {
                    failure = "登录网易云音乐后即可开启心动模式。"
                } else if let playlist = library.likedPlaylistID, let seed = library.randomHeartModeSeedSongID() {
                    do { try await player.playHeartMode(playlistID: playlist, seedSongID: seed) }
                    catch is CancellationError { return }
                    catch { failure = error.localizedDescription }
                } else {
                    failure = "暂时没有可用的红心歌曲，请先收藏歌曲或等待音乐库同步。"
                }
            }
        } label: {
            Group {
                if busy { ProgressView().controlSize(.small) }
                else {
                    Image(systemName: player.isHeartModeActive ? "heart.fill" : "heart")
                        .foregroundStyle(player.isHeartModeActive ? Color.pink : Color.white)
                }
            }
            .font(compact ? .system(size: 14, weight: .semibold) : .title3.weight(.medium))
            .frame(width: 44, height: 44)
            .background {
                if compact {
                    Circle()
                        .fill(.white.opacity(0.13))
                        .frame(width: 30, height: 30)
                }
            }
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(busy || player.isListenTogetherSessionActive)
        .accessibilityLabel("心动模式")
        .accessibilityValue(player.isHeartModeActive ? "已开启" : "已关闭")
        .alert("心动模式", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好") { failure = nil }
        } message: { Text(failure ?? "") }
    }
}
