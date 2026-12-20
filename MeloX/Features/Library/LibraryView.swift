import SwiftUI

struct LibraryView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppSettings.self) private var settings

    @AppStorage("library.order.v1") private var order = ""
    @AppStorage("library.hidden.v1") private var hidden = ""
    @AppStorage("library.recent.visible") private var showRecent = true
    @State private var editing = false
    @State private var needsLogin = false
    @State private var unavailable = false

    private var items: [String] {
        let defaults = ["liked"] + LibraryPage.availableCases.map(\.rawValue)
        let saved = order.split(separator: ",").map(String.init).filter { defaults.contains($0) }
        return saved + defaults.filter { !saved.contains($0) }
    }

    private var excluded: Set<String> { Set(hidden.split(separator: ",").map(String.init)) }

    private func label(_ id: String) -> some View {
        let page = LibraryPage(rawValue: id)
        return HStack(spacing: 16) {
            Image(systemName: page?.systemImage ?? "heart.fill")
                .font(.title2).frame(width: 32)
                .foregroundStyle(page == nil ? Color.red : Color.primary)
            Text(page?.title ?? "我喜欢的音乐").font(.title3)
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
        }
        .frame(minHeight: 52)
        .contentShape(.rect)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if library.isLoggedIn {
                    NavigationLink(value: AccountRoute.home) {
                        accountHeader.contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library-account-profile")
                } else {
                    accountHeader
                }

                let hiddenIDs = excluded
                let visibleItems = items.filter { !hiddenIDs.contains($0) }
                VStack(spacing: 0) {
                    ForEach(visibleItems, id: \.self) { id in
                        Group {
                            if let page = LibraryPage(rawValue: id) {
                                NavigationLink(value: page) { label(id) }
                            } else if let liked = library.likedPlaylist {
                                NavigationLink {
                                    PlaylistDetailView(playlist: PlaylistRouteContext(liked))
                                        .visibleDetailNavigationBar()
                                } label: { label(id) }
                            } else {
                                Button {
                                    if library.isLoggedIn { unavailable = true } else { needsLogin = true }
                                } label: { label(id) }
                            }
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, 48)
                    }
                    if visibleItems.isEmpty {
                        Button("选择要显示的项目") { editing = true }
                    }
                }

                if showRecent, settings.isContentFeatureEnabled(.listeningHistory), !library.recentCollections.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("ui.library.recently_listening")
                            .font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 14)], alignment: .leading, spacing: 16) {
                            ForEach(library.recentCollections.prefix(12)) { entry in
                                switch entry.collection {
                                case .album(let album):
                                    NavigationLink(value: MusicRoute.album(album)) {
                                        coverCard(.album(album), album.name, artist: album.artistText, url: album.artworkURL)
                                    }
                                case .playlist(let playlist):
                                    NavigationLink(value: MusicRoute.playlist(playlist)) {
                                        coverCard(.playlist(playlist), playlist.id == library.likedPlaylistID ? L10n.string("ui.library.playlists.favorite_songs") : playlist.name,
                                                  artist: playlist.creator?.nickname ?? L10n.string("ui.common.playlist"),
                                                  url: playlist.artworkURL)
                                    }
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 20)
        }
        .navigationTitle("ui.navigation.library")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("编辑") { editing = true } }
            ToolbarItem(placement: .topBarTrailing) { CreatePlaylistButton() }
        }
        .sheet(isPresented: $editing) {
            NavigationStack {
                LibraryLayoutSettingsView()
                    .toolbar { Button("完成") { editing = false } }
            }
        }
        .sheet(isPresented: $needsLogin) { NavigationStack { NeteaseLoginView() } }
        .alert("暂时无法读取喜欢的歌单，请稍后重试", isPresented: $unavailable) { Button("好") {} }
        .navigationDestination(for: LibraryPage.self) { page in
            LibraryCategoryView(section: page)
                .visibleDetailNavigationBar()
        }
        .refreshable { await library.refresh(force: true) }
    }

    private var accountHeader: some View {
        HStack(alignment: .center, spacing: 16) {
            ArtworkImage(
                url: library.profile?.artworkURL,
                cornerRadius: 1_000,
                placeholderSymbol: "person.fill",
                rowSize: 96
            )
            .frame(width: 96, height: 96)
            .clipShape(.circle)

            VStack(alignment: .leading, spacing: 4) {
                Text("ui.library.netease_music")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if let profile = library.profile {
                    Text(profile.nickname)
                        .font(.system(size: 22, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .truncationMode(.tail)

                    if let detail = library.accountDetail {
                        Text(
                            L10n.format(
                                "ui.account.level_listen_count",
                                detail.level,
                                detail.listenSongs
                            )
                        )
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    }
                } else if library.isLoggedIn {
                    Text("ui.library.loading")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Button("ui.account.login_netease") { needsLogin = true }
                        .font(.system(size: 20, weight: .bold))
                        .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 96)
    }

    private func coverCard(_ route: MusicRoute, _ title: String, artist: String, url: URL?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ArtworkImage(url: url, cornerRadius: 6)
                .musicMatchedTransitionSource(for: route)
            Text(title)
                .font(.subheadline.weight(.medium))
            Text(artist)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
    }
}

struct LibraryCategoryView: View {
    let section: LibraryPage
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(LyricsStore.self) private var lyrics
    @Environment(DownloadStore.self) private var downloads
    @State private var showsLogin = false
    @State private var searchQuery = ""

    var body: some View {
        Group {
            if section == .localMusic {
                LocalMusicView(player: player, lyrics: lyrics, query: searchQuery)
            } else if section == .downloads {
                LibraryDownloadsView(searchQuery: searchQuery)
            } else if [.songs, .albums, .artists].contains(section), library.hasMoreFavoriteSongs, library.phase == .loading {
                ProgressView("ui.library.loading")
            } else if hasLocalMusic {
                if section == .artists {
                    LibraryArtistsView(searchQuery: searchQuery)
                } else if section == .albums {
                    LibraryAlbumsView(searchQuery: searchQuery)
                } else {
                    LibrarySongsView(searchQuery: searchQuery)
                }
            } else if !library.isLoggedIn {
                loginUnavailableView
            } else if section == .cloud {
                CloudMusicView(searchQuery: searchQuery)
            } else {
                libraryContent
            }
        }
        .navigationTitle(section.title)
        .navigationBarTitleDisplayMode(section == .albums ? .inline : .large)
        .librarySearchable(text: $searchQuery, prompt: searchPrompt,
                           isEnabled: section == .localMusic || section == .downloads || library.isLoggedIn || hasLocalMusic)
        .sheet(isPresented: $showsLogin) {
            NavigationStack { NeteaseLoginView() }
        }
        .alert("ui.library.error.title", isPresented: Binding(
            get: { library.errorMessage != nil },
            set: { if !$0 { library.clearError() } }
        )) {
            Button("ui.common.ok", role: .cancel) { library.clearError() }
        } message: {
            Text(library.errorMessage ?? L10n.string("ui.common.unknown_error"))
        }
    }

    private var hasLocalMusic: Bool {
        [LibraryPage.songs, .albums, .artists].contains(section) && AppFeatureAvailability.downloads && !downloads.downloads.isEmpty
    }

    private var loginUnavailableView: some View {
        ContentUnavailableView {
            Label("ui.account.login_required", systemImage: "person.crop.circle.badge.exclamationmark")
        } description: {
            Text(
                AppFeatureAvailability.downloads
                    ? L10n.string("ui.library.login_message.downloads")
                    : L10n.string("ui.library.login_message")
            )
        } actions: {
            Button("ui.account.login_netease") {
                showsLogin = true
            }
            .buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder
    private var libraryContent: some View {
        switch library.phase {
        case .loading where library.profile == nil:
            ProgressView("ui.library.loading")
        case .failed(let message) where library.profile == nil:
            ConnectionUnavailableView(message: message) {
                Task { await library.refresh(force: true) }
            }
        default:
            switch section {
            case .songs:
                LibrarySongsView(searchQuery: searchQuery)
            case .playlists:
                LibraryPlaylistsView(searchQuery: searchQuery)
            case .artists:
                LibraryArtistsView(searchQuery: searchQuery)
            case .albums:
                LibraryAlbumsView(searchQuery: searchQuery)
            case .localMusic:
                LocalMusicView(player: player, lyrics: lyrics, query: searchQuery)
            case .downloads:
                LibraryDownloadsView(searchQuery: searchQuery)
            case .cloud:
                CloudMusicView(searchQuery: searchQuery)
            }
        }
    }

    private var searchPrompt: String {
        switch section {
        case .songs:
            L10n.string("ui.library.search.favorite_songs")
        case .playlists:
            L10n.string("ui.library.search.favorite_playlists")
        case .artists:
            L10n.string("ui.library.artists.search")
        case .albums:
            L10n.string("ui.library.albums.search")
        case .localMusic:
            L10n.string("ui.library.search.songs")
        case .downloads:
            AppFeatureAvailability.downloads
                ? L10n.string("ui.library.search.downloads")
                : L10n.string("ui.library.search.songs")
        case .cloud:
            L10n.string("ui.library.search.cloud")
        }
    }
}

private extension View {
    @ViewBuilder
    func librarySearchable(
        text: Binding<String>,
        prompt: String,
        isEnabled: Bool
    ) -> some View {
        if isEnabled {
            searchable(
                text: text,
                placement: .navigationBarDrawer(displayMode: .automatic),
                prompt: Text(prompt)
            )
        } else {
            self
        }
    }
}

struct LibraryLayoutSettingsView: View {
    @AppStorage("library.order.v1") private var order = ""
    @AppStorage("library.hidden.v1") private var hidden = ""
    @AppStorage("library.recent.visible") private var showRecent = true

    private var items: [String] {
        #if CLARIA_PAD18
        let defaults = Pad18SidebarItem.libraryItems.map(\.rawValue)
        #else
        let defaults = ["liked"] + LibraryPage.availableCases.map(\.rawValue)
        #endif
        let saved = order.split(separator: ",").map(String.init).filter { defaults.contains($0) }
        return saved + defaults.filter { !saved.contains($0) }
    }

    private var excluded: Set<String> { Set(hidden.split(separator: ",").map(String.init)) }

    var body: some View {
        List {
            Section("显示与排序") {
                ForEach(items, id: \.self) { id in
                    Toggle(isOn: Binding(get: { !excluded.contains(id) }, set: { enabled in
                        var next = excluded
                        if enabled { next.remove(id) } else { next.insert(id) }
                        hidden = next.sorted().joined(separator: ",")
                    })) {
                        #if CLARIA_PAD18
                        Text(Pad18SidebarItem(rawValue: id)?.title ?? id)
                        #else
                        Text(LibraryPage(rawValue: id)?.title ?? "我喜欢的音乐")
                        #endif
                    }
                }
                .onMove { from, to in
                    var next = items
                    next.move(fromOffsets: from, toOffset: to)
                    order = next.joined(separator: ",")
                }
            }
            Toggle("最近在听", isOn: $showRecent)
            Button("恢复默认布局") {
                order = ""
                hidden = ""
                showRecent = true
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("编辑音乐库")
        .navigationBarTitleDisplayMode(.inline)
    }
}
