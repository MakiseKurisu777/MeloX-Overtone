import SwiftUI

private enum LibraryPlaylistSort: String, CaseIterable {
    case name, added, lastPlayed, updated, type, manual

    var title: LocalizedStringKey {
        switch self {
        case .name: "ui.library.songs.sort.name"
        case .added: "ui.library.songs.sort.added"
        case .lastPlayed: "ui.library.playlists.sort.last_played"
        case .updated: "ui.library.playlists.sort.updated"
        case .type: "ui.library.playlists.sort.type"
        case .manual: "ui.playlists.sort.manual"
        }
    }
}

private enum PlaylistOwnership { case all, owned, saved }

struct LibraryPlaylistsView: View {
    let searchQuery: String

    @Environment(LibraryStore.self) private var library
    @Environment(NeteaseAPI.self) private var api
    @Environment(AppSettings.self) private var settings
    @Environment(\.openMusicRoute) private var openMusicRoute
    @AppStorage("library.playlists.grid") private var grid = false
    @AppStorage("library.playlists.sort") private var sort: LibraryPlaylistSort = .type
    @State private var filter: PlaylistOwnership = .all
    @State private var lastPlayed: [Int: Double] = [:]
    @State private var showsOrder = false
    @State private var pendingDeletion: Playlist?
    @State private var isDeletingPlaylist = false
    @State private var operationError: String?

    var body: some View {
        let playlists = displayedPlaylists
        List {
            if grid {
                #if CLARIA_PAD18
                PadLibraryRows(items: playlists) { gridCard($0) }
                #else
                ForEach(0..<((playlists.count + 1) / 2), id: \.self) { row in
                    HStack(alignment: .top, spacing: 12) {
                        gridCard(playlists[2 * row])
                        if 2 * row + 1 < playlists.count { gridCard(playlists[2 * row + 1]) }
                        else { Color.clear.frame(maxWidth: .infinity) }
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(.init(top: 4, leading: 20, bottom: 16, trailing: 20))
                }
                #endif
            } else {
                ForEach(playlists) { playlist in
                    NavigationLink(value: MusicRoute.playlist(playlist)) {
                        HStack(spacing: 12) {
                            artwork(playlist).frame(width: 64, height: 64)
                            details(playlist)
                        }
                        .overlay(alignment: .leading) {
                            if isFavorite(playlist) { LibraryFavoriteStar() }
                        }
                    }
                    .musicMatchedTransitionSource(for: .playlist(playlist))
                    .listRowInsets(.init(top: 8, leading: 20, bottom: 8, trailing: 16))
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 76 }
                    .swipeActions { actions(for: playlist).labelStyle(.iconOnly) }
                }
            }
        }
        .listStyle(.plain)
        .disabled(isDeletingPlaylist)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if library.favoritePlaylists.count > 1, normalizedLibrarySearchQuery(searchQuery).isEmpty {
                    Button("ui.playlists.order.library", systemImage: "arrow.up.arrow.down") {
                        sort = .manual
                        showsOrder = true
                    }
                }
                CreatePlaylistButton()
                Menu {
                    filterOption(.all, "ui.library.playlists.all", "music.note.list")
                    Divider()
                    filterOption(.owned, "ui.library.playlists.owned", "person")
                    filterOption(.saved, "ui.library.playlists.saved", "star")
                } label: {
                    Label("ui.library.songs.filter", systemImage: "line.3.horizontal.decrease")
                }
                .tint(.primary)
            }
            if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    LibraryLayoutPicker(grid: $grid)
                    Divider()
                    Picker("ui.library.songs.sort", selection: $sort) {
                        ForEach(LibraryPlaylistSort.allCases, id: \.self) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                } label: { Label("ui.common.more", systemImage: "ellipsis") }
                .tint(.primary)
            }
        }
        .sheet(isPresented: $showsOrder) {
            LibraryPlaylistOrderView(api: api, library: library)
        }
        .confirmationDialog("ui.playlists.delete.title", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), titleVisibility: .visible, presenting: pendingDeletion) { playlist in
            Button("ui.playlists.delete.action", role: .destructive) {
                Task {
                    isDeletingPlaylist = true
                    defer { isDeletingPlaylist = false }
                    do { try await library.deletePlaylist(playlist) }
                    catch { operationError = error.localizedDescription }
                }
            }
            Button("ui.common.cancel", role: .cancel) {}
        } message: { Text(L10n.format("ui.playlists.delete.message", $0.name)) }
        .alert("ui.library.error.title", isPresented: Binding(
            get: { operationError != nil }, set: { if !$0 { operationError = nil } }
        )) { Button("ui.common.ok", role: .cancel) {} } message: { Text(operationError ?? "") }
        .overlay {
            if playlists.isEmpty {
                if library.phase == .loading {
                    ProgressView("ui.library.loading")
                } else if !searchQuery.isEmpty {
                    ContentUnavailableView.search(text: searchQuery)
                } else {
                    ContentUnavailableView("ui.library.playlists.empty", systemImage: "music.note.list")
                }
            }
        }
        .refreshable {
            await library.refresh(force: true)
            if sort == .lastPlayed { await loadHistory() }
        }
        .task(id: sort == .lastPlayed ? library.profile?.id : nil) {
            if sort == .lastPlayed, library.isLoggedIn { await loadHistory() }
        }
    }

    private func filterOption(_ option: PlaylistOwnership, _ title: LocalizedStringKey, _ symbol: String) -> some View {
        Toggle(isOn: Binding(get: { filter == option }, set: { _ in filter = option })) {
            Label(title, systemImage: symbol)
        }
    }

    private var allPlaylists: [Playlist] {
        [library.likedPlaylist].compactMap { $0 } + library.favoritePlaylists
    }

    private var displayedPlaylists: [Playlist] {
        let query = normalizedLibrarySearchQuery(searchQuery)
        let candidates = allPlaylists.filter { playlist in
            switch filter {
            case .all: true
            case .owned: isOwned(playlist)
            case .saved: !isOwned(playlist)
            }
        }
        var items = filterLibraryPlaylists(candidates, query: query)
        if let liked = library.likedPlaylist, !items.contains(where: { $0.id == liked.id }),
           candidates.contains(where: { $0.id == liked.id }), title(liked).localizedCaseInsensitiveContains(query) {
            items.append(liked)
        }
        if sort == .manual { return items }
        return items.sorted { a, b in
            switch sort {
            case .type:
                let x = typeOrder(a), y = typeOrder(b)
                if x != y { return x < y }
            case .added, .updated, .lastPlayed:
                let x = timestamp(a), y = timestamp(b)
                if x != y { return x > y }
            case .name, .manual: break
            }
            let order = title(a).localizedStandardCompare(title(b))
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }

    private func title(_ playlist: Playlist) -> String {
        playlist.id == library.likedPlaylistID ? L10n.string("ui.library.playlists.favorite_songs") : playlist.name
    }

    private func isOwned(_ playlist: Playlist) -> Bool {
        playlist.id == library.likedPlaylistID || library.canDelete(playlist)
    }

    private func isFavorite(_ playlist: Playlist) -> Bool {
        playlist.id == library.likedPlaylistID || playlist.subscribed || library.canUnsubscribe(playlist)
    }

    private func typeOrder(_ playlist: Playlist) -> Int {
        if playlist.id == library.likedPlaylistID { return 0 }
        return isFavorite(playlist) ? 2 : 1
    }

    private func timestamp(_ playlist: Playlist) -> Double {
        switch sort {
        case .added: return max(playlist.subscribedTime ?? 0, playlist.createTime ?? 0)
        case .updated: return max(playlist.trackUpdateTime ?? 0, playlist.updateTime ?? 0)
        case .lastPlayed: return max(lastPlayed[playlist.id] ?? 0, (library.playlistPlayDates[playlist.id]?.timeIntervalSince1970 ?? 0) * 1000)
        default: return 0
        }
    }

    private func artwork(_ playlist: Playlist) -> some View {
        let fallback = playlist.id == library.likedPlaylistID ? library.favoriteSongs.first?.album?.artworkURL : nil
        #if CLARIA_PAD18
        return ArtworkImage(url: playlist.artworkURL ?? fallback, cornerRadius: grid ? 12 : 6)
        #else
        return ArtworkImage(url: playlist.artworkURL ?? fallback, cornerRadius: 6)
        #endif
    }

    private func details(_ playlist: Playlist) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title(playlist)).font(grid ? .subheadline : .body)
            if playlist.id != library.likedPlaylistID, playlist.creator?.userID != library.profile?.id,
               let name = playlist.creator?.nickname, !name.isEmpty {
                Text(name).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }

    private func gridCard(_ playlist: Playlist) -> some View {
        Button { openMusicRoute(.playlist(playlist)) } label: {
            VStack(alignment: .leading, spacing: 6) {
                artwork(playlist)
                HStack(spacing: 4) {
                    if isFavorite(playlist) { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow) }
                    details(playlist)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .musicMatchedTransitionSource(for: .playlist(playlist))
        .contextMenu { actions(for: playlist) }
    }

    @ViewBuilder private func actions(for playlist: Playlist) -> some View {
        if library.canDelete(playlist) {
            Button("ui.playlists.delete.action", systemImage: "trash", role: .destructive) { pendingDeletion = playlist }
        } else if library.canUnsubscribe(playlist) {
            Button("ui.common.unfavorite", systemImage: "star.slash", role: .destructive) { library.toggle(playlist: playlist) }
        }
    }

    private func loadHistory() async {
        guard settings.isContentFeatureEnabled(.listeningHistory) else {
            lastPlayed = [:]
            return
        }
        do {
            let dates = try await api.recentPlaylistPlayTimes()
            try Task.checkCancellation()
            lastPlayed = dates
        } catch {
            if !Task.isCancelled { operationError = error.localizedDescription }
        }
    }
}

#if CLARIA_PAD18
// Keep the existing List row lifecycle, index and actions while adapting the number of tiles.
struct PadLibraryRows<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    @ViewBuilder let cell: (Item) -> Cell
    @Environment(\.pad18RootWidth) private var rootWidth
    @Environment(\.pad18DetailWidth) private var detailWidth
    @ScaledMetric(relativeTo: .headline) private var minimum: CGFloat = 158
    var body: some View {
        let layout = Pad18Grid(width: detailWidth, root: rootWidth > 0 ? rootWidth : detailWidth)
        let columns = layout.fitting(minimum)
        ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
            HStack(alignment: .top, spacing: layout.gap) {
                ForEach(items[start..<min(start + columns, items.count)]) { item in cell(item) }
                ForEach(0..<max(0, start + columns - items.count), id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity).accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
            .listRowSeparator(.hidden)
            .listRowInsets(.init(top: 6, leading: layout.margin, bottom: 14, trailing: layout.margin))
        }
    }
}
#endif
