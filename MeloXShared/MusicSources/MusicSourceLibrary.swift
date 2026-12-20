import Foundation
import Observation

@MainActor
@Observable
final class MusicSourceLibrary {
    static let shared = MusicSourceLibrary()
    private(set) var packages: [MusicSourcePackage] = []
    private(set) var disabled = Set(UserDefaults.standard.stringArray(forKey: "disabledMusicSources") ?? [])
    private(set) var preferredID = UserDefaults.standard.string(forKey: "preferredMusicSource") ?? MusicSourceOrder.netease
    private let directory = URL.applicationSupportDirectory.appending(path: "MusicSources")
    private(set) var builtInIDs: Set<String> = []

    private init() {
        let bundled = Bundle.main.urls(forResourcesWithExtension: "meisource", subdirectory: nil) ?? []
        packages = bundled.compactMap { try? MusicSourcePackage(url: $0) }
        builtInIDs = Set(packages.map(\.id))
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        packages += files.filter { $0.pathExtension == "meisource" }.compactMap { try? MusicSourcePackage(url: $0) }
        packages.sort { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending }
        if !enabled.contains(where: { $0.id == preferredID }) { setPreferred(MusicSourceOrder.netease) }
    }

    var enabled: [MusicSourcePackage] { packages.filter { !disabled.contains($0.id) } }

    var searchOrder: MusicSourceOrder { MusicSourceOrder(preferred: preferredID, enabled: enabled.map(\.id)) }

    func setPreferred(_ id: String) {
        guard id == MusicSourceOrder.netease || enabled.contains(where: { $0.id == id }) else { return }
        preferredID = id
        UserDefaults.standard.set(id, forKey: "preferredMusicSource")
    }

    func catalogSearch(_ query: String, kind: SearchKind, limit: Int, order: MusicSourceOrder,
                       api: NeteaseAPI) async throws -> SearchPayload {
        guard kind == .songs else { return try await api.search(query, kind: kind, limit: limit) }
        let songs = try await order.firstSongs { id in
            try await self.songs(matching: query, in: id, limit: limit, api: api)
        }
        return SearchPayload(songs: songs, albums: nil, artists: nil, playlists: nil, podcasts: nil)
    }

    func songs(matching query: String, in id: String, limit: Int, api: NeteaseAPI) async throws -> [Song] {
        if id == MusicSourceOrder.netease {
            return try await api.search(query, kind: .songs, limit: limit).songs ?? []
        }
        return try await search(query, in: id, limit: limit)
    }

    func setEnabled(_ value: Bool, id: String) {
        if value { disabled.remove(id) } else { disabled.insert(id) }
        if !value, preferredID == id { setPreferred(MusicSourceOrder.netease) }
        UserDefaults.standard.set(Array(disabled), forKey: "disabledMusicSources")
    }

    func install(_ package: MusicSourcePackage) throws {
        guard !packages.contains(where: { $0.id == package.id }) else { throw MusicSourceError("ALREADY_INSTALLED") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try package.data.write(to: file(for: package), options: .atomic)
        packages.append(package)
        setEnabled(true, id: package.id)
    }

    func remove(_ package: MusicSourcePackage) throws {
        try MusicSourceConfiguration.save([:], for: package)
        try FileManager.default.removeItem(at: file(for: package))
        packages.removeAll { $0.id == package.id }
        if preferredID == package.id { setPreferred(MusicSourceOrder.netease) }
    }

    private func search(_ query: String, in id: String, limit: Int) async throws -> [Song] {
        let package = try package(id: id)
        let page = try await MusicSourceOperation.run("catalog.search", parameters: [
            "type": "track", "query": query, "limit": limit, "offset": 0
        ], package: package)
        guard let items = page["items"] as? [[String: Any]] else { throw MusicSourceError("INVALID_RESPONSE") }
        var seen = Set<String>()
        let songs: [Song] = items.compactMap { item in
            let track = item["track"] as? [String: Any] ?? item
            guard let trackID = track["trackId"] as? String, seen.insert(trackID).inserted,
                  let title = track["title"] as? String else { return nil }
            let ref = MusicSourceTrackID(packageID: package.id, trackID: trackID, providerID: package.manifest.providerId)
            let names = track["artists"] as? [String] ?? (track["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
            let album = track["album"] as? String ?? (track["album"] as? [String: Any])?["title"] as? String
            let art = (track["artworkUrl"] as? String).flatMap(URL.init(string:)).flatMap { package.manifest.allows($0) ? $0.absoluteString : nil }
            return Song(id: ref.songID, name: title, artists: names.map { Artist(id: ref.songID, name: $0) },
                        album: Album(id: ref.songID, name: album ?? "", picURL: art),
                        durationMS: track["durationMs"] as? Int ?? 0,
                        isrc: track["isrc"] as? String ?? (track["externalIds"] as? [String: String])?["isrc"],
                        musicSource: ref)
        }
        return Array(songs.prefix(limit))
    }

    func resolve(_ ref: MusicSourceTrackID) async throws -> PlaybackSource {
        let package = try package(id: ref.packageID)
        let response = try await MusicSourceOperation.run("playback.resolve", parameters: [
            "trackId": ref.trackID, "quality": "standard"
        ], package: package)
        guard let uri = response["uri"] as? String else { throw MusicSourceError("UNAVAILABLE") }
        let url: URL
        if uri.hasPrefix("asset://") { url = try package.asset(uri) }
        else if let remote = URL(string: uri), package.manifest.allows(remote) { url = remote }
        else { throw MusicSourceError("PERMISSION_DENIED") }
        return PlaybackSource(url: url, bitrate: nil, format: url.pathExtension, headers: response["headers"] as? [String: String] ?? [:])
    }

    private func package(id: String) throws -> MusicSourcePackage {
        guard let package = enabled.first(where: { $0.id == id }) else { throw MusicSourceError("MISSING_PROVIDER") }
        return package
    }

    private func file(for package: MusicSourcePackage) -> URL {
        directory.appending(path: package.digest + ".meisource")
    }
}
