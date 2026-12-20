import SwiftUI

struct NowPlayingSongActions: View {
    @Environment(\.openMusicRoute) private var openMusicRoute
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(ListenTogetherStore.self) private var listenTogether

    let song: Song
    var portrait = false
    var compact = false
    /// iPadOS 18.7.2 Apple Music geometry: two 28pt discs (favorite + more)
    /// with a 15.5pt visible gap; heart mode lives in the ellipsis menu.
    var officialCompact = false
    @Environment(LyricsStore.self) private var lyricsStore
    @Environment(FloatingLyricsController.self) private var floatingLyrics

    @State private var presentedSheet: NowPlayingSongSheet?
    @State private var heartBusy = false
    @State private var heartFailure: String?
    var body: some View {
        HStack(spacing: controlSpacing) {
            if !song.isPodcastProgram && !officialCompact {
                HeartModeNowPlayingBadge(compact: compact)
            }
            if song.id > 0, !song.isPodcastProgram {
                favoriteButton
            }
            songMenu
        }
        .sheet(item: $presentedSheet) { sheet in
            switch sheet {
            case .addToPlaylist(let selectedSong):
                AddToPlaylistSheet(song: selectedSong)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            case .comments(let selectedSong):
                SongCommentsSheet(song: selectedSong)
            case .songWiki(let selectedSong):
                SongWikiSheet(song: selectedSong)
            case .listenTogether:
                ListenTogetherView()
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            case .sleepTimer:
                PlaybackSleepTimerSheet()
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            case .beatNetDebug:
                BeatNetDebugSheet()
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
        .alert("心动模式", isPresented: Binding(
            get: { heartFailure != nil },
            set: { if !$0 { heartFailure = nil } }
        )) {
            Button("好") { heartFailure = nil }
        } message: {
            Text(heartFailure ?? "")
        }
    }
    private var favoriteButton: some View {
        Button {
            library.toggle(song: song)
        } label: {
            Image(
                systemName: library.contains(song: song)
                    ? "star.fill"
                    : "star"
            )
            .font(favoriteFont)
            .foregroundStyle(compact ? Color.white : Color.primary)
            .frame(width: controlFrame, height: controlFrame)
            .background {
                Circle()
                    .fill(
                        .white.opacity(
                            officialCompact ? 0.15 : (compact ? 0.13 : (portrait ? 0 : 0.13))
                        )
                    )
                    .frame(width: discDiameter, height: discDiameter)
            }
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            library.contains(song: song)
                ? L10n.string("ui.common.unfavorite")
                : L10n.string("ui.common.favorite")
        )
    }
    private var favoriteFont: Font {
        officialCompact
            ? .system(size: 15, weight: .semibold)
            : (compact ? .system(size: 14, weight: .semibold) : .title3.weight(.medium))
    }
    private var controlSpacing: CGFloat {
        officialCompact ? 0 : (compact ? 6 : (portrait ? 4 : 10))
    }
    private var controlFrame: CGFloat {
        compact ? 44 : (portrait ? 44 : 40)
    }
    private var discDiameter: CGFloat {
        officialCompact ? 28 : (compact ? 30 : (portrait ? 44 : 40))
    }
    private var songMenu: some View {
        Menu {
            if portrait {
                NowPlayingQualityMenu()
                if !song.isPodcastProgram {
                    let translations = lyricsStore.lyrics.contains { $0.hasTranslation }
                    let romanizations = lyricsStore.lyrics.contains { $0.hasRomanization }
                    if translations || romanizations {
                        NowPlayingLyricsLanguageButton(hasTranslations: translations, hasRomanizations: romanizations, usesMenuLabel: true)
                    }
                    Button(floatingLyrics.isActive ? "ui.floating_lyrics.close" : "ui.floating_lyrics.open",
                           systemImage: "pip") { floatingLyrics.toggle() }
                        .disabled(!floatingLyrics.isActive && !floatingLyrics.isPossible)
                }
            }
            lyricsSourceMenu

            Divider()
            Button {
                presentedSheet = .sleepTimer
            } label: {
                Label(
                    player.sleepTimer.isActive
                        ? L10n.string("ui.sleep_timer.active")
                        : L10n.string("ui.sleep_timer.title"),
                    systemImage: "timer"
                )
            }

            Divider()
            if song.isPodcastProgram {
                Button {
                    player.addToPlaybackQueue(song)
                } label: {
                    Label(
                        "ui.player.add_to_queue",
                        systemImage: "text.badge.plus"
                    )
                }
            } else if song.id > 0 {
                ControlGroup {
                    Button {
                        presentedSheet = .addToPlaylist(song)
                    } label: {
                        Label(
                            "ui.playlists.add_to",
                            systemImage: "plus.circle"
                        )
                    }
                    Button {
                        library.toggle(song: song)
                    } label: {
                        Label(
                            library.contains(song: song)
                                ? L10n.string("ui.common.unfavorite")
                                : L10n.string("ui.common.favorite"),
                            systemImage: library.contains(song: song)
                                ? "star.fill"
                                : "star"
                        )
                    }
                    Menu {
                        NeteaseShareMenuContent(resource: .song(song))
                    } label: {
                        Label("ui.common.share", systemImage: "square.and.arrow.up")
                    }
                }
                Button {
                    presentedSheet = .comments(song)
                } label: {
                    Label(
                        "ui.comments.view",
                        systemImage: "bubble.left.and.bubble.right"
                    )
                }
                Button {
                    presentedSheet = .songWiki(song)
                } label: {
                    Label(
                        "ui.song.credits.title",
                        systemImage: "info.circle"
                    )
                }
                Button {
                    presentedSheet = .listenTogether
                } label: {
                    Label(
                        listenTogether.isInRoom
                            ? L10n.string("ui.listen_together.room")
                            : L10n.string("ui.listen_together.start"),
                        systemImage: "person.2.wave.2"
                    )
                }

                if officialCompact && !song.isPodcastProgram {
                    Button {
                        toggleHeartMode()
                    } label: {
                        Label(
                            player.isHeartModeActive ? "关闭心动模式" : "心动模式",
                            systemImage: player.isHeartModeActive ? "heart.fill" : "heart"
                        )
                    }
                    .disabled(heartBusy || player.isListenTogetherSessionActive)
                }

                Divider()
                Button {
                    player.addToPlaybackQueue(song)
                } label: {
                    Label(
                        "ui.player.add_to_queue",
                        systemImage: "text.badge.plus"
                    )
                }

                Divider()
                if let album = song.album {
                    Button {
                        openMusicRoute(.album(album))
                    } label: {
                        Label(
                            L10n.format("ui.album.go_to", album.name),
                            systemImage: "music.note.list"
                        )
                    }
                }
                if let artist = song.artists.first, song.artists.count == 1 {
                    Button {
                        openMusicRoute(.artist(artist.id))
                    } label: {
                        Label(
                            L10n.format("ui.artist.go_to", artist.name),
                            systemImage: "music.microphone"
                        )
                    }
                } else if !song.artists.isEmpty {
                    Menu {
                        ForEach(song.artists) { artist in
                            Button {
                                openMusicRoute(.artist(artist.id))
                            } label: {
                                Text(artist.name)
                            }
                        }
                    } label: {
                        Label("ui.artist.go_to_generic", systemImage: "music.microphone")
                    }
                }
                if settings.beatNetDebugEnabled {
                    Divider()
                    Button {
                        presentedSheet = .beatNetDebug
                    } label: {
                        Label(
                            "ui.beatnet.debug.title",
                            systemImage: "waveform.path.ecg"
                        )
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(
                    officialCompact
                        ? .system(size: 16, weight: .bold)
                        : (compact ? .system(size: 16, weight: .bold) : .title3.weight(.semibold))
                )
                .foregroundStyle(.white)
                .frame(width: controlFrame, height: controlFrame)
                .background {
                    Circle()
                        .fill(
                            .white.opacity(
                                officialCompact ? 0.15 : (compact ? 0.13 : (portrait ? 0 : 0.15))
                            )
                        )
                        .frame(width: discDiameter, height: discDiameter)
                }
                .contentShape(.circle)
        }
        .tint(.white)
        .menuOrder(.fixed)
        .accessibilityLabel("ui.common.more")
    }

    private func toggleHeartMode() {
        guard !heartBusy else { return }
        heartBusy = true
        Task { @MainActor in
            defer { heartBusy = false }
            if player.isHeartModeActive {
                await player.disableHeartMode()
            } else if !library.isLoggedIn {
                heartFailure = "登录网易云音乐后即可开启心动模式。"
            } else if let playlist = library.likedPlaylistID,
                      let seed = library.randomHeartModeSeedSongID() {
                do {
                    try await player.playHeartMode(playlistID: playlist, seedSongID: seed)
                } catch is CancellationError {
                    return
                } catch {
                    heartFailure = error.localizedDescription
                }
            } else {
                heartFailure = "暂时没有可用的红心歌曲，请先收藏歌曲或等待音乐库同步。"
            }
        }
    }

    private var lyricsSourceMenu: some View {
        Menu {
            Picker(
                "ui.settings.lyrics.content.default_source",
                selection: Binding(
                    get: { settings.lyricsSourcePreference },
                    set: { settings.lyricsSourcePreference = $0 }
                )
            ) {
                ForEach(LyricSourcePreference.allCases) { preference in
                    Text(preference.title).tag(preference)
                }
            }
        } label: {
            Label(
                "ui.settings.lyrics.content.default_source",
                systemImage: "text.quote"
            )
        }
        .accessibilityValue(settings.lyricsSourcePreference.title)
    }
}
private enum NowPlayingSongSheet: Identifiable {
    case addToPlaylist(Song)
    case comments(Song)
    case songWiki(Song)
    case listenTogether
    case sleepTimer
    case beatNetDebug
    var id: String {
        switch self {
        case .addToPlaylist(let song):
            "add-to-playlist-\(song.id)"
        case .comments(let song):
            "comments-\(song.id)"
        case .songWiki(let song):
            "song-wiki-\(song.id)"
        case .listenTogether:
            "listen-together"
        case .sleepTimer:
            "sleep-timer"
        case .beatNetDebug:
            "beatnet-debug"
        }
    }
}
