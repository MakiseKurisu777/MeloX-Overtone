#if CLARIA_PAD18
import Combine
import SwiftUI
import UIKit

/// Entry gate for the dedicated iPadOS 18 player stack.
enum Pad18Build {
    static var isEnabled: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }
}

/// Progress bridge for the SwiftUI app chrome behind the UIKit sheet.
/// `value` is 0 while the player is closed and 1 while the sheet is fully open;
/// the mini player / tab accessory shrinks as the sheet expands and grows back
/// while the sheet is pulled down.
final class Pad18SheetProgress: ObservableObject {
    static let shared = Pad18SheetProgress()
    @Published var value: CGFloat = 0
    @Published var interactive = false

    private init() {}

    func set(_ newValue: CGFloat, interactive: Bool) {
        self.interactive = interactive
        let clamped = min(max(newValue, 0), 1)
        if abs(value - clamped) > 0.000_5 || self.interactive != interactive {
            value = clamped
        }
    }
}

struct Pad18MiniPlayerPullEffect: ViewModifier {
    @ObservedObject private var progress = Pad18SheetProgress.shared

    func body(content: Content) -> some View {
        content
            .scaleEffect(CGFloat(1) - CGFloat(0.08) * progress.value, anchor: .bottom)
            .opacity(Double(1 - 0.18 * progress.value))
            .animation(
                progress.interactive
                    ? nil
                    : .timingCurve(0.1878, 0.0023, 0.5399, 0.9629, duration: 0.5),
                value: progress.value
            )
    }
}

/// Screen-space frame of the mini player. It is captured before the sheet is
/// presented so the 18.7.2-style transition can use it as its source geometry.
final class Pad18MiniPlayerFrameStore {
    static let shared = Pad18MiniPlayerFrameStore()
    var frame: CGRect = .zero
    private init() {}

    func update(_ frame: CGRect) {
        guard frame.width > 0, frame.height > 0 else { return }
        self.frame = frame
    }
}

struct Pad18MiniPlayerFrameRecorder: ViewModifier {
    func body(content: Content) -> some View {
        content.background {
            GeometryReader { proxy in
                let frame = proxy.frame(in: .global)
                Color.clear
                    .onAppear { Pad18MiniPlayerFrameStore.shared.update(frame) }
                    .onChange(of: frame) { _, newFrame in
                        Pad18MiniPlayerFrameStore.shared.update(newFrame)
                    }
            }
        }
    }
}

/// Container used while the sheet expands or contracts. The full-size SwiftUI
/// content stays pinned to the bottom of this window, so it never reflows during
/// the frame change. The window itself is the 14pt continuous rounded mask.
final class Pad18RevealView: UIView {
    private let contentView: UIView
    private let contentSize: CGSize

    init(contentView: UIView, contentSize: CGSize) {
        self.contentView = contentView
        self.contentSize = contentSize
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        contentView.frame = CGRect(origin: .zero, size: contentSize)
        addSubview(contentView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let x = (bounds.width - contentSize.width) / 2
        let y = bounds.height - contentSize.height
        contentView.frame = CGRect(x: x, y: y, width: contentSize.width, height: contentSize.height)
    }

    func detachContentView(into container: UIView, frame: CGRect) {
        contentView.removeFromSuperview()
        contentView.frame = frame
        container.addSubview(contentView)
    }
}

final class Pad18DimmingView: UIView {}

@MainActor
final class Pad18SheetAnimator: NSObject, UIViewControllerAnimatedTransitioning, UIViewControllerInteractiveTransitioning {
    let isPresenting: Bool
    let sourceFrame: CGRect
    let reduceMotion: Bool
    let isInteractive: Bool

    private var context: UIViewControllerContextTransitioning?
    private var animator: UIViewPropertyAnimator?
    private var reveal: Pad18RevealView?
    private var movingView: UIView?
    private var currentFrame: CGRect = .zero
    private var targetFrame: CGRect = .zero
    private var interactiveFinishing = true
    private var didCancel = false

    init(isPresenting: Bool, sourceFrame: CGRect, reduceMotion: Bool, interactive: Bool = false) {
        self.isPresenting = isPresenting
        self.sourceFrame = sourceFrame
        self.reduceMotion = reduceMotion
        self.isInteractive = interactive
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        reduceMotion ? 0.01 : 0.5
    }

    private func timingParameters() -> UITimingCurveProvider {
        if reduceMotion {
            return UICubicTimingParameters(animationCurve: .linear)
        }
        // 18.7.2: UIViewPropertyAnimator(duration: 0.5) + MPCubicSpring(3, 500, 1000)
        // equivalent cubic control points (0.1878, 0.0023) -> (0.5399, 0.9629).
        return UICubicTimingParameters(
            controlPoint1: CGPoint(x: 0.1878, y: 0.0023),
            controlPoint2: CGPoint(x: 0.5399, y: 0.9629)
        )
    }

    private func resolvedSourceFrame(in container: UIView, finalFrame: CGRect) -> CGRect {
        let converted = sourceFrame.isEmpty ? .zero : container.convert(sourceFrame, from: nil)
        let bounds = container.bounds
        let fallback = CGRect(
            x: finalFrame.minX + 8,
            y: finalFrame.maxY - 78,
            width: finalFrame.width - 16,
            height: 64
        )
        let candidate = converted.isEmpty || converted.width < 1 || converted.height < 1 ? fallback : converted
        let clipped = candidate.intersection(bounds)
        guard !clipped.isNull, clipped.width > 1, clipped.height > 1 else { return fallback }
        return clipped
    }

    private func applyCornerRadius(to view: UIView) {
        view.layer.cornerRadius = 14
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        if !isPresenting && (transitionContext.isInteractive || isInteractive) {
            beginInteractiveDismissIfNeeded(transitionContext)
            return
        }
        if isPresenting {
            animatePresentation(using: transitionContext)
        } else {
            animateDismissal(using: transitionContext)
        }
    }

    private func animatePresentation(using transitionContext: UIViewControllerContextTransitioning) {
        let container = transitionContext.containerView
        guard let toVC = transitionContext.viewController(forKey: .to),
              let toView = transitionContext.view(forKey: .to) ?? toVC.view else {
            transitionContext.completeTransition(false)
            return
        }
        let finalFrame = transitionContext.finalFrame(for: toVC)
        let startFrame = resolvedSourceFrame(in: container, finalFrame: finalFrame)

        Pad18SheetProgress.shared.set(1, interactive: false)
        toView.removeFromSuperview()
        applyCornerRadius(to: toView)

        let reveal = Pad18RevealView(contentView: toView, contentSize: finalFrame.size)
        reveal.frame = startFrame
        container.addSubview(reveal)
        reveal.layoutIfNeeded()
        let dimming = container.subviews.compactMap { $0 as? Pad18DimmingView }.first
        dimming?.alpha = 0

        let animator = UIViewPropertyAnimator(
            duration: transitionDuration(using: transitionContext),
            timingParameters: timingParameters()
        )
        animator.addAnimations {
            reveal.frame = finalFrame
            dimming?.alpha = 1
        }
        animator.addCompletion { _ in
            let cancelled = transitionContext.transitionWasCancelled
            if cancelled {
                Pad18SheetProgress.shared.set(0, interactive: false)
                reveal.removeFromSuperview()
            } else {
                UIView.performWithoutAnimation {
                    reveal.detachContentView(into: container, frame: finalFrame)
                    reveal.removeFromSuperview()
                    toView.layoutIfNeeded()
                }
            }
            transitionContext.completeTransition(!cancelled)
        }
        animator.startAnimation()
    }

    private func animateDismissal(using transitionContext: UIViewControllerContextTransitioning) {
        guard let (_, reveal, fromView, originalFrame, _, _, animator) =
                prepareDismissal(transitionContext, paused: false) else {
            transitionContext.completeTransition(false)
            return
        }
        if !transitionContext.isInteractive && !isInteractive {
            Pad18SheetProgress.shared.set(0, interactive: false)
        }
        animator.addCompletion { [weak self] _ in
            let cancelled = transitionContext.transitionWasCancelled || (self?.didCancel ?? false)
            if cancelled {
                Pad18SheetProgress.shared.set(1, interactive: false)
            }
            self?.finishDismissal(cancelled: cancelled, reveal: reveal, fromView: fromView, originalFrame: originalFrame, context: transitionContext)
        }
        animator.startAnimation()
    }

    private func prepareDismissal(
        _ transitionContext: UIViewControllerContextTransitioning,
        paused: Bool
    ) -> (UIViewController, Pad18RevealView, UIView, CGRect, CGRect, Pad18DimmingView?, UIViewPropertyAnimator)? {
        let container = transitionContext.containerView
        guard let fromVC = transitionContext.viewController(forKey: .from),
              let fromView = transitionContext.view(forKey: .from) else { return nil }

        let originalFrame = fromView.convert(fromView.bounds, to: container)
        let target = resolvedSourceFrame(in: container, finalFrame: container.bounds)

        fromView.removeFromSuperview()
        applyCornerRadius(to: fromView)

        let reveal = Pad18RevealView(contentView: fromView, contentSize: originalFrame.size)
        reveal.frame = originalFrame
        container.addSubview(reveal)
        reveal.layoutIfNeeded()
        let dimming = container.subviews.compactMap { $0 as? Pad18DimmingView }.first
        dimming?.alpha = 1

        let animator = UIViewPropertyAnimator(
            duration: transitionDuration(using: transitionContext),
            timingParameters: timingParameters()
        )
        animator.addAnimations {
            reveal.frame = target
            dimming?.alpha = 0
        }
        if paused {
            animator.startAnimation()
            animator.pauseAnimation()
            animator.fractionComplete = 0
        }
        return (fromVC, reveal, fromView, originalFrame, target, dimming, animator)
    }

    private func finishDismissal(
        cancelled: Bool,
        reveal: Pad18RevealView,
        fromView: UIView,
        originalFrame: CGRect,
        context: UIViewControllerContextTransitioning
    ) {
        if cancelled {
            UIView.performWithoutAnimation {
                reveal.detachContentView(into: context.containerView, frame: originalFrame)
                reveal.removeFromSuperview()
                fromView.layoutIfNeeded()
                context.containerView.subviews.compactMap { $0 as? Pad18DimmingView }.first?.alpha = 1
            }
        } else {
            reveal.removeFromSuperview()
        }
        context.completeTransition(!cancelled)
        self.context = nil
        self.animator = nil
        self.reveal = nil
        self.movingView = nil
    }

    // MARK: - UIViewControllerInteractiveTransitioning

    func startInteractiveTransition(_ transitionContext: UIViewControllerContextTransitioning) {
        beginInteractiveDismissIfNeeded(transitionContext)
    }

    private func beginInteractiveDismissIfNeeded(_ transitionContext: UIViewControllerContextTransitioning) {
        guard context == nil else { return }
        guard let (_, reveal, fromView, originalFrame, target, _, animator) =
                prepareDismissal(transitionContext, paused: true) else {
            transitionContext.completeTransition(false)
            return
        }
        context = transitionContext
        self.animator = animator
        self.reveal = reveal
        self.movingView = fromView
        currentFrame = originalFrame
        targetFrame = target
        Pad18SheetProgress.shared.set(1, interactive: true)
    }

    func updateInteractiveProgress(_ progress: CGFloat) {
        let clamped = min(max(progress, 0), 1)
        animator?.fractionComplete = clamped
        Pad18SheetProgress.shared.set(1 - clamped, interactive: true)
    }

    func finishInteractive() {
        guard let context, let animator else { return }
        interactiveFinishing = true
        Pad18SheetProgress.shared.set(0, interactive: false)
        context.finishInteractiveTransition()
        animator.addCompletion { [weak self] _ in
            guard let self, let reveal = self.reveal, let fromView = self.movingView else { return }
            self.finishDismissal(
                cancelled: context.transitionWasCancelled || !self.interactiveFinishing,
                reveal: reveal,
                fromView: fromView,
                originalFrame: self.currentFrame,
                context: context
            )
        }
        animator.continueAnimation(withTimingParameters: nil, durationFactor: 0)
    }

    func cancelInteractive() {
        guard let context, let animator, let reveal, let fromView = movingView else { return }
        interactiveFinishing = false
        didCancel = true
        Pad18SheetProgress.shared.set(1, interactive: false)
        animator.stopAnimation(true)
        context.cancelInteractiveTransition()
        finishDismissal(
            cancelled: true,
            reveal: reveal,
            fromView: fromView,
            originalFrame: currentFrame,
            context: context
        )
    }
}

/// Presentation controller for the iPadOS 18 full-screen player sheet: full
/// container bounds, dimmed app behind, 14pt continuous corners applied by the
/// presented view/animator (18.7.2 `_setCornerRadiusForPresentationAndDismissal:14`).
@MainActor
final class Pad18PresentationController: UIPresentationController {
    let dimmingView = Pad18DimmingView()

    override var frameOfPresentedViewInContainerView: CGRect {
        containerView?.bounds ?? .zero
    }

    override var shouldRemovePresentersView: Bool { false }

    override func presentationTransitionWillBegin() {
        guard let containerView else { return }
        dimmingView.backgroundColor = UIColor.black.withAlphaComponent(0.38)
        dimmingView.frame = containerView.bounds
        dimmingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dimmingView.alpha = 0
        containerView.insertSubview(dimmingView, at: 0)
    }

    override func presentationTransitionDidEnd(_ completed: Bool) {
        super.presentationTransitionDidEnd(completed)
        if completed {
            dimmingView.alpha = 1
        } else {
            dimmingView.removeFromSuperview()
        }
    }

    override func dismissalTransitionDidEnd(_ completed: Bool) {
        super.dismissalTransitionDidEnd(completed)
        if completed {
            dimmingView.removeFromSuperview()
        } else {
            dimmingView.alpha = 1
        }
    }

    override func containerViewDidLayoutSubviews() {
        super.containerViewDidLayoutSubviews()
        if let containerView {
            dimmingView.frame = containerView.bounds
            if !presentedViewController.isBeingDismissed,
               !presentedViewController.isBeingPresented {
                presentedView?.frame = frameOfPresentedViewInContainerView
            }
        }
    }
}

@MainActor
final class Pad18PlayerTransition: NSObject, UIViewControllerTransitioningDelegate, UIGestureRecognizerDelegate {
    weak var host: UIViewController?
    var sourceFrame: CGRect = .zero
    var reduceMotion = false
    var didClose: (() -> Void)?

    private(set) var isClosing = false
    private var closed = false
    private var interactiveAnimator: Pad18SheetAnimator?

    func presentationController(
        forPresented presented: UIViewController,
        presenting: UIViewController?,
        source: UIViewController
    ) -> UIPresentationController? {
        Pad18PresentationController(presentedViewController: presented, presenting: presenting)
    }

    func animationController(
        forPresented presented: UIViewController,
        presenting: UIViewController,
        source: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        Pad18SheetAnimator(isPresenting: true, sourceFrame: sourceFrame, reduceMotion: reduceMotion)
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        if let interactiveAnimator { return interactiveAnimator }
        return Pad18SheetAnimator(isPresenting: false, sourceFrame: sourceFrame, reduceMotion: reduceMotion)
    }

    func interactionControllerForDismissal(
        using animator: UIViewControllerAnimatedTransitioning
    ) -> UIViewControllerInteractiveTransitioning? {
        interactiveAnimator
    }

    func installDismissGesture(on view: UIView) {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        pan.cancelsTouchesInView = false
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let host, let panView = gesture.view else { return }
        let height = max(panView.bounds.height, 1)

        switch gesture.state {
        case .began:
            let animator = Pad18SheetAnimator(
                isPresenting: false,
                sourceFrame: sourceFrame,
                reduceMotion: reduceMotion,
                interactive: true
            )
            interactiveAnimator = animator
            host.dismiss(animated: true)
        case .changed:
            let translation = gesture.translation(in: panView)
            interactiveAnimator?.updateInteractiveProgress(translation.y / height)
        case .ended, .cancelled, .failed:
            guard let animator = interactiveAnimator else { return }
            interactiveAnimator = nil
            let translation = gesture.translation(in: panView)
            let velocity = gesture.velocity(in: panView)
            let percent = min(max(translation.y / height, 0), 1)
            let shouldFinish = gesture.state == .ended && (percent > 0.22 || velocity.y > 650)
            if shouldFinish {
                animator.finishInteractive()
            } else {
                animator.cancelInteractive()
            }
        default:
            break
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
              host != nil, let view = pan.view,
              !isClosing, !closed, interactiveAnimator == nil else { return false }
        let velocity = pan.velocity(in: view)
        guard velocity.y > 0, velocity.y > abs(velocity.x) * 0.75 else { return false }
        let location = pan.location(in: view)
        // Top chrome is always a drag handle. Lower drags only begin when the
        // content under the finger is not a scroll view that can scroll up.
        if location.y < 240 { return true }
        var hit = view.hitTest(location, with: nil)
        while let current = hit, current !== view {
            if let scrollView = current as? UIScrollView {
                let top = -scrollView.adjustedContentInset.top
                return scrollView.contentOffset.y <= top + 1
            }
            if current is UIControl {
                return false
            }
            hit = current.superview
        }
        // The Pad18 native player column has no scroll container, so dragging
        // anywhere outside a control is a valid sheet pull.
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    func requestClose(animated: Bool = true) {
        guard !isClosing, !closed, let host else { return }
        isClosing = true
        host.dismiss(animated: animated && !reduceMotion) { [weak self] in
            self?.notifyClosed()
        }
    }

    func notifyClosed() {
        guard !closed else { return }
        closed = true
        isClosing = false
        interactiveAnimator = nil
        didClose?()
    }
}

#if DEBUG && targetEnvironment(simulator)
extension Pad18PlayerTransition {
    func simulateInteractiveDismiss(mode: String) {
        guard let host else { return }
        let animator = Pad18SheetAnimator(
            isPresenting: false,
            sourceFrame: sourceFrame,
            reduceMotion: reduceMotion,
            interactive: true
        )
        interactiveAnimator = animator
        host.dismiss(animated: true)
        Task { @MainActor in
            let steps = 18
            let target: CGFloat = mode == "hold" ? 0.42 : 0.2
            for step in 1...steps {
                try? await Task.sleep(for: .milliseconds(16))
                animator.updateInteractiveProgress(target * CGFloat(step) / CGFloat(steps))
            }
            try? await Task.sleep(for: .milliseconds(220))
            if mode == "hold" {
                return
            }
            if mode == "finish" {
                animator.finishInteractive()
            } else {
                animator.cancelInteractive()
            }
            interactiveAnimator = nil
        }
    }
}
#endif

/// UIKit hosting controller used inside the sheet. `@Environment(\.dismiss)`
/// inside `NowPlayingView` dismisses the host controller directly, so report
/// that path back to the SwiftUI presentation binding as well.
final class Pad18PlayerHostingController<Content: View>: UIHostingController<Content> {
    var onDisappear: (() -> Void)?
    #if DEBUG && targetEnvironment(simulator)
    var onAutoPan: ((String) -> Void)?
    #endif

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        #if DEBUG && targetEnvironment(simulator)
        if let raw = ProcessInfo.processInfo.environment["PAD18_AUTO_CLOSE_MS"],
           let milliseconds = Double(raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + milliseconds / 1000) { [weak self] in
                self?.dismiss(animated: true)
            }
        }
        if let mode = ProcessInfo.processInfo.environment["PAD18_AUTO_PAN"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                self?.onAutoPan?(mode)
            }
        }
        #endif
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            onDisappear?()
        }
    }
}

private final class Pad18PlayerAnchor: UIViewController {
    var makePlayer: ((PlayerPresentation, Pad18PlayerTransition) -> AnyView)?
    var onClosed: (() -> Void)?
    var requestedPresentation: PlayerPresentation?
    var reduceMotion = false

    private(set) var transition: Pad18PlayerTransition?
    private var retryTask: Task<Void, Never>?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        sync()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        retryTask?.cancel()
        retryTask = nil
    }

    func sync() {
        guard isViewLoaded, view.window != nil else { return }
        if let transition {
            if requestedPresentation == nil && !transition.isClosing {
                transition.requestClose(animated: !reduceMotion)
            }
            return
        }
        guard let presentation = requestedPresentation, let makePlayer else { return }
        guard let root = view.window?.rootViewController else { return }
        if root.presentedViewController != nil || root.isBeingPresented {
            scheduleRetry()
            return
        }

        let transition = Pad18PlayerTransition()
        transition.sourceFrame = Pad18MiniPlayerFrameStore.shared.frame
        transition.reduceMotion = reduceMotion
        transition.didClose = { [weak self] in
            guard let self else { return }
            self.transition = nil
            self.onClosed?()
        }
        self.transition = transition

        let host = Pad18PlayerHostingController(rootView: makePlayer(presentation, transition))
        host.overrideUserInterfaceStyle = .dark
        host.modalPresentationStyle = .custom
        host.modalPresentationCapturesStatusBarAppearance = true
        host.transitioningDelegate = transition
        host.view.backgroundColor = .black
        host.view.layer.cornerRadius = 14
        host.view.layer.cornerCurve = .continuous
        host.view.clipsToBounds = true
        host.onDisappear = { [weak transition] in
            transition?.notifyClosed()
        }
        transition.host = host
        transition.installDismissGesture(on: host.view)
        #if DEBUG && targetEnvironment(simulator)
        host.onAutoPan = { [weak transition] mode in
            transition?.simulateInteractiveDismiss(mode: mode)
        }
        #endif

        root.present(host, animated: !reduceMotion) { [weak self] in
            if self?.requestedPresentation == nil {
                transition.requestClose(animated: true)
            }
        }
    }

    private func scheduleRetry() {
        guard retryTask == nil else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            self?.retryTask = nil
            self?.sync()
        }
    }
}

struct Pad18PlayerHost<Cover: View>: UIViewControllerRepresentable {
    let presentation: PlayerPresentation?
    let cover: (PlayerPresentation) -> Cover
    let onDismiss: () -> Void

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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIViewController(context: Context) -> UIViewController {
        Pad18PlayerAnchor()
    }

    func updateUIViewController(_ anchor: UIViewController, context: Context) {
        guard let anchor = anchor as? Pad18PlayerAnchor else { return }
        anchor.onClosed = onDismiss
        anchor.reduceMotion = reduceMotion
        anchor.requestedPresentation = presentation

        let currentRate = rate
        anchor.makePlayer = { destination, _ in
            let root = cover(destination)
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .environment(settings)
                .environment(api)
                .environment(library)
                .environment(cloud)
                .environment(downloads)
                .environment(player)
                .environment(listenTogether)
                .environment(lyrics)
                .environment(floatingLyrics)
                .environment(lyricsNotifications)
                .environment(awake)
                .environment(releaseNotes)
                .environment(\.effectiveLyricsRefreshRate, currentRate)
                .environment(\.locale, settings.appLanguage.locale)
                .accentColor(settings.accent.color)
                .tint(settings.accent.color)
                .environment(\.colorScheme, .dark)
                .preferredColorScheme(.dark)
            return AnyView(root)
        }
        anchor.sync()
    }
}
#endif
