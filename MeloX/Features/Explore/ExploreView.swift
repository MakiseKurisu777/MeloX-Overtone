import SwiftUI
import UIKit

struct ExploreView: View {
    @Environment(NeteaseAPI.self) private var api
    @Environment(AppSettings.self) private var settings

    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @State private var songs: [Song] = []
    @State private var loadingSongs = false
    @State private var moreSongsAvailable = true
    @State private var account: Int?
    @State private var songRequest = UUID()
    @State private var songMessage: String?

    var showsNavigationTitle = true

    @State private var category = "推荐歌单"
    @State private var playlists: [Playlist] = []
    @State private var playlistsByCategory: [String: [Playlist]] = [:]
    @State private var phase: LoadingPhase = .loading
    @State private var reloadToken = 0
    @State private var loadedCategory: String?
    #if CLARIA_PAD18
    @Environment(\.pad18DetailSize) private var viewportSize
    #else
    @State private var viewportSize = CGSize(width: 390, height: 700)
    #endif

    private let categories = [
        "推荐歌单", "排行榜", "精品歌单", "全部", "华语", "欧美", "流行",
        "摇滚", "民谣", "电子", "轻音乐", "影视原声", "ACG",
    ]
    #if CLARIA_PAD18
    @Environment(\.pad18RootWidth) private var rootWidth
    @ScaledMetric(relativeTo: .body) private var minimumSongWidth: CGFloat = 292
    @ScaledMetric(relativeTo: .headline) private var minimumTileWidth: CGFloat = 154
    private var columns: [GridItem] {
        let metrics = featuredMetrics
        return Array(repeating: GridItem(.flexible(minimum: 1), spacing: metrics.spacing, alignment: .top),
                     count: metrics.columns(minimumWidth: minimumTileWidth))
    }
    #else
    private let columns = [
        GridItem(.adaptive(minimum: 148, maximum: 220), spacing: 16, alignment: .top),
    ]

    #endif

    private var featuredMetrics: ExploreFeaturedMetrics {
        #if CLARIA_PAD18
        ExploreFeaturedMetrics(viewport: viewportSize, isTablet: true, rootWidth: rootWidth)
        #else
        ExploreFeaturedMetrics(viewport: viewportSize, isTablet: UIDevice.current.userInterfaceIdiom == .pad)
        #endif
    }

    private var featuredPlaylists: [Playlist] {
        Array(playlists.prefix(featuredMetrics.featuredCount))
    }

    @ViewBuilder
    var body: some View {
        if showsNavigationTitle {
            content
                .navigationTitle("ui.navigation.discover")
        } else {
            content
        }
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: category == "推荐歌单" ? 14 : 26) {
                ExploreCategoryPicker(
                    categories: categories,
                    selection: category,
                    horizontalInset: featuredMetrics.horizontalPadding,
                    select: selectCategory
                )
                categoryContent
            }
            #if CLARIA_PAD18
            .padding(.top, 8)
            .accessibilityIdentifier("pad18-radio-content")
            #endif
            .padding(.bottom, 28)
        }
        #if !CLARIA_PAD18
        .onGeometryChange(for: CGSize.self) { $0.size } action: { viewportSize = $0 }
        #endif
        .refreshable {
            await load(category: category, force: true)
        }
        .task(id: ExploreLoadRequest(category: category, token: reloadToken, account: settings.cookie.hashValue, area: settings.musicArea)) {
            await load(category: category)
        }
    }

    @ViewBuilder
    private var categoryContent: some View {
        if category == "推荐歌单" {
            songRecommendations
        } else if playlists.isEmpty {
            Group {
                switch phase {
                case .loading:
                    ProgressView("ui.explore.loading")
                case .failed(let message):
                    ConnectionUnavailableView(message: message) {
                        reloadToken += 1
                    }
                case .loaded:
                    ContentUnavailableView("ui.playlists.empty", systemImage: "music.note.list")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 320)
            .padding(.horizontal, featuredMetrics.horizontalPadding)
        } else {
            featuredShelf

            if playlists.count > featuredPlaylists.count {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text(collectionTitle)
                        .font(.title2.bold())

                    Spacer()

                    Text(L10n.format("ui.common.playlist_count", playlists.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                    ForEach(playlists.dropFirst(featuredMetrics.featuredCount)) { playlist in
                        NavigationLink(value: MusicRoute.playlist(playlist)) {
                            ExplorePlaylistCardView(
                                playlist: playlist,
                                showsPlayCount: settings.showPlayCount
                            )
                        }
                        .buttonStyle(.plain)
                        .musicMatchedTransitionSource(for: MusicRoute.playlist(playlist))
                        .accessibilityIdentifier("explore-grid-\(playlist.id)")
                    }
                }
            }
            .padding(.horizontal, featuredMetrics.horizontalPadding)

            }
            if phase == .loading {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var featuredShelf: some View {
        VStack(alignment: .leading, spacing: 14) {
            if featuredMetrics.usesPortraitCards {
                Text(category == "推荐歌单" ? L10n.string("ui.explore.featured.title") : featuredBadge)
                    .font(.title2.weight(.bold))
                    .padding(.horizontal, featuredMetrics.horizontalPadding)
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: featuredMetrics.spacing) {
                    ForEach(featuredPlaylists) { playlist in
                        ExploreFeaturedPlaylistView(
                            playlist: playlist,
                            badge: featuredBadge,
                            showsPlayCount: settings.showPlayCount,
                            aspectRatio: featuredMetrics.aspectRatio,
                            usesPortraitCard: featuredMetrics.usesPortraitCards
                        )
                        .frame(width: featuredMetrics.cardWidth, height: featuredMetrics.cardHeight)
                    }
                }
            }
            .contentMargins(.horizontal, featuredMetrics.horizontalPadding, for: .scrollContent)
            .scrollIndicators(.hidden)
        }
    }

    private var featuredBadge: String {
        switch category {
        case "推荐歌单": L10n.string("ui.explore.badge.today")
        case "排行榜": L10n.string("ui.explore.badge.popular_toplists")
        case "精品歌单": L10n.string("ui.explore.badge.editors_choice")
        default: localizedPlaylistCategory(category)
        }
    }

    private var collectionTitle: String {
        switch category {
        case "推荐歌单": L10n.string("ui.explore.more_recommendations")
        case "排行榜": L10n.string("ui.toplists.all")
        case "精品歌单": L10n.string("ui.explore.more_featured")
        case "全部": L10n.string("ui.explore.popular_playlists")
        default: L10n.format("ui.explore.category_playlists", localizedPlaylistCategory(category))
        }
    }

    @ViewBuilder
    private var songRecommendations: some View {
        #if CLARIA_PAD18
        let grid = featuredMetrics.layout
        let count = grid.songColumns(songs.count, minimum: minimumSongWidth)
        ViewThatFits(in: .horizontal) {
            HStack {
                Text("为你推荐").font(.title2.bold()).fixedSize()
                Spacer(minLength: 12)
                padRadioActions.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("为你推荐").font(.title2.bold())
                ViewThatFits(in: .horizontal) {
                    padRadioActions.fixedSize()
                    VStack(alignment: .leading) { padRadioButtons }
                }
            }
        }
        .padding(.horizontal, grid.margin)
        if !songs.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: grid.gap), count: count),
                      alignment: .leading, spacing: 14) {
                ForEach(songs) { song in
                    TrackRowView(song: song, showsArtwork: true) {
                        Task { await player.play(song, in: songs) }
                    }
                }
            }
            .padding(.horizontal, grid.margin)
        }
        #else
        HStack {
            Text("为你推荐").font(.title2.bold())
            Spacer()
            refreshRecommendationsButton
        }
        .padding(.horizontal)
        if !songs.isEmpty {
            Button {
                Task { await player.playAll(songs) }
            } label: {
                Label("播放全部", systemImage: "play.fill")
            }
            .buttonStyle(.bordered).padding(.horizontal)
            ForEach(songs) { song in
                TrackRowView(song: song, showsArtwork: true) {
                    Task { await player.play(song, in: songs) }
                }
                .padding(.horizontal)
            }
        }
        #endif
        if loadingSongs {
            ProgressView().frame(maxWidth: .infinity)
        } else if let songMessage {
            VStack(spacing: 12) {
                Text(songMessage).font(.subheadline).foregroundStyle(.secondary)
                Button("重试") { Task { await fetchSongs(append: !songs.isEmpty) } }
            }
            .frame(maxWidth: .infinity)
        } else if moreSongsAvailable, let last = songs.last {
            ProgressView().frame(maxWidth: .infinity)
                .onAppear { Task { await fetchSongs(append: true) } }
                .id(last.id)
        } else if !songs.isEmpty {
            Text("暂时没有更多推荐").font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }

    #if CLARIA_PAD18
    private var padRadioActions: some View { HStack(spacing: 14) { padRadioButtons } }

    @ViewBuilder private var padRadioButtons: some View {
        if !songs.isEmpty {
            Button { Task { await player.playAll(songs) } } label: {
                Label("播放全部", systemImage: "play.fill")
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.roundedRectangle(radius: 10))
            .frame(minHeight: 44)
        }
        refreshRecommendationsButton.frame(minHeight: 44)
    }
    #endif

    private var refreshRecommendationsButton: some View {
        Button {
            Task { await fetchSongs(append: false) }
        } label: {
            Label("换一批", systemImage: "arrow.clockwise")
        }
        .disabled(loadingSongs)
    }

    private func fetchSongs(append: Bool) async {
        let token = UUID()
        let current = settings.cookie.hashValue
        if account != current { songs = []; account = current }
        songRequest = token
        loadingSongs = true
        songMessage = nil
        defer { if songRequest == token { loadingSongs = false } }
        var seen = Set(songs.map(\.id))
        var batch: [Song] = []
        do {
            if library.isLoggedIn {
                batch = (try? await api.personalFM(mode: .explore, limit: 30)) ?? []
                try Task.checkCancellation()
            }
            if !batch.contains(where: { !seen.contains($0.id) }) {
                batch = try await api.personalizedNewSongs(
                    region: HomeMusicRegion(settingValue: settings.musicArea), limit: 50)
            }
            try Task.checkCancellation()
            guard token == songRequest, current == settings.cookie.hashValue else { return }
            let unique = batch.filter { !$0.isPodcastProgram && seen.insert($0.id).inserted }
            let fresh = unique.filter { !library.homeRecommendationIDs.contains($0.id) }
            let next = fresh.isEmpty ? unique : fresh
            if next.isEmpty {
                moreSongsAvailable = false
                if songs.isEmpty { songMessage = "暂时没有推荐歌曲" }
            } else {
                songs = append ? songs + next : next
                moreSongsAvailable = true
            }
        } catch {
            guard !Task.isCancelled, token == songRequest else { return }
            songMessage = error.localizedDescription
        }
    }

    private func selectCategory(_ newCategory: String) {
        guard category != newCategory else { return }
        category = newCategory

        if let cached = playlistsByCategory[newCategory] {
            playlists = cached
            loadedCategory = newCategory
            phase = .loaded
        } else {
            playlists = []
            loadedCategory = nil
            phase = .loading
        }
    }

    private func load(category requestedCategory: String, force: Bool = false) async {
        #if CLARIA_PAD18 && DEBUG && targetEnvironment(simulator)
        if MeloXDesignPreview.isEnabled, requestedCategory == "推荐歌单" {
            songs = MeloXDesignPreview.songs
            moreSongsAvailable = false
            return
        }
        #endif
        if requestedCategory == "推荐歌单" {
            if force || account != settings.cookie.hashValue || songs.isEmpty {
                await fetchSongs(append: false)
            }
            return
        }
        #if DEBUG && targetEnvironment(simulator)
        if MeloXDesignPreview.isEnabled {
            playlists = MeloXDesignPreview.explorePlaylists
            loadedCategory = requestedCategory
            phase = .loaded
            return
        }
        #endif
        if !force, loadedCategory == requestedCategory {
            return
        }
        if !force, let cached = playlistsByCategory[requestedCategory] {
            playlists = cached
            loadedCategory = requestedCategory
            phase = .loaded
            return
        }

        phase = .loading
        do {
            let loadedPlaylists = try await api.playlists(category: requestedCategory, limit: 50)
            try Task.checkCancellation()
            playlistsByCategory[requestedCategory] = loadedPlaylists
            guard category == requestedCategory else { return }
            playlists = loadedPlaylists
            loadedCategory = requestedCategory
            phase = .loaded
        } catch is CancellationError {
            return
        } catch {
            guard category == requestedCategory else { return }
            phase = .failed(error.localizedDescription)
        }
    }
}

private struct ExploreLoadRequest: Hashable {
    let category: String
    let token: Int
    let account: Int
    let area: String
}
