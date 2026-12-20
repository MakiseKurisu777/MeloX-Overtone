import Foundation

struct MusicSourceOrder: Hashable {
    // Package manifests require nonempty IDs. The empty ID denotes the built-in catalog.
    static let netease = ""
    static let iTunesPreviews = "org.melox.itunes-previews"
    let ids: [String]

    init(preferred: String, enabled: [String]) {
        let first = enabled.contains(preferred) ? preferred : Self.netease
        var seen = Set<String>()
        // Offer the preview-only catalog last unless the listener explicitly chose it.
        let fullCatalogs = enabled.filter { $0 != Self.iTunesPreviews }
        let previews = enabled.contains(Self.iTunesPreviews) ? [Self.iTunesPreviews] : []
        ids = ([first, Self.netease] + fullCatalogs + previews).filter { seen.insert($0).inserted }
    }

    @MainActor
    func firstSongs<SongType>(
        search: (String) async throws -> [SongType]
    ) async throws -> [SongType] {
        var firstError: Error?
        var receivedResponse = false
        for id in ids {
            try Task.checkCancellation()
            do {
                let songs = try await search(id)
                try Task.checkCancellation()
                if !songs.isEmpty { return songs }
                receivedResponse = true
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                if firstError == nil { firstError = error }
            }
        }
        if !receivedResponse, let firstError { throw firstError }
        return []
    }
}
