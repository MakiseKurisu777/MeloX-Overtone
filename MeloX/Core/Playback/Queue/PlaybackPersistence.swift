import Foundation
#if CLARIA_PAD18
import Synchronization
#endif

nonisolated struct PlaybackSnapshot: Codable, Sendable {
    let queue: [Song]
    let currentIndex: Int
    var progress: TimeInterval
    let repeatMode: String
    let isShuffled: Bool
    let shuffledOrder: [Int]
    let albumTrackCount: Int?
    let volume: Double
    let historySourceID: Int?
    let heartModeEnabled: Bool?
    let autoplayEnabled: Bool?
    let autoMixEnabled: Bool?
    let queueModeIndicator: String?
}

// Keep queue writes, position checkpoints and clear operations in playback order.
nonisolated final class PlaybackPersistence: @unchecked Sendable {
    private enum Key {
        static let snapshot = "player.playbackSnapshot"
        static let position = "player.playbackPosition"
    }

    private struct Position: Codable {
        let songID: Int
        let index: Int
        let progress: TimeInterval
    }

    #if CLARIA_PAD18
    private var usingFile = true
    private let checkpoint = URL.applicationSupportDirectory.appending(path:"Pad18-position.json")
    private func writeCheckpoint(_ bytes: Data) throws {
        try FileManager.default.createDirectory(at:checkpoint.deletingLastPathComponent(),withIntermediateDirectories:true)
        try bytes.write(to:checkpoint,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
    #endif
    private let defaults: UserDefaults
    private let writer = DispatchQueue(label: "claria.playback.persistence", qos: .utility)

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> PlaybackSnapshot? {
        writer.sync {
            guard let data = defaults.data(forKey: Key.snapshot),
                  var snapshot = try? JSONDecoder().decode(PlaybackSnapshot.self, from: data) else { return nil }
            #if CLARIA_PAD18
            let file = try? Data(contentsOf:checkpoint)
            let position = file?.isEmpty == false ? file : defaults.data(forKey:Key.position)
            #else
            let position = defaults.data(forKey:Key.position)
            #endif
            if let bytes = position,
               let mark = try? JSONDecoder().decode(Position.self, from: bytes),
               snapshot.currentIndex == mark.index, snapshot.queue.indices.contains(mark.index),
               snapshot.queue[mark.index].id == mark.songID {
                snapshot.progress = mark.progress
            }
            return snapshot
        }
    }

    func save(_ snapshot: PlaybackSnapshot) {
        writer.async { [self] in
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            #if CLARIA_PAD18
            try? writeCheckpoint(Data())
            #endif
            defaults.removeObject(forKey: Key.position)
            defaults.set(data, forKey: Key.snapshot)
        }
    }

    func savePosition(songID: Int, index: Int, progress: TimeInterval) {
        writer.async { [self] in
            let mark = Position(songID: songID, index: index, progress: progress)
            guard let data = try? JSONEncoder().encode(mark) else { return }
            #if CLARIA_PAD18
            let legacy=PadLog.legacy.load(ordering:.relaxed)
            PadLog.measure("checkpoint") {
                do {
                    if legacy {
                        if usingFile { try writeCheckpoint(Data()); usingFile=false }
                        defaults.set(data,forKey:Key.position)
                    } else {
                        try writeCheckpoint(data)
                        usingFile=true
                    }
                } catch {
                    PadLog.event("checkpoint_error code=\((error as NSError).code)")
                    defaults.set(data,forKey:Key.position)
                }
            }
            #else
            defaults.set(data, forKey: Key.position)
            #endif
        }
    }

    func clear() {
        writer.async { [self] in
            #if CLARIA_PAD18
            try? writeCheckpoint(Data())
            #endif
            defaults.removeObject(forKey: Key.position)
            defaults.removeObject(forKey: Key.snapshot)
        }
    }
}
