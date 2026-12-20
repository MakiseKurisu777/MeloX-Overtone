enum HomeSection: Identifiable, Equatable {
    case quickActions
    case recentlyPlayed
    case recommendation(HomeRecommendationSlot)

    static let defaultOrder: [Self] = [
        .recentlyPlayed
    ]

    var id: String {
        switch self {
        case .quickActions: "quickActions"
        case .recentlyPlayed: "recentlyPlayed"
        case .recommendation(let slot): "recommendation-\(slot.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .quickActions: L10n.string("ui.home.section.quick_actions")
        case .recentlyPlayed: L10n.string("ui.navigation.recently_played")
        case .recommendation(let slot): slot.fallbackTitle
        }
    }
}
