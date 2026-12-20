import Nuke
import NukeUI
import SwiftUI

// The tab accessory can be hosted outside the root SwiftUI coordinate space.
struct MiniBarProbe: UIViewRepresentable {
    final class Marker: UIView {
        var inline = false
    }
    @MainActor private static let markers = NSHashTable<Marker>.weakObjects()
    let inline: Bool
    func makeUIView(context: Context) -> Marker {
        let view = Marker()
        view.isUserInteractionEnabled = false
        Self.markers.add(view)
        return view
    }
    func updateUIView(_ view: Marker, context: Context) { view.inline = inline }

    @MainActor static func capture() -> PhonePlayerMotion? {
        for view in markers.allObjects {
            guard let window = view.window, window.isKeyWindow,
                  window.bounds.height > window.bounds.width else { continue }
            var ancestor: UIView? = view
            while let parent = ancestor, !parent.isHidden, parent.alpha > 0.01 {
                ancestor = parent.superview
            }
            let rect = view.convert(view.bounds, to: window)
            guard ancestor == nil, rect.width > 100, rect.height > 20,
                  rect.midY > window.bounds.midY, rect.maxY <= window.bounds.height else { continue }
            return PhonePlayerMotion(source: rect, windowHeight: window.bounds.height, inline: view.inline, dark: view.traitCollection.userInterfaceStyle == .dark)
        }
        return nil
    }
}

/// 手机端播放器转场运动模型：持有驱动、帧循环与最新一帧元素进度。
/// 所有几何由 `PlayerTransitionGeometry` 从 `frame` 派生，不再直接写 SwiftUI 动画。
@MainActor @Observable final class PhonePlayerMotion {
    let source: CGRect
    let windowHeight: CGFloat
    let inline: Bool
    let dark: Bool
    var artwork = CGRect.zero
    var frame = PlayerElementProgress()
    var direction: PlayerTransitionDirection = .opening
    var settled = false
    /// NowPlaying 全页下拉手势开关（拖拽/归位期间保持 true，落位折叠后关闭）
    var pullEnabled = false

    @ObservationIgnored let driver: PlayerTransitionDriver
    @ObservationIgnored private var ticker: PlayerTransitionTicker?
    @ObservationIgnored weak var transition: PhonePlayerTransition?

    init(source: CGRect, windowHeight: CGFloat, inline: Bool, dark: Bool) {
        self.windowHeight = windowHeight
        self.dark = dark
        self.source = source
        self.inline = inline
        self.driver = PlayerTransitionDriver(travel: max(1, source.minY))
    }

    func bind(to transition: PhonePlayerTransition) {
        self.transition = transition
        driver.travel = max(1, source.minY)
        driver.onFrame = { [weak self] frame, direction in
            guard let self else { return }
            self.frame = frame
            self.direction = direction
            let isSettled = self.driver.mode == .expanded
            if self.settled != isSettled { self.settled = isSettled }
        }
        driver.onSettled = { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .expanded:
                self.pullEnabled = true
            case .collapsed:
                self.pullEnabled = false
                self.transition?.driverDidCollapse()
            }
        }
    }

    /// 由 PhonePlayerSheet .task 触发：非交互打开（正向执行器）
    func open() {
        transition?.startPresenting()
    }

    // MARK: - 交互式收起

    @discardableResult
    func beginDrag(at time: TimeInterval) -> Bool {
        ticker?.stop()
        return driver.beginDrag(at: time)
    }

    func drag(translation: CGFloat, at time: TimeInterval) {
        driver.drag(translation: translation, at: time)
    }

    @discardableResult
    func endDrag(velocity: CGFloat, at time: TimeInterval) -> Bool {
        let running = driver.endDrag(velocity: velocity, at: time)
        if running { startTickerIfNeeded() }
        return running
    }

    @discardableResult
    func reverse(at time: TimeInterval) -> Bool {
        let running = driver.reverse(at: time)
        if running { startTickerIfNeeded() }
        return running
    }

    // MARK: - 帧循环

    func startTickerIfNeeded() {
        if ticker == nil {
            ticker = PlayerTransitionTicker { [weak self] stamp in
                guard let self else { return false }
                let keep = self.driver.tick(at: stamp)
                if !keep { self.ticker?.stop() }
                return keep
            }
        }
        ticker?.start()
    }
}

// The child views have stable identities and sizes. Only their transforms,
// opacity and mask depend on the presentation frame of this one transition.
private struct PhonePlayerSurface<Face: View>: View {
    let face: Face
    let motion: PhonePlayerMotion
    let geometry: PlayerTransitionGeometry
    let bar: CGRect
    let target: CGRect

    var body: some View {
        let g = geometry
        let rect = g.surface
        let art = g.artwork
        let side = max(32, target.width)
        let settled = motion.settled
        let size = g.bounds.size
        Color.clear.frame(width: size.width, height: size.height)
            .overlay {
                if !settled {
                    Rectangle().fill(.thinMaterial)
                        .environment(\.colorScheme, motion.dark ? .dark : .light)
                        .transition(.identity)
                }
            }
            .overlay(alignment: .topLeading) {
                face
            }
            .overlay(alignment: .topLeading) {
                if !settled {
                    MiniPlayerContent(replica: true, titleShift: g.titleShift, isInline: motion.inline, onExpand: {})
                        .frame(width: bar.width, height: bar.height)
                        .environment(\.colorScheme, motion.dark ? .dark : .light)
                        .offset(x: bar.minX, y: rect.minY)
                        .opacity(g.replicaOpacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.identity)
                }
            }
            .overlay(alignment: .topLeading) {
                if !settled {
                    TravellingArtwork(side: side)
                        .clipShape(.rect(cornerRadius: g.artworkClipRadius(fullSide: side), style: .continuous))
                        .scaleEffect(art.width / side)
                        .offset(x: art.midX - side / 2, y: art.midY - side / 2)
                        .transition(.identity)
                }
            }
            .clipShape(PlayerAperture(box: rect, radius: g.cornerRadius))
    }
}

struct PhonePlayerSheet<Face: View>: View {
    let motion: PhonePlayerMotion
    private let face: Face

    init(motion: PhonePlayerMotion, @ViewBuilder face: () -> Face) {
        self.motion = motion
        self.face = face()
    }

    var body: some View {
        GeometryReader { proxy in
            let inset = proxy.safeAreaInsets
            let width = proxy.size.width + inset.leading + inset.trailing
            let height = proxy.size.height + inset.top + inset.bottom
            // A large sheet is bottom-aligned and starts below the status bar.
            let originY = max(0, motion.windowHeight - height)
            let fallback = CGRect(x: 32, y: 36, width: max(32, proxy.size.width - 64),
                                  height: max(32, proxy.size.width - 64))
            let destination = motion.artwork.isEmpty ? fallback : motion.artwork
            let bar = motion.source.offsetBy(dx: 0, dy: -originY)
            let target = destination.offsetBy(dx: inset.leading, dy: inset.top)
            let geometry = PlayerTransitionGeometry(
                bounds: CGRect(origin: .zero, size: CGSize(width: width, height: height)),
                source: bar, artworkTarget: target,
                elements: motion.frame, direction: motion.direction, settled: motion.settled,
                displayRadius: PlayerDisplayCorner.radius)
            ZStack(alignment: .topLeading) {
                Color.black
                    .opacity(geometry.dimAlpha)
                    .frame(width: width, height: height)
                    .allowsHitTesting(false)
                PhonePlayerSurface(
                    face: face.frame(width: proxy.size.width, height: proxy.size.height)
                        .environment(\.playerSheetOriginY, originY)
                        .offset(x: inset.leading, y: inset.top),
                    motion: motion, geometry: geometry, bar: bar, target: target)
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .offset(x: -inset.leading, y: -inset.top)
        }
        .task(id: motion.artwork.isEmpty) {
            // A page without a cover must still open. Never wait on network I/O.
            if motion.artwork.isEmpty {
                try? await Task.sleep(for: .milliseconds(65))
            }
            guard !Task.isCancelled else { return }
            motion.open()
        }
    }
}

struct PhoneControlsMotion: ViewModifier {
    @Environment(\.playerSheetOriginY) private var originY
    @Environment(PhonePlayerMotion.self) private var motion: PhonePlayerMotion?
    let top: CGFloat
    func body(content: Content) -> some View {
        if let motion {
            let f = motion.frame
            content
                .coordinateSpace(name: PlayerCoordinates.name)
                .opacity(PlayerTransitionMath.clamp(f.contentOpacity))
                .scaleEffect(0.95 + 0.05 * PlayerTransitionMath.clamp(f.faceScaleProgress))
                .offset(y: (motion.source.minY - originY - top) * (1 - PlayerTransitionMath.clamp(f.controlsPosition)))
        } else {
            content
        }
    }
}

struct PhoneArtworkDestination: ViewModifier {
    @Environment(PhonePlayerMotion.self) private var motion: PhonePlayerMotion?
    func body(content: Content) -> some View {
        if let motion {
            content
                .opacity(motion.settled ? 1 : 0)
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .named(PlayerCoordinates.name))
                } action: { frame in
                    guard frame.width > 0, frame.height > 0, !frame.isInfinite,
                          motion.settled || motion.artwork.isEmpty else { return }
                    motion.artwork = frame
                }
        } else {
            content
        }
    }
}

// Limit the tint animation to the background. The track labels and buttons
// stay legible while the bar's material still shows the screen underneath.
struct PhoneBackdropFade: ViewModifier {
    @Environment(PhonePlayerMotion.self) private var motion: PhonePlayerMotion?
    func body(content: Content) -> some View {
        content.opacity(motion.map { PlayerTransitionMath.clamp($0.frame.backdropOpacity) } ?? 1)
    }
}