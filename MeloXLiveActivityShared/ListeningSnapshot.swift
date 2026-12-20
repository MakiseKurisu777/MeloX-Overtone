import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

nonisolated struct TrackLabel: Codable, Hashable, Sendable {
    let title: String
    let artist: String
}

nonisolated struct WidgetLyric: Codable, Sendable {
    let start: Double
    let text: String
}

nonisolated struct ListeningSnapshot: Codable, Sendable {
    let song: TrackLabel
    let queue: [TrackLabel]
    let playing: Bool
    let position: Double
    let duration: Double
    let date: Date
    var artwork: Data?
    var lines: [WidgetLyric]? = nil

    func elapsed(at now: Date) -> Double {
        let t = position + (playing ? max(0, now.timeIntervalSince(date)) : 0)
        return duration > 0 ? min(duration, t) : t
    }

    func lyric(at now: Date) -> String? {
        guard !playing || active(at: now) else { return nil }
        let time = elapsed(at: now)
        guard let cue = lines?.last(where: { $0.start <= time + 0.01 }),
              time - cue.start < 16 else { return nil }
        return cue.text
    }

    func transitions(after now: Date) -> [Date] {
        guard playing, let lines else { return [] }
        let stop = end ?? date.addingTimeInterval(600)
        var dates = [Date]()
        for (i, line) in lines.enumerated() {
            let start = date.addingTimeInterval(line.start - position)
            if start > now && start < stop { dates.append(start) }
            let expiry = start.addingTimeInterval(16)
            if expiry > now && expiry < stop &&
                (i + 1 == lines.count || lines[i + 1].start > line.start + 16) {
                dates.append(expiry)
            }
        }
        return dates
    }

    var end: Date? {
        guard playing, duration > 0, duration.isFinite, position >= 0 else { return nil }
        return date.addingTimeInterval(max(0, duration - position))
    }
    func active(at now: Date) -> Bool {
        playing && now < (end ?? date.addingTimeInterval(600))
    }
}

nonisolated struct TransferSnapshot: Codable, Hashable, Sendable {
    let title: String
    let completed: Int
    let remaining: Int
    let failed: Int
    let cancelled: Int
    let running: Int
    let fraction: Double?
    let rate: Int64
    let saved: Int
    let date: Date

    func fresh(at now: Date) -> Bool {
        !finished && now.timeIntervalSince(date) < 90
    }
    var total: Int { completed + remaining + failed + cancelled }
    var finished: Bool { remaining == 0 }
    var percent: Int? {
        guard let fraction, fraction.isFinite else { return nil }
        return Int(min(finished ? 100 : 99, max(0, fraction * 100)))
    }
    var status: String {
        if !finished { return running > 0 ? "正在下载" : "等待下载" }
        if failed > 0 { return "有下载失败" }
        if cancelled > 0 { return "下载已取消" }
        return completed > 0 ? "下载完成" : "离线音乐"
    }
    var detail: String {
        if finished {
            return ["已完成 \(completed) 首", failed > 0 ? "失败 \(failed)" : "",
                    cancelled > 0 ? "取消 \(cancelled)" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return "完成 \(completed)/\(total) · 并行 \(running)"
    }
    var speed: String {
        if rate <= 0 { return "—" }
        return rate >= 1_000_000 ? String(format: "%.1f MB/s", Double(rate)/1_000_000) : "\(max(1, rate/1000)) KB/s"
    }
}

#if os(iOS)
nonisolated struct TransferAttributes: ActivityAttributes {
    typealias ContentState = TransferSnapshot
    let batch: UUID
}

nonisolated enum ClariaCache {
    static var directory: URL? {
        MusicWidgetGroup.selected?.root.appendingPathComponent("Claria/Widgets-v1", isDirectory: true)
    }
    enum File: String { case player, downloads }
    static func read<T: Decodable>(_ file: File) -> T? {
        guard let url = directory?.appendingPathComponent(file.rawValue),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 256_000,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    static func save<T: Encodable>(_ value: T?, to file: File) throws {
        let data = try value.map { try JSONEncoder().encode($0) }
        try saveData(data, to: file)
    }
    /// Writes an already-encoded snapshot. Kept separate so callers can encode
    /// on the main actor and move the disk I/O to a background queue.
    static func saveData(_ data: Data?, to file: File) throws {
        guard let directory else { return }
        let url = directory.appendingPathComponent(file.rawValue)
        if let data {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } else if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
#endif
