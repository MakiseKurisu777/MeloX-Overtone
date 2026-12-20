import SwiftUI

struct HomeRecommendedView: View {
    @Environment(NeteaseAPI.self) private var api
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.openMusicRoute) private var openMusicRoute

    @State private var payload: HomePagePayload?
    @State private var fallbacks: [
        HomeRecommendationSlot: HomeRecommendationFallback
    ] = [:]
    @State private var dailySongs: [Song] = []
    @State private var charts: [Playlist] = []
    @State private var loadedPrimaryContext:
        HomeRecommendedPrimaryContext?
    @State private var displayedPrimaryContext: HomeRecommendedPrimaryContext?
    @State private var lastSuccessfulRefresh: Date?
    @State private var hotSongsChart: Playlist?
    @State private var phase: LoadingPhase = .loading
    @State private var reloadToken = 0
    @State private var payloadVersion = 0
    @State private var activeAction: HomeQuickAction?
    @State private var actionErrorMessage: String?
    #if CLARIA_PAD18
    @Environment(\.pad18DetailWidth) private var contentWidth
    #else
    @State private var contentWidth: CGFloat = 390
    #endif

    #if CLARIA_PAD18
    @Environment(\.pad18RootWidth) private var rootWidth
    @ScaledMetric(relativeTo: .body) private var minimumSongWidth: CGFloat = 284
    private var shelf: MusicShelfLayout { MusicShelfLayout(containerWidth: contentWidth, rootWidth: rootWidth) }
    #endif

    private var feed: HomeRecommendationFeed {
        #if DEBUG && targetEnvironment(simulator)
        if MeloXDesignPreview.isEnabled {
            return HomeRecommendationFeed(blocks: [], fallbacks: MeloXDesignPreview.homeFallbacks, includesPodcasts: false)
        }
        #endif
        return HomeRecommendationFeed(
            blocks: payload?.blocks ?? [],
            fallbacks: fallbacks,
            includesPodcasts: false
        )
    }

    private var hasRecommendationPayload: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if MeloXDesignPreview.isEnabled { return true }
        #endif
        return payload != nil
    }

    var body: some View {
        #if CLARIA_PAD18
        let _ = PadMonitor.count("home")
        #endif
        content
        #if CLARIA_PAD18
        .environment(\.musicShelfLayout, shelf)
        #else
        .environment(\.musicShelfLayout, MusicShelfLayout(containerWidth: contentWidth))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            contentWidth = width
        }
        #endif
        .task(
            id: HomeRecommendedLoadRequest(
                reloadToken: reloadToken,
                accountToken: settings.cookie.hashValue,
                musicArea: settings.musicArea
            )
        ) {
            await load()
        }
        .task(
            id: HomeRecommendedFallbackLoadRequest(
                payloadVersion: payloadVersion,
                chartIDs: charts.map(\.id),
                accountID: library.profile?.id,
                isLoggedIn: library.isLoggedIn,
                musicArea: settings.musicArea,
                favoritePlaylistIDs:
                    library.favoritePlaylists.map(\.id),
                likedSongID: library.favoriteSongs.first?.id
            )
        ) {
            await loadFallbacks()
        }
        .alert(
            "ui.error.operation_failed.title",
            isPresented: Binding(
                get: { actionErrorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        actionErrorMessage = nil
                    }
                }
            )
        ) {
            Button("ui.common.ok", role: .cancel) {
                actionErrorMessage = nil
            }
        } message: {
            Text(actionErrorMessage ?? L10n.string("ui.error.try_again_later"))
        }
    }

    @ViewBuilder
    private var initialState: some View {
        switch phase {
        case .loading:
            ProgressView("ui.home.preparing_recommendations")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ConnectionUnavailableView(message: message) {
                reloadToken += 1
            }
        case .loaded:
            ContentUnavailableView(
                "ui.home.no_recommendations",
                systemImage: "music.note.house"
            )
        }
    }

    #if CLARIA_PAD18
    // Preserve the source title and queue together, even after filtering a duplicate group.
    private func padSections(_ feed: HomeRecommendationFeed) -> [HomeRecommendationSection] {
        var seen = Set<Int>()
        var lists = Set<Int>()
        var result: [HomeRecommendationSection] = []
        for section in feed.sections {
            let content: HomeRecommendationContent
            switch section.content {
            case .songs(let songs):
                content = .songs(songs.filter { !$0.isPodcastProgram && seen.insert($0.id).inserted })
            case .playlists(let albums):
                content = .playlists(albums.filter { lists.insert($0.id).inserted })
            case .podcastPrograms: continue
            }
            if !content.isEmpty { result.append(section.filtered(content)) }
        }
        return result
    }

    private var content: some View {
        let feed = feed
        let sections = padSections(feed)
        let songs = sections.flatMap { section -> [Song] in
            if case .songs(let values) = section.content { return values }
            return []
        }
        let fallback = songs.isEmpty ? dailySongs.filter { !$0.isPodcastProgram } : []
        let history = settings.homeSectionOrder.contains(.recentlyPlayed)
            && settings.isContentFeatureEnabled(.listeningHistory) && !library.recentSongs.isEmpty
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if !settings.homeQuickActionOrder.isEmpty {
                    sectionContent(.quickActions, recommendations: [:], radar: feed.firstRadarPlaylist)
                }
                if sections.isEmpty && fallback.isEmpty && !history {
                    initialState.frame(maxWidth: .infinity, minHeight: 180)
                }
                if !fallback.isEmpty { padSongs(fallback, title: "每日推荐") }
                ForEach(sections) { section in
                    if case .songs(let values) = section.content {
                        padSongs(values, title: section.title)
                    } else {
                        HomeRecommendationSectionView(section: section)
                    }
                    if history && section.id == sections.first?.id {
                        sectionContent(.recentlyPlayed, recommendations: [:], radar: nil)
                    }
                }
                if history && sections.isEmpty {
                    sectionContent(.recentlyPlayed, recommendations: [:], radar: nil)
                }
            }
            .padding(.bottom, 24)
        }
        .onScrollPhaseChange { before, after in
            PadLog.event("home_scroll \(before) -> \(after)")
        }
        .onScrollGeometryChange(for: Int.self) { Int($0.contentOffset.y / 48) } action: { _, _ in
            PadMonitor.count("scroll48")
        }
        .onChange(of: (songs + fallback).map(\.id), initial: true) { _, ids in
            library.homeRecommendationIDs = Set(ids)
        }
        .refreshable { await load(refresh: true) }
    }

    private func padSongs(_ songs: [Song], title: String) -> some View {
        let grid = shelf.grid
        return PadSongPages(songs: songs, title: title, grid: grid, minimum: minimumSongWidth)
    }

    private struct PadSongPages: View {
        let songs: [Song]
        let title: String
        let grid: Pad18Grid
        let minimum: CGFloat
        @Environment(PlayerStore.self) private var player
        @State private var leadingSong: Int?

        var body: some View {
            let capacity = 3 * grid.songColumns(songs.count, minimum: minimum)
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.title2.bold()).padding(.horizontal, grid.margin)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: grid.gap) {
                        ForEach(Array(stride(from: 0, to: songs.count, by: capacity)), id: \.self) { start in
                            let slice = songs[start..<min(start + capacity, songs.count)]
                            let columns = grid.songColumns(slice.count, minimum: minimum)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: grid.gap), count: columns),
                                      alignment: .leading, spacing: 12) {
                                ForEach(slice) { song in
                                    TrackRowView(song: song, showsArtwork: true) {
                                        Task { await player.play(song, in: songs) }
                                    }
                                }
                            }
                            .frame(width: grid.available)
                            .id(songs[start].id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, grid.margin, for: .scrollContent)
                .scrollPosition(id: $leadingSong, anchor: .leading)
                .onChange(of: capacity) { [leadingSong] _, newCapacity in
                    guard let id = leadingSong, let index = songs.firstIndex(where: { $0.id == id }) else { return }
                    self.leadingSong = songs[(index / newCapacity) * newCapacity].id
                }
                .scrollIndicators(.hidden)
            }
        }
    }
    #else
    private var content: some View {
        let feed = feed
        let recommendations = Dictionary(uniqueKeysWithValues: feed.sections.map { ($0.slot, $0) })
        let groups = songGroups(in: recommendations)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                sectionContent(.quickActions, recommendations: recommendations, radar: feed.firstRadarPlaylist)
                if groups.isEmpty {
                    initialState.frame(maxWidth: .infinity, minHeight: 180)
                }
                ForEach(groups.indices, id: \.self) { index in
                    songShelf(groups[index], title: index == 0 ? "根据你喜爱的歌曲推荐" : "猜你喜欢")
                }
                ForEach(settings.homeSectionOrder) { section in
                    if section == .recentlyPlayed && settings.isContentFeatureEnabled(.listeningHistory) && !library.recentSongs.isEmpty {
                        sectionContent(section, recommendations: recommendations, radar: nil)
                    }
                }
            }
            .padding(.bottom, 28)
        }
        .onChange(of: groups.flatMap { $0.map(\.id) }, initial: true) { _, ids in
            library.homeRecommendationIDs = Set(ids)
        }
        .refreshable {
            await load(refresh: true)
        }
    }

    private func songGroups(in sections: [HomeRecommendationSlot: HomeRecommendationSection]) -> [[Song]] {
        var seen = Set<Int>()
        var result: [[Song]] = []
        let slots: [HomeRecommendationSlot] = [.likedSongRecommendations, .tailoredRecommendation,
                                               .likedSongRoaming, .regionalHits, .recentlyTrending]
        for slot in slots {
            guard case .songs(let songs)? = sections[slot]?.content else { continue }
            let unique = songs.filter { !$0.isPodcastProgram && seen.insert($0.id).inserted }
            if !unique.isEmpty { result.append(unique) }
            if result.count == 2 { break }
        }
        if result.count < 2 {
            let extra = dailySongs.filter { seen.insert($0.id).inserted }
            if !extra.isEmpty { result.append(extra) }
        }
        return result
    }

    private func songShelf(_ songs: [Song], title: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3.bold()).padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(0..<((songs.count + 2) / 3), id: \.self) { page in
                        VStack(spacing: 12) {
                            ForEach(songs.dropFirst(page * 3).prefix(3)) { song in
                                Button {
                                    Task { await player.play(song, in: songs) }
                                } label: {
                                    HStack(spacing: 10) {
                                        TrackRowView(song: song, showsArtwork: true)
                                        Image(systemName: "play.fill").font(.footnote).foregroundStyle(.secondary)
                                    }
                                    .frame(minHeight: 46).contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .frame(width: min(420, contentWidth * 0.86))
                    }
                }
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, 20, for: .scrollContent)
        }
    }

    #endif

    @ViewBuilder
    private func sectionContent(
        _ section: HomeSection,
        recommendations: [HomeRecommendationSlot: HomeRecommendationSection],
        radar: Playlist?
    ) -> some View {
        switch section {
        case .quickActions:
            HomeQuickActionsView(
                actions: settings.homeQuickActionOrder,
                dailySongs: dailySongs,
                hotChart: hotSongsChart,
                radar: radar,
                activeAction: activeAction,
                perform: perform
            )
        case .recentlyPlayed:
            HomeMediaStrip(title: section.title, destination: .recentlyPlayed) {
                ForEach(library.recentSongs.prefix(12)) { song in
                    Button {
                        Task { await player.play(song, in: library.recentSongs) }
                    } label: {
                        HomeSongCard(song: song)
                    }
                    .buttonStyle(.plain)
                }
            }
        case .recommendation(let slot):
            if let recommendation = recommendations[slot] {
                HomeRecommendationSectionView(section: recommendation)
            }
        }
    }

    private func perform(_ action: HomeQuickAction) {
        switch action {
        case .dailySongs:
            openMusicRoute(.dailySongs)
        case .hotSongs:
            if let hotSongsChart {
                openMusicRoute(.toplist(hotSongsChart))
            } else {
                openMusicRoute(.toplists)
            }
        case .privateRadar:
            guard let playlist = feed.firstRadarPlaylist else {
                actionErrorMessage = L10n.string("ui.home.error.no_private_radar")
                return
            }
            openMusicRoute(.playlist(playlist))
        case .heartMode, .privateRoaming, .similarSongs:
            startPlaybackAction(action)
        }
    }

    private func startPlaybackAction(_ action: HomeQuickAction) {
        guard activeAction == nil else { return }
        activeAction = action
        actionErrorMessage = nil

        Task { @MainActor in
            defer { activeAction = nil }
            do {
                switch action {
                case .heartMode:
                    try await startHeartMode()
                case .privateRoaming:
                    try await startPrivateRoaming()
                case .similarSongs:
                    try await startSimilarSongs()
                case .dailySongs, .hotSongs, .privateRadar:
                    break
                }
            } catch is CancellationError {
                return
            } catch {
                actionErrorMessage = error.localizedDescription
            }
        }
    }

    private func startHeartMode() async throws {
        guard library.isLoggedIn else {
            throw HomePlaybackActionError.loginRequired
        }
        guard let playlistID = library.likedPlaylistID,
              let seedSongID =
                library.randomHeartModeSeedSongID() else {
            throw HomePlaybackActionError.noLikedSongs
        }
        try await player.playHeartMode(
            playlistID: playlistID,
            seedSongID: seedSongID
        )
    }

    private func startPrivateRoaming() async throws {
        guard library.isLoggedIn else {
            throw HomePlaybackActionError.loginRequired
        }
        let songs = try await api.personalFM(
            mode: .explore,
            limit: 30
        )
        guard !songs.isEmpty else {
            throw HomePlaybackActionError.noRecommendations
        }
        await player.playAll(songs)
    }

    private func startSimilarSongs() async throws {
        guard let currentSong = player.currentSong,
              !currentSong.isPodcastProgram else {
            throw HomePlaybackActionError.songRequired
        }
        let songs = try await api.similarSongs(
            id: currentSong.id,
            limit: 50
        )
        guard !songs.isEmpty else {
            throw HomePlaybackActionError.noRecommendations
        }
        await player.playAll(songs)
    }

    private func load(refresh: Bool = false) async {
        #if DEBUG && targetEnvironment(simulator)
        if MeloXDesignPreview.isEnabled {
            dailySongs = MeloXDesignPreview.songs
            hotSongsChart = MeloXDesignPreview.toplist
            return
        }
        #endif
        if payload == nil {
            phase = .loading
        }

        do {
            let primaryContext = HomeRecommendedPrimaryContext(
                accountToken: settings.cookie.hashValue,
                musicArea: settings.musicArea
            )
            if displayedPrimaryContext != primaryContext {
                payload = nil
                charts = []
                dailySongs = []
                fallbacks = [:]
                hotSongsChart = nil
                loadedPrimaryContext = nil
                lastSuccessfulRefresh = nil
                if let snapshot: HomeContentSnapshot = await api.pageContentCache.value(
                    for: HomeContentSnapshot.cacheKey(musicArea: settings.musicArea)
                ) {
                    loadedPrimaryContext = primaryContext
                    lastSuccessfulRefresh = snapshot.refreshedAt
                    payload = snapshot.payload
                    charts = snapshot.charts
                    dailySongs = snapshot.dailySongs ?? []
                    fallbacks = snapshot.fallbacks
                    hotSongsChart = Self.hotSongsChart(in: charts)
                    phase = .loaded
                    payloadVersion += 1
                }
                try Task.checkCancellation()
                displayedPrimaryContext = primaryContext
            }
            let newPayload: HomePagePayload
            let newCharts: [Playlist]

            if !refresh,
               loadedPrimaryContext == primaryContext,
               let lastSuccessfulRefresh,
               Date().timeIntervalSince(lastSuccessfulRefresh) < 300,
               let payload {
                newPayload = payload
                newCharts = charts
            } else {
                async let featured: Void = loadFeaturedContent(for: primaryContext)
                async let loadedHomePage = api.homePage(
                    refresh: refresh
                )
                async let loadedCharts = try? api.toplists()
                do {
                    newPayload = try await loadedHomePage
                } catch {
                    await featured
                    throw error
                }
                try Task.checkCancellation()
                if newPayload.blocks.isEmpty, let payload, !payload.blocks.isEmpty {
                    throw APIError.invalidResponse
                }

                payload = newPayload
                loadedPrimaryContext = primaryContext
                phase = .loaded
                payloadVersion += 1

                newCharts = await loadedCharts ?? charts
                await featured
                lastSuccessfulRefresh = Date()
            }
            try Task.checkCancellation()

            payload = newPayload
            charts = newCharts
            loadedPrimaryContext = primaryContext
            hotSongsChart = Self.hotSongsChart(in: newCharts)
            phase = .loaded
            await persistContent()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            lastSuccessfulRefresh = nil
            if payload == nil {
                phase = .failed(error.localizedDescription)
            } else {
                phase = .loaded
                if refresh || (error as? URLError)?.code != .networkConnectionLost {
                    actionErrorMessage = error.localizedDescription
                }
            }
        }
    }

    private func loadFeaturedContent(for context: HomeRecommendedPrimaryContext) async {
        guard library.isLoggedIn, let songs = try? await api.dailySongs(),
              !Task.isCancelled, context.accountToken == settings.cookie.hashValue,
              context.musicArea == settings.musicArea else { return }
        dailySongs = songs
    }

    private func loadFallbacks() async {
        #if DEBUG && targetEnvironment(simulator)
        if MeloXDesignPreview.isEnabled { return }
        #endif
        guard let payload else { return }

        do {
            // LibraryStore fills profile, playlists and liked songs in several
            // steps. Coalesce those changes without restarting the homepage
            // request that already produced visible content.
            try await Task.sleep(for: .milliseconds(250))
            try Task.checkCancellation()
        } catch {
            return
        }

        let requestedBlockIDs = payload.blocks.map(\.id)
        let serverFeed = HomeRecommendationFeed(
            blocks: payload.blocks,
            includesPodcasts: false
        )
        let fallbackLoader = HomeRecommendationFallbackLoader(
            api: api,
            library: library,
            serverFeed: serverFeed,
            region: HomeMusicRegion(
                settingValue: settings.musicArea
            )
        )
        let newFallbacks = await fallbackLoader.load(
            charts: charts
        )

        guard !Task.isCancelled,
              self.payload?.blocks.map(\.id)
                == requestedBlockIDs else {
            return
        }
        fallbacks.merge(newFallbacks) { _, updated in updated }
        await persistContent()
    }

    private func persistContent() async {
        guard let payload, !feed.sections.isEmpty,
              displayedPrimaryContext == HomeRecommendedPrimaryContext(
                accountToken: settings.cookie.hashValue,
                musicArea: settings.musicArea
              ) else { return }
        await api.pageContentCache.store(
            HomeContentSnapshot(payload: payload, charts: charts, fallbacks: fallbacks,
                                dailySongs: dailySongs, refreshedAt: lastSuccessfulRefresh),
            for: HomeContentSnapshot.cacheKey(musicArea: settings.musicArea)
        )
    }

    private static func hotSongsChart(
        in charts: [Playlist]
    ) -> Playlist? {
        charts.first { $0.name.contains("热歌榜") }
            ?? charts.first { $0.id == 3_778_678 }
    }
}

private struct HomeRecommendedLoadRequest: Hashable {
    let reloadToken: Int
    let accountToken: Int
    let musicArea: String
}

private struct HomeRecommendedFallbackLoadRequest: Hashable {
    let payloadVersion: Int
    let chartIDs: [Int]
    let accountID: Int?
    let isLoggedIn: Bool
    let musicArea: String
    let favoritePlaylistIDs: [Int]
    let likedSongID: Int?
}

private struct HomeRecommendedPrimaryContext: Equatable {
    let accountToken: Int
    let musicArea: String
}

private enum HomePlaybackActionError: LocalizedError {
    case loginRequired
    case noLikedSongs
    case songRequired
    case noRecommendations

    var errorDescription: String? {
        switch self {
        case .loginRequired:
            L10n.string("ui.home.error.login_required")
        case .noLikedSongs:
            L10n.string("ui.home.error.liked_songs_required")
        case .songRequired:
            L10n.string("ui.home.error.current_song_required")
        case .noRecommendations:
            L10n.string("ui.home.error.no_playable_recommendations")
        }
    }
}
