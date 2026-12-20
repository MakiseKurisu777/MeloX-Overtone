// Compile with MusicSourceOrder.swift and MusicPlaybackRoute.swift.
import Foundation

private enum Failure: Error { case original, unavailable }

struct MusicSourceTrackID {
    let packageID: String
    let trackID: String
    let providerID: String?
}

struct Artist { let name: String }
struct Song {
    var id = 1
    var name = "Same Title"
    var artists = [Artist(name: "Same Artist")]
    var isrc: String?
    var musicSource: MusicSourceTrackID?
    var isPodcastProgram = false
}
struct PlaybackSource { let location: String }

@MainActor final class NeteaseAPI {
    var details: [Song] = []
    func songDetails(ids: [Int]) async throws -> [Song] { details.filter { ids.contains($0.id) } }
    func playbackSource(for song: Song) async throws -> PlaybackSource { PlaybackSource(location: "native/\(song.id)") }
}

@MainActor final class MusicSourceLibrary {
    struct Manifest { let providerId: String }
    struct Package {
        let id: String
        let manifest: Manifest
        init(_ id: String, provider: String) {
            self.id = id
            manifest = Manifest(providerId: provider)
        }
    }
    static let shared = MusicSourceLibrary()
    var enabled: [Package] = []
    var packages: [Package] { enabled }
    var results: [String: [Song]] = [:]
    var searched: [String] = []
    var resolved: [String] = []
    var afterSearch: (() -> Void)?
    var searchOrder: MusicSourceOrder { .init(preferred: "", enabled: enabled.map(\.id)) }

    func songs(matching query: String, in id: String, limit: Int, api: NeteaseAPI) async throws -> [Song] {
        searched.append(id)
        afterSearch?()
        return results[id] ?? []
    }
    func resolve(_ ref: MusicSourceTrackID) async throws -> PlaybackSource {
        let location = ref.packageID + "/" + ref.trackID
        resolved.append(location)
        return PlaybackSource(location: location)
    }
}

@main @MainActor struct RoutingChecks {
    static let code = "USABC2600001"
    static let library = MusicSourceLibrary.shared

    static func main() async throws {
        try await checkSearchOrder()
        try await checkRecordingMatches()
        try await checkProviderIDsAndCancellation()
        print("Music source routing checks passed")
    }

    static func checkSearchOrder() async throws {
        let preview = MusicSourceOrder.iTunesPreviews
        let enabled = [preview, "B", "A", "A"]
        let order = MusicSourceOrder(preferred: "A", enabled: enabled)
        precondition(order.ids == ["A", "", "B", preview])
        precondition(MusicSourceOrder(preferred: "disabled", enabled: enabled).ids == ["", "B", "A", preview])
        precondition(MusicSourceOrder(preferred: preview, enabled: enabled).ids.first == preview)
        var visited: [String] = []
        let songs: [Int] = try await order.firstSongs { id in
            visited.append(id)
            if id == "A" { throw Failure.unavailable }
            return id == "B" ? [1] : []
        }
        precondition(visited == ["A", "", "B"] && songs == [1])
        visited.removeAll()
        do {
            let _: [Int] = try await order.firstSongs { id in visited.append(id); throw CancellationError() }
            preconditionFailure("Cancelled query returned results")
        } catch is CancellationError { precondition(visited == ["A"]) }
        do {
            let _: [Int] = try await order.firstSongs { _ in throw Failure.unavailable }
            preconditionFailure("All sources failed")
        } catch Failure.unavailable {}
    }

    static func track(_ package: String, _ id: String, _ isrc: String?) -> Song {
        Song(id: -1, isrc: isrc, musicSource: MusicSourceTrackID(packageID: package, trackID: id, providerID: package))
    }

    static func checkRecordingMatches() async throws {
        let api = NeteaseAPI()
        let preview = MusicSourceOrder.iTunesPreviews
        library.enabled = [.init("A", provider: "A"), .init("B", provider: "B"), .init(preview, provider: "preview")]
        // None of the search metadata, including the artist and title, distinguishes these recordings.
        library.results = ["A": [track("A", "live", "USABC2600002"), track("A", "missing-code", nil)],
                           "B": [track("B", "studio", " us-abc-26-00001 ")],
                           preview: [track(preview, "clip", code)]]
        api.details = [Song(isrc: code)]
        let song = Song()
        let route = MusicPlaybackRoute()
        let original = try await route.resolve(song, api: api, recoveringFrom: nil, isCurrent: { true }) {
            PlaybackSource(location: "original")
        }
        precondition(original.location == "original" && library.searched.isEmpty)
        let recovered = try await route.resolve(song, api: api, recoveringFrom: nil, isCurrent: { true }) {
            throw Failure.original
        }
        precondition(recovered.location == "B/studio" && route.usedAlternative)
        precondition(library.searched == ["A", "B"] && library.resolved == ["B/studio"])
        precondition(!route.canRecover(song))
        do {
            _ = try await route.resolve(song, api: api, recoveringFrom: Failure.original, isCurrent: { true }) {
                preconditionFailure("Retried an exhausted recording")
            }
            preconditionFailure("Repeated a failed alternative")
        } catch Failure.original {}
        precondition(library.searched == ["A", "B"])
        precondition(!MusicPlaybackRoute().canRecover(Song(id: -4)))
        precondition(!MusicPlaybackRoute().canRecover(Song(isPodcastProgram: true)))

        // A native search hit can carry its ISRC only in the detail response.
        library.results = ["": [Song(id: 2)]]
        api.details = [Song(id: 2, isrc: code)]
        let native = try await MusicPlaybackRoute().resolve(track("A", "studio", code), api: api,
            recoveringFrom: Failure.original, isCurrent: { true }) { preconditionFailure() }
        precondition(native.location == "native/2")

        api.details.removeAll()
        library.searched.removeAll()
        do {
            _ = try await MusicPlaybackRoute().resolve(Song(isrc: "invalid"), api: api,
                recoveringFrom: Failure.original, isCurrent: { true }) { preconditionFailure() }
            preconditionFailure("Switched without a recording identifier")
        } catch Failure.original { precondition(library.searched.isEmpty) }
    }

    static func checkProviderIDsAndCancellation() async throws {
        let api = NeteaseAPI()
        library.enabled = [.init("A2", provider: "A")]
        let mirror = try await MusicPlaybackRoute().resolve(track("A", "exact-id", nil), api: api,
            recoveringFrom: Failure.original, isCurrent: { true }) { preconditionFailure() }
        precondition(mirror.location == "A2/exact-id")
        library.resolved.removeAll()
        var current = true
        library.results = ["A2": [track("A2", "late", code)]]
        library.afterSearch = { current = false }
        do {
            _ = try await MusicPlaybackRoute().resolve(Song(isrc: code), api: api,
                recoveringFrom: Failure.original, isCurrent: { current }) { preconditionFailure() }
            preconditionFailure("An old request resolved after changing songs")
        } catch is CancellationError { precondition(library.resolved.isEmpty) }
    }
}
