import SwiftUI
import UIKit
import WidgetKit

private struct LyricsLoadRequest: Equatable {
    let songID: Int?
    let preference: LyricSourcePreference
    let customSource: CustomLyricsSource?
}

private enum ContentSheet: String, Identifiable {
    case settings
    case login
    case songRecognition
    case downloads

    var id: String { rawValue }
}

private struct HeartModeLaunchReadiness: Equatable {
    let hasRestoredPlayback: Bool
    let isLoggedIn: Bool
    let canStartHeartMode: Bool
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(PlayerStore.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads
    @Environment(LyricsStore.self) private var lyrics
    @Environment(FloatingLyricsController.self) private var floatingLyrics

    @State private var searchFocusRequestToken = 0
    @State private var selectedTab: AppTab
    @State private var navigationPaths = Dictionary(
        uniqueKeysWithValues: AppTab.allCases.map {
            ($0, NavigationPath())
        }
    )
    @State private var presentedSheet: ContentSheet?
    @State private var pendingActivityPlayback = false
    @State private var pendingPlayerPage: NowPlayingPage?
    @State private var playerPresentation: PlayerPresentation?
    @AppStorage("claria.widgetSharing") private var widgetSharing = true
    @State private var neteaseSharePresentation: NeteaseSharePresentation?
    @State private var nowPlayingSharePresentation: NeteaseSharePresentation?
    @State private var pendingMusicRoute: MusicRoute?
    @State private var isTabViewBottomAccessorySuppressed = false
    @State private var hasRestoredPlayback = false
    @State private var hasHandledHeartModeLaunch = false
    @State private var heartModeLaunchErrorMessage: String?
    @Namespace private var musicNavigationNamespace
    #if CLARIA_PAD18
    @State private var pad18SidebarSelection: Pad18SidebarSelection = .item(.home)
    @State private var pad18SidebarVisible = false
    @State private var pad18SidebarEditing = false
    @State private var padRootWidth: CGFloat = 0
    @AppStorage("library.order.v1") private var padOrder = ""
    @AppStorage("library.hidden.v1") private var padHidden = ""
    private var padLibraryItems: [Pad18SidebarItem] {
        let order = padOrder.split(separator: ",").compactMap { Pad18SidebarItem(rawValue: String($0)) }
        let hidden = Set(padHidden.split(separator: ",").map(String.init))
        let defaults = Pad18SidebarItem.libraryItems
        var seen = Set<Pad18SidebarItem>()
        return (order + defaults).filter {
            defaults.contains($0) && !hidden.contains($0.rawValue) && seen.insert($0).inserted
        }
    }
    @State private var pad18CreatePlaylist = false
    @State private var pad18Paths: [Pad18SidebarSelection: NavigationPath] = [:]
    @AppStorage("claria.pad18.tabCustomization") private var pad18Customization = TabViewCustomization()

    private var pad18SidebarPlaylistEntries: [Pad18SidebarPlaylistEntry] {
        guard pad18SidebarVisible, library.isLoggedIn else { return [] }
        var entries: [Pad18SidebarPlaylistEntry] = []
        var seen = Set<Int>()
        if let liked = library.likedPlaylist {
            entries.append(Pad18SidebarPlaylistEntry(playlist: liked, isLiked: true))
            seen.insert(liked.id)
        }
        for playlist in library.favoritePlaylists
        where !seen.contains(playlist.id) && playlist.id != library.likedPlaylistID {
            entries.append(Pad18SidebarPlaylistEntry(playlist: playlist, isLiked: false))
            seen.insert(playlist.id)
        }
        return entries
    }

    private var pad18EffectiveSidebarSelection: Pad18SidebarSelection {
        if case .playlist(let id) = pad18SidebarSelection,
           !pad18SidebarPlaylistEntries.contains(where: { $0.id == id }) {
            return .item(.playlists)
        }
        return pad18SidebarSelection
    }
    #endif


    init(initialTab: AppTab = .home) {
        _selectedTab = State(initialValue: initialTab)
        #if CLARIA_PAD18
        let initialItem: Pad18SidebarItem = switch initialTab {
        case .home: .home
        case .explore: .radio
        case .search: .search
        case .library: .recent
        }
        _pad18SidebarSelection = State(initialValue: .item(initialItem))
        #endif
        #if DEBUG && targetEnvironment(simulator)
        if MeloXDesignPreview.isEnabled,
           let pageName = ProcessInfo.processInfo.environment["MELOX_UI_PAGE"],
           let page = NowPlayingPage(rawValue: pageName) {
            _playerPresentation = State(initialValue: .nowPlaying(initialPage: page))
        }
        #endif
    }

    var body: some View {
        #if CLARIA_PAD18
        let _ = PadMonitor.count("root")
        #endif
        playerAwareTabView
            #if CLARIA_PAD18
            .onAppear { PadMonitor.shared.start() }
            .onChange(of: pad18SidebarSelection, initial: true) { _, tab in
                PadMonitor.shared.context(tab: pad18SidebarSelection.padMonitorName)
            }
            .onChange(of: player.isPlaying, initial: true) { _, playing in
                PadMonitor.shared.context(play:playing)
            }
            #endif
            .environment(
                \.openMusicRoute,
                OpenMusicRouteAction(action: openMusicRoute)
            )
            .environment(
                \.openNeteaseShare,
                OpenNeteaseShareAction(action: openNeteaseShare)
            )
            .environment(
                \.setTabViewBottomAccessorySuppressed,
                SetTabViewBottomAccessorySuppressedAction {
                    isTabViewBottomAccessorySuppressed = $0
                }
            )
            // Use the system activity handoff even when a signer changes URL registration.
            .onContinueUserActivity(NSUserActivityTypeLiveActivity) { _ in
                pendingActivityPlayback = true
                openActivityPlaybackIfReady()
            }
            .onOpenURL { url in
                openWidgetLink(url)
            }
            .opensMusicDeepLinks { route in
                presentedSheet = nil
                neteaseSharePresentation = nil
                nowPlayingSharePresentation = nil
                openMusicRoute(route)
            }
            .modifier(
                NowPlayingCoverAdapter(
                    presentation: $playerPresentation,
                    onDismiss: finishPendingSongNavigation
                ) { destination in
                    nowPlayingCoverContent(destination)
                }
            )
            .sheet(item: $neteaseSharePresentation) { presentation in
                NeteaseShareSheet(presentation: presentation)
            }
            .sheet(item: $presentedSheet) { destination in
                NavigationStack {
                    switch destination {
                    case .settings:
                        SettingsView()
                            .musicDestinations(
                                in: musicNavigationNamespace
                            )
                    case .login:
                        NeteaseLoginView()
                    case .downloads:
                        DownloadsView()
                            .musicDestinations(in: musicNavigationNamespace)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("关闭", systemImage: "xmark") { presentedSheet = nil }
                                }
                            }
                    case .songRecognition:
                        SongRecognitionView()
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("ui.common.close", systemImage: "xmark") {
                                        presentedSheet = nil
                                    }
                                    .labelStyle(.iconOnly)
                                    .tint(.primary)
                                }
                            }
                    }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(32)
            }
            .task(id: widgetSharing) {
                guard widgetSharing else { ClariaWidgetPublisher.shared.clear(); return }
                downloads.refreshDownloadActivity()
                await ClariaWidgetPublisher.shared.observe(player)
            }
            .onChange(of: downloads.downloads.count) {
                if !downloads.hasActiveDownloads { downloads.refreshDownloadActivity() }
            }
            .onChange(of: settings.cookie) {
                ClariaWidgetPublisher.shared.clear()
            }
            .task {
                await player.restore()
                guard !Task.isCancelled else { return }
                hasRestoredPlayback = true
                openActivityPlaybackIfReady()
            }
            #if DEBUG && targetEnvironment(simulator)
            .task {
                guard MeloXDesignPreview.isEnabled,
                      ProcessInfo.processInfo.environment["MELOX_UI_AUTO_OPEN"] == "1",
                      playerPresentation == nil else { return }
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled, player.currentSong != nil else { return }
                presentPlayer()
            }
            #endif
            .task(
                id: HeartModeLaunchReadiness(
                    hasRestoredPlayback: hasRestoredPlayback,
                    isLoggedIn: library.isLoggedIn,
                    canStartHeartMode: library.canStartHeartMode
                )
            ) {
                await startHeartModeOnLaunchIfNeeded()
            }
            .task(id: LyricsLoadRequest(
                songID: player.currentSong?.id, preference: settings.lyricsSourcePreference,
                customSource: settings.lyricsSourcePreference == .custom ? settings.customLyrics.selected : nil
            )) { await synchronizeLyrics() }
            .task {
                await floatingLyrics.monitor()
            }
            .task(id: settings.cookie) {
                await library.refresh()
            }
            .background(alignment: .topLeading) {
                FloatingLyricsPictureInPictureSource(
                    controller: floatingLyrics
                )
                .frame(
                    width:
                        FloatingLyricsPictureInPictureSource
                            .sourceSize.width,
                    height:
                        FloatingLyricsPictureInPictureSource
                            .sourceSize.height
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .onChange(of: scenePhase) { _, phase in
                player.refreshLyricsNotification()
                guard phase == .active else { return }
                player.refreshLyricsLiveActivity()
                downloads.refreshDownloadActivity()
                ClariaWidgetPublisher.shared.refresh(player)
            }
            .onChange(of: floatingLyrics.restorationRequestID) {
                guard floatingLyrics.restorationRequestID > 0,
                      player.currentSong != nil else {
                    floatingLyrics.completeRestoration(success: false)
                    return
                }

                presentPlayer(page: .lyrics)
                Task { @MainActor in
                    await Task.yield()
                    floatingLyrics.completeRestoration(success: true)
                }
            }
            .alert(
                "ui.error.playback.title",
                isPresented: Binding(
                    get: { player.playbackIssue != nil },
                    set: { isPresented in
                        if !isPresented {
                            player.dismissPlaybackIssue()
                        }
                    }
                )
            ) {
                if player.canPlayNext {
                    Button("ui.player.play_next") {
                        player.dismissPlaybackIssue()
                        Task { await player.next() }
                    }
                }
                Button("ui.common.ok", role: .cancel) {
                    player.dismissPlaybackIssue()
                }
            } message: {
                Text(player.playbackIssue?.message ?? L10n.string("ui.error.playback.current_unavailable"))
            }
            .alert(
                "ui.error.heart_mode_launch.title",
                isPresented: Binding(
                    get: { heartModeLaunchErrorMessage != nil },
                    set: { isPresented in
                        if !isPresented {
                            heartModeLaunchErrorMessage = nil
                        }
                    }
                )
            ) {
                Button("ui.common.ok", role: .cancel) {
                    heartModeLaunchErrorMessage = nil
                }
            } message: {
                Text(heartModeLaunchErrorMessage ?? L10n.string("ui.error.try_again_later"))
            }
            .alert(
                "ui.error.download.title",
                isPresented: Binding(
                    get: {
                        AppFeatureAvailability.downloads
                            && downloads.errorMessage != nil
                    },
                    set: { isPresented in
                        if !isPresented {
                            downloads.clearError()
                        }
                    }
                )
            ) {
                Button("ui.common.ok", role: .cancel) {
                    downloads.clearError()
                }
            } message: {
                Text(downloads.errorMessage ?? L10n.string("ui.error.download.operation_failed"))
            }
            .alert(
                "ui.error.floating_lyrics.title",
                isPresented: Binding(
                    get: { floatingLyrics.errorMessage != nil },
                    set: { isPresented in
                        if !isPresented {
                            floatingLyrics.dismissError()
                        }
                    }
                )
            ) {
                Button("ui.common.ok", role: .cancel) {
                    floatingLyrics.dismissError()
                }
            } message: {
                Text(
                    floatingLyrics.errorMessage
                        ?? L10n.string("ui.error.picture_in_picture.unavailable")
                )
            }
            .coordinateListenTogether()
            .recognizesClipboardLinksOnLaunch { song in
                openMusicRoute(.song(song))
            }
            .appLaunchExperience()
    }

    private func synchronizeLyrics() async {
        let song = player.currentSong
        let lyricSong = song?.isPodcastProgram == true ? nil : song
        await lyrics.load(for: lyricSong)
        guard !Task.isCancelled else { return }
        player.setNowPlayingLyrics(lyrics.lyrics, for: lyricSong?.id)
    }

    private func startHeartModeOnLaunchIfNeeded() async {
        guard !hasHandledHeartModeLaunch,
              hasRestoredPlayback else {
            return
        }
        guard settings.startsHeartModeOnLaunch,
              !player.hasReceivedSystemPlayRequest else {
            hasHandledHeartModeLaunch = true
            return
        }
        guard library.isLoggedIn else {
            hasHandledHeartModeLaunch = true
            return
        }
        guard library.canStartHeartMode,
              let playlistID = library.likedPlaylistID,
              let seedSongID = library.randomHeartModeSeedSongID() else {
            return
        }

        hasHandledHeartModeLaunch = true
        do {
            try await player.playHeartMode(
                playlistID: playlistID,
                seedSongID: seedSongID
            )
        } catch is CancellationError {
            return
        } catch {
            heartModeLaunchErrorMessage = error.localizedDescription
        }
    }

    @ViewBuilder
    private func nowPlayingCoverContent(
        _ destination: PlayerPresentation
    ) -> some View {
        switch destination {
        case .nowPlaying(let initialPage):
            Group {
                #if CLARIA_PAD18
                if Pad18Build.isEnabled {
                    Pad18NowPlayingRoot(initialPage: initialPage)
                } else {
                    NowPlayingView(initialPage: initialPage)
                }
                #else
                NowPlayingView(initialPage: initialPage)
                #endif
            }
            .environment(
                \.openMusicRoute,
                OpenMusicRouteAction(action: openMusicRoute)
            )
            .environment(
                \.openNeteaseShare,
                OpenNeteaseShareAction { presentation in
                    presentNeteaseShare(
                        presentation,
                        fromNowPlaying: true
                    )
                }
            )
            .sheet(item: $nowPlayingSharePresentation) {
                presentation in
                NeteaseShareSheet(presentation: presentation)
            }
            .presentationBackground(.clear)
        }
    }

    @ViewBuilder
    private var playerAwareTabView: some View {
        #if CLARIA_PAD18
        if UIDevice.current.userInterfaceIdiom == .pad {
            pad18SidebarShell
        } else {
            standardPlayerAwareTabView
        }
        #else
        standardPlayerAwareTabView
        #endif
    }

    @ViewBuilder
    private var standardPlayerAwareTabView: some View {
        let showsPlayer = player.currentSong != nil && !isTabViewBottomAccessorySuppressed
        if #available(iOS 26.1, *) {
            tabs.tabViewBottomAccessory(isEnabled: showsPlayer) {
                miniPlayer
            }
        } else if #available(iOS 26, *) {
            tabs.tabViewBottomAccessory {
                if showsPlayer {
                    miniPlayer
                }
            }
        } else {
            tabs
        }
    }

    #if CLARIA_PAD18
    // One system tab identity per destination. UIKit owns the sidebar, tab strip,
    // selection indicator and size-class transitions. Each tab retains its stack.
private var pad18SidebarShell: some View {
        TabView(selection: Binding(
            get: { pad18EffectiveSidebarSelection },
            set: { item in
                guard item != pad18SidebarSelection else { return }
                withAnimation(accessibilityReduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    pad18SidebarSelection = item
                }
            }
        )) {
            pad18Tab(.home)
            pad18Tab(.radio)
            pad18Tab(.search)
            TabSection("资料库") {
                ForEach(padLibraryItems) { item in
                    pad18Tab(item)
                }
            }
            .customizationID("claria.library")
            .sectionActions {
                Button("编辑资料库", systemImage: "slider.horizontal.3") { pad18SidebarEditing = true }
            }
            TabSection("播放列表") {
                pad18Tab(.playlists)
                ForEach(pad18SidebarPlaylistEntries) { entry in
                    pad18PlaylistTab(entry)
                }
            }
            .customizationID("claria.playlists.section")
            .sectionActions {
                Button("新建播放列表", systemImage: "plus.square.fill") {
                    if library.isLoggedIn { pad18CreatePlaylist = true } else { presentedSheet = .login }
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .defaultAdaptableTabBarPlacement(.sidebar)
        .tabViewCustomization($pad18Customization)
        .tabViewSidebarHeader {
            if padLibraryItems.isEmpty {
                Button("恢复资料库项目", systemImage: "slider.horizontal.3") { pad18SidebarEditing = true }
            }
        }
        .environment(\.pad18RootWidth, padRootWidth)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { padRootWidth = $0 }
        .background {
            Pad18SidebarVisibilityObserver(isSidebarVisible: $pad18SidebarVisible)
        }
        .onChange(of: padLibraryItems, initial: true) { _, items in
            if case .item(let item) = pad18SidebarSelection,
               Pad18SidebarItem.libraryItems.contains(item),
               !items.contains(item) { pad18SidebarSelection = .item(.home) }
        }
        .onChange(of: pad18SidebarPlaylistEntries.map(\.id), initial: true) { _, ids in
            if case .playlist(let id) = pad18SidebarSelection,
               !ids.contains(id) {
                pad18SidebarSelection = .item(.playlists)
            }
        }
        .overlayPreferenceValue(PadDetailFrameKey.self) { frames in
            if player.currentSong != nil && !isTabViewBottomAccessorySuppressed {
                GeometryReader { proxy in
                    let bounds = frames[pad18EffectiveSidebarSelection]
                        ?? CGRect(origin: .zero, size: proxy.size)
                    pad18FloatingTabletMiniPlayer
                        .frame(width: max(1, bounds.width))
                        .position(x: bounds.midX, y: proxy.size.height - 34)
                        .accessibilityIdentifier("pad18-shared-mini")
                }
            }
        }
        .coordinateSpace(name: "pad18-shell")
        .environment(\.musicUsesSidebar, usesTabletNavigation)
        .sheet(isPresented: $pad18CreatePlaylist) {
            PlaylistCreationSheet { name, isPrivate in
                try await library.createPlaylist(name: name, isPrivate: isPrivate)
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $pad18SidebarEditing) {
            NavigationStack {
                LibraryLayoutSettingsView()
                    .navigationTitle("编辑")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { pad18SidebarEditing = false }
                        }
                    }
            }
        }
    }

    private func pad18Tab(_ item: Pad18SidebarItem) -> some TabContent<Pad18SidebarSelection> {
        let selection = Pad18SidebarSelection.item(item)
        return Tab(value: selection, role: item == .search ? .search : nil) {
            MusicTabScope { namespace in
                GeometryReader { detail in
                    NavigationStack(path: Binding(
                        get: { pad18Paths[selection] ?? NavigationPath() },
                        set: { pad18Paths[selection] = $0 }
                    )) {
                        pad18Root(item)
                            .musicDestinations(in: namespace)
                            .navigationDestination(for: AccountRoute.self) { route in
                                pad18AccountDestination(route)
                            }
                    }
                    .environment(\.pad18DetailWidth, detail.size.width)
                    .environment(\.pad18DetailSize, detail.size)
                    .preference(key: PadDetailFrameKey.self,
                                value: [selection: detail.frame(in: .named("pad18-shell"))])
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if player.currentSong != nil && !isTabViewBottomAccessorySuppressed {
                            Color.clear.frame(height: 76).allowsHitTesting(false)
                        }
                    }
                }
            }
        } label: {
            Label(item.title, systemImage: item.symbol)
        }
        .customizationID("claria.tab." + item.rawValue)
    }

    private func pad18PlaylistTab(
        _ entry: Pad18SidebarPlaylistEntry
    ) -> some TabContent<Pad18SidebarSelection> {
        let selection = Pad18SidebarSelection.playlist(entry.id)
        return Tab(value: selection) {
            MusicTabScope { namespace in
                GeometryReader { detail in
                    NavigationStack(path: Binding(
                        get: { pad18Paths[selection] ?? NavigationPath() },
                        set: { pad18Paths[selection] = $0 }
                    )) {
                        PlaylistDetailView(playlist: PlaylistRouteContext(entry.playlist))
                            .musicDestinations(in: namespace)
                            .navigationDestination(for: AccountRoute.self) { route in
                                pad18AccountDestination(route)
                            }
                    }
                    .environment(\.pad18DetailWidth, detail.size.width)
                    .environment(\.pad18DetailSize, detail.size)
                    .preference(key: PadDetailFrameKey.self,
                                value: [selection: detail.frame(in: .named("pad18-shell"))])
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if player.currentSong != nil && !isTabViewBottomAccessorySuppressed {
                            Color.clear.frame(height: 76).allowsHitTesting(false)
                        }
                    }
                }
            }
        } label: {
            Label(entry.displayName, systemImage: entry.isLiked ? "heart.fill" : "music.note.list")
        }
        .customizationID("claria.playlist." + String(entry.id))
    }

    @ViewBuilder
    private func pad18Root(_ item: Pad18SidebarItem) -> some View {
        switch item {
        case .home: tabRoot(for: .home)
        case .radio:
            ExploreView(showsNavigationTitle: false)
                .navigationTitle("广播")
                .navigationBarTitleDisplayMode(.large)
        case .search:
            SearchView(focusRequestToken: pad18SidebarSelection == .item(.search) ? searchFocusRequestToken : 0)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { recognitionButton }
                }
        case .recent: Pad18RecentAddedView()
        case .artists: LibraryCategoryView(section: .artists)
        case .albums: LibraryCategoryView(section: .albums)
        case .songs: LibraryCategoryView(section: .songs)
        case .downloads: LibraryCategoryView(section: .downloads)
        case .localMusic: LibraryCategoryView(section: .localMusic)
        case .cloud: LibraryCategoryView(section: .cloud)
        case .playlists: LibraryCategoryView(section: .playlists)
        }
    }

    @ViewBuilder
    private func pad18AccountDestination(_ route: AccountRoute) -> some View {
        switch route {
        case .home:
            accountHome
                .visibleDetailNavigationBar()
        case .privateMessages:
            NeteasePrivateMessagesView()
                .visibleDetailNavigationBar()
        }
    }

    #endif

    @ViewBuilder
    private func tabContent(for tab: AppTab, namespace: Namespace.ID) -> some View {
        if #available(iOS 26, *) {
            tabNavigationStack(for: tab, namespace: namespace)
        } else {
            // Keep the inset inside the tab so it respects both the bottom
            // tab bar on iPhone and the sidebar's account button on iPad.
            tabNavigationStack(for: tab, namespace: namespace)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if selectedTab == tab, player.currentSong != nil, !isTabViewBottomAccessorySuppressed {
                        if usesTabletNavigation {
                            pad18FloatingTabletMiniPlayer
                        } else {
                            miniPlayer
                                .background(.regularMaterial)
                                .overlay(alignment: .top) { Divider() }
                        }
                    }
                }
        }
    }

    private var pad18FloatingTabletMiniPlayer: some View {
        miniPlayer
            .frame(maxWidth: 818)
            .frame(height: 64)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(uiColor: .systemBackground))
                    .shadow(color: .black.opacity(0.16), radius: 16, x: 0, y: 6)
            }
            .padding(.horizontal, usesTabletNavigation ? 28 : 12)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var miniPlayer: some View {
        Group {
            if usesTabletNavigation {
                TabletMiniPlayerView(
                    onExpand: presentPlayer
                )
            } else {
                MiniPlayerView(onExpand: { presentPlayer() })
            }
        }
        .modifier(NowPlayingMiniPlayerFrameRecorder())
    }

    private var usesTabletNavigation: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
            && horizontalSizeClass == .regular
    }

    private func selectTab(_ tab: AppTab) {
        if tab != selectedTab {
            if !accessibilityReduceMotion {
                let order = usesTabletNavigation ? [.search] + AppTab.allCases.filter { $0 != .search } : AppTab.allCases
                NativeTabPush.push(forward: (order.firstIndex(of: tab) ?? 0) > (order.firstIndex(of: selectedTab) ?? 0))
            }
            selectedTab = tab
        }
        guard tab == .search else { return }
        if navigationPaths[.search]?.isEmpty == false {
            navigationPaths[.search] = NavigationPath()
        }
        if UIDevice.current.userInterfaceIdiom == .pad { searchFocusRequestToken += 1 }
    }

    private var tabs: some View {
        let visibleTabs = usesTabletNavigation ? [.search] + AppTab.allCases.filter { $0 != .search } : AppTab.allCases
        return TabView(selection: Binding(
            get: { selectedTab },
            set: { selectTab($0) }
        )) {
            ForEach(visibleTabs) { tab in
                Tab(value: tab, role: tab == .search && UIDevice.current.userInterfaceIdiom == .pad ? .search : nil) {
                    MusicTabScope { namespace in
                        tabContent(for: tab, namespace: namespace)
                    }
                } label: {
                    Label {
                        Text(tab.title)
                    } icon: {
                        tabBarIcon(for: tab)
                    }
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .defaultAdaptableTabBarPlacement(usesTabletNavigation ? .sidebar : .automatic)
        .tabViewSidebarBottomBar {
            SidebarAccountButton(
                accessibilityLabel: accountToolbarAccessibilityLabel,
                action: openAccount
            ) {
                HStack(spacing: 10) {
                    accountToolbarLabel
                        .frame(width: 38, height: 38)
                    Text(library.profile?.nickname ?? L10n.string("ui.account.profile"))
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 16)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .adaptiveTabMinimization(disabled: usesTabletNavigation)
        .environment(\.musicUsesSidebar, usesTabletNavigation)
        .environment(\.musicNavigationNamespace, musicNavigationNamespace)
    }

    private func tabBarIcon(for tab: AppTab) -> Image {
        let name: String
        switch tab {
        case .home: name = "home.fill"
        case .library: name = "music.square.stack.fill"
        default: return Image(systemName: tab.systemImage)
        }
        if let bundle = Bundle(path: "/System/Library/CoreServices/CoreGlyphsPrivate.bundle"),
           let symbol = UIImage(named: name, in: bundle, with: nil) {
            return Image(uiImage: symbol.withRenderingMode(.alwaysTemplate))
        }
        return Image(systemName: tab.systemImage)
    }

    private func tabNavigationStack(for tab: AppTab, namespace: Namespace.ID) -> some View {
        NavigationStack(path: navigationPathBinding(for: tab)) {
            tabRoot(for: tab)
                .toolbarTitleDisplayMode(.inlineLarge)
                .musicDestinations(in: namespace)
                .navigationDestination(for: AccountRoute.self) { route in
                    switch route {
                    case .home:
                        accountHome
                            .visibleDetailNavigationBar()
                    case .privateMessages:
                        NeteasePrivateMessagesView()
                            .visibleDetailNavigationBar()
                    }
                }
        }
    }

    @ViewBuilder
    private var accountHome: some View {
        if library.isLoggedIn, let profile = library.profile {
            AccountHomeView(
                initialProfile: profile,
                initialDetail: library.accountDetail,
                initialPlaylists: library.favoritePlaylists,
                onOpenSettings: { presentedSheet = .settings }
            )
            .id(profile.id)
        } else {
            Group {
                if !library.isLoggedIn {
                    Button("ui.settings.account.login") { presentedSheet = .login }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .accessibilityIdentifier("guest-profile-login")
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if library.phase == .loading {
                    ProgressView("ui.settings.account.loading")
                } else {
                    ContentUnavailableView {
                        Label("ui.settings.account.unavailable", systemImage: "person.crop.circle.badge.exclamationmark")
                    } actions: {
                        Button("ui.common.retry") {
                            Task { await library.refresh(force: true) }
                        }
                    }
                }
            }
            .navigationTitle("ui.account.profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("ui.settings.title", systemImage: "gearshape") { presentedSheet = .settings }
                }
            }
        }
    }

    private var recognitionButton: some View {
        Button("听歌识曲", systemImage: "waveform") { presentedSheet = .songRecognition }
            .accessibilityIdentifier("claria-recognition")
    }

    private func openAccount() {
        navigate(to: AccountRoute.home)
    }

    private func openWidgetLink(_ url: URL) {
        guard url.scheme == "claria-player" else { return }
        switch url.host {
        case "downloads", "recognize":
            if url.host == "downloads" && !(AppFeatureAvailability.downloads && settings.isContentFeatureEnabled(.downloads)) { return }
            pendingActivityPlayback = false
            pendingPlayerPage = nil
            let wasPlaying = playerPresentation != nil
            playerPresentation = nil
            Task { @MainActor in
                if wasPlaying { try? await Task.sleep(for: .milliseconds(450)) }
                presentedSheet = url.host == "downloads" ? .downloads : .songRecognition
            }
        case "queue", "now-playing", "lyrics":
            pendingPlayerPage = url.host == "queue" ? .queue : url.host == "lyrics" ? .lyrics : .artwork
            pendingActivityPlayback = true
            openActivityPlaybackIfReady()
        default: break
        }
    }

    private func openActivityPlaybackIfReady() {
        guard pendingActivityPlayback, hasRestoredPlayback || player.currentSong != nil else { return }
        pendingActivityPlayback = false
        let page = pendingPlayerPage
        pendingPlayerPage = nil
        guard player.currentSong != nil else { return }
        presentedSheet = nil
        neteaseSharePresentation = nil
        nowPlayingSharePresentation = nil
        if playerPresentation == nil { presentPlayer(page: page) }
        else if let page {
            playerPresentation = nil
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                if player.currentSong != nil { presentPlayer(page: page) }
            }
        }
    }

    private func presentPlayer(page: NowPlayingPage? = nil) {
        if let page, settings.rememberNowPlayingPage {
            settings.rememberedNowPlayingPage = page.rawValue
        }
        playerPresentation = .nowPlaying(
            initialPage: page ?? initialNowPlayingPage
        )
    }

    @ViewBuilder
    private func tabRoot(for tab: AppTab) -> some View {
        switch tab {
        case .home:
            HomeRecommendedView()
                .navigationTitle(tab.title)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        recognitionButton
                        ClariaInboxButton {
                            if library.isLoggedIn { navigate(to: AccountRoute.privateMessages) }
                            else { presentedSheet = .login }
                        }
                        Button(action: openAccount) {
                            accountToolbarLabel.frame(width: 32, height: 32).clipShape(.circle)
                        }
                        .accessibilityLabel(accountToolbarAccessibilityLabel)
                        .accessibilityIdentifier("navigation-account")
                    }
                }
        case .explore:
            ExploreView()
        case .library:
            LibraryView()
        case .search:
            SearchView(focusRequestToken: selectedTab == .search ? searchFocusRequestToken : 0)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { recognitionButton }
                }
        }
    }

    @ViewBuilder
    private var accountToolbarLabel: some View {
        if let profile = library.profile {
            AsyncImage(url: profile.artworkURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "person.fill")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 38, height: 38)
            .background(.quaternary, in: .circle)
            .clipShape(.circle)
        } else {
            Image(
                systemName: library.isLoggedIn
                    ? "person.crop.circle.fill"
                    : "person.crop.circle"
            )
            .resizable()
            .scaledToFit()
            .frame(width: 38, height: 38)
        }
    }

    private var accountToolbarAccessibilityLabel: String {
        if let profile = library.profile {
            return L10n.format("ui.account.profile_for_user", profile.nickname)
        }
        return L10n.string("ui.account.profile")
    }

    private func navigationPathBinding(
        for tab: AppTab
    ) -> Binding<NavigationPath> {
        Binding(
            get: {
                navigationPaths[tab] ?? NavigationPath()
            },
            set: {
                navigationPaths[tab] = $0
            }
        )
    }

    private var initialNowPlayingPage: NowPlayingPage {
        #if CLARIA_PAD18
        if Pad18Build.isEnabled {
            if let song = player.currentSong, song.isPodcastProgram {
                return .artwork
            }
            return .lyrics
        }
        #endif
        guard settings.rememberNowPlayingPage,
              let page = NowPlayingPage(rawValue: settings.rememberedNowPlayingPage),
              page != .comments || canShowNowPlayingComments else { return .artwork }
        return page
    }

    private var canShowNowPlayingComments: Bool {
        guard let song = player.currentSong else { return false }
        return !song.isPodcastProgram && song.id > 0
    }

    private func openMusicRoute(_ route: MusicRoute) {
        guard playerPresentation == nil else {
            pendingMusicRoute = route
            playerPresentation = nil
            return
        }
        navigate(to: route)
    }

    private func openNeteaseShare(
        _ presentation: NeteaseSharePresentation
    ) {
        presentNeteaseShare(presentation, fromNowPlaying: false)
    }

    private func presentNeteaseShare(
        _ presentation: NeteaseSharePresentation,
        fromNowPlaying: Bool
    ) {
        Task { @MainActor in
            // Menu actions can fire before the system has completed
            // dismissing the menu. Present on the next settled UI turn.
            try? await Task.sleep(for: .milliseconds(140))
            if fromNowPlaying {
                nowPlayingSharePresentation = presentation
            } else {
                neteaseSharePresentation = presentation
            }
        }
    }

    private func finishPendingSongNavigation() {
        guard let route = pendingMusicRoute else { return }
        pendingMusicRoute = nil
        navigate(to: route)
    }

    private func navigate(to route: some Hashable) {
        #if CLARIA_PAD18
        if Pad18Build.isEnabled {
            pad18Paths[pad18EffectiveSidebarSelection, default: NavigationPath()].append(route)
            return
        }
        #endif
        var path = navigationPaths[selectedTab] ?? NavigationPath()
        path.append(route)
        navigationPaths[selectedTab] = path
    }
}

extension View {
    @ViewBuilder
    func visibleDetailNavigationBar() -> some View {
        toolbarVisibility(.visible, for: .navigationBar)
    }
}

private struct ClariaInboxButton: View {
    @Environment(NeteaseAPI.self) private var api
    @Environment(LibraryStore.self) private var library
    @Environment(\.scenePhase) private var phase
    @State private var unread = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Image(systemName: "envelope")
                .overlay(alignment: .topTrailing) {
                    if unread {
                        Circle().fill(.red).frame(width: 8, height: 8).offset(x: 3, y: -3)
                    }
                }
        }
        .accessibilityLabel(unread ? "私信，有未读消息" : "私信")
        .task(id: phase == .active ? library.profile?.id : nil) {
            guard phase == .active, let id = library.profile?.id else { unread = false; return }
            let reminders = UserDefaults.standard.array(forKey: "inbox.reminders.\(id)") as? [Int] ?? []
            let page = try? await api.privateMessageConversationsPage()
            guard !Task.isCancelled, library.profile?.id == id else { return }
            unread = !reminders.isEmpty || page?.messages.contains(where: { $0.unreadCount > 0 }) == true
        }
    }
}

// Keep duplicate album IDs in inactive tabs out of the current zoom transition.
private struct MusicTabScope<Content: View>: View {
    @Namespace private var namespace
    let content: (Namespace.ID) -> Content

    var body: some View {
        content(namespace).environment(\.musicNavigationNamespace, namespace)
    }
}

#if CLARIA_PAD18
private enum Pad18SidebarSelection: Hashable {
    case item(Pad18SidebarItem)
    case playlist(Int)

    var padMonitorName: String {
        switch self {
        case .item(let item): item.rawValue
        case .playlist(let id): "playlist-\(id)"
        }
    }
}

private struct Pad18SidebarPlaylistEntry: Identifiable, Hashable {
    let playlist: Playlist
    let isLiked: Bool

    var id: Int { playlist.id }

    var displayName: String {
        if isLiked {
            return L10n.string("ui.library.playlists.favorite_songs")
        }
        return playlist.name.isEmpty ? "未命名播放列表" : playlist.name
    }
}

private struct Pad18SidebarVisibilityObserver: UIViewRepresentable {
    @Binding var isSidebarVisible: Bool

    func makeUIView(context: Context) -> Pad18SidebarVisibilityView {
        let view = Pad18SidebarVisibilityView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        updateBinding(for: view)
        return view
    }

    func updateUIView(_ uiView: Pad18SidebarVisibilityView, context: Context) {
        updateBinding(for: uiView)
        DispatchQueue.main.async { [weak uiView] in uiView?.refresh() }
    }

    private func updateBinding(for view: Pad18SidebarVisibilityView) {
        view.onChange = { visible in
            guard isSidebarVisible != visible else { return }
            isSidebarVisible = visible
        }
    }
}

final class Pad18SidebarVisibilityView: UIView {
    var onChange: ((Bool) -> Void)?
    private var lastValue: Bool?
    private var timer: Timer?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startObserving()
            refresh()
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        } else {
            stopObserving()
        }
    }

    deinit {
        stopObserving()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        refresh()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        refresh()
    }

    private func startObserving() {
        stopObserving()
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopObserving() {
        timer?.invalidate()
        timer = nil
        lastValue = nil
    }

    func refresh() {
        guard let tabBarController = findTabBarController() else { return }
        guard #available(iOS 18.0, *) else { return }
        let visible = !tabBarController.sidebar.isHidden
        guard visible != lastValue else { return }
        lastValue = visible
        DispatchQueue.main.async { [weak self] in
            self?.onChange?(visible)
        }
    }

    private func findTabBarController() -> UITabBarController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let controller = current as? UIViewController,
               let tabBarController = Self.tabBarController(from: controller) {
                return tabBarController
            }
            responder = current.next
        }
        if let root = window?.rootViewController {
            return Self.tabBarController(from: root)
        }
        return nil
    }

    private static func tabBarController(
        from controller: UIViewController
    ) -> UITabBarController? {
        var candidate: UIViewController? = controller
        while let current = candidate {
            if let tabBarController = current as? UITabBarController {
                return tabBarController
            }
            candidate = current.parent
        }
        for child in controller.children {
            if let tabBarController = tabBarController(from: child) {
                return tabBarController
            }
        }
        return nil
    }
}

private struct PadDetailFrameKey: PreferenceKey {
    static let defaultValue: [Pad18SidebarSelection: CGRect] = [:]
    static func reduce(
        value: inout [Pad18SidebarSelection: CGRect],
        nextValue: () -> [Pad18SidebarSelection: CGRect]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { _, newer in newer })
    }
}
#endif
