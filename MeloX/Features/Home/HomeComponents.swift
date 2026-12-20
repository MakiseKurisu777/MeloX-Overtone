import SwiftUI

extension MusicShelfLayout {
    var homeInset: CGFloat {
        #if CLARIA_PAD18
        horizontalPadding
        #else
        max(horizontalPadding, 20)
        #endif
    }
    var homeCoverSize: CGFloat {
        isWide ? artworkSize(compact: 160) : containerWidth * 0.4
    }
}

struct HomeEditorialCard: View {
    @Environment(\.musicShelfLayout) private var layout
    let action: HomeQuickAction
    let artworkURL: URL?
    let detail: String

    #if CLARIA_PAD18
    @Environment(\.dynamicTypeSize) private var typeSize
    var ratio: CGFloat { typeSize.isAccessibilitySize ? 1 : (layout.containerWidth > 540 ? 1.68 : 1.22) }
    #else
    var ratio: CGFloat { 0.78 }
    #endif

    var body: some View {
        LinearGradient(colors: action.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                if let artworkURL {
                    ArtworkImage(url: artworkURL, cornerRadius: 0, aspectRatio: ratio)
                } else {
                    Image(systemName: action.systemImage)
                        .font(.system(size: 46, weight: .medium))
                        .opacity(0.75).offset(y: -22)
                }
            }
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.04), .black.opacity(0.86)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 2) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(action == .privateRadar ? "雷达歌单" : action.title).font(.headline)
                        #if CLARIA_PAD18
                        if !typeSize.isAccessibilitySize, !detail.isEmpty, detail != action.title {
                            Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.88)).lineLimit(1)
                        }
                        #else
                        Text(detail).font(.caption).foregroundStyle(.white.opacity(0.82))
                        #endif
                    }
                    #if CLARIA_PAD18
                    .lineLimit(2)
                    #else
                    .lineLimit(1).minimumScaleFactor(0.8)
                    #endif
                    Spacer(minLength: 0)
                    Image(systemName: action == .heartMode ? "play.fill" : "chevron.right")
                        .font(.caption.bold())
                }
                #if CLARIA_PAD18
                .padding(16)
                #else
                .padding(11)
                #endif
            }
            .foregroundStyle(.white)
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .combine)
    }
}

struct HomePlaylistCard: View {
    @Environment(\.musicShelfLayout) private var layout
    let playlist: Playlist

    private var subtitle: String? {
        [playlist.copywriter, playlist.updateFrequency, playlist.creator?.nickname]
            .lazy
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    var body: some View {
        MediaCardView(
            title: playlist.name,
            subtitle: subtitle,
            artworkURL: playlist.artworkURL,
            artworkSize: layout.homeCoverSize
        )
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: layout.homeCoverSize)
    }
}
