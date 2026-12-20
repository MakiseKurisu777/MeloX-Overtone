import SwiftUI

struct LibraryArtistsView: View {
    let searchQuery: String
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads
    @Environment(\.locale) private var locale
    @State private var filter: LibrarySongFilter = .all

    #if CLARIA_PAD18
    @Environment(\.pad18DetailWidth) private var width
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedArtistID: Int?
    private var showsDetail: Bool { width >= 834 && !typeSize.isAccessibilitySize }
    #else
    private var showsDetail: Bool { false }
    #endif

    var body: some View {
        let request = ArtistIndexRequest(
            followed: library.favoriteArtists, albums: library.favoriteAlbums, songs: library.favoriteSongs,
            downloads: AppFeatureAvailability.downloads ? downloads.downloadedSongs : [], filter: filter,
            query: normalizedLibrarySearchQuery(searchQuery), locale: locale
        )
        let cached = library.artistIndex.value(for: request)
        let sections = cached ?? []
        #if CLARIA_PAD18
        let selected = selectedArtistID.flatMap { id in
            sections.lazy.compactMap { $0.artists.first { $0.id == id } }.first
        } ?? sections.first?.artists.first
        #endif
        HStack(spacing: 0) {
        List {
            ForEach(sections) { section in
                Section {
                    ForEach(section.artists) { artist in
                        let label = Group {
                            HStack(spacing: 12) {
                                ArtworkImage(url: artist.artworkURL, cornerRadius: 24, placeholderSymbol: "music.microphone")
                                    .frame(width: 48, height: 48)
                                Text(artist.name).lineLimit(1)
                            }
                            .overlay(alignment: .leading) {
                                if section.followedIDs.contains(artist.id) {
                                    LibraryFavoriteStar()
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                        Group {
                            #if CLARIA_PAD18
                            if showsDetail {
                                Button { selectedArtistID = artist.id } label: { label }
                                    .buttonStyle(Pad18PressStyle())
                                    .accessibilityAddTraits(selected?.id == artist.id ? .isSelected : [])
                                    .listRowBackground(selected?.id == artist.id ? Color.accentColor.opacity(0.12) : Color.clear)
                            } else {
                                NavigationLink(value: MusicRoute.artist(artist.id)) { label }
                                    .musicMatchedTransitionSource(for: .artist(artist.id))
                            }
                            #else
                            NavigationLink(value: MusicRoute.artist(artist.id)) { label }
                                .musicMatchedTransitionSource(for: .artist(artist.id))
                            #endif
                        }
                        .listRowInsets(.init(top: 4, leading: 20, bottom: 4, trailing: 16))
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 60 }
                    }
                } header: {
                    Text(section.title).font(.headline).foregroundStyle(.primary)
                }
                .adaptiveIndexLabel(section.title)
            }
        }
        .listStyle(.plain)
        .adaptiveListIndex(sections.map(\.title))
        .refreshable { await library.refresh(force: true) }
        .frame(width: showsDetail && selected != nil ? min(340, width * 0.32) : nil)
        if showsDetail && selected != nil {
            Divider()
            if let selected {
                ArtistDetailView(id: selected.id)
                    .id(selected.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                LibraryFilterMenu(selection: $filter, allTitle: "ui.library.artists.all", allSymbol: "music.microphone")
            }
        }
        .task(id: request) {
            await library.artistIndex.load(request, isBrowsing: filter == .all && request.query.isEmpty) {
                try await request.build()
            }
        }
        .overlay {
            if sections.isEmpty {
                if cached == nil || library.phase == .loading {
                    ProgressView("ui.library.loading")
                } else if !request.query.isEmpty {
                    ContentUnavailableView.search(text: request.query)
                } else {
                    ContentUnavailableView("ui.library.artists.empty", systemImage: "music.microphone")
                }
            }
        }
    }
}

nonisolated struct ArtistSection: Identifiable {
    var id: String { title }
    let title: String
    let artists: [Artist]
    let followedIDs: Set<Int>
}

nonisolated struct ArtistIndexRequest: Equatable {
    let followed: [Artist]
    let albums: [Album]
    let songs: [Song]
    let downloads: [Song]
    let filter: LibrarySongFilter
    let query: String
    let locale: Locale

    @concurrent func build() async throws -> [ArtistSection] {
        let favoriteIDs = Set(followed.map(\.id))
        let downloadedArtists = downloads.filter { !$0.isPodcastProgram }.flatMap(\.artists)
        let downloadedIDs = Set(downloadedArtists.map(\.id))
        var byID: [Int: Artist] = [:]
        let candidates: [Artist]
        switch filter {
        case .all: candidates = followed + albums.flatMap(\.artists) + songs.flatMap(\.artists) + downloadedArtists
        case .favorites: candidates = followed
        case .downloaded: candidates = followed.filter { downloadedIDs.contains($0.id) } + downloadedArtists
        }
        for artist in candidates where artist.id > 0 {
            try Task.checkCancellation()
            if byID[artist.id] == nil || (byID[artist.id]?.artworkURL == nil && artist.artworkURL != nil) {
                byID[artist.id] = artist
            }
        }
        var groups: [String: [(artist: Artist, key: String)]] = [:]
        for artist in byID.values {
            try Task.checkCancellation()
            guard query.isEmpty || ([artist.name] + artist.aliases).contains(where: { $0.localizedCaseInsensitiveContains(query) }) else { continue }
            let key = LibrarySongIndex.collationKey(artist.name, locale: locale)
            let letter = key.first.map { ("A"..."Z").contains($0) ? String($0) : "#" } ?? "#"
            groups[letter, default: []].append((artist, key))
        }
        var titles = groups.keys.filter { $0 != "#" }.sorted()
        if groups["#"] != nil { titles.append("#") }
        return titles.map { title in
            let artists = groups[title, default: []].sorted {
                let order = $0.key.compare($1.key, options: .numeric, locale: locale)
                return order == .orderedSame ? $0.artist.id < $1.artist.id : order == .orderedAscending
            }.map(\.artist)
            return ArtistSection(title: title, artists: artists, followedIDs: favoriteIDs)
        }
    }
}
