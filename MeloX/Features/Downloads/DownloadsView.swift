import SwiftUI

struct DownloadsView: View {
    @Environment(DownloadStore.self) private var downloads
    @Environment(PlayerStore.self) private var player
    @Environment(AppSettings.self) private var settings

    @AppStorage("claria.downloadLive") private var liveDownloads = true
    @State private var showsClearConfirmation = false

    var body: some View {
        @Bindable var settings = settings

        @Bindable var store = downloads
        let activeDownloads = downloads.orderedEntries
        List {
            Section {
                Toggle("下载实时活动", systemImage: "arrow.down.circle.fill", isOn: $liveDownloads)
                    .onChange(of: liveDownloads) { downloads.refreshDownloadActivity(resetDismissal: true) }
                Picker("同时下载", selection: $store.parallelLimit) {
                    ForEach(1...8, id: \.self) { number in
                        Text("\(number) 首").tag(number)
                    }
                }
                Picker("前台总限速", selection: $store.speedLimitKB) {
                    Text("不限速").tag(0)
                    ForEach([500, 1000, 2000, 5000, 10000, 20000, 50000], id: \.self) { speed in
                        Text(speed < 1000 ? "500 KB/s" : "\(speed / 1000) MB/s").tag(speed)
                    }
                }
                if !activeDownloads.isEmpty { DownloadStatusLine() }
            } header: {
                Text("下载设置")
            } footer: {
                Text("限速按所有歌曲的合计速度估算，短时可能有波动。后台传输由系统管理，不限速。")
            }

            Section {
                Toggle(
                    "ui.downloads.automatic_cache",
                    isOn: $settings.automaticallyCachesFrequentlyPlayedSongs
                )

                if settings.automaticallyCachesFrequentlyPlayedSongs {
                    Picker(
                        "ui.downloads.trigger_count",
                        selection: $settings.automaticCachePlaybackThreshold
                    ) {
                        ForEach(AppSettings.automaticCachePlaybackThresholdOptions, id: \.self) { count in
                            Text(L10n.format("ui.common.times", count)).tag(count)
                        }
                    }

                    Picker("ui.downloads.automatic_cache_quality", selection: $settings.automaticCacheQuality) {
                        ForEach(MusicQuality.allCases) { quality in
                            Text(quality.title).tag(quality)
                        }
                    }
                }
            } header: {
                Text("ui.downloads.section.automatic_cache")
            } footer: {
                Text("ui.downloads.automatic_cache.footer")
            }

            if !activeDownloads.isEmpty {
                Section("ui.downloads.active") {
                    ForEach(activeDownloads) { entry in
                        ActiveDownloadRow(entry: entry)
                            .songSwipeActions(entry.song, removal: .download)
                    }
                }
            }

            if !downloads.downloads.isEmpty {
                Section {
                    SongListPlaybackActions { shuffled in
                        let songs = downloads.downloadedSongs
                        Task { await player.playAll(songs, shuffled: shuffled) }
                    }

                    ForEach(downloads.downloads) { download in
                        TrackRowView(song: download.song, showsArtwork: true,
                                     secondaryMetadata: "\(download.quality.title) · \(L10n.byteCount(download.byteCount))") {
                            Task { await player.play(download.song, in: downloads.downloadedSongs) }
                        }
                        .listRowInsets(.init(top: 4, leading: 20, bottom: 4, trailing: 16))
                        .songSwipeActions(download.song, removal: .download)
                    }
                } header: {
                    Text("ui.downloads.downloaded")
                } footer: {
                    Text(storageSummary)
                }
            }

            if downloads.downloads.isEmpty && activeDownloads.isEmpty {
                Section {
                    ContentUnavailableView(
                        "ui.downloads.empty",
                        systemImage: "arrow.down.circle",
                        description: Text("ui.downloads.empty.message")
                    )
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .listSectionSpacing(.compact)
        .navigationTitle("ui.downloads.title")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("ui.downloads.delete_all", systemImage: "trash", role: .destructive) {
                        showsClearConfirmation = true
                    }
                } label: { Label("ui.common.more", systemImage: "ellipsis") }
                .tint(.primary)
                .disabled(downloads.downloads.isEmpty && activeDownloads.isEmpty)
            }
        }
        .confirmationDialog(
            "ui.downloads.delete_all.confirmation",
            isPresented: $showsClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("ui.downloads.delete_all", role: .destructive) {
                downloads.removeAll()
            }
        } message: {
            Text("ui.downloads.delete_all.message")
        }
    }

    private var storageSummary: String {
        L10n.format(
            "ui.downloads.summary",
            downloads.downloads.count,
            L10n.byteCount(downloads.totalByteCount)
        )
    }
}

struct DownloadStatusLine: View {
    @Environment(DownloadStore.self) private var downloads

    var body: some View {
        let running = downloads.runningCount
        let queued = max(0, downloads.activeDownloads.count - running)
        HStack {
            Text("下载中 \(running) · 排队中 \(queued)")
            Spacer()
            Text("\(L10n.byteCount(downloads.bytesPerSecond))/s")
                .foregroundStyle(.secondary)
        }
        .font(.subheadline.monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .transaction { $0.animation = nil }
    }
}

struct ActiveDownloadRow: View {
    let entry: DownloadEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            TrackRowView(song: entry.song, showsArtwork: true)
            DownloadProgressLine(entry: entry)
        }
    }
}

private struct DownloadProgressLine: View {
    let entry: DownloadEntry

    var body: some View {
        let download = entry.progress
        VStack(spacing: 4) {
            ProgressView(value: download.fractionCompleted ?? 0)
                .progressViewStyle(.linear)
                .frame(height: 5)
            HStack {
                Text(download.quality.title)
                Spacer()
                if !entry.started {
                    Text("排队中")
                } else if let fraction = download.fractionCompleted {
                    Text("\(L10n.byteCount(download.receivedByteCount)) · \(Int(fraction * 100))%")
                } else {
                    Text(download.receivedByteCount == 0 ? "准备中" : L10n.byteCount(download.receivedByteCount))
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .transaction { $0.animation = nil }
    }
}
