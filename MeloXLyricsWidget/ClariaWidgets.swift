import SwiftUI
import WidgetKit
import UIKit

private struct MusicEntry: TimelineEntry {
    let date: Date
    let music: ListeningSnapshot?
    let downloads: TransferSnapshot?
    var playing: Bool { music?.active(at: date) == true }
}

private struct MusicTimeline: TimelineProvider {
    var includeLyrics = false
    func placeholder(in context: Context) -> MusicEntry {
        let date = Date()
        let song = TrackLabel(title: "海岸信号", artist: "白昼乐队")
        let queue = [TrackLabel(title: "微光慢行", artist: "陈夏"), TrackLabel(title: "岛屿来信", artist: "南风"),
                     TrackLabel(title: "凌晨四点", artist: "周远")]
        let player = ListeningSnapshot(song: song, queue: queue, playing: true, position: 63, duration: 239, date: date,
                                       lines: [WidgetLyric(start: 61, text: "沿着海风，听见你的回声")])
        let files = TransferSnapshot(title: "微光慢行", completed: 3, remaining: 5, failed: 0, cancelled: 0,
                                     running: 2, fraction: 0.45, rate: 0, saved: 128, date: date)
        return MusicEntry(date: date, music: player, downloads: files)
    }

    func getSnapshot(in context: Context, completion: @escaping (MusicEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : read())
    }

    private func read() -> MusicEntry {
        MusicEntry(date: .now, music: ClariaCache.read(.player), downloads: ClariaCache.read(.downloads))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MusicEntry>) -> Void) {
        let first = read()
        let now = first.date
        var dates: Set<Date> = [now]
        if let music = first.music, music.playing {
            if includeLyrics && [.systemMedium, .systemLarge, .accessoryRectangular].contains(context.family) {
                dates.formUnion(music.transitions(after: now))
            }
            dates.insert(music.end ?? music.date.addingTimeInterval(600))
        }
        if let files = first.downloads, !files.finished { dates.insert(files.date.addingTimeInterval(90)) }
        let entries = dates.filter { $0 >= now }.sorted().map {
            MusicEntry(date: $0, music: first.music, downloads: first.downloads)
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(1800))))
    }
}

private enum MusicTile: String {
    case playing = "now-playing", queue, offline = "downloads", shortcuts = "recognize"
    var url: URL { URL(string: "claria-player://" + rawValue)! }
    var accent: Color {
        switch self {
        case .playing: .pink
        case .queue: .indigo
        case .offline: .mint
        case .shortcuts: .orange
        }
    }
    var icon: String {
        switch self {
        case .playing: "waveform"
        case .queue: "list.bullet"
        case .offline: "arrow.down.circle.fill"
        case .shortcuts: "waveform.badge.mic"
        }
    }
}

private struct MusicCard: View {
    let entry: MusicEntry
    let tile: MusicTile
    @Environment(\.widgetFamily) var family
    @Environment(\.widgetRenderingMode) var rendering
    private var small: Bool { family == .systemSmall }
    private var lock: Bool { [.accessoryCircular, .accessoryRectangular, .accessoryInline].contains(family) }
    private var playbackLabel: String {
        if entry.playing { return "正在播放" }
        return entry.music?.playing == true ? "最近播放" : "已暂停"
    }
    private var art: UIImage? {
        guard let bytes = entry.music?.artwork else { return nil }
        return UIImage(data: bytes)
    }
    private var freshDownload: Bool {
        guard let files = entry.downloads else { return false }
        return files.fresh(at: entry.date)
    }

    var body: some View {
        Group {
            if lock { accessory }
            else {
                Group {
                    switch tile {
                    case .playing: player
                    case .queue: upcoming
                    case .offline: offline
                    case .shortcuts: shortcuts
                    }
                }
                .foregroundStyle(rendering == .fullColor ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .widgetURL(tile.url)
        .containerBackground(for: .widget) {
            if !lock {
                ZStack {
                    Color(red: 0.055, green: 0.06, blue: 0.105)
                    if tile == .playing, let art {
                        Image(uiImage: art).resizable().scaledToFill()
                            .blur(radius: small ? 0 : 20).opacity(small ? 0.88 : 0.45)
                            .privacySensitive()
                    } else {
                        RadialGradient(colors: [tile.accent.opacity(0.68), .clear], center: .topTrailing,
                                       startRadius: 0, endRadius: 245)
                    }
                    LinearGradient(colors: [.black.opacity(0.22), .black.opacity(small ? 0.33 : 0.08), .black.opacity(small ? 0.96 : 0.48)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
        }
    }

    @ViewBuilder private var accessory: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                if tile == .playing && entry.music != nil {
                    TransportKey(action: entry.playing ? .pause : .play, side: 34)
                } else if tile == .offline, freshDownload, let fraction = entry.downloads?.fraction {
                    Gauge(value: fraction) { Image(systemName: tile.icon) }.gaugeStyle(.accessoryCircularCapacity)
                } else { Image(systemName: tile.icon).font(.title3) }
            }.accessibilityLabel(tile == .shortcuts ? "听歌识曲" : tile == .offline ? "下载管理" : entry.playing ? "暂停" : "播放")
        case .accessoryInline:
            Label(entry.music?.song.title ?? "打开 Claria", systemImage: entry.playing ? "waveform" : "music.note").privacySensitive()
        default:
            VStack(alignment: .leading, spacing: 2) {
                if tile == .offline {
                    Label(freshDownload ? "下载中" : "离线音乐", systemImage: tile.icon).font(.caption.bold())
                    if let files = entry.downloads {
                        Text(freshDownload ? files.detail : "已下载 \(files.saved) 首").font(.headline)
                        if freshDownload, let fraction = files.fraction { ProgressView(value: fraction) }
                    } else { Text("打开下载管理") }
                } else if tile == .queue {
                    Label("接下来", systemImage: tile.icon).font(.caption.bold())
                    Text(entry.music?.queue.first?.title ?? "查看队列").font(.headline)
                    Text(entry.music?.queue.first?.artist ?? "Claria").font(.caption)
                } else if let music = entry.music {
                    Text(music.song.title).font(.caption.bold()).minimumScaleFactor(0.85).privacySensitive()
                    if let lyric = music.lyric(at: entry.date) {
                        Text(lyric).font(.caption2).lineLimit(2)
                            .opacity(0.84).privacySensitive()
                    }
                } else { Label("打开 Claria", systemImage: tile.icon) }
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).privacySensitive(tile != .playing)
        }
    }

    @ViewBuilder private var player: some View {
        if let music = entry.music {
            if small {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Image(systemName: entry.playing ? "waveform" : "music.note")
                        Text(playbackLabel)
                    }.font(.caption2.bold()).padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.48), in: Capsule())
                    Spacer(minLength: 1)
                    Text(music.song.title).font(.headline.bold()).lineLimit(1).minimumScaleFactor(0.78)
                        .shadow(radius: 4).privacySensitive()
                    Text(music.song.artist).font(.caption2).lineLimit(1).opacity(0.84).privacySensitive()
                    track(music)
                    MusicControls(playing: entry.playing, includeSeek: false, size: 32)
                }
            } else if family == .systemLarge {
                largePlayer(music)
            } else {
                GeometryReader { geo in
                    let side = min(geo.size.height, geo.size.width * 0.41)
                    HStack(spacing: geo.size.width < 280 ? 12 : 16) {
                        album(side: side, shape: ContainerRelativeShape())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(music.song.title)
                                .font(.system(size: 17, weight: .bold, design: .rounded))
                                .lineLimit(1).minimumScaleFactor(0.78).privacySensitive()
                            Text(music.song.artist).font(.caption).lineLimit(1).opacity(0.78).privacySensitive()
                            Spacer(minLength: 0)
                            lyricLink(music, expanded: false)
                            Spacer(minLength: 0)
                            MusicControls(playing: entry.playing, includeSeek: false,
                                          size: geo.size.height < 120 ? 32 : 38)
                                .layoutPriority(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(width: geo.size.width, height: geo.size.height)
                }
            }
        } else {
            VStack(alignment: .leading) {
                Label("Claria", systemImage: "waveform").font(.headline)
                Spacer()
                empty("开始听歌")
            }
        }
    }

    private func album<S: Shape>(side: CGFloat, shape: S) -> some View {
        ZStack {
            if let art { Image(uiImage: art).resizable().scaledToFill() }
            else {
                LinearGradient(colors: [.pink, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.largeTitle)
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay(shape.stroke(.white.opacity(0.15), lineWidth: 0.6))
        .shadow(color: .black.opacity(0.26), radius: 7, y: 4)
        .privacySensitive()
    }

    private func lyricLink(_ music: ListeningSnapshot, expanded: Bool) -> some View {
        let line = music.lyric(at: entry.date)
        return Link(destination: URL(string: "claria-player://lyrics")!) {
            HStack(spacing: 5) {
                if line == nil { Image(systemName: entry.playing ? "waveform" : "pause.fill").font(.caption2) }
                Text(line ?? playbackLabel)
                    .font(.system(size: expanded ? 19 : 13, weight: .semibold))
                    .lineLimit(2).minimumScaleFactor(0.84)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .privacySensitive()
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func track(_ music: ListeningSnapshot) -> some View {
        if music.duration > 0 {
            Link(destination: MusicTile.playing.url) {
                Group {
                    if entry.playing, let end = music.end {
                        ProgressView(timerInterval: end.addingTimeInterval(-music.duration)...end, countsDown: false)
                            .labelsHidden()
                    } else {
                        ProgressView(value: min(1, max(0, music.elapsed(at: entry.date) / music.duration)))
                    }
                }.tint(.white).frame(height: small ? 7 : 12).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("打开播放器调整进度")
        }
    }

    private func largePlayer(_ music: ListeningSnapshot) -> some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    album(side: min(102, geo.size.height * 0.30),
                          shape: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    VStack(alignment: .leading, spacing: 5) {
                        Label(playbackLabel, systemImage: "waveform").font(.caption.bold()).opacity(0.78)
                        Text(music.song.title).font(.title3.bold()).lineLimit(2).minimumScaleFactor(0.8)
                        Text(music.song.artist).font(.caption).lineLimit(1).opacity(0.8)
                    }.privacySensitive()
                }
                Spacer(minLength: 0)
                lyricLink(music, expanded: true)
                Spacer(minLength: 0)
                track(music)
                MusicControls(playing: entry.playing, includeSeek: music.duration > 0, size: 42)
                if let first = music.queue.first {
                    Link(destination: MusicTile.queue.url) {
                        HStack {
                            Image(systemName: "music.note.list")
                            Text("接下来").opacity(0.72)
                            Text(first.title).bold().lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                        }
                        .font(.caption).padding(11).background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
                    }.buttonStyle(.plain).privacySensitive()
                }
            }.frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var upcoming: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("接下来", systemImage: "music.note.list").font(.subheadline.bold()).widgetAccentable()
            if let songs = entry.music?.queue, !songs.isEmpty {
                ForEach(Array(songs.prefix(family == .systemLarge ? 5 : 3).enumerated()), id: \.offset) { i, song in
                    HStack(spacing: 10) {
                        Text(String(format: "%02d", i+1)).font(.caption2.monospacedDigit().bold()).opacity(0.6)
                        if family == .systemLarge {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title).font(.headline)
                                Text(song.artist).font(.caption).opacity(0.7)
                            }
                        } else {
                            Text(song.title).font(.subheadline.weight(.semibold)).layoutPriority(1)
                            Spacer(minLength: 4)
                            Text(song.artist).font(.caption).opacity(0.72)
                        }
                    }.lineLimit(1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            } else { Spacer(); empty("暂无待播歌曲") }
        }.privacySensitive()
    }

    private var offline: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(freshDownload ? "正在下载" : "离线音乐", systemImage: tile.icon).font(.caption.bold())
                Spacer(minLength: 1)
                if let files = entry.downloads, freshDownload, let pc = files.percent {
                    Text("\(pc)%").font(.caption.bold().monospacedDigit())
                }
            }.widgetAccentable()
            Spacer(minLength: 0)
            if let files = entry.downloads {
                if freshDownload {
                    Text(files.title).font(.headline).lineLimit(1).privacySensitive()
                    if let fraction = files.fraction { ProgressView(value: fraction).tint(.mint) }
                    Text("已完成 \(files.completed)/\(files.total)").font(.caption)
                    if files.failed > 0 { Text("失败 \(files.failed) 首").font(.caption2) }
                } else {
                    Text("\(files.saved)").font(.system(size: 37, weight: .bold, design: .rounded)).minimumScaleFactor(0.66)
                    Text(files.finished ? "首已下载" : "首已保存 · 待更新").font(.caption)
                }
                if !small {
                    HStack { Text("上次同步"); Text(files.date, style: .time); Spacer(); Text("下载管理 ↗") }
                        .font(.caption2).opacity(0.75)
                }
            } else { empty("下载管理") }
        }
    }

    private func empty(_ action: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(action).font(.headline)
            Text(ClariaCache.directory == nil ? "检查共享签名" : "轻点打开 Claria").font(.caption2).opacity(0.8)
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading) {
            Text("Claria").font(.headline.bold())
            Spacer()
            HStack(spacing: 4) {
                shortcut("识曲", "waveform.badge.mic", .shortcuts)
                shortcut("播放页", "play.circle.fill", .playing)
                shortcut("队列", "music.note.list", .queue)
                shortcut("下载", "arrow.down.circle.fill", .offline)
            }
        }
    }

    private func shortcut(_ title: String, _ symbol: String, _ target: MusicTile) -> some View {
        Link(destination: target.url) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.title2).frame(width: 44, height: 44)
                    .background(.white.opacity(0.15), in: Circle())
                Text(title).font(.caption)
            }.frame(maxWidth: .infinity)
        }
    }
}

struct ClariaPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Claria.Playing", provider: MusicTimeline(includeLyrics: true)) { MusicCard(entry: $0, tile: .playing) }
            .configurationDisplayName("正在播放").description("桌面查看歌词、切歌和播放暂停。锁屏矩形显示歌名和歌词。")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}

struct ClariaQueueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Claria.Queue", provider: MusicTimeline()) { MusicCard(entry: $0, tile: .queue) }
            .configurationDisplayName("接下来").description("查看接下来要听的歌，轻点打开播放队列。")
            .supportedFamilies([.systemMedium, .systemLarge, .accessoryRectangular])
    }
}

struct ClariaOfflineWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Claria.Offline", provider: MusicTimeline()) { MusicCard(entry: $0, tile: .offline) }
            .configurationDisplayName("离线音乐").description("查看本地歌曲数量或最近的下载进度。")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct ClariaQuickWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Claria.Quick", provider: MusicTimeline()) { MusicCard(entry: $0, tile: .shortcuts) }
            .configurationDisplayName("音乐捷径").description("锁屏直达听歌识曲，桌面快速打开常用功能。")
            .supportedFamilies([.systemMedium, .accessoryCircular])
    }
}
