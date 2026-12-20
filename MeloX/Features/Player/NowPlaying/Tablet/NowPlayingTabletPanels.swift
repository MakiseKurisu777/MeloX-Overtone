import SwiftUI

struct NowPlayingTabletPanels: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(AppSettings.self) private var settings

    #if CLARIA_PAD18
    @Environment(LyricsStore.self) private var padLyrics
    @Environment(\.dynamicTypeSize) private var padTextSize
    #endif
    let pageTransition: NowPlayingTransitionCoordinator
    let song: Song
    let lyrics: [LyricLine]
    let lyricError: String?
    let highlightedLyricID: LyricLine.ID?
    let artworkNamespace: Namespace.ID
    let focusAnchorOffset: CGFloat
    var mountsInactivePages = true
    /// Keeps the lyrics page laid out while the artwork page is showing so
    /// opening lyrics only animates an already measured hierarchy.
    var preloadsLyrics = false
    var isPlayerVisible = true
    var onLyricsContentMounted: (() -> Void)?
    let onLyricsContentPrepared: () -> Void

    private var page: NowPlayingPage { pageTransition.page }
    private var motion: NowPlayingMotionSpec.PageMotion { NowPlayingPageTransition.motion }

    /// Pad18 owns its own top grabber and bottom chrome, so full-height
    /// panels must stay between those bars (as the iOS tablet layout does).
    private var padPanelTopInset: CGFloat {
        #if CLARIA_PAD18
        NowPlayingTabletLayout.chromeHeight
        #else
        0
        #endif
    }

    private var padPanelBottomInset: CGFloat {
        #if CLARIA_PAD18
        NowPlayingTabletLayout.bottomBarHeight
        #else
        0
        #endif
    }

    var body: some View {
#if CLARIA_PAD18
        ZStack {
            if isPlayerVisible, page == .queue {
                NowPlayingQueuePage(
                    song: song,
                    presentation: .tablet,
                    artworkNamespace: artworkNamespace,
                    usesArtworkTransition: false,
                    showsSongHeader: false
                )
                .padding(.top, padPanelTopInset)
                .padding(.bottom, padPanelBottomInset)
                .transition(.opacity)
            }

            if page == .lyrics {
                lyricsPage
                    .transition(.opacity)
            }

            if page == .comments {
                NowPlayingCommentsPage(song: song, presentation: .tablet)
                    .id(song.id)
                    .padding(.top, padPanelTopInset)
                    .padding(.bottom, padPanelBottomInset)
                    .transition(.opacity)
            }
        }
        .animation(accessibilityReduceMotion ? nil : Pad18PageFade.animation, value: page)
        .clipped()
#else
        ZStack {
            if isPlayerVisible,
               mountsInactivePages || page == .queue || pageTransition.sourcePage == .queue {
                NowPlayingQueuePage(
                    song: song,
                    presentation: .tablet,
                    artworkNamespace: artworkNamespace,
                    usesArtworkTransition: false,
                    showsSongHeader: false
                )
                .nowPlayingQueuePagePresentation(
                    visualState: motion.residentQueueState(
                        selectedPage: page,
                        transition: pageTransition.transition
                    ),
                    opacityTransition: pageTransition.queueOpacityTransition,
                    spatialTransition: pageTransition.queueSpatialTransition,
                    opacitySpec: pageTransition.queueOpacityTransition.targetProgress >= 1
                        ? motion.queueOpacityPresentation
                        : motion.queueOpacityDismissal,
                    presentationScale: motion.queuePresentationScale,
                    reducesMotion: accessibilityReduceMotion
                )
                .padding(.top, padPanelTopInset)
                .padding(.bottom, padPanelBottomInset)
                .transition(.opacity)
                .allowsHitTesting(page == .queue)
                .accessibilityHidden(page != .queue)
            }

            if settings.lyricsStyle == .appleMusic,
               isPlayerVisible,
               mountsInactivePages || page == .lyrics || pageTransition.sourcePage == .lyrics || preloadsLyrics {
                lyricsPage
                    .nowPlayingLyricsPagePresentation(
                        visualState: motion.residentLyricsState(
                            selectedPage: page,
                            transition: pageTransition.transition,
                            isEntrancePresented: pageTransition.isLyricsEntrancePresented
                        ),
                        opacityTransition: pageTransition.lyricsOpacityTransition,
                        spatialTransition: pageTransition.lyricsSpatialTransition,
                        opacitySpec: pageTransition.lyricsOpacityTransition.targetProgress >= 1
                            ? motion.lyricsOpacityPresentation
                            : motion.lyricsOpacityDismissal,
                        presentationScale: motion.lyricsPresentationScale,
                        reducesMotion: accessibilityReduceMotion
                    )
                    .transition(.opacity)
                    .allowsHitTesting(page == .lyrics)
                    .accessibilityHidden(page != .lyrics)
            } else if page == .lyrics {
                lyricsPage
                    .transition(.opacity)
            }

            if page == .comments {
                NowPlayingCommentsPage(song: song, presentation: .tablet)
                    .id(song.id)
                    .padding(.top, padPanelTopInset)
                    .padding(.bottom, padPanelBottomInset)
                    .transition(.opacity)
            }
        }
        .clipped()
#endif
    }

    private var lyricsPage: some View {
        NowPlayingLyricsPage(
            song: song,
            lyrics: lyrics,
            errorMessage: lyricError,
            highlightedLyricID: highlightedLyricID,
            isActive: page == .lyrics && isPlayerVisible,
            followsPlaybackWhileInactive: preloadsLyrics,
            presentation: .tablet,
            artworkNamespace: artworkNamespace,
            usesArtworkTransition: false,
            showsSongHeader: false,
            focusAnchorOffset: focusAnchorOffset,
            onInitialFocusPrepared: onLyricsContentPrepared
        )
        .id(song.id)
        #if CLARIA_PAD18
        .id(padLyrics.contentRevision)
        .id(padTextSize)
        #endif
        .padding(.top, NowPlayingTabletLayout.lyricsTopPadding)
        .onAppear { onLyricsContentMounted?() }
    }
}
