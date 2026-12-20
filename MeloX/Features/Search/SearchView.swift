import SwiftUI

struct SearchView: View {
    let focusRequestToken: Int
    @FocusState private var focused: Bool
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads
    @Environment(AppSettings.self) private var settings
    @Environment(\.openMusicRoute) private var openRoute

    @State private var query = ""
    @State private var presented = false
    @State private var handledFocusRequest = 0
    @State private var submitted: String?
    @State private var inLibrary = false
    @State private var kind: SearchKind?
    @State private var cache = SearchResultCache()
    @State private var invitation: NeteaseListenTogetherLink?
    @State private var history: [String: [SearchItem]] = [:]
    @State private var didLoadHistory = false

    private var keywords: String { normalizedLibrarySearchQuery(query) }
    private var kinds: [SearchKind] {
        [.artists, .albums, .songs, .playlists]
    }

    var body: some View {
        Group {
            if showsSubmittedResults {
                #if CLARIA_PAD18
                VStack(spacing: 0) {
                    if link == nil { filters }
                    matches
                }
                .visibleDetailNavigationBar()
                #else
                matches
                    .adaptiveTopBar {
                        if link == nil { filters }
                    }
                    .adaptiveScrollEdge(soft: false)
                    .toolbarBackground(.automatic, for: .navigationBar)
                    .visibleDetailNavigationBar()
                #endif
            } else {
                VStack(spacing: 0) {
                    if presented || !keywords.isEmpty || submitted != nil {
                        if keywords.isEmpty {
                            recentList
                        } else if case .listenTogether(let value) = link {
                            ContentUnavailableView {
                                Label("ui.listen_together.invitation", systemImage: "person.2.wave.2")
                            } description: {
                                Text("ui.search.listen_together_link_recognized")
                            } actions: {
                                Button("ui.clipboard.view_invitation") { invitation = value }
                            }
                        } else {
                            matches
                        }
                    } else {
                        SearchDiscoveryView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .visibleDetailNavigationBar()
            }
        }
        .navigationTitle("ui.navigation.search")
        #if CLARIA_PAD18
        .navigationBarTitleDisplayMode(presented ? .inline : .large)
        .safeAreaInset(edge: .top, spacing: 0) { padSearchHeader }
        #else
        .searchable(text: Binding(get: { query }, set: { value in
            if value != query { submitted = nil }
            query = value
        }), isPresented: $presented, placement: placement, prompt: "ui.search.prompt")
        .searchFocused($focused)
        .searchScopes($inLibrary, activation: .onSearchPresentation) {
            if submitted == nil {
                Text("ui.search.music_catalog").tag(false)
                Text("ui.search.personal_library").tag(true)
            }
        }
        #endif
        .onSubmit(of: .search) { submit(keywords) }
        .onChange(of: focused) { _, editing in
            if editing {
                submitted = nil
                #if CLARIA_PAD18
                presented = true
                #endif
            }
        }
        .onAppear {
            guard !didLoadHistory else { return }
            didLoadHistory = true
            if let data = UserDefaults.standard.data(forKey: "search.recentItems") {
                history = (try? JSONDecoder().decode([String: [SearchItem]].self, from: data)) ?? [:]
            }
        }
        .task(id: focusRequestToken) {
            guard focusRequestToken > 0 else { focused = false; return }
            guard handledFocusRequest != focusRequestToken else { return }
            handledFocusRequest = focusRequestToken
            submitted = nil
            presented = true
            #if !CLARIA_PAD18
            // The system installs the search field after presenting the tab.
            await Task.yield()
            guard !Task.isCancelled, presented else { return }
            focused = true
            #endif
        }
        #if CLARIA_PAD18
        .onChange(of: inLibrary) { _, _ in
            kind = nil
        }
        .onChange(of: presented) { _, active in
            // Submitting dismisses the keyboard too. Preserve submitted results.
            if !active && submitted == nil {
                focused = false
                kind = nil
            }
        }
        .task(id: presented ? handledFocusRequest : 0) {
            guard focusRequestToken > 0, presented, handledFocusRequest == focusRequestToken else { return }
            // Focus once the tab has joined the active navigation stack.
            await Task.yield()
            guard !Task.isCancelled, presented, submitted == nil,
                  handledFocusRequest == focusRequestToken else { return }
            focused = true
        }
        #endif
        .onDisappear { focused = false }
        .onChange(of: kinds) {
            if let kind, !kinds.contains(kind) { self.kind = nil }
        }
        .sheet(item: $invitation) {
            ListenTogetherView(invitationText: $0.invitationText)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .alert("ui.error.favorite_failed", isPresented: Binding(
            get: { library.errorMessage != nil }, set: { if !$0 { library.clearError() } }
        )) {
            Button("ui.common.ok", role: .cancel) { library.clearError() }
        } message: {
            Text(library.errorMessage ?? "")
        }
    }

    private var showsSubmittedResults: Bool {
        guard submitted != nil, !keywords.isEmpty else { return false }
        if case .listenTogether = link { return false }
        return true
    }

    private var placement: SearchFieldPlacement {

        return .navigationBarDrawer(displayMode: .always)
    }

    private var link: NeteaseMusicLink? {
        inLibrary ? nil : NeteaseMusicLinkParser.parse(keywords)
    }

    #if CLARIA_PAD18
    @Environment(\.dynamicTypeSize) private var filterTypeSize

    @Environment(\.pad18DetailWidth) private var detailWidth
    @Environment(\.pad18RootWidth) private var rootWidth
    private var padSearchHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("ui.search.prompt", text: Binding(
                        get: { query },
                        set: { query = $0; submitted = nil }
                    ))
                    .submitLabel(.search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .accessibilityIdentifier("pad18-search-input")
                    if !query.isEmpty {
                        Button {
                            query = ""
                            submitted = nil
                            kind = nil
                            focused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .frame(width: 44, height: 44)
                                .foregroundStyle(.secondary)
                        }.accessibilityLabel("ui.common.clear")
                    }
                }
                .padding(.leading, 12).padding(.trailing, query.isEmpty ? 12 : 0)
                .frame(minHeight: 44)
                .background(Color(uiColor: .secondarySystemFill), in: .rect(cornerRadius: 10))
                if presented || submitted != nil {
                    Button("ui.common.cancel") {
                        focused = false
                        submitted = nil
                        kind = nil
                        query = ""
                        presented = false
                    }.fixedSize().frame(minHeight: 44).keyboardShortcut(.cancelAction)
                }
            }
            if presented && submitted == nil {
                if filterTypeSize.isAccessibilitySize {
                    padScope.pickerStyle(.menu)
                } else {
                    padScope.pickerStyle(.segmented).frame(maxWidth: 380)
                }
            }
        }
        .padding(.horizontal, Pad18Grid(width: detailWidth, root: rootWidth > 0 ? rootWidth : detailWidth).margin)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .animation(reduceMotion ? nil : .snappy, value: presented)
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var padScope: some View {
        Picker("搜索范围", selection: $inLibrary) {
            Text("ui.search.music_catalog").tag(false)
            Text("ui.search.personal_library").tag(true)
        }
        .accessibilityIdentifier("pad18-search-scope")
    }

    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            if !filterTypeSize.isAccessibilitySize {
                filterPicker
                    .pickerStyle(.segmented)
                    .frame(minWidth: 380, maxWidth: 620)
            }
            filterPicker.pickerStyle(.menu)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("pad18-result-filter")
    }

    private var filterPicker: some View {
        Picker("筛选搜索结果", selection: $kind) {
            Text("ui.search.best").tag(nil as SearchKind?)
            ForEach(kinds) { value in
                Text(value.title).tag(Optional(value))
            }
        }
    }
    #else
    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                chip(nil)
                ForEach(kinds) { chip($0) }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ value: SearchKind?) -> some View {
        Button {
            kind = value
        } label: {
            Text(value?.title ?? L10n.string("ui.search.best"))
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .foregroundStyle(kind == value ? Color.white : Color.primary)
                .background(kind == value ? Color.accentColor : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(kind == value ? .isSelected : [])
    }

    #endif

    private var matches: some View {
        let preview = submitted == nil
        let mixedKinds: [SearchKind] = [.songs, .artists, .albums] + (preview ? [] : kinds.filter { $0 == .playlists })
        let request = SearchInput(query: keywords, preview: preview, library: inLibrary,
                                  kinds: (!preview ? kind : nil).map { [$0] } ?? mixedKinds,
                                  suggestions: settings.searchSuggestionsEnabled, link: link)
        return SearchMatchesView(input: request, snapshot: inLibrary ? snapshot : nil,
                                 cache: $cache, row: itemRow)
            .id(request)
    }

    private var snapshot: SearchLibrarySnapshot {
        SearchLibrarySnapshot(songs: library.favoriteSongs,
                              downloads: AppFeatureAvailability.downloads ? downloads.downloadedSongs : [],
                              albums: library.favoriteAlbums, artists: library.favoriteArtists,
                              playlists: [library.likedPlaylist].compactMap { $0 } + library.favoritePlaylists.filter { $0.id != library.likedPlaylistID },
                              podcasts: [])
    }

    private var historyKey: String { inLibrary ? "library-\(library.profile?.id ?? 0)" : "catalog" }
    @ViewBuilder private var recentList: some View {
        let items = (history[historyKey] ?? []).filter {
            if case .podcast = $0 { return false }
            if case .song(let song) = $0 { return song.musicSource == nil }
            return true
        }
        let queue = items.compactMap(\.song)
        #if CLARIA_PAD18
        if items.isEmpty {
            if inLibrary {
                ContentUnavailableView("搜索个人资料库", systemImage: "music.note.list",
                                       description: Text("输入歌曲、艺人、专辑或播放列表名称"))
            } else {
                SearchDiscoveryView()
            }
        } else {
            VStack(spacing: 4) {
                HStack {
                    Text("ui.search.recent").font(.title3.bold())
                    Spacer()
                    Button("ui.common.clear") { saveHistory([]) }.frame(minHeight: 44)
                }
                .padding(.horizontal, 16)
                List(items) { item in itemRow(item, queue) }
                    .listStyle(.plain)
                    .scrollDismissesKeyboard(.interactively)
            }
            .frame(maxWidth: 812)
            .frame(maxWidth: .infinity)
        }
        #else
        List {
            Section {
                ForEach(items) { item in itemRow(item, queue) }
            } header: {
                HStack {
                    Text("ui.search.recent").font(.headline)
                    Spacer()
                    if !items.isEmpty {
                        Button("ui.common.clear") { saveHistory([]) }
                    }
                }
                .textCase(nil)
            }
        }
        .listStyle(.plain)
        #endif
    }

    private func saveHistory(_ items: [SearchItem]) {
        var all = history
        all[historyKey] = items
        history = all
        if let data = try? JSONEncoder().encode(all) {
            UserDefaults.standard.set(data, forKey: "search.recentItems")
        }
    }

    private func remember(_ item: SearchItem) {
        let others = (history[historyKey] ?? []).filter { $0.id != item.id }
        saveHistory([item] + others.prefix(29))
    }

    private func submit(_ text: String) {
        let text = normalizedLibrarySearchQuery(text)
        guard !text.isEmpty else { return }
        query = text
        submitted = text
        kind = nil
        focused = false
        if link == nil { remember(.keyword(text)) }
    }

    @ViewBuilder
    private func itemRow(_ item: SearchItem, _ queue: [Song]) -> some View {
        switch item {
        case .keyword(let text):
            Button { submit(text) } label: {
                Label(text, systemImage: "magnifyingglass")
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain)
        case .song(let song):
            TrackRowView(song: song, showsArtwork: true,
                         subtitleOverride: L10n.string("ui.common.song") + " · " + song.artistText) {
                remember(item)
                Task { await player.play(song, in: queue) }
            }
            .songSwipeActions(song)
        case .artist(let artist):
            mediaRow(item, route: .artist(artist.id), artwork: artist.artworkURL,
                     type: "ui.common.artist", circular: true)
        case .album(let album):
            mediaRow(item, route: .album(album), artwork: album.artworkURL,
                     type: "ui.common.album", detail: album.artistText)
        case .podcast:
            EmptyView()
        case .playlist(let playlist):
            mediaRow(item, route: .playlist(playlist), artwork: playlist.artworkURL,
                     type: "ui.common.playlist", detail: playlist.creator?.nickname)
        }
    }

    private func mediaRow(_ item: SearchItem, route: MusicRoute, artwork: URL?,
                          type: String, detail: String? = nil, circular: Bool = false) -> some View {
        Button {
            remember(item)
            openRoute(route)
        } label: {
            HStack(spacing: 12) {
                ArtworkImage(url: artwork, cornerRadius: circular ? 24 : 6,
                             placeholderSymbol: circular ? "music.microphone" : "music.note")
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).lineLimit(1)
                    Text([L10n.string(type), detail].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .musicMatchedTransitionSource(for: route)
    }
}

struct SearchInput: Hashable {
    let query: String
    let preview: Bool
    let library: Bool
    let kinds: [SearchKind]
    let suggestions: Bool
    let link: NeteaseMusicLink?
}
