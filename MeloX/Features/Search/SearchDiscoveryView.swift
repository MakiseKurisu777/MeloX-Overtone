import SwiftUI

struct SearchDiscoveryView: View {
    #if CLARIA_PAD18
    @Environment(\.pad18RootWidth) private var rootWidth
    @Environment(\.pad18DetailSize) private var viewport
    @ScaledMetric(relativeTo: .title3) private var tileWidth: CGFloat = 172
    private var metrics: ExploreFeaturedMetrics { ExploreFeaturedMetrics(viewport: viewport, isTablet: true, rootWidth: rootWidth) }
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 1), spacing: metrics.spacing),
              count: metrics.columns(minimumWidth: tileWidth))
    }
    private var rowGap: CGFloat { metrics.spacing }
    private var sideMargin: CGFloat? { metrics.horizontalPadding }
    #else
    private var rowGap: CGFloat { 12 }
    private var sideMargin: CGFloat? { nil }
    @State private var isWide = false

    private var columns: [GridItem] {
        if isWide {
            return [GridItem(.adaptive(minimum: 176), spacing: 12)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: 2)
    }

    #endif

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {

                VStack(alignment: .leading, spacing: 14) {
                    Text("ui.search.browse_categories")
                        .font(.title2.bold())

                    LazyVGrid(columns: columns, spacing: rowGap) {
                        ForEach(SearchMusicCategory.all) { category in
                            NavigationLink(value: category.route) {
                                SearchCategoryCard(category: category)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, sideMargin)
            }
            .padding(.vertical, 8)
        }
        #if !CLARIA_PAD18
        .onGeometryChange(for: Bool.self) { proxy in
            MusicShelfLayout(containerWidth: proxy.size.width).isWide
        } action: { value in
            isWide = value
        }
        #endif
    }
}

private struct SearchCategoryCard: View {
    let category: SearchMusicCategory

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: category.colors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Image(systemName: category.systemImage)
                .font(.system(size: 60, weight: .bold))
                .foregroundStyle(.white.opacity(0.22))
                .rotationEffect(.degrees(-8))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(14)

            Text(category.localizedName)
                .font(.title3.bold())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(14)
        }
        .aspectRatio(1.55, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

private struct SearchMusicCategory: Identifiable {
    let requestName: String
    let localizationKey: String
    let systemImage: String
    let colors: [Color]

    var id: String { requestName }

    var localizedName: String {
        L10n.string(localizationKey)
    }

    var route: MusicRoute {
        switch requestName {
        case "排行榜":
            .toplists
        default:
            .playlistCategory(requestName)
        }
    }

    static let all: [SearchMusicCategory] = [
        .init(requestName: "排行榜", localizationKey: "ui.category.toplists", systemImage: "chart.bar.fill", colors: [.orange, .red]),

        .init(requestName: "华语", localizationKey: "ui.category.chinese", systemImage: "character.book.closed.fill", colors: [.pink, .red]),
        .init(requestName: "欧美", localizationKey: "ui.category.europe_america", systemImage: "globe.americas.fill", colors: [.blue, .indigo]),
        .init(requestName: "日语", localizationKey: "ui.category.japanese", systemImage: "sun.max.fill", colors: [.orange, .pink]),
        .init(requestName: "韩语", localizationKey: "ui.category.korean", systemImage: "sparkles", colors: [.purple, .pink]),
        .init(requestName: "粤语", localizationKey: "ui.category.cantonese", systemImage: "waveform", colors: [.teal, .blue]),
        .init(requestName: "流行", localizationKey: "ui.category.pop", systemImage: "music.mic", colors: [.pink, .purple]),
        .init(requestName: "摇滚", localizationKey: "ui.category.rock", systemImage: "guitars.fill", colors: [.red, .black]),
        .init(requestName: "民谣", localizationKey: "ui.category.folk", systemImage: "music.note", colors: [.brown, .orange]),
        .init(requestName: "电子", localizationKey: "ui.category.electronic", systemImage: "waveform.path.ecg", colors: [.cyan, .blue]),
        .init(requestName: "说唱", localizationKey: "ui.category.hip_hop", systemImage: "mic.fill", colors: [.indigo, .black]),
        .init(requestName: "R&B/Soul", localizationKey: "ui.category.rnb_soul", systemImage: "heart.fill", colors: [.purple, .indigo]),
        .init(requestName: "古典", localizationKey: "ui.category.classical", systemImage: "pianokeys", colors: [.mint, .green]),
        .init(requestName: "ACG", localizationKey: "ui.category.acg", systemImage: "gamecontroller.fill", colors: [.pink, .blue]),
        .init(requestName: "影视原声", localizationKey: "ui.category.soundtrack", systemImage: "film.fill", colors: [.orange, .red]),
        .init(requestName: "学习", localizationKey: "ui.category.study", systemImage: "book.closed.fill", colors: [.green, .teal]),
        .init(requestName: "工作", localizationKey: "ui.category.work", systemImage: "laptopcomputer", colors: [.teal, .cyan]),
        .init(requestName: "放松", localizationKey: "ui.category.relax", systemImage: "leaf.fill", colors: [.mint, .blue]),
        .init(requestName: "夜晚", localizationKey: "ui.category.night", systemImage: "moon.stars.fill", colors: [.indigo, .purple]),
    ]
}
