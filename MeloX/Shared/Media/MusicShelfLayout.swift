import SwiftUI

#if CLARIA_PAD18
// Root margins and detail layout have different inputs. Never subtract the sidebar twice.
struct Pad18Grid {
    let width: CGFloat
    let root: CGFloat
    private var compactShelf: Bool { width <= 704.0859375 }
    var margin: CGFloat { min(Self.margin(root), width <= 374 ? 16 : (compactShelf ? 20 : 34)) }
    static func margin(_ width: CGFloat) -> CGFloat {
        width <= 374 ? 16 : (width <= 726 ? 20 : 34)
    }
    var gap: CGFloat { width <= 374 ? 10 : (compactShelf ? 12 : 20) }
    var available: CGFloat { max(1, width - 2 * margin) }
    func fitting(_ minimum: CGFloat) -> Int {
        max(1, Int((available + gap) / (max(1, minimum) + gap)))
    }
    func cell(_ columns: Int) -> CGFloat {
        max(1, (available + gap) / CGFloat(max(1, columns)) - gap)
    }
    func songColumns(_ count: Int, minimum: CGFloat) -> Int {
        min(3, max(1, (count + 2) / 3), fitting(minimum))
    }
    func cards(_ count: Int, minimum: CGFloat) -> CGFloat {
        let columns = min(max(1, count), fitting(minimum))
        return min(count == 1 ? 480 : 420, cell(columns))
    }
}

extension EnvironmentValues {
    @Entry var pad18RootWidth: CGFloat = 0
    @Entry var pad18DetailWidth: CGFloat = 0
    @Entry var pad18DetailSize: CGSize = .zero
}
#endif

struct MusicShelfLayout {
    var containerWidth: CGFloat = 390

    var isWide: Bool { containerWidth >= 600 }
    #if CLARIA_PAD18
    var rootWidth: CGFloat = 0
    var grid: Pad18Grid { Pad18Grid(width: containerWidth, root: rootWidth > 0 ? rootWidth : containerWidth) }
    var horizontalPadding: CGFloat { grid.margin }
    var spacing: CGFloat { grid.gap }
    #else
    var horizontalPadding: CGFloat { isWide ? 28 : 16 }
    var spacing: CGFloat { isWide ? 20 : 14 }

    #endif

    func artworkSize(compact: CGFloat) -> CGFloat {
        guard isWide else { return compact }
        #if CLARIA_PAD18
        return min(240, grid.cell(grid.fitting(compact)))
        #else
        let available = max(containerWidth - horizontalPadding * 2, 1)
        let columns = max(Int((available + spacing) / 200), 3)
        return min(max((available - CGFloat(columns - 1) * spacing) / CGFloat(columns), compact), 224)
        #endif
    }
}

private struct MusicShelfLayoutKey: EnvironmentKey {
    static let defaultValue = MusicShelfLayout()
}

private struct MusicUsesSidebarKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var musicShelfLayout: MusicShelfLayout {
        get { self[MusicShelfLayoutKey.self] }
        set { self[MusicShelfLayoutKey.self] = newValue }
    }

    var musicUsesSidebar: Bool {
        get { self[MusicUsesSidebarKey.self] }
        set { self[MusicUsesSidebarKey.self] = newValue }
    }
}

enum PadStyle {
    #if CLARIA_PAD18
    static let cover: CGFloat = 12
    static let thumbnail: CGFloat = 6
    static let settingsCard: CGFloat = 16
    static let widgetCard: CGFloat = settingsCard
    static let settingsRow: CGFloat = 60
    #else
    static let cover: CGFloat = 7
    static let thumbnail: CGFloat = 7
    static let settingsCard: CGFloat = 26
    static let widgetCard: CGFloat = 20
    static let settingsRow: CGFloat = 68
    #endif
}
