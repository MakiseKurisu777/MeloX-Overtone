import ActivityKit
import Observation
import UIKit
import WidgetKit

@MainActor
final class ClariaWidgetPublisher {
    static let shared = ClariaWidgetPublisher()
    private var cover: (id: Int, data: Data)?
    private var currentID: Int?
    private var latest: ListeningSnapshot?
    private var reload: Task<Void, Never>?
    private var dirty = Set<String>()
    private static let snapshotWriteQueue = DispatchQueue(
        label: "com.aritxonly.MeloX.widget-snapshot-write",
        qos: .utility
    )
    static var enabled: Bool { UserDefaults.standard.object(forKey: "claria.widgetSharing") as? Bool ?? true }

    func publish<T: Encodable & Sendable>(_ value: T?, file: ClariaCache.File) {
        let payload: T? = Self.enabled ? value : nil
        Self.snapshotWriteQueue.async {
            var encoded: Data?
            var canWrite = true
            if let payload {
                do { encoded = try JSONEncoder().encode(payload) }
                catch { print("Claria widget snapshot unavailable"); canWrite = false }
            }
            guard canWrite else { return }
            do { try ClariaCache.saveData(encoded, to: file) }
            catch { print("Claria widget snapshot unavailable") }
        }
        switch file {
        case .player: dirty.formUnion(["Claria.Playing", "Claria.Queue"])
        case .downloads: dirty.insert("Claria.Offline")
        }
        guard reload == nil else { return }
        // Coalesce the cover, queue and track change into one timeline request.
        reload = Task {
            try? await Task.sleep(for: .milliseconds(500))
            for kind in dirty {
                WidgetCenter.shared.reloadTimelines(ofKind: kind)
            }
            dirty.removeAll()
            reload = nil
        }
    }

    func clear() {
        latest = nil
        cover = nil
        currentID = nil
        publish(nil as ListeningSnapshot?, file: .player)
        publish(nil as TransferSnapshot?, file: .downloads)
    }

    func artwork(_ data: Data, id: Int) {
        guard Self.enabled else { return }
        cover = (id, data)
        guard currentID == id, var snapshot = latest else { return }
        snapshot.artwork = data
        latest = snapshot
        publish(snapshot, file: .player)
    }

    private struct Change: Equatable {
        let id: Int?
        let playing: Bool
        let queue: UInt64
        let seek: Int
        let duration: Double
    }

    func observe(_ player: PlayerStore) async {
        var previous: Change?
        await observeValues({
            Change(id: player.currentSong?.id, playing: player.isPlaying || player.isWaitingToPlay, queue: player.queueRevision,
                   seek: player.seekRevision, duration: player.duration.rounded())
        }) { event in
            guard event != previous else { return }
            previous = event
            refresh(player)
        }
    }

    func extendLyricsIfNeeded(_ player: PlayerStore) {
        guard player.isPlaying, let latest, latest.playing,
              currentID == player.currentSong?.id, latest.lines != nil,
              Date.now.timeIntervalSince(latest.date) >= 60 else { return }
        refresh(player)
    }

    func refresh(_ player: PlayerStore) {
        #if CLARIA_PAD18
        let started = PadLog.now()
        PadMonitor.count("widget")
        defer { PadMonitor.cost("widget",from:started) }
        #endif
        guard Self.enabled else { return }
        currentID = player.currentSong?.id
        guard let song = player.currentSong else {
            latest = nil
            publish(nil as ListeningSnapshot?, file: .player)
            return
        }
        func label(_ song: Song) -> TrackLabel {
            TrackLabel(title: String(song.name.prefix(96)), artist: String(song.artistText.prefix(80)))
        }
        let songs = player.queue
        let next = player.upcomingQueueIndices.prefix(5).compactMap { index in
            songs.indices.contains(index) ? label(songs[index]) : nil
        }
        let duration = player.duration.isFinite && player.duration > 0 ? player.duration : Double(song.durationMS)/1000
        let position = player.estimatedProgress()
        var value = ListeningSnapshot(song: label(song), queue: next, playing: player.isPlaying || player.isWaitingToPlay,
                                      position: position.isFinite ? max(0, position) : 0,
                                      duration: max(0, duration), date: .now,
                                      artwork: cover?.id == song.id ? cover?.data : nil)
        value.lines = player.widgetLyrics(at: value.position)
        latest = value
        publish(value, file: .player)
    }
}

@MainActor
final class TransferPublisher {
    private typealias Session = Activity<TransferAttributes>
    private var activity: Session?
    private var dismissed = false
    private var lastLive = Date.distantPast
    private var lastTile = Date.distantPast
    private var pending: (TransferSnapshot, UUID)?
    private var trailing: Task<Void, Never>?
    private var worker: Task<Void, Never>?
    private var lastBatch: UUID?
    private var batch = UUID()
    var failed = 0
    var cancelled = 0
    private var allowed: Bool {
        (UserDefaults.standard.object(forKey: "claria.downloadLive") as? Bool ?? true)
            && ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func begin() {
        failed = 0
        cancelled = 0
        batch = UUID()
        dismissed = false
        lastLive = .distantPast
        lastTile = .distantPast
    }

    func update(_ store: DownloadStore, force: Bool = false, resetDismissal: Bool = false) {
        if resetDismissal { dismissed = false }
        let now = Date()
        let finished = !store.hasActiveDownloads
        let elapsed = now.timeIntervalSince(lastLive)
        if !force && !finished && elapsed >= 0 && elapsed < 2 {
            if trailing == nil {
                trailing = Task { [weak self, weak store] in
                    do { try await Task.sleep(for: .seconds(2 - elapsed)) } catch { return }
                    guard let self, let store, !Task.isCancelled else { return }
                    self.trailing = nil
                    self.update(store)
                }
            }
            return
        }
        trailing?.cancel()
        trailing = nil
        lastLive = now
        let entries = store.activeDownloads
        let active = store.activeOrder.lazy.compactMap { entries[$0] }.first { $0.started }
        let first = active ?? store.activeOrder.first.flatMap { entries[$0] }
        let total = store.batchSize + failed + cancelled
        let fraction = store.batchFractionCompleted.map { ($0 * Double(store.batchSize) + Double(failed + cancelled)) / Double(max(1, total)) }
        let state = TransferSnapshot(
            title: String((first?.song.name ?? "").prefix(64)),
            completed: store.completedInBatch, remaining: entries.count,
            failed: failed, cancelled: cancelled, running: min(entries.count, store.runningCount),
            fraction: finished ? (total == 0 ? nil : 1) : fraction,
            rate: finished ? 0 : store.bytesPerSecond, saved: store.downloads.count, date: now
        )
        if force || finished || now.timeIntervalSince(lastTile) >= 20 {
            lastTile = now
            if ClariaWidgetPublisher.enabled { ClariaWidgetPublisher.shared.publish(state, file: .downloads) }
        }
        if let (previous, previousBatch) = pending, previousBatch == batch,
           previous.finished && previous.total > 0 && state.finished && store.completedInBatch == 0 {
            return
        }
        pending = (state, batch)
        guard worker == nil else { return }
        worker = Task {
            defer { worker = nil }
            while let (state, token) = pending {
                pending = nil
                await deliver(state, batch: token)
            }
        }
    }

    private func deliver(_ state: TransferSnapshot, batch id: UUID) async {
        let content = ActivityContent(state: state, staleDate: state.finished ? nil : Date.now.addingTimeInterval(90),
                                      relevanceScore: 75)
        if activity == nil && lastBatch == nil {
            activity = Session.activities.first
            for extra in Session.activities where extra.id != activity?.id {
                await extra.end(nil, dismissalPolicy: .immediate)
            }
        }
        if let old = lastBatch, old != id, let prior = activity {
            activity = nil
            await prior.end(nil, dismissalPolicy: .immediate)
        }
        lastBatch = id
        if !allowed || state.finished {
            let previous = activity
            activity = nil
            let show = allowed && state.total > 0 && state.finished
            await previous?.end(show ? content : nil, dismissalPolicy: show ? .after(Date.now.addingTimeInterval(12)) : .immediate)
            return
        }
        if activity?.activityState == .dismissed { dismissed = true; activity = nil }
        if activity?.activityState == .ended { activity = nil }
        if let activity { await activity.update(content); return }
        guard !dismissed, UIApplication.shared.applicationState == .active, id == batch else { return }
        do {
            activity = try Session.request(attributes: TransferAttributes(batch: id), content: content, pushType: nil)
        } catch { print("Claria download activity unavailable") }
    }
}
