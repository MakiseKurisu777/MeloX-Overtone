import Foundation
import Observation

enum LyricsAvailability {
    case loading, available, unavailable
}

@MainActor
@Observable
final class LyricsStore {
    private(set) var songID: Int?
    private(set) var lyrics: [LyricLine] = []
    private(set) var plainText: String?
    private(set) var source: LyricSource?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private var hasDisplayableLyrics = false

    @ObservationIgnored
    private let service: LyricsService

    @ObservationIgnored
    private var loadGeneration = 0
    #if CLARIA_PAD18
    // Each progressive replacement, including same-count translated lyrics, owns its geometry.
    private(set) var contentRevision: UInt64 = 0
    #endif

    init(service: LyricsService) {
        self.service = service
    }

    func availability(for song: Song?) -> LyricsAvailability {
        guard let song, !song.isPodcastProgram else { return .unavailable }
        guard songID == song.id else { return .loading }
        if hasDisplayableLyrics { return .available }
        return isLoading ? .loading : .unavailable
    }

    func load(for song: Song?) async {
        #if CLARIA_PAD18
        contentRevision &+= 1
        #endif
        loadGeneration += 1
        let generation = loadGeneration

        songID = song?.id
        lyrics = []
        plainText = nil
        source = nil
        hasDisplayableLyrics = false
        errorMessage = nil
        isLoading = song != nil

        guard let song else { return }

        #if DEBUG && targetEnvironment(simulator)
        if MeloXDesignPreview.isEnabled {
            lyrics = MeloXDesignPreview.lyricLines
            hasDisplayableLyrics = !lyrics.isEmpty
            isLoading = false
            return
        }
        #endif

        do {
            let loaded = try await service.load(
                for: LyricsSongMetadata(song: song)
            ) { [weak self] update in
                guard let self, generation == self.loadGeneration else {
                    return
                }
                self.apply(update)
                self.errorMessage = nil
                self.isLoading = !self.hasDisplayableLyrics
            }
            try Task.checkCancellation()
            guard generation == loadGeneration else { return }

            apply(loaded)
            errorMessage = loaded.lines.isEmpty && loaded.plainText == nil
                ? L10n.string("ui.error.lyrics.unavailable")
                : nil
            isLoading = false
        } catch is CancellationError {
            return
        } catch {
            guard generation == loadGeneration else { return }
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    private func apply(_ result: ResolvedLyrics) {
        #if CLARIA_PAD18
        if lyrics != result.lines || plainText != result.plainText { contentRevision &+= 1 }
        #endif
        lyrics = result.lines
        plainText = result.plainText
        source = result.source
        // The instrumental fallback contains a synthetic line for other lyric displays.
        let instrumentalPlaceholder = result.isPureMusic && result.quality == .fallback
        hasDisplayableLyrics = !instrumentalPlaceholder && (
            !lyrics.isEmpty || plainText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        )
    }

    func fetch(for song: Song) async throws -> [LyricLine] {
        let resolved = try await service.load(
            for: LyricsSongMetadata(song: song),
            onUpdate: { _ in }
        )
        return resolved.lines
    }
}
