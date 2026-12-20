import SwiftUI

struct ExploreCategoryPicker: View {
    let categories: [String]
    let selection: String
    let horizontalInset: CGFloat
    let select: (String) -> Void

    #if CLARIA_PAD18
    @Environment(\.dynamicTypeSize) private var typeSize

    // Keep the primary destinations in view. The genre menu also exposes the
    // complete list when a split window or large text cannot fit the segments.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 12) {
                    Picker("广播栏目", selection: Binding(
                        get: { categories.prefix(3).contains(selection) ? selection : "全部" },
                        set: select
                    )) {
                        ForEach(categories.prefix(3), id: \.self) { item in
                            Text(categoryTitle(for: item)).tag(item)
                        }
                        Text("全部").tag("全部")
                    }
                    .pickerStyle(.segmented)
                    .frame(minWidth: 300, maxWidth: 480)
                    categoryMenu(items: Array(categories.dropFirst(3)), compact: false)
                        .fixedSize()
                }
            }
            categoryMenu(items: categories, compact: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, horizontalInset)
        .accessibilityIdentifier("explore-categories")
    }

    private func categoryMenu(items: [String], compact: Bool) -> some View {
        Menu {
            ForEach(items, id: \.self) { item in
                Button {
                    select(item)
                } label: {
                    if selection == item {
                        Label(categoryTitle(for: item), systemImage: "checkmark")
                    } else {
                        Text(categoryTitle(for: item))
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(compact || !categories.prefix(4).contains(selection) ? categoryTitle(for: selection) : "流派")
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .font(.headline)
            .frame(minHeight: 44)
        }
    }
    #else
    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(categories, id: \.self) { category in
                    let selected = category == selection
                    let fill = selected ? Color.accentColor : Color.secondary.opacity(0.14)
                    Button {
                        select(category)
                    } label: {
                        Text(categoryTitle(for: category))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selected ? Color.white : .primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .frame(minHeight: 36)
                            .background(fill, in: .capsule)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            #if CLARIA_PAD18
            .frame(minHeight: 42)
            #else
            .frame(height: 42)
            #endif
        }
        .padding(.vertical, 3)
        .contentMargins(.horizontal, horizontalInset, for: .scrollContent)
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("explore-categories")
    }

    #endif

    private func categoryTitle(for category: String) -> String {
        switch category {
        case "推荐歌单": L10n.string("ui.navigation.recommended")
        case "精品歌单": L10n.string("ui.category.featured_short")
        default: localizedPlaylistCategory(category)
        }
    }
}

struct ExploreFeaturedPlaylistView: View {
    let playlist: Playlist
    let badge: String
    let showsPlayCount: Bool
    var aspectRatio: CGFloat = 1.55
    var usesPortraitCard = false

    var body: some View {
        NavigationLink(value: MusicRoute.playlist(playlist)) {
            ZStack(alignment: .bottomLeading) {
                ArtworkImage(
                    url: playlist.artworkURL,
                    cornerRadius: usesPortraitCard ? 16 : 22,
                    aspectRatio: aspectRatio
                )

                LinearGradient(
                    colors: [.clear, .black.opacity(0.78)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .clipShape(.rect(cornerRadius: usesPortraitCard ? 16 : 22))

                VStack(alignment: .leading, spacing: 6) {
                    Text(badge)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.78))

                    Text(playlist.name)
                        .font(usesPortraitCard ? .headline.weight(.semibold) : .title2.bold())
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    HStack(spacing: 8) {
                        if let subtitle = playlist.updateFrequency ?? playlist.creator?.nickname {
                            Text(subtitle)
                                .lineLimit(1)
                        }

                        if showsPlayCount, playlist.playCount > 0 {
                            Label(playCountText(playlist.playCount), systemImage: "play.fill")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.76))
                }
                .padding(20)
                .padding(.trailing, 20)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .musicMatchedTransitionSource(for: MusicRoute.playlist(playlist))
        .accessibilityLabel(
            L10n.format(
                "ui.accessibility.badge_and_title",
                badge,
                playlist.name
            )
        )
        .accessibilityIdentifier("explore-featured-\(playlist.id)")
    }
}

struct ExplorePlaylistCardView: View {
    let playlist: Playlist
    let showsPlayCount: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ArtworkImage(url: playlist.artworkURL, cornerRadius: 12)
                .overlay(alignment: .topTrailing) {
                    if showsPlayCount, playlist.playCount > 0 {
                        Label(playCountText(playlist.playCount), systemImage: "play.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.48), in: .capsule)
                            .padding(8)
                    }
                }

            Text(playlist.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)

            Text(playlist.updateFrequency ?? playlist.creator?.nickname ?? L10n.format("ui.common.song_count", playlist.trackCount))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private func playCountText(_ count: Int) -> String {
    count.formatted(
        .number
            .notation(.compactName)
            .locale(L10n.locale)
    )
}
