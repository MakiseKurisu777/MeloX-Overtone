import UIKit
import Combine
import SwiftUI

/// Keeps the Now Playing presentation state outside `ContentView` so opening
/// and closing the player invalidates only the cover modifier instead of the
/// whole tab tree and tab bar accessory during the zoom transition.
final class PlayerChromeState: ObservableObject {
    static let shared = PlayerChromeState()

    @Published var showNowPlaying = false

    private(set) var initialPage: NowPlayingPage = .artwork

    private init() {}

    func present(initialPage: NowPlayingPage) {
        self.initialPage = initialPage
        showNowPlaying = true
    }
}

enum NowPlayingTransitionID {
    static let surface = "now-playing-surface"
}

extension View {
    /// Marks the mini player bar as the source of the player's zoom transition.
    func nowPlayingTransitionSource(in namespace: Namespace.ID) -> some View {
        matchedTransitionSource(
            id: NowPlayingTransitionID.surface,
            in: namespace
        )
    }
}

/// The player's full-screen cover, bound to `PlayerChromeState` here so
/// presenting and dismissing it re-renders only this modifier, not the window.
struct PlayerChromeCover<Cover: View>: ViewModifier {
    @ObservedObject private var chrome = PlayerChromeState.shared

    @Environment(\.accessibilityReduceMotion) private var reduced
    let namespace: Namespace.ID
    let onDismiss: () -> Void
    @ViewBuilder let cover: (NowPlayingPage) -> Cover

    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            content.background {
                PhonePlayerPresenter(show: chrome.showNowPlaying, reduced: reduced,
                                     page: chrome.initialPage, onDismiss: onDismiss, cover: cover)
                    .frame(width: 0, height: 0)
            }
        } else {
            content.fullScreenCover(
                isPresented: $chrome.showNowPlaying,
                onDismiss: onDismiss
            ) { standardPlayer }
        }
    }

    private var standardPlayer: some View {
        cover(chrome.initialPage)
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .navigationTransition(
                .zoom(
                    sourceID: NowPlayingTransitionID.surface,
                    in: namespace
                )
            )
            .presentationBackground(.clear)
    }
}

// A separate hosting root needs the same app stores as the window. Keep its
// UIKit dismissal action, safe areas and traits local to the presented view.
private struct PhonePlayerPresenter<Cover: View>: UIViewControllerRepresentable {
    let show: Bool
    let reduced: Bool
    let page: NowPlayingPage
    let onDismiss: () -> Void
    let cover: (NowPlayingPage) -> Cover
    @Environment(AppSettings.self) private var settings
    @Environment(NeteaseAPI.self) private var api
    @Environment(LibraryStore.self) private var library
    @Environment(CloudMusicStore.self) private var cloud
    @Environment(DownloadStore.self) private var downloads
    @Environment(PlayerStore.self) private var player
    @Environment(ListenTogetherStore.self) private var listenTogether
    @Environment(LyricsStore.self) private var lyrics
    @Environment(FloatingLyricsController.self) private var floatingLyrics
    @Environment(LyricsNotificationController.self) private var lyricsNotifications
    @Environment(ScreenAwakeCoordinator.self) private var awake
    @Environment(AppReleaseNotesStore.self) private var releaseNotes
    @Environment(\.effectiveLyricsRefreshRate) private var rate

    func makeUIViewController(context: Context) -> PlayerAnchor { PlayerAnchor() }

    func updateUIViewController(_ anchor: PlayerAnchor, context: Context) {
        anchor.changed = onDismiss
        anchor.requested = show
        let currentRate = rate
        anchor.transition?.refreshRate = currentRate
        anchor.makePlayer = { transition, motion in
            transition.refreshRate = currentRate
            let root = Group {
                if let motion {
                    PhonePlayerSheet(motion: motion) {
                        cover(page).environment(motion)
                    }
                } else {
                    cover(page)
                }
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .environment(transition)
            .environment(settings).environment(api).environment(library)
            .environment(cloud).environment(downloads).environment(player)
            .environment(listenTogether).environment(lyrics).environment(floatingLyrics)
            .environment(lyricsNotifications).environment(awake).environment(releaseNotes)

            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
            return AnyView(PlayerPreferences(content: root, transition: transition, settings: settings))
        }
        anchor.reduced = reduced
        anchor.sync()
    }
}

private struct PlayerPreferences<Content: View>: View {
    let content: Content
    let transition: PhonePlayerTransition
    let settings: AppSettings
    var body: some View {
        content
            .environment(\.effectiveLyricsRefreshRate, transition.refreshRate)
            .environment(\.locale, settings.appLanguage.locale)
            .accentColor(settings.accent.color).tint(settings.accent.color)
    }
}

private final class PlayerAnchor: UIViewController {
    var makePlayer: ((PhonePlayerTransition, PhonePlayerMotion?) -> AnyView)?
    var changed: (() -> Void)?
    var requested = false
    var reduced = false
    private(set) var transition: PhonePlayerTransition?
    private var pending: Task<Void, Never>?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        sync()
    }

    func sync() {
        guard let root = viewIfLoaded?.window?.rootViewController else { return }
        if let transition {
            if !requested { transition.requestClose() }
            return
        }
        guard requested, let makePlayer else { return }
        // A widget deep link can arrive as another modal is being dismissed.
        if root.presentedViewController != nil || root.isBeingPresented {
            if pending == nil {
                pending = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(100))
                    self?.pending = nil
                    self?.sync()
                }
            }
            return
        }
        let driver = PhonePlayerTransition()
        transition = driver
        let motion = reduced ? nil : MiniBarProbe.capture()
        driver.motion = motion
        motion?.bind(to: driver)
        let host = UIHostingController(rootView: makePlayer(driver, motion))
        host.overrideUserInterfaceStyle = .dark
        host.modalPresentationStyle = .custom
        host.modalPresentationCapturesStatusBarAppearance = true
        host.transitioningDelegate = driver
        host.view.backgroundColor = .clear
        driver.host = host
        driver.didClose = { [weak self] in
            guard let self else { return }
            self.transition = nil
            self.requested = false
            PlayerChromeState.shared.showNowPlaying = false
            self.changed?()
        }
        // For a captured mini bar the transition driver owns the entrance.
        root.present(host, animated: motion == nil) { [weak self] in
            if self?.requested == false { driver.requestClose() }
        }
    }
}

private final class FullPlayerPresentation: UIPresentationController {
    override var shouldRemovePresentersView: Bool { false }
    override var shouldPresentInFullscreen: Bool { true }
    override var frameOfPresentedViewInContainerView: CGRect { containerView?.bounds ?? .zero }
    private var fittedSize: CGSize = .zero
    override func containerViewWillLayoutSubviews() {
        super.containerViewWillLayoutSubviews()
        if !presentedViewController.isBeingDismissed {
            guard let surface = presentedView else { return }
            surface.frame = frameOfPresentedViewInContainerView
            guard let window = surface.window, !surface.bounds.isEmpty,
                  fittedSize != surface.bounds.size else { return }
            fittedSize = surface.bounds.size
            // Resolve against the stationary full-screen container once per size.
            // The translated player must never recompute its corners from its position.
            UIView.performWithoutAnimation {
                let estimate = PlayerCorners.estimate(top: window.safeAreaInsets.top,
                                                      bottom: window.safeAreaInsets.bottom,
                                                      side: max(window.safeAreaInsets.left, window.safeAreaInsets.right))
                var radius = PlayerDisplayCorner.fallback(for: window.bounds.size, estimate: estimate)
                if #available(iOS 26.0, *) {
                    if let measured = PlayerDisplayCorner.measure(surface) { radius = measured }
                    surface.cornerConfiguration = .uniformCorners(radius: .fixed(Double(radius)))
                } else {
                    surface.layer.cornerRadius = radius
                }
                PlayerDisplayCorner.store(radius)
                surface.layer.cornerCurve = .continuous
                surface.clipsToBounds = true
            }
        }
    }
    override func dismissalTransitionDidEnd(_ completed: Bool) {
        super.dismissalTransitionDidEnd(completed)
        (presentedViewController.transitioningDelegate as? PhonePlayerTransition)?.ended(completed)
    }
}

enum PlayerCorners {
    // Older systems do not expose the resolved container radius.
    static func estimate(top: CGFloat, bottom: CGFloat, side: CGFloat) -> CGFloat {
        guard bottom > 0 || side > 0 else { return 0 }
        let inset = max(top, side)
        return inset >= 55 ? min(inset, 64) : max(0, inset - 5)
    }
}

/// 全页下拉手势起手策略（AM：|dy| > 0.5|dx| 且向下；Claria 收起方向向下）
enum PlayerPullPolicy {
    static func begins(_ v: CGPoint) -> Bool {
        v.y > 0 && v.y > abs(v.x) * PlayerTransitionSpec.Gesture.verticalDominanceRatio
    }
}

struct PlayerPullGesture: UIGestureRecognizerRepresentable {
    let transition: PhonePlayerTransition?
    let enabled: Bool
    final class Gate: NSObject, UIGestureRecognizerDelegate {
        weak var owner: PhonePlayerTransition?
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer, owner?.canBeginPull == true else { return false }
            return PlayerPullPolicy.begins(pan.velocity(in: pan.view?.window))
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Gate { Gate() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = PlayerTransitionSpec.Gesture.maximumTouches
        context.coordinator.owner = transition
        pan.delegate = context.coordinator
        pan.isEnabled = enabled && transition != nil
        return pan
    }
    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.owner = transition
        let active = enabled && transition != nil
        if pan.isEnabled != active { pan.isEnabled = active }
    }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        transition?.handle(pan)
    }
}

@Observable final class PhonePlayerTransition: NSObject, UIViewControllerTransitioningDelegate {
    var refreshRate: LyricsRefreshRate = .lowPowerValue
    @ObservationIgnored weak var host: UIViewController?
    @ObservationIgnored weak var motion: PhonePlayerMotion?
    @ObservationIgnored var didClose: (() -> Void)?
    @ObservationIgnored private var closeRequested = false
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private var pendingDismissCompletion: ((Bool) -> Void)?

    /// 下拉手势准入：宿主稳定呈现 + 驱动器处于可接管态（expanded / 归位中 / 反向中）
    var canBeginPull: Bool {
        guard let host, let motion else { return false }
        return host.viewIfLoaded?.window != nil && !host.isBeingPresented && !host.isBeingDismissed
            && host.presentedViewController == nil && !closeRequested && motion.driver.canBeginPull
    }

    func startPresenting() {
        guard let motion else { return }
        if motion.driver.startPresenting(at: CACurrentMediaTime()) {
            motion.startTickerIfNeeded()
        }
    }

    func requestClose() {
        closeRequested = true
        guard let host, !host.isBeingPresented, !host.isBeingDismissed else { return }
        host.presentingViewController?.dismiss(animated: true)
    }

    // MARK: - 交互式收起

    func handle(_ pan: UIPanGestureRecognizer) {
        guard let host, let motion else { return }
        let window = host.view.window
        let now = CACurrentMediaTime()
        switch pan.state {
        case .began:
            guard canBeginPull, motion.beginDrag(at: now) else { return }
            dragging = true
        case .changed:
            guard dragging else { return }
            motion.drag(translation: pan.translation(in: window).y, at: now)
        case .ended, .cancelled, .failed:
            guard dragging else { return }
            dragging = false
            let velocity = pan.state == .ended ? pan.velocity(in: window).y : 0
            motion.endDrag(velocity: velocity, at: now)
        default:
            break
        }
    }

    // MARK: - 非交互关闭（reverse() 反向执行器）

    func runReverseDismiss(completion: @escaping (Bool) -> Void) {
        guard let motion else {
            completion(true)
            return
        }
        if motion.driver.mode == .collapsed || motion.frame.container <= 0.0005 {
            completion(true)
            return
        }
        pendingDismissCompletion = completion
        if motion.driver.reverseTowardsCollapsed(at: CACurrentMediaTime()) {
            motion.startTickerIfNeeded()
        } else {
            pendingDismissCompletion = nil
            completion(true)
        }
    }

    /// 驱动落位折叠：交互式收尾 → 无动画 dismiss；反向执行器 → 完成测试句柄
    func driverDidCollapse() {
        if let completion = pendingDismissCompletion {
            pendingDismissCompletion = nil
            completion(true)
            return
        }
        guard let host, !host.isBeingDismissed else { return }
        host.presentingViewController?.dismiss(animated: false) { [weak self] in
            self?.ended(true)
        }
    }

    func ended(_ completed: Bool) {
        dragging = false
        if completed {
            let callback = didClose
            didClose = nil
            pendingDismissCompletion = nil
            callback?()
        } else if closeRequested {
            closeRequested = false
            Task { @MainActor in self.requestClose() }
        }
    }

    // MARK: - UIViewControllerTransitioningDelegate

    func presentationController(forPresented presented: UIViewController, presenting: UIViewController?,
                                source: UIViewController) -> UIPresentationController? {
        FullPlayerPresentation(presentedViewController: presented, presenting: presenting)
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        guard motion != nil else { return nil }
        return PlayerReverseDismissAnimator(transition: self)
    }
}

/// 非交互关闭动画器：不接管 UIKit 过渡时长，由驱动器的反向执行器推进，
/// 落位折叠后回调 context.completeTransition。
private final class PlayerReverseDismissAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    weak var transition: PhonePlayerTransition?
    init(transition: PhonePlayerTransition) {
        self.transition = transition
    }
    func transitionDuration(using context: UIViewControllerContextTransitioning?) -> TimeInterval {
        PlayerTransitionSpec.Container.response * 1.6
    }
    func animateTransition(using context: UIViewControllerContextTransitioning) {
        guard let transition, transition.motion != nil else {
            context.completeTransition(true)
            return
        }
        transition.runReverseDismiss { completed in
            context.completeTransition(completed)
        }
    }
}