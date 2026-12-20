import Foundation

/// Keeps the first comments page in memory so opening the player's comments
/// page shows content at once instead of the loading placeholder.
enum SongCommentsCache {
    private struct Entry {
        let page: SongCommentsResponse.Page
        let storedAt: Date
    }

    private nonisolated(unsafe) static var entries: [String: Entry] = [:]

    private static func key(threadID: String, sort: SongCommentSort) -> String {
        "\(threadID)|\(sort.rawValue)"
    }

    static func page(
        threadID: String,
        sort: SongCommentSort,
        maxAge: TimeInterval = 300
    ) -> SongCommentsResponse.Page? {
        let key = key(threadID: threadID, sort: sort)
        guard let entry = entries[key],
              Date().timeIntervalSince(entry.storedAt) < maxAge else {
            return nil
        }
        return entry.page
    }

    static func store(
        _ page: SongCommentsResponse.Page,
        threadID: String,
        sort: SongCommentSort
    ) {
        entries[key(threadID: threadID, sort: sort)] = Entry(page: page, storedAt: Date())
    }

    static func remove(threadID: String) {
        entries = entries.filter { !$0.key.hasPrefix("\(threadID)|") }
    }
}