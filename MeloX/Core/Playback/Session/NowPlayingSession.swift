import AVFoundation
import MediaPlayer
import Observation
import UIKit
#if CLARIA_PAD18
import os
#endif

@MainActor
final class NowPlayingSession {
    var onPlay: (() async -> Void)?
    var onPause: (() -> Void)?
    var onTogglePlayPause: (() async -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onSeek: ((TimeInterval) -> Void)?

    private var commandTargets: [(MPRemoteCommand, Any)] = []
    private var nowPlayingInfo: [String: Any] = [:]
    private var artworkTask: Task<Void, Never>?
    private var representedSongID: Int?
    let motion = MotionArtworkSelection()
    private let api: NeteaseAPI
    private let settings: AppSettings
    private var motionPreferenceObservation: Task<Void, Never>?
    private var eligibleMotionSongID: Int?
    private var requestedMotionSongID: Int?
    private var motionTask: Task<Void, Never>?
    private let library: LibraryStore
    private var favoriteObservation: Task<Void, Never>?
    private var favoriteTarget: Any?
    #if CLARIA_PAD18
    private var systemPlaybackClock: PlaybackTimelineClock?
    private var systemWantsPlayback: Bool?
    private static let signposter = OSSignposter(subsystem: "com.aritxonly.MeloX", category: "Pad18Playback")
    #endif

    private var nowPlayingCenter: MPNowPlayingInfoCenter {
        .default()
    }

    private var commandCenter: MPRemoteCommandCenter {
        .shared()
    }

    init(library: LibraryStore, api: NeteaseAPI, settings: AppSettings) {
        self.settings = settings
        self.api = api
        self.library = library
        installRemoteCommands()
        motionPreferenceObservation = Task { [weak self, settings] in
            await observeValues({ (settings.motionArtworkEnabled, settings.lockMotionArtworkEnabled) }) { _ in
                guard !Task.isCancelled else { return }
                self?.synchronizeMotionArtwork()
            }
        }
    }

    deinit {
        motionPreferenceObservation?.cancel()
        motionTask?.cancel()
        artworkTask?.cancel()
        favoriteObservation?.cancel()
        if let favoriteTarget {
            MPRemoteCommandCenter.shared().likeCommand.removeTarget(favoriteTarget)
        }
        for (command, target) in commandTargets {
            command.removeTarget(target)
        }
    }

    func setSong(
        _ song: Song,
        duration: TimeInterval,
        queueIndex: Int,
        queueCount: Int,
        lyricsDisplaySettings: NowPlayingLyricsDisplaySettings
    ) {
        let sameSong = representedSongID == song.id && !song.isPodcastProgram
        let animatedInfo = sameSong ? nowPlayingInfo.filter {
            guard #available(iOS 26, *) else { return false }
            return MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains($0.key)
        } : [:]
        eligibleMotionSongID = song.id > 0 && !song.isPodcastProgram ? song.id : nil
        representedSongID = song.id
        #if CLARIA_PAD18
        systemPlaybackClock = nil
        systemWantsPlayback = nil
        #endif
        configureFavoriteCommand(for: song)
        artworkTask?.cancel()
        let metadata = NowPlayingLyricsFormatter.metadata(
            songTitle: song.name,
            songArtist: song.artistText,
            currentLyric: nil,
            settings: lyricsDisplaySettings
        )
        nowPlayingInfo = [
            MPMediaItemPropertyTitle: metadata.title,
            MPMediaItemPropertyArtist: metadata.subtitle,
            MPMediaItemPropertyAlbumTitle:
                song.podcastMetadata?.radioName
                ?? song.album?.name
                ?? "",
            MPMediaItemPropertyPersistentID: NSNumber(value: UInt64(max(song.id, 0))),
            MPMediaItemPropertyPlaybackDuration: max(duration, 0),
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
            MPNowPlayingInfoPropertyExternalContentIdentifier:
                song.podcastMetadata.map {
                    "netease:djprogram:\($0.programID)"
                } ?? "netease:song:\(song.id)",
            MPNowPlayingInfoPropertyServiceIdentifier: "netease-cloud-music",
            MPNowPlayingInfoPropertyPlaybackQueueIndex: max(queueIndex, 0),
            MPNowPlayingInfoPropertyPlaybackQueueCount: max(queueCount, 1),
        ]
        if let podcast = song.podcastMetadata {
            nowPlayingInfo[MPMediaItemPropertyPodcastTitle] =
                podcast.radioName
            nowPlayingInfo[MPNowPlayingInfoCollectionIdentifier] =
                "netease:djradio:\(podcast.radioID)"
        } else if let albumID = song.album?.id {
            nowPlayingInfo[MPNowPlayingInfoCollectionIdentifier] = "netease:album:\(albumID)"
        }
        nowPlayingInfo.merge(animatedInfo) { _, new in new }
        synchronizeMotionArtwork()
        publishNowPlayingInfo()
        loadArtwork(from: song.album?.artworkURL, songID: song.id)
    }

    func updateCurrentLyric(
        _ lyric: String?,
        for song: Song,
        lyricsDisplaySettings: NowPlayingLyricsDisplaySettings
    ) {
        guard representedSongID == song.id else { return }

        let metadata = NowPlayingLyricsFormatter.metadata(
            songTitle: song.name,
            songArtist: song.artistText,
            currentLyric: lyric,
            settings: lyricsDisplaySettings
        )
        guard nowPlayingInfo[MPMediaItemPropertyTitle] as? String
                != metadata.title
                || nowPlayingInfo[MPMediaItemPropertyArtist] as? String
                    != metadata.subtitle else {
            return
        }

        nowPlayingInfo[MPMediaItemPropertyTitle] = metadata.title
        nowPlayingInfo[MPMediaItemPropertyArtist] = metadata.subtitle
        publishNowPlayingInfo()
    }

    #if CLARIA_PAD18
    func updatePad18Playback(
        position: TimeInterval,
        duration: TimeInterval,
        rate: Double,
        isWaitingToPlay: Bool,
        at date: Date,
        forceAnchor: Bool
    ) {
        guard representedSongID != nil else { return }
        let duration = duration.isFinite ? max(duration, 0) : 0
        let rate = rate.isFinite ? max(rate, 0) : 0
        let isPlaying = rate > 0
        let wantsPlayback = isPlaying || isWaitingToPlay
        let previousRate = nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] as? Double
        var clock = systemPlaybackClock ?? PlaybackTimelineClock()
        // MediaPlayer extrapolates elapsed time from the last published
        // position and rate. Correct drift without republishing every tick.
        let hasDrifted = abs(clock.position(at: date, duration: duration) - position) >= 0.5
        if systemPlaybackClock == nil || forceAnchor || hasDrifted
            || nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] as? Double != duration
            || previousRate != rate {
            clock.reanchor(to: position, rate: rate, at: date)
            systemPlaybackClock = clock
            nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] = duration
            nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = rate
            nowPlayingInfo[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
            publishNowPlayingInfo()
        }
        if previousRate.map({ $0 > 0 }) != isPlaying {
            nowPlayingCenter.playbackState = isPlaying ? .playing : .paused
        }
        if systemWantsPlayback != wantsPlayback {
            systemWantsPlayback = wantsPlayback
            commandCenter.playCommand.isEnabled = !wantsPlayback
            commandCenter.pauseCommand.isEnabled = wantsPlayback
        }
    }
    #else
    func updatePlayback(
        position: TimeInterval,
        duration: TimeInterval,
        isPlaying: Bool,
        isWaitingToPlay: Bool
    ) {
        guard representedSongID != nil else { return }
        nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] = max(duration, 0)
        nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(position, 0)
        nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        nowPlayingInfo[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        nowPlayingCenter.nowPlayingInfo = nowPlayingInfo
        nowPlayingCenter.playbackState = isPlaying ? .playing : .paused
        let wantsPlayback = isPlaying || isWaitingToPlay
        commandCenter.playCommand.isEnabled = !wantsPlayback
        commandCenter.pauseCommand.isEnabled = wantsPlayback
    }
    #endif

    private func publishNowPlayingInfo() {
        #if CLARIA_PAD18
        let started = PadLog.now()
        PadMonitor.count("systemPublish")
        defer { PadMonitor.cost("systemPublish",from:started) }
        #endif
        #if CLARIA_PAD18
        if let systemPlaybackClock {
            let duration = nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] as? Double ?? 0
            nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] =
                systemPlaybackClock.position(duration: duration)
        }
        let signpost = Self.signposter.isEnabled ? Self.signposter.beginInterval("Now Playing info write") : nil
        defer {
            if let signpost { Self.signposter.endInterval("Now Playing info write", signpost) }
        }
        #endif
        nowPlayingCenter.nowPlayingInfo = nowPlayingInfo
    }

    func clear() {
        eligibleMotionSongID = nil
        synchronizeMotionArtwork()
        representedSongID = nil
        #if CLARIA_PAD18
        systemPlaybackClock = nil
        systemWantsPlayback = nil
        #endif
        configureFavoriteCommand(for: nil)
        artworkTask?.cancel()
        artworkTask = nil
        nowPlayingInfo = [:]
        nowPlayingCenter.nowPlayingInfo = nil
        nowPlayingCenter.playbackState = .stopped
        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = false
    }

    private func installRemoteCommands() {
        let favorite = commandCenter.likeCommand
        favorite.isEnabled = false
        favorite.localizedTitle = L10n.string("ui.common.favorite")
        favorite.localizedShortTitle = favorite.localizedTitle
        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = false
        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.nextTrackCommand.isEnabled = true
        commandCenter.previousTrackCommand.isEnabled = true
        commandCenter.changePlaybackPositionCommand.isEnabled = true
        commandCenter.stopCommand.isEnabled = false
        commandCenter.skipForwardCommand.isEnabled = false
        commandCenter.skipBackwardCommand.isEnabled = false
        commandCenter.seekForwardCommand.isEnabled = false
        commandCenter.seekBackwardCommand.isEnabled = false
        commandCenter.changePlaybackRateCommand.isEnabled = false
        commandCenter.changeRepeatModeCommand.isEnabled = false
        commandCenter.changeShuffleModeCommand.isEnabled = false

        addTarget(to: commandCenter.playCommand) { [weak self] _ in
            Task { @MainActor in await self?.onPlay?() }
            return .success
        }
        addTarget(to: commandCenter.pauseCommand) { [weak self] _ in
            Task { @MainActor in self?.onPause?() }
            return .success
        }
        addTarget(to: commandCenter.togglePlayPauseCommand) { [weak self] _ in
            Task { @MainActor in await self?.onTogglePlayPause?() }
            return .success
        }
        addTarget(to: commandCenter.nextTrackCommand) { [weak self] _ in
            Task { @MainActor in self?.onNext?() }
            return .success
        }
        addTarget(to: commandCenter.previousTrackCommand) { [weak self] _ in
            Task { @MainActor in self?.onPrevious?() }
            return .success
        }
        addTarget(to: commandCenter.changePlaybackPositionCommand) { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let position = event.positionTime
            Task { @MainActor in self?.onSeek?(position) }
            return .success
        }
    }

    private func configureFavoriteCommand(for song: Song?) {
        let command = commandCenter.likeCommand
        favoriteObservation?.cancel()
        if let favoriteTarget {
            command.removeTarget(favoriteTarget)
            self.favoriteTarget = nil
        }
        guard let song, song.id > 0, !song.isPodcastProgram else {
            command.isEnabled = false
            command.isActive = false
            return
        }

        command.isActive = library.isLoggedIn && library.contains(song: song)
        command.isEnabled = library.isLoggedIn
        favoriteTarget = command.addTarget { @Sendable [weak self] event in
            guard let self else { return .noActionableNowPlayingItem }
            guard let feedback = event as? MPFeedbackCommandEvent else { return .commandFailed }
            let shouldFavorite = !feedback.isNegative
            Task { @MainActor in
                guard self.representedSongID == song.id, self.library.isLoggedIn,
                      self.library.contains(song: song) != shouldFavorite else { return }
                self.library.toggle(song: song)
            }
            return .success
        }
        favoriteObservation = Task { @MainActor [library] in
            await observeValues({
                library.isLoggedIn ? library.contains(song: song) : nil
            }) { state in
                guard !Task.isCancelled else { return }
                command.isActive = state == true
                command.isEnabled = state != nil
            }
        }
    }

    private func addTarget(
        to command: MPRemoteCommand,
        handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus
    ) {
        let target = command.addTarget(handler: handler)
        commandTargets.append((command, target))
    }

    private func synchronizeMotionArtwork() {
        let lockMotion: Bool
        if #available(iOS 26, *) { lockMotion = settings.lockMotionArtworkEnabled }
        else { lockMotion = false }
        let next = (settings.motionArtworkEnabled || lockMotion) ? eligibleMotionSongID : nil
        guard next != requestedMotionSongID else {
            if next != nil { updateLockScreenMotion() }
            return
        }
        requestedMotionSongID = next
        motionTask?.cancel()
        motion.source?.cancel()
        motion.source = nil
        if #available(iOS 26, *) {
            nowPlayingInfo.removeValue(forKey: MPNowPlayingInfoProperty1x1AnimatedArtwork)
            nowPlayingInfo.removeValue(forKey: MPNowPlayingInfoProperty3x4AnimatedArtwork)
        }
        publishNowPlayingInfo()
        guard let songID = next else { return }
        motionTask = Task { [weak self, api] in
            guard let url = try? await api.motionArtworkURL(songID: songID),
                  !Task.isCancelled, let self, requestedMotionSongID == songID, representedSongID == songID else { return }
            let source = MotionArtworkSource(songID: songID, url: url)
            motion.source = source
            updateLockScreenMotion()
        }
    }

    private func updateLockScreenMotion() {
        guard #available(iOS 26, *) else { return }
        if settings.lockMotionArtworkEnabled, let source = motion.source {
            for key in MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys {
                if key == MPNowPlayingInfoProperty1x1AnimatedArtwork || key == MPNowPlayingInfoProperty3x4AnimatedArtwork {
                    nowPlayingInfo[key] = source.systemArtwork(tall: key == MPNowPlayingInfoProperty3x4AnimatedArtwork)
                }
            }
        } else {
            nowPlayingInfo.removeValue(forKey: MPNowPlayingInfoProperty1x1AnimatedArtwork)
            nowPlayingInfo.removeValue(forKey: MPNowPlayingInfoProperty3x4AnimatedArtwork)
        }
        publishNowPlayingInfo()
    }

    private func loadArtwork(from url: URL?, songID: Int) {
        guard let url else { return }
        artworkTask = Task { [weak self] in
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                try Task.checkCancellation()
                guard let image = UIImage(data: data),
                      let self,
                      self.representedSongID == songID else { return }
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.nowPlayingInfo[MPMediaItemPropertyArtwork] = artwork
                self.publishNowPlayingInfo()
                if ClariaWidgetPublisher.enabled {
                    let thumbnail = await Task.detached(priority: .utility) {
                        ArtworkThumbnailEncoder.jpegData(from: data, maximumPixelSize: 280, maximumByteCount: 64_000)
                    }.value
                    if let thumbnail, !Task.isCancelled, self.representedSongID == songID {
                        ClariaWidgetPublisher.shared.artwork(thumbnail, id: songID)
                    }
                }
            } catch {
                // Artwork is optional; metadata and controls remain usable without it.
            }
        }
    }
}
