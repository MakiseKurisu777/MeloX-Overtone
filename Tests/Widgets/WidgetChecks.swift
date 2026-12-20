import Foundation

@main
enum WidgetChecks {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let song = TrackLabel(title: "海岸信号", artist: "白昼乐队")
        let next = TrackLabel(title: "微光慢行", artist: "陈夏")
        func playback(_ playing: Bool, _ position: Double, _ duration: Double) -> ListeningSnapshot {
            ListeningSnapshot(song: song, queue: [next], playing: playing, position: position,
                              duration: duration, date: now, artwork: Data(count: 64_000))
        }
        let timed = playback(true, 70, 120)
        precondition(timed.active(at: now.addingTimeInterval(49)))
        precondition(!timed.active(at: now.addingTimeInterval(50)))
        precondition(!playback(false, 10, 120).active(at: now))
        precondition(!playback(true, 120, 120).active(at: now))
        precondition(!playback(true, 10, 0).active(at: now.addingTimeInterval(600)))
        let snapshot = try JSONEncoder().encode(timed)
        precondition(snapshot.count < 256_000)
        let restored = try JSONDecoder().decode(ListeningSnapshot.self, from: snapshot)
        precondition(restored.song == song && restored.queue.first == next && restored.artwork == timed.artwork)

        // Decoding the previous version still works when the optional lyric field is absent.
        precondition(restored.lines == nil)
        var singing = playback(true, 70, 120)
        singing.lines = [
            WidgetLyric(start: 69, text: "A"),
            WidgetLyric(start: 75, text: "B"),
            WidgetLyric(start: 100, text: "C"),
            WidgetLyric(start: 130, text: "outside")
        ]
        precondition(singing.lyric(at: now) == "A")
        precondition(singing.lyric(at: now.addingTimeInterval(5)) == "B")
        precondition(singing.lyric(at: now.addingTimeInterval(21)) == nil)
        precondition(singing.lyric(at: now.addingTimeInterval(30)) == "C")
        precondition(singing.lyric(at: now.addingTimeInterval(50)) == nil)
        precondition(singing.transitions(after: now).map { $0.timeIntervalSince(now) } == [5, 21, 30, 46])
        var paused = playback(false, 77, 120)
        paused.lines = singing.lines
        precondition(paused.transitions(after: now).isEmpty)
        precondition(paused.lyric(at: now.addingTimeInterval(60)) == "B")
        var jump = playback(true, 102, 120)
        jump.lines = singing.lines
        precondition(jump.lyric(at: now) == "C")
        precondition(jump.elapsed(at: now.addingTimeInterval(50)) == 120)
        precondition(jump.transitions(after: now).allSatisfy { $0 < jump.end! })
        let decoded = try JSONDecoder().decode(ListeningSnapshot.self, from: JSONEncoder().encode(jump))
        precondition(decoded.lyric(at: now) == "C")
        print("Timed lyrics, pause, seek, end and old cache checks passed")

        func download(_ remaining: Int, _ fraction: Double?, failed: Int = 0, cancelled: Int = 0) -> TransferSnapshot {
            TransferSnapshot(title: String(repeating: "歌", count: 64), completed: 3, remaining: remaining,
                             failed: failed, cancelled: cancelled, running: min(remaining, 2), fraction: fraction,
                             rate: 650_000, saved: 128, date: now)
        }
        let active = download(5, 0.45)
        precondition(active.total == 8 && active.percent == 45 && active.speed == "650 KB/s")
        precondition(active.fresh(at: now) && !active.fresh(at: now.addingTimeInterval(90)))
        precondition(download(2, nil).percent == nil)
        precondition(download(2, 1).percent == 99)
        precondition(download(0, 1).status == "下载完成")
        precondition(download(0, 1, failed: 1).status == "有下载失败")
        precondition(download(0, 1, cancelled: 1).status == "下载已取消")
        let mixed = download(0, 1, failed: 1, cancelled: 2)
        precondition(mixed.total == 6 && mixed.detail.contains("取消 2") && mixed.detail.contains("失败 1"))
        let payload = try JSONEncoder().encode(active)
        precondition(payload.count < 3500)
        precondition(!String(decoding: snapshot, as: UTF8.self).contains("cookie"))
        let groupA = try PropertyListSerialization.data(fromPropertyList: ["Entitlements":["com.apple.security.application-groups":["group.y","group.x"]]],format:.xml,options:0)
        let groupB = try PropertyListSerialization.data(fromPropertyList: ["Entitlements":["com.apple.security.application-groups":["group.x"]]],format:.xml,options:0)
        precondition(MusicWidgetGroup.candidates(preferred: "group.z", host: groupA, widget: groupB) == ["group.x"])
        print("Playback, queue, transfers, archive and group tests passed. Activity payload \(payload.count) bytes.")
    }
}
