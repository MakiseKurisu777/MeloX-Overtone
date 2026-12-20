import Foundation

enum SettingsRoute: Hashable {
    case recognition
    case privateMessages
    case playback
    case bluetoothDeviceMappings
    case playerAppearance
    case lyrics
    case systemPlayback
    case general
    case contentFeatures
    case content
    case appearance
    case libraryLayout
    case homeLayout
    case storage
    case skylineLyrics
    case floatingLyrics
    case developer
    case about
}

struct SettingsCatalogSection: Identifiable {
    let title: String
    let items: [SettingsCatalogItem]

    var id: String { title }
}

struct SettingsCatalogItem {
    let route: SettingsRoute
    let title: String
    let subtitle: String
    let systemImage: String
    let keywords: [String]

    func matches(_ query: String) -> Bool {
        SettingsCatalog.matches(
            query,
            values: [title, subtitle] + keywords
        )
    }
}

enum SettingsCatalog {
    static var sections: [SettingsCatalogSection] { [
        SettingsCatalogSection(
            title: "播放与音质",
            items: [
                SettingsCatalogItem(
                    route: .playback,
                    title: L10n.string("ui.settings.catalog.playback.title"),
                    subtitle: L10n.string("ui.settings.catalog.playback.subtitle"),
                    systemImage: "waveform",
                    keywords: L10n.keywords("ui.settings.catalog.playback.keywords")
                ),
                SettingsCatalogItem(
                    route: .contentFeatures,
                    title: L10n.string("ui.settings.background_mix.title"),
                    subtitle: L10n.string("ui.settings.background_mix.always.subtitle"),
                    systemImage: "switch.2",
                    keywords: L10n.keywords("ui.settings.background_mix.keywords")
                ),
                SettingsCatalogItem(
                    route: .bluetoothDeviceMappings,
                    title: L10n.string("ui.settings.bluetooth_devices.title"),
                    subtitle: L10n.string("ui.settings.bluetooth_devices.subtitle"),
                    systemImage: "headphones",
                    keywords: L10n.keywords("ui.settings.bluetooth_devices.keywords")
                ),
            ]
        ),
        SettingsCatalogSection(
            title: "外观与布局",
            items: [
                SettingsCatalogItem(
                    route: .appearance, title: "外观与主题", subtitle: "深浅色与强调色",
                    systemImage: "circle.lefthalf.filled", keywords: "外观 主题 颜色 深色 浅色".components(separatedBy: " ")
                ),
                SettingsCatalogItem(
                    route: .homeLayout,
                    title: L10n.string("ui.settings.home_layout.title"),
                    subtitle: L10n.string("ui.settings.home_layout.subtitle"),
                    systemImage: "list.bullet.indent",
                    keywords: L10n.keywords("ui.settings.home_layout.keywords")
                ),
                SettingsCatalogItem(
                    route: .libraryLayout, title: "音乐库布局", subtitle: "我喜欢的音乐、入口排序与最近在听",
                    systemImage: "music.note.list", keywords: "收藏 红心 隐藏 编辑 播放列表 排序".components(separatedBy: " ")
                ),
                SettingsCatalogItem(
                    route: .playerAppearance,
                    title: L10n.string("ui.settings.catalog.player_appearance.title"),
                    subtitle: L10n.string("ui.settings.catalog.player_appearance.subtitle"),
                    systemImage: "paintbrush",
                    keywords: L10n.keywords("ui.settings.catalog.player_appearance.keywords")
                ),
            ]
        ),
        SettingsCatalogSection(
            title: "歌词与系统显示",
            items: [
                SettingsCatalogItem(
                    route: .lyrics,
                    title: L10n.string("ui.settings.catalog.lyrics.title"),
                    subtitle: L10n.string("ui.settings.catalog.lyrics.subtitle"),
                    systemImage: "quote.bubble",
                    keywords: L10n.keywords("ui.settings.catalog.lyrics.keywords")
                ),
                SettingsCatalogItem(
                    route: .systemPlayback,
                    title: L10n.string("ui.settings.catalog.system_lyrics.title"),
                    subtitle: L10n.string("ui.settings.catalog.system_lyrics.subtitle"),
                    systemImage: "lock.display",
                    keywords: L10n.keywords("ui.settings.catalog.system_lyrics.keywords")
                ),
                SettingsCatalogItem(
                    route: .floatingLyrics,
                    title: L10n.string("ui.settings.catalog.floating.title"),
                    subtitle: L10n.string("ui.settings.catalog.floating.subtitle"),
                    systemImage: "pip",
                    keywords: L10n.keywords("ui.settings.catalog.floating.keywords")
                ),
                SettingsCatalogItem(
                    route: .skylineLyrics,
                    title: L10n.string("ui.settings.catalog.skyline.title"),
                    subtitle: L10n.string("ui.settings.catalog.skyline.subtitle"),
                    systemImage: "rectangle.landscape.rotate",
                    keywords: L10n.keywords("ui.settings.catalog.skyline.keywords")
                ),
            ]
        ),
        SettingsCatalogSection(
            title: "发现与存储",
            items: [
                SettingsCatalogItem(
                    route: .content,
                    title: L10n.string("ui.settings.catalog.content.title"),
                    subtitle: L10n.string("ui.settings.catalog.content.subtitle"),
                    systemImage: "rectangle.stack",
                    keywords: L10n.keywords("ui.settings.catalog.content.keywords")
                ),
                SettingsCatalogItem(
                    route: .storage,
                    title: L10n.string("ui.settings.catalog.storage.title"),
                    subtitle:
                        AppFeatureAvailability.downloads
                            ? L10n.string("ui.settings.catalog.storage.subtitle.downloads")
                            : L10n.string("ui.settings.catalog.storage.subtitle"),
                    systemImage: "internaldrive",
                    keywords:
                        AppFeatureAvailability.downloads
                            ? L10n.keywords("ui.settings.catalog.storage.keywords.downloads")
                            : L10n.keywords("ui.settings.catalog.storage.keywords")
                ),
            ]
        ),
        SettingsCatalogSection(
            title: "通用与关于",
            items: [
                SettingsCatalogItem(
                    route: .general,
                    title: L10n.string("ui.settings.catalog.general.title"),
                    subtitle: "语言、搜索建议、剪贴板与页面缓存",
                    systemImage: "gearshape",
                    keywords: ["语言", "搜索", "剪贴板", "缓存"]
                ),
                SettingsCatalogItem(
                    route: .about,
                    title: L10n.string("ui.settings.catalog.about.title"),
                    subtitle: L10n.string("ui.settings.catalog.about.subtitle"),
                    systemImage: "info.circle",
                    keywords: L10n.keywords("ui.settings.catalog.about.keywords")
                ),
                SettingsCatalogItem(
                    route: .developer,
                    title: L10n.string("ui.settings.catalog.developer.title"),
                    subtitle: L10n.string("ui.settings.catalog.developer.subtitle"),
                    systemImage: "hammer",
                    keywords: L10n.keywords("ui.settings.catalog.developer.keywords")
                ),
            ]
        ),
    ] }

    static func filteredSections(
        matching query: String
    ) -> [SettingsCatalogSection] {
        let normalizedQuery = normalized(query)
        guard !normalizedQuery.isEmpty else { return sections }

        return sections.compactMap { section in
            let items = section.items.filter {
                $0.matches(normalizedQuery)
            }
            guard !items.isEmpty else { return nil }
            return SettingsCatalogSection(
                title: section.title,
                items: items
            )
        }
    }

    static func matchesAccount(_ query: String) -> Bool {
        matches(
            query,
            values: L10n.keywords("ui.settings.catalog.account.keywords")
        )
    }

    static func matchesReset(_ query: String) -> Bool {
        matches(
            query,
            values: L10n.keywords("ui.settings.catalog.reset.keywords")
        )
    }

    static func matches(
        _ query: String,
        values: [String]
    ) -> Bool {
        let normalizedQuery = normalized(query)
        guard !normalizedQuery.isEmpty else { return true }

        let searchableText = values
            .joined(separator: " ")
            .lowercased()

        return normalizedQuery
            .split(whereSeparator: \.isWhitespace)
            .allSatisfy { searchableText.contains($0) }
    }

    private static func normalized(_ query: String) -> String {
        query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}
