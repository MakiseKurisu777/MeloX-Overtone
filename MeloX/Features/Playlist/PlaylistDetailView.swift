import SwiftUI
import UIKit

struct PlaylistDetailView: View {
    let id: Int
    private let initialPlaylist: Playlist
    private let prefersToplistLayout: Bool

    @Environment(NeteaseAPI.self) private var api
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(DownloadStore.self) private var downloads
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.setTabViewBottomAccessorySuppressed)
    private var setTabViewBottomAccessorySuppressed

    @State private var playlist: Playlist?
    @State private var contentAccountToken: Int?
    @State private var showsOrder = false
    @State private var pendingRemoval: Song?
    @State private var isRemovingTrack = false
    @State private var removalError: String?

    @State private var phase: LoadingPhase = .loading
    @State private var reloadToken = 0
    @State private var artworkPalette: ArtworkDetailPalette?
    @State private var blurredBackdropImage: CGImage?
    @State private var searchQuery = ""
    @State private var collectionSongIDs = Set<Int>()
    @State private var loadedSongIDs = Set<Int>()
    @State private var loadedTrackOffset = 0
    @State private var isLoadingMoreTracks = false
    @State private var loadMoreTracksError: String?
    @State private var isPreparingPlayback = false
    @State private var playbackErrorMessage: String?
    @State private var trackLocator = MusicCollectionTrackLocator()
    @State private var songToLocate: Int?
    @State private var locateErrorMessage: String?
    @State private var downloadCoordinator =
        MusicCollectionDownloadCoordinator()

    private let trackPageSize = 100

    init(playlist context: PlaylistRouteContext) {
        let cachedAssets = ArtworkAccentColorProvider.cachedDetailAssets(
            for: context.coverURLString.flatMap(URL.init(string:))
        )
        id = context.id
        initialPlaylist = context.playlistSummary
        prefersToplistLayout = false
        _artworkPalette = State(initialValue: cachedAssets?.palette)
        _blurredBackdropImage = State(
            initialValue: cachedAssets?.blurredBackdropImage
        )
    }

    init(toplist context: PlaylistRouteContext) {
        let cachedAssets = ArtworkAccentColorProvider.cachedDetailAssets(
            for: context.coverURLString.flatMap(URL.init(string:))
        )
        id = context.id
        initialPlaylist = context.playlistSummary
        prefersToplistLayout = true
        _artworkPalette = State(initialValue: cachedAssets?.palette)
        _blurredBackdropImage = State(
            initialValue: cachedAssets?.blurredBackdropImage
        )
    }

    private var removeSongAction: ((Song) -> Void)? {
        guard library.canDelete(displayedPlaylist), !isLoadingMoreTracks, songToLocate == nil else { return nil }
        return { pendingRemoval = $0 }
    }

    private var playlistScroll: some View {
        ScrollViewReader { proxy in
            PlaylistDetailContent(
                playlist: displayedPlaylist,
                toplistSummary: prefersToplistLayout ? initialPlaylist : nil,
                palette: resolvedPalette,
                blurredBackdropImage: blurredBackdropImage,
                searchQuery: searchQuery,
                isLoading: isInitialLoading,
                failureMessage: initialFailureMessage,
                hasMoreTracks: hasMoreTracks && songToLocate == nil,
                loadedTrackOffset: loadedTrackOffset,
                isLoadingMoreTracks: isLoadingMoreTracks,
                loadMoreTracksError: loadMoreTracksError,
                isPreparingPlayback: isPreparingPlayback,
                downloadCoordinator:
                    downloadsEnabled
                        ? downloadCoordinator
                        : nil,
                onRetry: { reloadToken += 1 },
                onRefresh: { await load() },
                onLoadMore: { await loadMoreTracks() },
                onPlayAll: { shuffled in
                    await playAll(shuffled: shuffled)
                },
                onRemoveSong: removeSongAction,
                highlightedSongID: trackLocator.highlightedSongID
            )
            .task(id: songToLocate) {
                if let songToLocate { await locateSong(songToLocate) }
            }
            .task(id: trackLocator.request) {
                await trackLocator.scroll(using: proxy, reduceMotion: accessibilityReduceMotion)
            }
        }
    }

    private var playlistDialogs: some View {
        playlistScroll
        .sheet(isPresented: $showsOrder) {
            PlaylistTrackOrderView(playlistID: id, api: api, library: library) { updated in
                guard self.playlist?.id == updated.id else { return }
                replacePlaylist(updated)
                loadedTrackOffset = updated.trackIDs.count
                loadMoreTracksError = nil
                await persistContent()
            }
        }
        .disabled(isRemovingTrack)
        .alert("ui.collection.locate_failed", isPresented: Binding(
            get: { locateErrorMessage != nil },
            set: { if !$0 { locateErrorMessage = nil } }
        )) {
            Button("ui.common.ok", role: .cancel) { locateErrorMessage = nil }
        } message: {
            Text(locateErrorMessage ?? "")
        }
        .confirmationDialog(
            "ui.playlists.remove_song",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingRemoval
        ) { song in
            Button("ui.playlists.remove_song", role: .destructive) {
                Task { await removeSong(song) }
            }
            Button("ui.common.cancel", role: .cancel) {}
        } message: { song in
            Text(L10n.format("ui.playlists.remove_song.message", song.name))
        }
        .alert("ui.library.error.title", isPresented: Binding(
            get: { removalError != nil },
            set: { if !$0 { removalError = nil } }
        )) {
            Button("ui.common.ok", role: .cancel) { removalError = nil }
        } message: {
            Text(removalError ?? "")
        }
    }

    private var playlistNavigation: some View {
        playlistDialogs
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchQuery,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text(
                prefersToplistLayout
                    ? L10n.string("ui.toplists.search_prompt")
                    : L10n.string("ui.playlists.search_prompt")
            )
        )
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if downloadsEnabled,
               downloadCoordinator.isSelecting {
                downloadSelectionToolbar
            } else {
                playlistToolbar(for: displayedPlaylist)
            }
        }
        .toolbarVisibility(
            downloadsEnabled
                && downloadCoordinator.isSelecting
                ? .hidden
                : .automatic,
            for: .tabBar
        )
    }

    private var playlistLifecycle: some View {
        playlistNavigation
        .onAppear {
            updateTabViewBottomAccessoryVisibility()
        }
        .onChange(of: downloadCoordinator.isSelecting) {
            updateTabViewBottomAccessoryVisibility()
        }
        .onChange(of: downloadsEnabled) { _, isEnabled in
            if !isEnabled {
                downloadCoordinator.finishSelection()
            }
            updateTabViewBottomAccessoryVisibility()
        }
        .onDisappear {
            setTabViewBottomAccessorySuppressed(false)
        }
        .onChange(of: downloadCoordinator.isSelecting ? downloadableSongIDs : []) { _, songIDs in
            guard downloadCoordinator.isSelecting else { return }
            downloadCoordinator.retainSelection(in: songIDs)
        }
        .task(id: reloadToken) {
            guard playlist == nil else { return }
            await load(waitingForNavigationTransition: true)
        }
    }

    var body: some View {
        playlistLifecycle
        #if CLARIA_PAD18
        .modifier(Pad18PlaylistReveal())
        #endif
        .task(id: artworkURL) {
            let transitionDelay = navigationTransitionDelay()
            defer { transitionDelay.cancel() }

            let loadedAssets = await ArtworkAccentColorProvider.shared.detailAssets(
                for: artworkURL,
                fallbackPrefersDarkAppearance: systemColorScheme == .dark
            )
            guard !Task.isCancelled else { return }
            let backdropAlreadyResolved = blurredBackdropImage != nil
                || loadedAssets.blurredBackdropImage == nil
            if artworkPalette == loadedAssets.palette,
               backdropAlreadyResolved {
                return
            }
            do {
                try await transitionDelay.value
            } catch {
                return
            }
            withAnimation(artworkTransitionAnimation) {
                artworkPalette = loadedAssets.palette
                blurredBackdropImage = loadedAssets.blurredBackdropImage
            }
        }
        .alert(
            "ui.library.error.title",
            isPresented: Binding(
                get: { library.errorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        library.clearError()
                    }
                }
            )
        ) {
            Button("ui.common.ok", role: .cancel) {
                library.clearError()
            }
        } message: {
            Text(library.errorMessage ?? L10n.string("ui.common.unknown_error"))
        }
        .alert(
            "ui.downloads.prepare_failed",
            isPresented: Binding(
                get: {
                    downloadsEnabled
                        && downloadCoordinator.errorMessage != nil
                },
                set: { isPresented in
                    if !isPresented {
                        downloadCoordinator.clearError()
                    }
                }
            )
        ) {
            Button("ui.common.ok", role: .cancel) {
                downloadCoordinator.clearError()
            }
        } message: {
            Text(
                downloadCoordinator.errorMessage
                    ?? L10n.format("ui.music_collection.load_songs_failed", collectionTitle)
            )
        }
        .alert(
            "ui.library.play_all_failed",
            isPresented: Binding(
                get: { playbackErrorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        playbackErrorMessage = nil
                    }
                }
            )
        ) {
            Button("ui.common.ok", role: .cancel) {
                playbackErrorMessage = nil
            }
        } message: {
            Text(playbackErrorMessage ?? L10n.string("ui.playlists.load_complete_failed"))
        }
    }

    private var displayedPlaylist: Playlist {
        playlist ?? initialPlaylist
    }

    private var downloadsEnabled: Bool {
        settings.isContentFeatureEnabled(.downloads)
    }

    private var artworkURL: URL? {
        displayedPlaylist.artworkURL ?? initialPlaylist.artworkURL
    }

    private var collectionTitle: String {
        prefersToplistLayout
            ? L10n.string("ui.toplists.title")
            : L10n.string("ui.common.playlist")
    }

    private var resolvedPalette: ArtworkDetailPalette {
        artworkPalette?.collectionPalette(for: systemColorScheme)
            ?? .fallback(prefersDarkAppearance: systemColorScheme == .dark)
    }

    private var artworkTransitionAnimation: Animation? {
        accessibilityReduceMotion ? nil : .easeOut(duration: 0.18)
    }

    private var isInitialLoading: Bool {
        guard playlist == nil else { return false }
        if case .loading = phase {
            return true
        }
        return false
    }

    private var initialFailureMessage: String? {
        guard playlist == nil, case .failed(let message) = phase else { return nil }
        return message
    }

    private var hasMoreTracks: Bool {
        guard case .loaded = phase,
              let playlist,
              !playlist.trackIDs.isEmpty else {
            return false
        }
        return loadedTrackOffset < playlist.trackIDs.count
    }

    private var downloadableSongIDs: Set<Int> {
        downloads.downloadableSongIDs(in: collectionSongIDs)
    }

    private func replacePlaylist(_ value: Playlist) {
        playlist = value
        let loaded = Set(value.tracks.lazy.map(\.id))
        loadedSongIDs = loaded
        collectionSongIDs = loaded.filter { $0 > 0 }.union(value.trackIDs.lazy.map(\.id).filter { $0 > 0 })
    }

    private func updateTabViewBottomAccessoryVisibility() {
        setTabViewBottomAccessorySuppressed(
            downloadsEnabled
                && downloadCoordinator.isSelecting
        )
    }

    @ToolbarContentBuilder
    private func playlistToolbar(for playlist: Playlist) -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if songToLocate != nil {
                ProgressView()
                    .tint(.primary)
                    .accessibilityLabel("ui.collection.locating_playing")
            }
            if downloadsEnabled, downloads.hasActiveDownloads {
                MusicCollectionDownloadProgress()
            } else if downloadsEnabled, downloadCoordinator.isPreparing {
                ProgressView()
                    .tint(.primary)
                    .accessibilityLabel(
                        L10n.format(
                            "ui.downloads.preparing_song_count",
                            downloadCoordinator.preparingSongCount
                        )
                    )
            }

            Menu {
                NeteaseShareMenuContent(resource: .playlist(playlist))
            } label: {
                MusicToolbarSymbol(systemName: "square.and.arrow.up")
            }
            .tint(.primary)
            .accessibilityLabel(L10n.format("ui.common.share_named", collectionTitle))
            .accessibilityIdentifier("collection-toolbar-share")

            Menu {
                if library.canDelete(playlist), playlist.trackCount > 1 {
                    Button("ui.playlists.order.tracks", systemImage: "arrow.up.arrow.down") { showsOrder = true }
                        .disabled(isLoadingMoreTracks || songToLocate != nil)
                }
                Button("ui.collection.locate_playing", systemImage: "scope") {
                    songToLocate = currentSongID
                }
                .disabled(currentSongID == nil || songToLocate != nil || isLoadingMoreTracks)
                Divider()

                if downloadsEnabled {
                    MusicCollectionDownloadMenuContent(
                        coordinator: downloadCoordinator,
                        downloadableSongCount:
                            downloadableSongIDs.count,
                        onDownloadAll: { quality in
                            startDownloadAll(quality: quality)
                        }
                    )

                    Divider()
                }

                Button {
                    library.toggle(playlist: playlist)
                } label: {
                    Label(
                        library.contains(playlist: playlist)
                            ? L10n.string("ui.common.unfavorite")
                            : L10n.string("ui.playlists.favorite"),
                        systemImage: library.contains(playlist: playlist) ? "checkmark" : "plus"
                    )
                }

                Button {
                    Task { await load() }
                } label: {
                    Label("ui.common.refresh", systemImage: "arrow.clockwise")
                }
            } label: {
                MusicToolbarSymbol(systemName: "ellipsis")
            }
            .tint(.primary)
            .accessibilityLabel("ui.common.more")
            .accessibilityIdentifier("collection-toolbar-more")
        }
        .adaptiveToolbarBackground()
    }

    @ToolbarContentBuilder
    private var downloadSelectionToolbar: some ToolbarContent {
        MusicCollectionDownloadSelectionToolbar(
            coordinator: downloadCoordinator,
            downloadableSongIDs: downloadableSongIDs,
            onDownloadSelection: { quality in
                startSelectedDownloads(quality: quality)
            }
        )
    }

    private func startDownloadAll(quality: MusicQuality) {
        guard downloadsEnabled,
              let playlist else { return }
        Task {
            await downloadCoordinator.downloadAll(
                in: playlist,
                quality: quality,
                api: api,
                downloads: downloads
            )
        }
    }

    private func startSelectedDownloads(quality: MusicQuality) {
        guard downloadsEnabled,
              let playlist else { return }
        Task {
            await downloadCoordinator.downloadSelection(
                in: playlist,
                quality: quality,
                api: api,
                downloads: downloads
            )
        }
    }

    private var currentSongID: Int? {
        guard case .loaded = phase,
              let song = player.currentSong, collectionSongIDs.contains(song.id),
              !filterMusicCollectionTracks([song], query: searchQuery).isEmpty else { return nil }
        return song.id
    }

    private func locateSong(_ songID: Int) async {
        defer { songToLocate = nil }
        locateErrorMessage = nil
        guard var playlist else { return }

        do {
            if !loadedSongIDs.contains(songID),
               let index = playlist.trackIDs.firstIndex(where: { $0.id == songID }) {
                let endOffset = max(
                    loadedTrackOffset,
                    min((index / trackPageSize + 1) * trackPageSize, playlist.trackIDs.count)
                )
                playlist.tracks = try await api.songDetailsCollection(
                    ids: playlist.trackIDs.prefix(endOffset).map(\.id),
                    prefetched: playlist.tracks
                )
                try Task.checkCancellation()
                replacePlaylist(playlist)
                loadedTrackOffset = endOffset
                loadMoreTracksError = nil
                await persistContent()
            }
            guard playlist.tracks.contains(where: { $0.id == songID }) else {
                locateErrorMessage = L10n.string("ui.collection.locate_unavailable")
                return
            }
            guard filterMusicCollectionTracks(playlist.tracks, query: searchQuery)
                .contains(where: { $0.id == songID }) else { return }
            trackLocator.locate(songID)
        } catch is CancellationError {
            return
        } catch {
            locateErrorMessage = error.localizedDescription
        }
    }

    private func load(
        waitingForNavigationTransition: Bool = false
    ) async {
        #if DEBUG && targetEnvironment(simulator)
        if MeloXDesignPreview.isEnabled, id == MeloXDesignPreview.toplist.id {
            replacePlaylist(MeloXDesignPreview.toplist)
            loadedTrackOffset = MeloXDesignPreview.toplist.tracks.count
            phase = .loaded
            return
        }
        #endif
        let accountToken = settings.cookie.hashValue
        songToLocate = nil
        trackLocator.reset()
        locateErrorMessage = nil
        let transitionDelay = navigationTransitionDelay(
            isEnabled: waitingForNavigationTransition
        )
        defer { transitionDelay.cancel() }

        if waitingForNavigationTransition,
           let fresh: PlaylistContentSnapshot = await api.pageContentCache.collection(
               for: PlaylistContentSnapshot.cacheKey(id: id), maxAge: 120
           ), accountToken == settings.cookie.hashValue {
            replacePlaylist(fresh.playlist)
            loadedTrackOffset = fresh.loadedTrackOffset
            contentAccountToken = accountToken
            phase = .loaded
            return
        }
        if playlist == nil,
           let snapshot: PlaylistContentSnapshot = await api.pageContentCache.collection(
               for: PlaylistContentSnapshot.cacheKey(id: id)
           ) {
            replacePlaylist(snapshot.playlist)
            contentAccountToken = accountToken
            loadedTrackOffset = snapshot.loadedTrackOffset
            phase = .loaded
        }
        if playlist == nil {
            phase = .loading
        }
        loadMoreTracksError = nil
        do {
            let requestedTrackLimit = max(trackPageSize, loadedTrackOffset)
            let loadedPlaylist = try await api.playlist(
                id: id,
                trackLimit: requestedTrackLimit
            )
            guard loadedPlaylist.trackCount == 0 || !loadedPlaylist.tracks.isEmpty else {
                throw APIError.invalidResponse
            }
            try await transitionDelay.value
            guard accountToken == settings.cookie.hashValue else { return }
            replacePlaylist(loadedPlaylist)
            contentAccountToken = accountToken
            loadedTrackOffset = min(
                requestedTrackLimit,
                loadedPlaylist.trackIDs.count
            )
            phase = .loaded
            await persistContent()
        } catch is CancellationError {
            return
        } catch {
            if playlist == nil {
                phase = .failed(error.localizedDescription)
            } else {
                phase = .loaded
                loadMoreTracksError = error.localizedDescription
            }
        }
    }

    private func removeSong(_ song: Song) async {
        guard let playlist, !isLoadingMoreTracks, songToLocate == nil else { return }
        isRemovingTrack = true
        defer { isRemovingTrack = false }
        do {
            try await library.remove(song: song, from: playlist)
            guard var updated = self.playlist else { return }
            if let index = updated.removeSong(id: song.id), index < loadedTrackOffset {
                loadedTrackOffset -= 1
            }
            self.playlist = updated
            loadedSongIDs.remove(song.id)
            collectionSongIDs.remove(song.id)
            await persistContent()
        } catch {
            removalError = error.localizedDescription
        }
    }

    private func loadMoreTracks() async {
        guard let currentPlaylist = playlist,
              !isLoadingMoreTracks,
              !isRemovingTrack,
              songToLocate == nil,
              loadedTrackOffset < currentPlaylist.trackIDs.count else {
            return
        }

        let requestedOffset = loadedTrackOffset
        isLoadingMoreTracks = true
        loadMoreTracksError = nil

        do {
            defer { isLoadingMoreTracks = false }
            let page = try await api.songDetailsPage(
                tracks: currentPlaylist.trackIDs,
                offset: requestedOffset,
                limit: trackPageSize
            )
            try Task.checkCancellation()
            guard playlist?.id == currentPlaylist.id,
                  loadedTrackOffset == requestedOffset else {
                return
            }

            var pageIDs = Set<Int>()
            let previouslyLoaded = loadedSongIDs
            let newSongs = page.songs.filter { !previouslyLoaded.contains($0.id) && pageIDs.insert($0.id).inserted }
            loadedSongIDs.formUnion(pageIDs)
            playlist?.tracks.append(contentsOf: newSongs)
            loadedTrackOffset = page.nextOffset
        } catch is CancellationError {
            return
        } catch {
            loadMoreTracksError = error.localizedDescription
            return
        }
        await persistContent()
    }

    private func persistContent() async {
        guard let playlist, contentAccountToken == settings.cookie.hashValue else { return }
        await api.pageContentCache.storeCollection(
            PlaylistContentSnapshot(playlist: playlist, loadedTrackOffset: loadedTrackOffset),
            for: PlaylistContentSnapshot.cacheKey(id: id)
        )
    }

    private func playAll(shuffled: Bool) async {
        guard let currentPlaylist = playlist,
              !isPreparingPlayback else {
            return
        }

        isPreparingPlayback = true
        playbackErrorMessage = nil
        defer { isPreparingPlayback = false }

        do {
            let trackIDs = currentPlaylist.trackIDs.map(\.id)
            let songs = if trackIDs.isEmpty {
                currentPlaylist.tracks
            } else {
                try await api.songDetailsCollection(
                    ids: trackIDs,
                    prefetched: currentPlaylist.tracks
                )
            }
            try Task.checkCancellation()
            guard playlist?.id == currentPlaylist.id, !songs.isEmpty else { return }
            library.recordCollectionPlayback(.playlist(currentPlaylist))
            await player.playAll(
                songs, shuffled: shuffled,
                sourceID: currentPlaylist.id
            )
        } catch is CancellationError {
            return
        } catch {
            playbackErrorMessage = error.localizedDescription
        }
    }

    private func navigationTransitionDelay(
        isEnabled: Bool = true
    ) -> Task<Void, Error> {
        Task {
            guard isEnabled else { return }
            try await Task.sleep(
                for: MusicNavigationTransitionTiming.settleDelay
            )
        }
    }
}


#if CLARIA_PAD18
/// Native TabView creates a playlist tab's hosting content lazily on its
/// first selection, so the system tab switch has no incoming frame to
/// animate on that first tap. This one-shot reveal supplies the missing
/// open transition; subsequent taps keep the revealed state and use the
/// native tab transition.
private struct Pad18PlaylistReveal: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .offset(y: revealed ? 0 : 16)
            .onAppear {
                guard !revealed else { return }
                if reduceMotion {
                    revealed = true
                } else {
                    withAnimation(
                        .spring(response: 0.34, dampingFraction: 0.86)
                        .delay(0.02)
                    ) {
                        revealed = true
                    }
                }
            }
    }
}
#endif
