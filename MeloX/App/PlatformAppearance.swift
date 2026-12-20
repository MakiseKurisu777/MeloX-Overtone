import SwiftUI

struct AdaptiveGlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: spacing, content: content)
        } else {
            content()
        }
    }
}

extension View {
    @ViewBuilder func adaptiveGlass<S: Shape>(clear: Bool, in shape: S) -> some View {
        if #available(iOS 26, *) {
            glassEffect((clear ? Glass.clear : .regular).interactive(), in: shape)
        } else {
            background(clear ? Material.ultraThin : .regular, in: shape)
                .overlay(shape.stroke(.white.opacity(0.15), lineWidth: 0.6).allowsHitTesting(false))
        }
    }

    @ViewBuilder func adaptiveGlassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else if prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }

    @ViewBuilder func adaptiveTopBar<Bar: View>(@ViewBuilder content: () -> Bar) -> some View {
        if #available(iOS 26, *) {
            safeAreaBar(edge: .top, spacing: 0, content: content)
        } else {
            safeAreaInset(edge: .top, spacing: 0) { content().background(.regularMaterial) }
        }
    }

    @ViewBuilder func adaptiveScrollEdge(soft: Bool) -> some View {
        if #available(iOS 26, *) {
            scrollEdgeEffectStyle(soft ? .soft : .automatic, for: .top)
        } else { self }
    }

    @ViewBuilder func adaptiveSearchToolbar() -> some View {
        if #available(iOS 26, *) { searchToolbarBehavior(.minimize) } else { self }
    }

    @ViewBuilder func adaptiveTabMinimization(disabled: Bool) -> some View {
        if #available(iOS 26, *) {
            tabBarMinimizeBehavior(disabled ? .never : .onScrollDown)
        } else { self }
    }
}

extension ToolbarContent {
    @ToolbarContentBuilder func adaptiveToolbarBackground() -> some ToolbarContent {
        if #available(iOS 26, *) { sharedBackgroundVisibility(.visible) } else { self }
    }
}

extension View {
    @ViewBuilder func adaptiveSliderThumb() -> some View {
        if #available(iOS 26, *) { sliderThumbVisibility(.hidden) } else { self }
    }
}

extension View {
    @ViewBuilder func adaptiveIndexLabel(_ title: String?) -> some View {
        if #available(iOS 26, *) {
            sectionIndexLabel(title)
        } else if let title {
            id(title)
        } else { self }
    }

    @ViewBuilder func adaptiveListIndex(_ titles: [String], visible: Bool = true) -> some View {
        if #available(iOS 26, *) {
            listSectionIndexVisibility(visible ? .visible : .hidden)
        } else {
            ScrollViewReader { proxy in
                self.overlay(alignment: .trailing) {
                    if visible, titles.count > 1 {
                        LegacySectionIndex(titles: titles) { proxy.scrollTo($0, anchor: .top) }
                    }
                }
            }
        }
    }
}

private struct LegacySectionIndex: View {
    let titles: [String]
    let select: (String) -> Void
    @State private var selected: Int?

    var body: some View {
        GeometryReader { geometry in
            let height = min(geometry.size.height, CGFloat(titles.count) * 16)
            VStack(spacing: 0) {
                ForEach(titles.indices, id: \.self) { index in
                    Text(titles[index]).font(.system(size: 10, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxHeight: .infinity)
                }
            }
            .foregroundStyle(.tint)
            .frame(width: 20, height: height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard height > 0, !titles.isEmpty else { return }
                let fraction = min(1, max(0, value.location.y / height))
                let index = min(titles.count - 1, Int(fraction * CGFloat(titles.count)))
                if selected != index {
                    selected = index
                    select(titles[index])
                }
            }.onEnded { _ in selected = nil })
            .accessibilityHidden(true)
            .frame(maxHeight: .infinity)
        }.frame(width: 20)
    }
}
