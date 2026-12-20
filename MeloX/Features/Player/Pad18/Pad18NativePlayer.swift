#if CLARIA_PAD18
import AVFoundation
import AVKit
import MediaPlayer
import Combine
import MediaPlayer
import os
import SwiftUI
import UIKit

enum Pad18PageFade {
    static let duration: TimeInterval = 0.24
    static let animation: Animation = .easeInOut(duration: duration)
}

struct Pad18PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}

// MARK: - Artwork cache

@MainActor
final class Pad18ArtworkCache {
    static let shared = Pad18ArtworkCache()
    private let cache = NSCache<NSURL, UIImage>()
    private var pinned: [NSURL: UIImage] = [:]
    private var pinnedOrder: [NSURL] = []
    private var callbacks: [NSURL: [(UIImage?) -> Void]] = [:]

    private init() {
        cache.countLimit = 24
    }

    func cachedImage(for url: URL?) -> UIImage? {
        guard let url else { return nil }
        let key = url as NSURL
        if let image = pinned[key] { return image }
        return cache.object(forKey: key)
    }

    private func store(_ image: UIImage, for key: NSURL) {
        cache.setObject(image, forKey: key)
        pinned[key] = image
        pinnedOrder.removeAll { $0 == key }
        pinnedOrder.append(key)
        while pinnedOrder.count > 4 {
            let evicted = pinnedOrder.removeFirst()
            pinned.removeValue(forKey: evicted)
        }
    }

    func load(_ url: URL?, preferredPixelSize: Int = 1000, completion: @escaping (UIImage?) -> Void) {
        guard let url else {
            completion(nil)
            return
        }
        let key = url as NSURL
        if let image = cachedImage(for: url) {
            completion(image)
            return
        }
        if callbacks[key] != nil {
            callbacks[key]?.append(completion)
            return
        }
        callbacks[key] = [completion]
        Task { [weak self] in
            let data = try? await ArtworkDataLoader.data(from: url, preferredPixelSize: preferredPixelSize)
            let image = data.flatMap { UIImage(data: $0) }
            guard let self else { return }
            if let image {
                self.store(image, for: key)
            }
            let handlers = self.callbacks.removeValue(forKey: key) ?? []
            handlers.forEach { $0(image) }
        }
    }
}

// MARK: - State / actions

struct Pad18PlayerState {
    var songID: Int?
    var title: String = ""
    var subtitle: String = ""
    var artworkURL: URL?
    var isPlaying = false
    var isLoading = false
    var progress: TimeInterval = 0
    var duration: TimeInterval = 1
    var volume: Double = 1
    var volumeMode: PlayerVolumeControlMode = .hidden
    var isShuffled = false
    var repeatMode: RepeatMode = .off
    var qualityText: String?
    var isFavorite = false
    var accentColor: Color = .white

    static let empty = Pad18PlayerState()
}

struct Pad18PlayerActions {
    var togglePlay: () -> Void = {}
    var next: () -> Void = {}
    var previous: () -> Void = {}
    var toggleShuffle: () -> Void = {}
    var cycleRepeat: () -> Void = {}
    var toggleFavorite: () -> Void = {}
    var addToQueue: () -> Void = {}
    var seek: (TimeInterval) -> Void = { _ in }
    var previewVolume: (Double) -> Void = { _ in }
    var commitVolume: (Double) -> Void = { _ in }
}

// MARK: - Slider (iPadOS 18.7.2 MusicCoreUI.SliderView)

/// Reimplementation of the reverse-engineered `MusicCoreUI.SliderView`:
/// no thumb, two clipped tracks; idle bar 7pt/3.5pt radius, dragging bar
/// 16pt/8pt radius; drag-in spring m=1 k=288 c=26.5 and release spring
/// m=2 k=500 c=40; touch-down begins immediately; the active tint keeps a
/// visible elapsed/remaining boundary; external updates use duration
/// max(0.1, 0.25 * |delta|) ease-in-out.
final class Pad18ScrubberControl: UIControl {
    var maximumValue: Double = 1
    private(set) var value: Double = 0
    var idleElapsedAlpha: CGFloat = 0.68
    var idleRemainingAlpha: CGFloat = 0.27
    var activeRemainingAlpha: CGFloat = 0.32
    var onEditingEnded: ((Bool) -> Void)?
    var onValueChanged: ((Double) -> Void)?

    private(set) var isScrubbing = false

    private let idleBarHeight: CGFloat = 7
    private let activeBarHeight: CGFloat = 16
    private let escapeHeight: CGFloat = 180

    private let trackContainer = UIView()
    private let elapsedView = UIView()
    private let remainingView = UIView()

    private var barHeight: CGFloat = 7
    private var barAnimator: UIViewPropertyAnimator?

    private var displayValue: Double = 0

    private var dragStartTouch: CGPoint = .zero
    private var dragStartWidth: CGFloat = 0
    private var dragStartValue: Double = 0
    private var lastFraction: Double = 0

    private let impactGenerator = UIImpactFeedbackGenerator(style: .light)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clearsContextBeforeDrawing = true
        isMultipleTouchEnabled = false
        isExclusiveTouch = false

        trackContainer.backgroundColor = .clear
        trackContainer.isUserInteractionEnabled = false
        trackContainer.clipsToBounds = true
        trackContainer.layer.cornerCurve = .continuous
        trackContainer.layer.masksToBounds = true
        addSubview(trackContainer)

        for view in [remainingView, elapsedView] {
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
            trackContainer.addSubview(view)
        }

        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        updateTrackColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self,
                                 UITraitDisplayScale.self]) { (view: Pad18ScrubberControl, _: UITraitCollection) in
            view.updateTrackColors()
            view.setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        barAnimator?.stopAnimation(true)
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 24)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            impactGenerator.prepare()
            layoutTrackFrames()
        } else {
            if isScrubbing { cancelTracking(with: nil) }
            barAnimator?.stopAnimation(true)
            barAnimator = nil
            barHeight = idleBarHeight
            updateTrackColors()
            layoutTrackFrames()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutTrackFrames()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: 0, dy: -12).contains(point)
    }

    /// Mirrors `SliderView.setValue(_:animated:)`.
    func setValue(_ newValue: Double, animated: Bool) {
        guard !isScrubbing else { return }
        let maxValue = max(maximumValue, 0.0001)
        let clampedValue = min(max(newValue, 0), maxValue)
        let newFraction = clampedValue / maxValue
        value = clampedValue
        guard abs(newFraction - displayValue) > 0.000_01 else { return }
        let oldFraction = displayValue
        if animated, window != nil, !UIAccessibility.isReduceMotionEnabled {
            displayValue = newFraction
            let duration = max(0.1, 0.25 * abs(newFraction - oldFraction))
            UIView.animate(withDuration: duration, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]) {
                self.layoutTrackFrames()
            }
        } else {
            displayValue = newFraction
            layoutTrackFrames()
        }
    }

    // MARK: UIControl tracking — begin again on touch-down, no pan threshold.

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard isEnabled, maximumValue > 0.0001, bounds.width > 1 else { return false }
        PadLog.event("scrub begin type=\(maximumValue <= 1 ? "gain" : "progress") percent=\(Int(displayValue*100))")
        isScrubbing = true
        let location = touch.location(in: self)
        dragStartTouch = location
        dragStartWidth = bounds.width * CGFloat(min(max(displayValue, 0), 1))
        dragStartValue = value
        lastFraction = displayValue
        impactGenerator.prepare()
        updateTrackColors()
        animateBarHeight(to: activeBarHeight, mass: 1.0, stiffness: 288.0, damping: 26.5)
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard isScrubbing else { return false }
        let location = touch.location(in: self)
        let verticalEscape = abs(location.y - dragStartTouch.y)
        guard verticalEscape < escapeHeight else {
            // Official recognizer cancels itself when the finger leaves a
            // 180pt vertical escape corridor.
            cancelTracking(with: event)
            return false
        }
        let rawDx = location.x - dragStartTouch.x
        let dx = effectiveUserInterfaceLayoutDirection == .rightToLeft ? -rawDx : rawDx
        let width = bounds.width
        let clampedWidth = min(max(dragStartWidth + dx, 0), width)
        let fraction = width > 1 ? Double(clampedWidth / width) : 0
        if (fraction <= 0 || fraction >= 1), fraction != lastFraction {
            impactGenerator.impactOccurred()
        }
        lastFraction = fraction
        value = fraction * maximumValue
        displayValue = fraction
        layoutTrackFrames()
        onValueChanged?(value)
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        if isScrubbing, let touch {
            _ = continueTracking(touch, with: event)
        }
        finishTracking(cancelled: false)
        super.endTracking(touch, with: event)
    }

    override func cancelTracking(with event: UIEvent?) {
        finishTracking(cancelled: true)
        super.cancelTracking(with: event)
    }

    private func finishTracking(cancelled: Bool) {
        guard isScrubbing else { return }
        PadLog.event("scrub end cancel=\(cancelled) percent=\(Int(displayValue*100))")
        isScrubbing = false
        if cancelled {
            value = dragStartValue
            displayValue = Double(dragStartValue / max(maximumValue, 0.0001))
            layoutTrackFrames()
        }
        updateTrackColors()
        animateBarHeight(to: idleBarHeight, mass: 2.0, stiffness: 500.0, damping: 40.0)
        onValueChanged?(value)
        onEditingEnded?(cancelled)
    }

    func cancelScrubbing() {
        if isScrubbing {
            cancelTracking(with: nil)
        }
    }

    // MARK: Core Animation rendering

    private func animateBarHeight(
        to height: CGFloat,
        mass: CGFloat,
        stiffness: CGFloat,
        damping: CGFloat
    ) {
        if let animator = barAnimator {
            let currentHeight = trackContainer.layer.presentation()?.bounds.height ?? barHeight
            animator.stopAnimation(false)
            animator.finishAnimation(at: .current)
            barHeight = currentHeight
            layoutTrackFrames()
        }
        barHeight = height
        let parameters = UISpringTimingParameters(
            mass: mass,
            stiffness: stiffness,
            damping: damping,
            initialVelocity: .zero
        )
        let animator = UIViewPropertyAnimator(duration: 1.0, timingParameters: parameters)
        animator.addAnimations { [weak self] in
            self?.layoutTrackFrames()
        }
        animator.addCompletion { [weak self, weak animator] _ in
            if let self, let animator, self.barAnimator === animator {
                self.barAnimator = nil
            }
        }
        animator.startAnimation()
        barAnimator = animator
    }

    private func layoutTrackFrames() {
        guard bounds.width > 1 else {
            trackContainer.frame = .zero
            elapsedView.frame = .zero
            remainingView.frame = .zero
            return
        }
        let height = max(barHeight, 1)
        let trackFrame = CGRect(x: bounds.midX - bounds.width / 2,
                                y: bounds.midY - height / 2,
                                width: bounds.width,
                                height: height)
        trackContainer.frame = trackFrame
        trackContainer.layer.cornerRadius = height / 2

        let fraction = CGFloat(min(max(displayValue, 0), 1))
        let fillWidth = bounds.width * fraction
        if effectiveUserInterfaceLayoutDirection == .rightToLeft {
            elapsedView.frame = CGRect(x: bounds.width - fillWidth, y: 0, width: fillWidth, height: height)
            remainingView.frame = CGRect(x: 0, y: 0, width: max(bounds.width - fillWidth, 0), height: height)
        } else {
            elapsedView.frame = CGRect(x: 0, y: 0, width: fillWidth, height: height)
            remainingView.frame = CGRect(x: fillWidth, y: 0, width: max(bounds.width - fillWidth, 0), height: height)
        }
    }

    private func updateTrackColors() {
        elapsedView.backgroundColor = resolvedColor(elapsedTrackColor)
        remainingView.backgroundColor = resolvedColor(remainingTrackColor)
    }

    private var elapsedTrackColor: UIColor {
        UIColor.white.withAlphaComponent(isScrubbing ? 1 : idleElapsedAlpha)
    }

    private var remainingTrackColor: UIColor {
        if isScrubbing {
            return UIColor.white.withAlphaComponent(0.30)
        }
        return UIColor.white.withAlphaComponent(idleRemainingAlpha)
    }

    private func resolvedColor(_ color: UIColor) -> UIColor {
        color.resolvedColor(with: traitCollection)
    }

    override func accessibilityIncrement() {
        let step = max(maximumValue * 0.05, 0.000_1)
        setValue(min(value + step, maximumValue), animated: true)
        onValueChanged?(value)
        onEditingEnded?(false)
    }

    override func accessibilityDecrement() {
        let step = max(maximumValue * 0.05, 0.000_1)
        setValue(max(value - step, 0), animated: true)
        onValueChanged?(value)
        onEditingEnded?(false)
    }
}

// MARK: - Native player column

private enum Pad18ColumnMetrics {
    static let artworkCornerRadius: CGFloat = 12
    static let artworkShadowRadius: CGFloat = 22
    static let metadataHeight: CGFloat = 58
    static let progressHeight: CGFloat = 42
    static let transportHeight: CGFloat = 54
    static let volumeHeight: CGFloat = 36
    // iPadOS 18.7.2 Apple Music: 28pt discs, 15.5pt visible gap, two discs
    // (favorite + more) flush with the 413pt column's trailing edge.
    static let metadataActionRowWidth: CGFloat = 88
    static let metadataActionTrailingBleed: CGFloat = 8
    static let metadataActionVisualWidth: CGFloat = 72

    static func metadataTitleY(height: CGFloat) -> CGFloat {
        519.5 * height / 834.0
    }

    static func metadataSubtitleY(height: CGFloat) -> CGFloat {
        543.5 * height / 834.0
    }

    static func metadataActionCenterY(height: CGFloat) -> CGFloat {
        544.5 * height / 834.0
    }

    static func metadataLabelsWidth(width: CGFloat) -> CGFloat {
        max(width - metadataActionVisualWidth - 8, 80)
    }

    static func artworkFrame(width: CGFloat, height: CGFloat) -> CGRect {
        let scale = height / 834
        let top = max(16, 77 * scale)
        let maximum = max(80, 519.5 * scale - 24 - top)
        // iPadOS 18.7.2 Music.app NowPlayingControlsViewController metrics:
        // 6,77,413,413,413,109,140,false,40,56,21,56 -> top=77pt, artwork=413pt.
        let side = max(80, min(width, 413 * scale, maximum))
        return CGRect(x: (width - side) / 2, y: top, width: side, height: side)
    }
}

private func pad18FormatTime(_ value: TimeInterval) -> String {
    guard value.isFinite else { return "0:00" }
    let seconds = max(0, Int(value))
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}

final class Pad18NativePlayerColumnView: UIView {
    private let artworkShadowView = UIView()
    private let artworkView = UIImageView()
    private let titleLabel = UILabel()
    private let progressControl = Pad18ScrubberControl()
    private let elapsedLabel = UILabel()
    private let remainingLabel = UILabel()
    private let qualityLabel = UILabel()
    private let shuffleButton = UIButton(type: .system)
    private let previousButton = UIButton(type: .system)
    private let playButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private let repeatButton = UIButton(type: .system)
    private let volumeLowImage = UIImageView()
    private let volumeControl = Pad18ScrubberControl()
    private let volumeHighImage = UIImageView()
    private var systemVolume: MPVolumeView?
    private var systemVolumeSlider: UISlider?
    private var volumeObservation: NSKeyValueObservation?
    private var volumeMode: PlayerVolumeControlMode = .hidden

    private var actions = Pad18PlayerActions()
    private var state = Pad18PlayerState.empty
    private var artworkURL: URL?
    private var artworkLoadInFlight = false
    private var artworkRetryCount = 0
    private var hasPlayedEntrance = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        setupViews()
        installActions()
        NotificationCenter.default.addObserver(self, selector: #selector(handleForeground),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        volumeObservation?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    private func setupViews() {
        artworkShadowView.backgroundColor = .clear
        artworkShadowView.layer.shadowColor = UIColor.black.cgColor
        artworkShadowView.layer.shadowOpacity = 0.20
        artworkShadowView.layer.shadowRadius = Pad18ColumnMetrics.artworkShadowRadius
        artworkShadowView.layer.shadowOffset = CGSize(width: 0, height: 10)
        addSubview(artworkShadowView)

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkView.layer.cornerRadius = Pad18ColumnMetrics.artworkCornerRadius
        artworkView.layer.cornerCurve = .continuous
        artworkView.layer.masksToBounds = true
        artworkShadowView.addSubview(artworkView)

        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        progressControl.maximumValue = 1
        progressControl.idleElapsedAlpha = 0.68
        progressControl.idleRemainingAlpha = 0.27
        progressControl.accessibilityLabel = "播放进度"
        addSubview(progressControl)

        for label in [elapsedLabel, remainingLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            label.textColor = UIColor.white.withAlphaComponent(0.50)
            label.text = "0:00"
            addSubview(label)
        }
        elapsedLabel.textAlignment = .left
        remainingLabel.textAlignment = .right

        qualityLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        qualityLabel.textColor = UIColor.white.withAlphaComponent(0.68)
        qualityLabel.textAlignment = .center
        qualityLabel.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        qualityLabel.layer.cornerRadius = 6
        qualityLabel.layer.cornerCurve = .continuous
        qualityLabel.layer.masksToBounds = true
        qualityLabel.isHidden = true
        addSubview(qualityLabel)

        configureTransportButton(shuffleButton, symbol: "shuffle", pointSize: 18, weight: .medium)
        configureTransportButton(previousButton, symbol: "backward.fill", pointSize: 28, weight: .medium)
        configureTransportButton(playButton, symbol: "play.fill", pointSize: 40, weight: .bold)
        configureTransportButton(nextButton, symbol: "forward.fill", pointSize: 28, weight: .medium)
        configureTransportButton(repeatButton, symbol: "repeat", pointSize: 18, weight: .medium)
        shuffleButton.tintColor = UIColor.white.withAlphaComponent(0.60)
        repeatButton.tintColor = UIColor.white.withAlphaComponent(0.60)
        addSubview(shuffleButton)
        addSubview(previousButton)
        addSubview(playButton)
        addSubview(nextButton)
        addSubview(repeatButton)

        volumeLowImage.image = UIImage(systemName: "speaker.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium))
        volumeHighImage.image = UIImage(systemName: "speaker.wave.3.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium))
        for imageView in [volumeLowImage, volumeHighImage] {
            imageView.tintColor = UIColor.white.withAlphaComponent(0.64)
            imageView.contentMode = .scaleAspectFit
            addSubview(imageView)
        }
        volumeControl.maximumValue = 1
        volumeControl.idleElapsedAlpha = 0.68
        volumeControl.idleRemainingAlpha = 0.27
        volumeControl.accessibilityLabel = "音量"
        addSubview(volumeControl)

        updateVolumeMode(.hidden)
    }

    @objc private func handleForeground() {
        guard window != nil else { return }
        if volumeMode == .system {
            resolveSystemVolumeIfNeeded()
            syncVolumeControlFromSystem(animated: false)
        }
        if artworkView.image == nil {
            artworkRetryCount = 0
            loadArtworkIfNeeded(state.artworkURL, force: true)
        } else {
            artworkShadowView.alpha = 1
            artworkView.alpha = 1
        }
    }

    private func updateVolumeMode(_ mode: PlayerVolumeControlMode) {
        PadLog.event("volume_mode \(mode.rawValue)")
        volumeControl.cancelScrubbing()
        systemVolume?.removeFromSuperview()
        systemVolume = nil
        systemVolumeSlider = nil
        volumeObservation?.invalidate()
        volumeObservation = nil
        volumeMode = mode
        let visible = mode != .hidden
        volumeControl.isHidden = !visible
        volumeLowImage.isHidden = !visible
        volumeHighImage.isHidden = !visible
        if mode == .system {
            let view = MPVolumeView(frame: .zero)
            view.showsRouteButton = false
            view.showsVolumeSlider = true
            view.tintColor = .white
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
            let clear = UIImage()
            for controlState: UIControl.State in [.normal, .highlighted, .disabled, .selected] {
                view.setVolumeThumbImage(clear, for: controlState)
                view.setMinimumVolumeSliderImage(clear, for: controlState)
                view.setMaximumVolumeSliderImage(clear, for: controlState)
            }
            insertSubview(view, belowSubview: volumeControl)
            systemVolume = view
            resolveSystemVolumeIfNeeded()
            DispatchQueue.main.async { [weak self] in
                self?.resolveSystemVolumeIfNeeded()
                self?.syncVolumeControlFromSystem(animated: false)
            }
            volumeObservation = AVAudioSession.sharedInstance().observe(
                \.outputVolume, options: [.new]
            ) { [weak self] _, change in
                let value = Double(change.newValue ?? AVAudioSession.sharedInstance().outputVolume)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.volumeMode == .system,
                          !self.volumeControl.isScrubbing else { return }
                    self.volumeControl.setValue(value, animated: true)
                }
            }
        }
        var elements: [UIView] = [
            progressControl, shuffleButton,
            previousButton, playButton, nextButton, repeatButton
        ]
        if visible { elements.append(volumeControl) }
        accessibilityElements = elements
        setNeedsLayout()
    }

    private func findVolumeSlider(in view: UIView) -> UISlider? {
        if let slider = view as? UISlider { return slider }
        for subview in view.subviews {
            if let slider = findVolumeSlider(in: subview) { return slider }
        }
        return nil
    }

    private func resolveSystemVolumeIfNeeded() {
        guard let systemVolume else { return }
        systemVolume.setNeedsLayout()
        systemVolume.layoutIfNeeded()
        if systemVolumeSlider == nil {
            systemVolumeSlider = findVolumeSlider(in: systemVolume)
        }
        if let slider = systemVolumeSlider {
            let current = Float(AVAudioSession.sharedInstance().outputVolume)
            if !volumeControl.isScrubbing, abs(slider.value - current) > 0.001 {
                slider.setValue(current, animated: false)
            }
        }
    }

    private func syncVolumeControlFromSystem(animated: Bool) {
        let value = Double(AVAudioSession.sharedInstance().outputVolume)
        if !volumeControl.isScrubbing {
            volumeControl.setValue(value, animated: animated)
        }
    }

    private func applySystemVolume(_ volume: Double) {
        resolveSystemVolumeIfNeeded()
        let clamped = Float(min(max(volume, 0), 1))
        if let slider = systemVolumeSlider {
            slider.setValue(clamped, animated: false)
            slider.sendActions(for: .valueChanged)
        }
    }

    private func configureTransportButton(
        _ button: UIButton,
        symbol: String,
        pointSize: CGFloat,
        weight: UIImage.SymbolWeight
    ) {
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        button.setImage(UIImage(systemName: symbol, withConfiguration: config), for: .normal)
        button.tintColor = .white
        button.contentHorizontalAlignment = .center
        button.contentVerticalAlignment = .center
    }

    private func installActions() {
        shuffleButton.addTarget(self, action: #selector(shuffleTapped), for: .touchUpInside)
        previousButton.addTarget(self, action: #selector(previousTapped), for: .touchUpInside)
        playButton.addTarget(self, action: #selector(playTapped), for: .touchUpInside)
        nextButton.addTarget(self, action: #selector(nextTapped), for: .touchUpInside)
        repeatButton.addTarget(self, action: #selector(repeatTapped), for: .touchUpInside)
        progressControl.onValueChanged = { [weak self] progress in
            self?.updateTimeLabels(progress: progress)
        }
        progressControl.onEditingEnded = { [weak self] cancelled in
            guard let self else { return }
            if cancelled {
                self.progressControl.setValue(self.state.progress, animated: false)
                self.updateTimeLabels(progress: self.progressControl.value)
            } else {
                self.actions.seek(self.progressControl.value)
            }
        }
        volumeControl.onValueChanged = { [weak self] volume in
            guard let self else { return }
            if self.volumeMode == .system {
                self.applySystemVolume(volume)
            } else {
                self.actions.previewVolume(volume)
            }
        }
        volumeControl.onEditingEnded = { [weak self] cancelled in
            guard let self else { return }
            if self.volumeMode == .system {
                if cancelled {
                    self.syncVolumeControlFromSystem(animated: false)
                } else {
                    self.applySystemVolume(self.volumeControl.value)
                    self.systemVolumeSlider?.sendActions(for: .touchUpInside)
                }
            } else {
                self.actions.commitVolume(self.volumeControl.value)
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        if volumeMode == .system {
            DispatchQueue.main.async { [weak self] in
                self?.resolveSystemVolumeIfNeeded()
                self?.syncVolumeControlFromSystem(animated: false)
            }
        }
        guard !hasPlayedEntrance else { return }
        hasPlayedEntrance = true
        DispatchQueue.main.async { [weak self] in
            self?.runEntranceAnimation()
        }
    }

    /// 18.7.2 `NowPlayingControlsViewController` spring groups: artwork uses
    /// 1/450/45, controls use 2/500/1000, 5/500/1000 and 2/300/28, with
    /// staggered child offsets (40/15/5) and a 0.10s delayed group.
    private func runEntranceAnimation() {
        guard window != nil, bounds.width > 1, !UIAccessibility.isReduceMotionEnabled else { return }

        let artworkGroup: [UIView] = [artworkShadowView]
        let metadataGroup: [UIView] = [titleLabel]
        let progressGroup: [UIView] = [progressControl, elapsedLabel, remainingLabel]
        let transportGroup: [UIView] = [shuffleButton, previousButton, playButton, nextButton, repeatButton]
        let volumeGroup: [UIView] = [volumeLowImage, volumeControl, volumeHighImage]

        func prepare(_ views: [UIView], offset: CGFloat, scale: CGFloat = 1) {
            for view in views {
                view.alpha = 0
                view.transform = CGAffineTransform(translationX: 0, y: offset).scaledBy(x: scale, y: scale)
            }
        }

        prepare(artworkGroup, offset: 28, scale: 0.96)
        prepare(metadataGroup, offset: 40)
        prepare(progressGroup, offset: 15)
        prepare(transportGroup, offset: 5)
        prepare(volumeGroup, offset: 5)

        animateSpring(artworkGroup, mass: 1, stiffness: 450, damping: 45, delay: 0.02)
        animateSpring(metadataGroup, mass: 5, stiffness: 500, damping: 1_000, delay: 0.05)
        animateSpring(progressGroup, mass: 2, stiffness: 500, damping: 1_000, delay: 0.08)
        animateSpring(transportGroup, mass: 2, stiffness: 500, damping: 1_000, delay: 0.10)
        animateSpring(volumeGroup, mass: 2, stiffness: 300, damping: 28, delay: 0.12)
    }

    private func animateSpring(
        _ views: [UIView],
        mass: CGFloat,
        stiffness: CGFloat,
        damping: CGFloat,
        delay: TimeInterval
    ) {
        let animator = UIViewPropertyAnimator(
            duration: 0,
            timingParameters: UISpringTimingParameters(
                mass: mass,
                stiffness: stiffness,
                damping: damping,
                initialVelocity: .zero
            )
        )
        animator.addAnimations {
            for view in views {
                view.alpha = 1
                view.transform = .identity
            }
        }
        animator.startAnimation(afterDelay: delay)
    }

    @objc private func shuffleTapped() { actions.toggleShuffle() }
    @objc private func previousTapped() { actions.previous() }
    @objc private func playTapped() { actions.togglePlay() }
    @objc private func nextTapped() { actions.next() }
    @objc private func repeatTapped() { actions.cycleRepeat() }

    func apply(state: Pad18PlayerState, actions: Pad18PlayerActions) {
        PadMonitor.count("playerColumn")
        let previous = self.state
        self.state = state
        self.actions = actions
        if previous.volumeMode != state.volumeMode { updateVolumeMode(state.volumeMode) }

        if titleLabel.text == nil || state.title != previous.title {
            titleLabel.text = state.title.isEmpty ? "未在播放" : state.title
            titleLabel.accessibilityLabel = state.title
        }

        // Play / pause symbol with a light crossfade.
        if state.isPlaying != previous.isPlaying {
            let symbol = state.isPlaying ? "pause.fill" : "play.fill"
            let configuration = UIImage.SymbolConfiguration(pointSize: 40, weight: .bold)
            UIView.transition(with: playButton, duration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.18,
                              options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.playButton.setImage(UIImage(systemName: symbol, withConfiguration: configuration), for: .normal)
            }
        }
        if state.isLoading != previous.isLoading { playButton.isEnabled = !state.isLoading }

        if state.repeatMode != previous.repeatMode {
            let configuration = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
            repeatButton.setImage(UIImage(systemName: state.repeatMode.systemImage, withConfiguration: configuration), for: .normal)
        }
        if state.isShuffled != previous.isShuffled || state.accentColor != previous.accentColor {
            shuffleButton.tintColor = state.isShuffled ? UIColor(state.accentColor) : UIColor.white.withAlphaComponent(0.60)
        }
        if state.repeatMode != previous.repeatMode || state.accentColor != previous.accentColor {
            repeatButton.tintColor = state.repeatMode == .off ? UIColor.white.withAlphaComponent(0.60) : UIColor(state.accentColor)
        }

        let maximumDuration = max(state.duration, 1)
        let songChanged = state.songID != previous.songID
        if songChanged { progressControl.cancelScrubbing() }
        if !progressControl.isScrubbing {
            let durationChanged = progressControl.maximumValue != maximumDuration
            progressControl.maximumValue = maximumDuration
            let progress = min(max(state.progress, 0), maximumDuration)
            if progressControl.value != progress || durationChanged || songChanged {
                // A normal tick is already a small fraction of a point. Avoid
                // starting another display link for every playback sample.
                let jump = abs(progressControl.value - progress)
                progressControl.setValue(progress, animated: !songChanged && state.isPlaying && jump > 0.5 && jump < 3)
            }
            updateTimeLabels(progress: progressControl.value)
        }
        if volumeMode == .independent {
            let volume = min(max(state.volume, 0), 1)
            if volumeControl.value != volume, !volumeControl.isScrubbing {
                volumeControl.setValue(volume, animated: true)
            }
        }
        loadArtworkIfNeeded(state.artworkURL)
    }

    private func loadArtworkIfNeeded(_ url: URL?, force: Bool = false) {
        guard let url else {
            artworkURL = nil
            artworkLoadInFlight = false
            artworkView.image = nil
            return
        }
        if !force, url == artworkURL { return }
        artworkURL = url
        artworkLoadInFlight = true
        if let cached = Pad18ArtworkCache.shared.cachedImage(for: url) {
            artworkLoadInFlight = false
            artworkRetryCount = 0
            artworkView.image = cached
            return
        }
        artworkView.image = nil
        Pad18ArtworkCache.shared.load(url, preferredPixelSize: 1000) { [weak self] image in
            guard let self, self.artworkURL == url else { return }
            self.artworkLoadInFlight = false
            if let image {
                self.artworkRetryCount = 0
                self.artworkView.image = image
            } else {
                self.scheduleArtworkRetry(for: url)
            }
        }
    }

    private func scheduleArtworkRetry(for url: URL) {
        guard artworkRetryCount < 3 else { return }
        artworkRetryCount += 1
        let delay = Double(artworkRetryCount)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.artworkView.image == nil, self.artworkURL == url else { return }
            self.loadArtworkIfNeeded(url, force: true)
        }
    }

    private var lastTimes: (Int, Int)?
    private func updateTimeLabels(progress: TimeInterval) {
        let clamped = min(max(progress, 0), max(state.duration, 0))
        let times = (Int(clamped), Int(max(state.duration - clamped, 0)))
        guard lastTimes?.0 != times.0 || lastTimes?.1 != times.1 else { return }
        lastTimes = times
        let elapsed = pad18FormatTime(clamped)
        let remaining = "−\(pad18FormatTime(max(state.duration - clamped, 0)))"
        if elapsedLabel.text != elapsed { elapsedLabel.text = elapsed }
        if remainingLabel.text != remaining { remainingLabel.text = remaining }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let height = bounds.height
        guard width > 1, height > 1 else { return }

        // Pixel measurements from iPadOS 18.7.2 Apple Music Now Playing at
        // 1194×834pt: artwork top 77 / side 413 (binary metrics 6,77,413,413),
        // title glyph top 524, subtitle glyph top 548, action center 544.5,
        // progress center 592.5, time glyph top 609.5, transport center 671.5,
        // volume center 744.5.
        let scale = height / 834.0
        let titleY = Pad18ColumnMetrics.metadataTitleY(height: height)
        let progressCenterY = 592.5 * scale
        let timeY = 606.0 * scale
        let transportCenterY = (state.volumeMode == .hidden ? 706.0 : 671.5) * scale
        let volumeCenterY = 744.5 * scale

        artworkShadowView.frame = Pad18ColumnMetrics.artworkFrame(width: width, height: height)
        artworkView.frame = artworkShadowView.bounds
        artworkShadowView.layer.shadowPath = UIBezierPath(
            roundedRect: artworkShadowView.bounds,
            cornerRadius: Pad18ColumnMetrics.artworkCornerRadius
        ).cgPath

        let labelsWidth = Pad18ColumnMetrics.metadataLabelsWidth(width: width)
        titleLabel.frame = CGRect(x: 0, y: titleY, width: labelsWidth, height: 26)

        progressControl.frame = CGRect(x: 0, y: progressCenterY - 12, width: width, height: 24)
        elapsedLabel.frame = CGRect(x: 0, y: timeY, width: 80, height: 16)
        remainingLabel.frame = CGRect(x: width - 80, y: timeY, width: 80, height: 16)

        let xScale = width / 413.0
        let transportCenters: [CGFloat] = [12.75, 109.0, 207.5, 302.5, 398.25]
        let transportY = transportCenterY
        shuffleButton.frame = CGRect(x: transportCenters[0] * xScale - 22, y: transportY - 22, width: 44, height: 44)
        previousButton.frame = CGRect(x: transportCenters[1] * xScale - 28, y: transportY - 28, width: 56, height: 56)
        playButton.frame = CGRect(x: transportCenters[2] * xScale - 30, y: transportY - 30, width: 60, height: 60)
        nextButton.frame = CGRect(x: transportCenters[3] * xScale - 28, y: transportY - 28, width: 56, height: 56)
        repeatButton.frame = CGRect(x: transportCenters[4] * xScale - 22, y: transportY - 22, width: 44, height: 44)

        if volumeMode != .hidden {
            volumeLowImage.frame = CGRect(x: 0, y: volumeCenterY - 12, width: 15, height: 24)
            volumeHighImage.frame = CGRect(x: width - 29, y: volumeCenterY - 12, width: 29, height: 24)
            let trackFrame = CGRect(x: 27, y: volumeCenterY - 12, width: max(width - 63, 40), height: 24)
            volumeControl.frame = trackFrame
            systemVolume?.frame = trackFrame
        }
    }
}

struct Pad18NativePlayerColumnRepresentable: UIViewRepresentable {
    let state: Pad18PlayerState
    let actions: Pad18PlayerActions

    func makeUIView(context: Context) -> Pad18NativePlayerColumnView {
        Pad18NativePlayerColumnView()
    }

    func updateUIView(_ uiView: Pad18NativePlayerColumnView, context: Context) {
        uiView.apply(state: state, actions: actions)
    }
}

// MARK: - Background

final class Pad18BackgroundView: UIView {
    private let imageView = UIImageView()
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let veilView = UIView()
    private let gradientLayer = CAGradientLayer()
    private var artworkURL: URL?
    private var artworkRetryCount = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        NotificationCenter.default.addObserver(self, selector: #selector(handleForeground),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        backgroundColor = UIColor(white: 0.08, alpha: 1)
        clipsToBounds = true

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.transform = CGAffineTransform(scaleX: 1.35, y: 1.35)
        addSubview(imageView)

        blurView.isUserInteractionEnabled = false
        addSubview(blurView)

        veilView.backgroundColor = UIColor.black.withAlphaComponent(0.16)
        veilView.isUserInteractionEnabled = false
        addSubview(veilView)

        gradientLayer.colors = [
            UIColor.black.withAlphaComponent(0.04).cgColor,
            UIColor.black.withAlphaComponent(0.12).cgColor,
            UIColor.black.withAlphaComponent(0.42).cgColor
        ]
        gradientLayer.locations = [0, 0.55, 1]
        layer.addSublayer(gradientLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleForeground() {
        guard window != nil, imageView.image == nil else { return }
        artworkRetryCount = 0
        apply(artworkURL: artworkURL, force: true)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = bounds
        blurView.frame = bounds
        veilView.frame = bounds
        gradientLayer.frame = bounds
    }

    func apply(artworkURL: URL?, force: Bool = false) {
        if !force, artworkURL == self.artworkURL { return }
        self.artworkURL = artworkURL
        guard let artworkURL else {
            imageView.image = nil
            return
        }
        artworkRetryCount = 0
        if let cached = Pad18ArtworkCache.shared.cachedImage(for: artworkURL) {
            imageView.image = cached
            return
        }
        imageView.image = nil
        Pad18ArtworkCache.shared.load(artworkURL, preferredPixelSize: 700) { [weak self] image in
            guard let self, self.artworkURL == artworkURL else { return }
            if let image {
                self.imageView.image = image
            } else {
                self.scheduleRetry(for: artworkURL)
            }
        }
    }

    private func scheduleRetry(for url: URL) {
        guard artworkRetryCount < 3 else { return }
        artworkRetryCount += 1
        let delay = Double(artworkRetryCount)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.imageView.image == nil, self.artworkURL == url else { return }
            self.apply(artworkURL: url, force: true)
        }
    }
}

struct Pad18BackgroundRepresentable: UIViewRepresentable {
    let artworkURL: URL?

    func makeUIView(context: Context) -> Pad18BackgroundView {
        Pad18BackgroundView()
    }

    func updateUIView(_ uiView: Pad18BackgroundView, context: Context) {
        uiView.apply(artworkURL: artworkURL)
    }
}

// MARK: - AirPlay route picker

struct Pad18RoutePickerRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .white
        view.backgroundColor = .clear
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - Root screen

struct Pad18PlayerLayout {
    static let grabberHeight: CGFloat = 64

    let viewport: CGSize
    let showsPanel: Bool

    private var isLandscape: Bool {
        viewport.width > viewport.height
    }

    private var horizontalMargin: CGFloat {
        if isLandscape { return 52 }
        return min(max(viewport.width * 0.045, 22), 60)
    }
    private var contentWidth: CGFloat {
        max(viewport.width - horizontalMargin * 2, 1)
    }
    private var spacing: CGFloat {
        // Official landscape geometry: left margin 52pt, player column
        // 413pt, lyrics content leading at 581pt -> 116pt gap.
        if isLandscape { return 116 }
        return min(max(viewport.width * 0.08, 32), 136)
    }

    var isCompact: Bool { viewport.width < 700 }

    var showsPlayerColumn: Bool { !(isCompact && showsPanel) }

    var playerWidth: CGFloat {
        if isLandscape {
            if isCompact { return showsPanel ? 0 : max(viewport.width - 32, 240) }
            return showsPanel ? min(413, max(260, (contentWidth - spacing) * 0.48)) : 413
        }
        if showsPanel {
            if isCompact { return 0 }
            return max(min((contentWidth - spacing) * 0.48, 430), 260)
        }
        if isCompact { return max(min(viewport.width - 32, 430), 240) }
        return max(min(viewport.width * 0.54, 430), 280)
    }

    var playerCenterX: CGFloat {
        if isLandscape, !isCompact {
            return showsPanel ? horizontalMargin + playerWidth / 2 : viewport.width / 2
        }
        return showsPanel && !isCompact ? horizontalMargin + playerWidth / 2 : viewport.width / 2
    }

    var panelWidth: CGFloat {
        if isCompact { return max(viewport.width - 32, 1) }
        if isLandscape {
            return max(viewport.width - horizontalMargin * 2 - playerWidth - spacing, 160)
        }
        return max(contentWidth - playerWidth - spacing, 160)
    }

    var panelCenterX: CGFloat {
        if isCompact { return viewport.width / 2 }
        if isLandscape {
            let leading = horizontalMargin + playerWidth + spacing
            return leading + panelWidth / 2
        }
        return horizontalMargin + playerWidth + spacing + panelWidth / 2
    }

    var lyricsFocusAnchorOffset: CGFloat {
        let width = showsPlayerColumn ? playerWidth : panelWidth
        let artworkCenter = Pad18ColumnMetrics.artworkFrame(width: width, height: viewport.height).midY
        // The first baseline sits near the upper third. Clamp the entire measured row below.
        return max(max(artworkCenter, viewport.height * 0.36) - NowPlayingTabletLayout.lyricsTopPadding, 0)
    }

    static func lyricsFocusPosition(
        anchor: CGFloat, rowHeight: CGFloat, viewportHeight: CGFloat,
        opaqueTop: CGFloat, opaqueBottom: CGFloat
    ) -> CGFloat {
        let scrollableHeight = viewportHeight - rowHeight
        guard scrollableHeight > 0 else { return 0 }
        let grabberBottom = grabberHeight - NowPlayingTabletLayout.lyricsTopPadding
        let minimum = min(max(opaqueTop, grabberBottom), scrollableHeight)
        let maximum = max(min(opaqueBottom - rowHeight, scrollableHeight), minimum)
        let y = min(max(anchor - rowHeight / 2, minimum), maximum)
        return y / scrollableHeight
    }
}

private enum Pad18AudioRoute {
    static func currentName() -> String? {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        guard let first = outputs.first(where: { !$0.portName.isEmpty }) else { return nil }
        return first.portName
    }
}

/// Window-level pan recognizer for pull-to-collapse. It mirrors the phone
/// player: a downward drag outside controls / scrolled content pulls the
/// complete sheet, and releasing past the threshold dismisses with the native
/// full-screen cover transition.
private struct Pad18PullDownObserver: UIViewControllerRepresentable {
    let onChange: (CGFloat) -> Void
    let onEnd: (CGFloat, CGFloat) -> Void

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.onChange = onChange
        controller.onEnd = onEnd
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onChange = onChange
        controller.onEnd = onEnd
        DispatchQueue.main.async { controller.installIfNeeded() }
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.uninstall()
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var onChange: ((CGFloat) -> Void)?
        var onEnd: ((CGFloat, CGFloat) -> Void)?
        private weak var pan: UIPanGestureRecognizer?
        private var dragging = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            installIfNeeded()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            uninstall()
        }

        func installIfNeeded() {
            guard pan == nil, let window = view.window else { return }
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            recognizer.delegate = self
            recognizer.maximumNumberOfTouches = 1
            recognizer.cancelsTouchesInView = false
            window.addGestureRecognizer(recognizer)
            pan = recognizer
        }

        func uninstall() {
            if let pan { pan.view?.removeGestureRecognizer(pan) }
            pan = nil
            dragging = false
        }

        @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard let window = gesture.view else { return }
            switch gesture.state {
            case .began:
                dragging = true
                onChange?(0)
            case .changed:
                guard dragging else { return }
                let translation = max(0, gesture.translation(in: window).y)
                onChange?(translation)
            case .ended, .cancelled, .failed:
                guard dragging else { return }
                dragging = false
                let translation = max(0, gesture.translation(in: window).y)
                let velocity = gesture.state == .ended ? gesture.velocity(in: window).y : 0
                onEnd?(translation, velocity)
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let window = pan.view else { return false }
            let velocity = pan.velocity(in: window)
            guard velocity.y > 0, velocity.y > abs(velocity.x) * 0.75 else { return false }
            let location = pan.location(in: window)
            if location.y < 120 { return true }
            var hit = window.hitTest(location, with: nil)
            while let current = hit, current !== window {
                if let scrollView = current as? UIScrollView {
                    let top = -scrollView.adjustedContentInset.top
                    return scrollView.contentOffset.y <= top + 1
                }
                if current is UIControl { return false }
                hit = current.superview
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

private struct Pad18PlayerSubtitleView: View {
    @Environment(\.openMusicRoute) private var openMusicRoute
    let song: Song

    var body: some View {
        HStack(spacing: 0) {
            artistControl
            if let album = song.album, !album.name.isEmpty {
                Text(verbatim: " — ")
                Button {
                    openMusicRoute(.album(album))
                } label: {
                    Text(verbatim: album.name)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.format("ui.album.go_to", album.name))
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 20, weight: .regular))
        .foregroundStyle(.white.opacity(0.70))
        .lineLimit(1)
        .truncationMode(.tail)
    }

    @ViewBuilder
    private var artistControl: some View {
        let artists = song.artists.filter { $0.id > 0 }
        if song.isPodcastProgram || artists.isEmpty {
            Text(verbatim: song.artistText)
        } else if artists.count == 1, let artist = artists.first {
            Button {
                openMusicRoute(.artist(artist.id))
            } label: {
                Text(verbatim: artist.name)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.format("ui.artist.go_to", artist.name))
        } else {
            Menu {
                ForEach(artists) { artist in
                    Button(artist.name) {
                        openMusicRoute(.artist(artist.id))
                    }
                }
            } label: {
                Text(verbatim: song.artistText)
            }
            .buttonStyle(.plain)
            .accessibilityHint("ui.artist.go_to_generic")
        }
    }
}

private struct Pad18PlayerColumn: View {
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasAppeared = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let subtitleY = Pad18ColumnMetrics.metadataSubtitleY(height: size.height)
            let actionCenterY = Pad18ColumnMetrics.metadataActionCenterY(height: size.height)
            let labelsWidth = Pad18ColumnMetrics.metadataLabelsWidth(width: size.width)
            let entranceOffset: CGFloat = hasAppeared ? 0 : 40
            let actionRowWidth = Pad18ColumnMetrics.metadataActionRowWidth

            ZStack(alignment: .topLeading) {
                Pad18NativePlayerColumnRepresentable(
                    state: playerState,
                    actions: actions(for: player.currentSong)
                )

                if let song = player.currentSong {
                    Pad18PlayerSubtitleView(song: song)
                        .frame(width: labelsWidth, height: 26, alignment: .leading)
                        .offset(x: 0, y: subtitleY + entranceOffset)
                        .opacity(hasAppeared ? 1 : 0)

                    NowPlayingSongActions(song: song, compact: true, officialCompact: true)
                        .frame(width: actionRowWidth, height: 44, alignment: .trailing)
                        .offset(
                            x: max(size.width - actionRowWidth + Pad18ColumnMetrics.metadataActionTrailingBleed, 0),
                            y: actionCenterY - 22 + entranceOffset
                        )
                        .opacity(hasAppeared ? 1 : 0)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .onAppear {
            guard !hasAppeared else { return }
            if reduceMotion {
                hasAppeared = true
            } else {
                withAnimation(
                    .interpolatingSpring(
                        mass: 5,
                        stiffness: 500,
                        damping: 1000
                    )
                    .delay(0.05)
                ) {
                    hasAppeared = true
                }
            }
        }
    }

    private var playerState: Pad18PlayerState {
        guard let song = player.currentSong else { return .empty }
        var subtitle = song.artistText
        if let album = song.album?.name, !album.isEmpty {
            subtitle += " — " + album
        }
        return Pad18PlayerState(
            songID: song.id,
            title: song.name,
            subtitle: subtitle,
            artworkURL: song.album?.artworkURL,
            isPlaying: player.isPlaying,
            isLoading: player.isLoading,
            progress: player.progress,
            duration: player.duration > 0 ? player.duration : max(TimeInterval(song.durationMS) / 1_000, 1),
            volume: player.volume,
            volumeMode: settings.playerVolumeControlMode,
            isShuffled: player.isShuffled,
            repeatMode: player.repeatMode,
            qualityText: player.effectivePlaybackQuality?.title,
            isFavorite: library.contains(song: song),
            accentColor: settings.accent.color
        )
    }

    private func actions(for song: Song?) -> Pad18PlayerActions {
        Pad18PlayerActions(
            togglePlay: { player.togglePlayback() },
            next: { Task { await player.next() } },
            previous: { Task { await player.previous() } },
            toggleShuffle: { player.toggleShuffle() },
            cycleRepeat: { player.cycleRepeatMode() },
            toggleFavorite: {
                if let song, player.currentSong?.id == song.id { library.toggle(song: song) }
            },
            addToQueue: {
                if let song, player.currentSong?.id == song.id { player.addToPlaybackQueue(song) }
            },
            seek: { position in
                if let song, player.currentSong?.id == song.id { player.seek(to: position) }
            },
            previewVolume: { player.previewPadVolume($0) },
            commitVolume: { player.setVolume($0) }
        )
    }
}

struct Pad18NowPlayingRoot: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerStore.self) private var player
    @Environment(LyricsStore.self) private var lyricsStore

    @State private var pageTransition: NowPlayingTransitionCoordinator
    @State private var highlightedLyricID: LyricLine.ID?
    @State private var preparedLyricsRequest: Pad18LyricsEntranceRequest?
    @State private var lyricsTraceID: UUID?
    @State private var panelSize: CGSize = .zero
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var artworkNamespace
    @State private var dragOffset: CGFloat = 0
    @State private var isDismissing = false
    @State private var preloadedLyricsSongID: Int?
    @State private var isPlayerVisible = true
    @State private var routeName: String? = Pad18AudioRoute.currentName()
    @State private var awaitingInitialLyricsReveal: Bool
    @State private var showsFullScreenLyrics = false
    @State private var showsLyricsControls = true
    private static let lyricsSignposter = OSSignposter(subsystem: "com.aritxonly.MeloX", category: "Pad18Lyrics")

    init(initialPage: NowPlayingPage) {
        _pageTransition = State(initialValue: NowPlayingTransitionCoordinator(initialPage: initialPage))
        _awaitingInitialLyricsReveal = State(initialValue: initialPage == .lyrics)
    }

    private var page: NowPlayingPage { pageTransition.page }

    private var panelsPlayerVisible: Bool {
        isPlayerVisible && !showsFullScreenLyrics
    }

    private var lyrics: [LyricLine] {
        lyricsStore.songID == player.currentSong?.id ? lyricsStore.lyrics : []
    }

    private var lyricError: String? {
        lyricsStore.songID == player.currentSong?.id ? lyricsStore.errorMessage : nil
    }

    private var canShowComments: Bool {
        guard let song = player.currentSong else { return false }
        return !song.isPodcastProgram && song.id > 0
    }

    private var shouldHideInitialLyricsPanel: Bool {
        awaitingInitialLyricsReveal
            && settings.lyricsStyle == .appleMusic
            && page == .lyrics
            && panelKind == .synced
            && !isLyricsContentPrepared
    }

    private var hasLyricsTranslations: Bool {
        lyrics.contains { $0.hasTranslation }
    }

    private var hasLyricsRomanizations: Bool {
        lyrics.contains { $0.hasRomanization }
    }

    var body: some View {
        ZStack {
            NowPlayingBackground(
                artworkURL: player.currentSong?.album?.artworkURL,
                beatTimeline: player.currentBeatTimeline,
                isBehindLyrics: page == .lyrics
            )
            .opacity(showsFullScreenLyrics ? 0 : 1)
            .ignoresSafeArea()

            GeometryReader { proxy in
            let layout = Pad18PlayerLayout(viewport: proxy.size, showsPanel: page != .artwork)
            ZStack {
                if layout.showsPlayerColumn {
                    Pad18PlayerColumn()
                        .frame(width: layout.playerWidth, height: proxy.size.height)
                        .position(x: layout.playerCenterX, y: proxy.size.height / 2)
                        .opacity(showsFullScreenLyrics ? 0 : 1)
                        .transition(.opacity)
                }

                panelContent(layout: layout, height: proxy.size.height)

                if showsFullScreenLyrics, page == .lyrics, let song = player.currentSong {
                    fullScreenLyrics(for: song)
                        .transition(.opacity)
                        .zIndex(10)
                } else {
                    topGrabber
                    bottomChrome
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .animation(reduceMotion ? nil : Pad18PageFade.animation, value: page)
            .onGeometryChange(for: CGSize.self) { geometry in
                let target = Pad18PlayerLayout(viewport: geometry.size, showsPanel: true)
                return CGSize(width: target.panelWidth, height: geometry.size.height)
            } action: { size in
                panelSize = size
            }
            }
        }
        .ignoresSafeArea()
        .offset(y: dragOffset)
        .background {
            if !showsFullScreenLyrics {
                Pad18PullDownObserver(
                    onChange: { translation in
                        guard !isDismissing else { return }
                        dragOffset = max(0, translation)
                    },
                    onEnd: { translation, velocity in
                        guard !isDismissing else { return }
                        let down = translation
                        let predicted = down + max(0, velocity) * 0.22
                        let shouldDismiss = down > 64 || predicted > 140 || velocity > 900
                        if shouldDismiss {
                            isDismissing = true
                            dismiss()
                        } else {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)) {
                                dragOffset = 0
                            }
                        }
                    }
                )
                .frame(width: 0, height: 0)
            }
        }
        .background {
            if page == .lyrics
                || (preloadedLyricsSongID != nil
                    && preloadedLyricsSongID == player.currentSong?.id) {
                NowPlayingLyricSynchronizer(lyrics: lyrics, highlightedLyricID: $highlightedLyricID)
            }
        }
        .onAppear {
            isPlayerVisible = true
            if page == .lyrics {
                preloadedLyricsSongID = player.currentSong?.id
                ensureLyricsLoaded()
            }
            awaitingInitialLyricsReveal = false
            PadMonitor.shared.context(open:true)
        }
        .onChange(of: page) { _, newPage in
            showsFullScreenLyrics = false
            showsLyricsControls = true
            if newPage == .lyrics {
                preloadedLyricsSongID = player.currentSong?.id
                ensureLyricsLoaded()
            }
        }
        .onChange(of: player.currentSong?.id) { _, _ in
            if page == .lyrics {
                ensureLyricsLoaded()
            }
            if page == .comments, !canShowComments {
                navigate(to: .artwork)
            }
        }
        .onChange(of: lyricsStore.contentRevision) { _, _ in
            if page == .lyrics {
                ensureLyricsLoaded()
            }
        }
        .onDisappear {
            isPlayerVisible = false
            preloadedLyricsSongID = nil
            PadMonitor.shared.context(open:false)
        }
        .onReceive(AVAudioSession.sharedInstance().publisher(for: \.outputVolume)
            .removeDuplicates().throttle(for:.milliseconds(150),scheduler:DispatchQueue.main,latest:true)) { level in
                PadLog.event("system_volume percent=\(Int(level*100))")
            }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            PadLog.event("audio_route_changed")
            routeName = Pad18AudioRoute.currentName()
        }
        .preferredColorScheme(.dark)
        #if DEBUG && targetEnvironment(simulator)
        .task {
            if MeloXDesignPreview.isEnabled, ProcessInfo.processInfo.environment["PAD18_CHECK_LYRICS"] == "1" {
                for _ in 0..<(Int(ProcessInfo.processInfo.environment["PAD18_REPEAT"] ?? "") ?? 3) {
                    try? await Task.sleep(for: .milliseconds(850))
                    guard !Task.isCancelled else { return }
                    togglePage(.lyrics)
                    try? await Task.sleep(for: .milliseconds(1350))
                    guard !Task.isCancelled else { return }
                    print("PAD65 lyrics settlement \(page == .lyrics && pageTransition.isLyricsEntrancePresented) \(panelKind.rawValue)")
                    togglePage(.lyrics)
                }
            }
            if let raw = ProcessInfo.processInfo.environment["PAD18_AUTO_CLOSE_MS"],
               let milliseconds = Double(raw) {
                try? await Task.sleep(for: .milliseconds(milliseconds))
                dismiss()
            }
        }
        #endif
        .task(id: lyricsPreloadTaskID) {
            await prepareLyricsPageIfNeeded()
        }
        .task(id: lyricsEntranceTaskID) {
            await presentPendingLyricsEntrance()
        }
        .task(id: initialLyricsGateTaskID) {
            await settleInitialLyricsGateIfNeeded()
        }
        .task(id: transitionSettlementTaskID) {
            await settlePageTransition()
        }
    }

    private enum PanelKind: String { case loading, plain, unavailable, synced, failed }

    private var lyricsPreloadTaskID: String {
        [
            String(player.currentSong?.id ?? -1),
            String(page == .artwork),
            panelKind.rawValue,
            String(describing: settings.lyricsStyle),
            String(preloadedLyricsSongID ?? -1),
            String(isPlayerVisible)
        ].joined(separator: "|")
    }

    private func prepareLyricsPageIfNeeded() async {
        guard isPlayerVisible, page == .artwork,
              let songID = player.currentSong?.id,
              panelKind == .synced,
              settings.lyricsStyle == .appleMusic,
              preloadedLyricsSongID != songID else { return }
        do { try await Task.sleep(for: .milliseconds(650)) }
        catch { return }
        guard !Task.isCancelled, isPlayerVisible, page == .artwork,
              player.currentSong?.id == songID,
              panelKind == .synced,
              settings.lyricsStyle == .appleMusic,
              preloadedLyricsSongID != songID else { return }
        preloadedLyricsSongID = songID
        PadLog.event("lyrics preloaded song=\(songID)")
    }

    private var panelKind: PanelKind {
        guard let song = player.currentSong, !song.isPodcastProgram else { return .unavailable }
        guard lyricsStore.songID == song.id else { return .loading }
        if let text = lyricsStore.plainText, !text.isEmpty { return .plain }
        if !lyrics.isEmpty { return .synced }
        if lyricsStore.isLoading { return .loading }
        return lyricError == nil ? .unavailable : .failed
    }

    private var isLyricsContentPrepared: Bool {
        panelKind == .synced && preparedLyricsRequest != nil && preparedLyricsRequest == lyricsEntranceRequest
    }

    private var lyricsEntranceRequest: Pad18LyricsEntranceRequest? {
        guard let pending = pageTransition.pendingLyricsEntrance,
              let songID = player.currentSong?.id else { return nil }
        return Pad18LyricsEntranceRequest(id: pending.requestID, songID: songID,
            revision: lyricsStore.contentRevision, size: panelSize, type: typeSize)
    }

    private var lyricsEntranceTaskID: Pad18LyricsEntranceTaskID {
        Pad18LyricsEntranceTaskID(request: lyricsEntranceRequest,
            kind: panelKind.rawValue, isContentPrepared: isLyricsContentPrepared)
    }

    private var initialLyricsGateTaskID: Pad18InitialLyricsGateTaskID {
        Pad18InitialLyricsGateTaskID(
            awaiting: awaitingInitialLyricsReveal,
            page: page,
            kind: panelKind.rawValue,
            songID: player.currentSong?.id,
            revision: lyricsStore.contentRevision
        )
    }

    private func settleInitialLyricsGateIfNeeded() async {
#if CLARIA_PAD18
        return
#endif
        guard awaitingInitialLyricsReveal,
              page == .lyrics,
              settings.lyricsStyle == .appleMusic,
              panelKind == .synced else { return }
        do {
            try await Task.sleep(
                for: .seconds(
                    NowPlayingPageTransition.motion.lyricsReadinessFallbackDelay
                )
            )
        } catch {
            return
        }
        guard !Task.isCancelled,
              awaitingInitialLyricsReveal,
              page == .lyrics,
              panelKind == .synced else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            awaitingInitialLyricsReveal = false
        }
        PadLog.event("lyrics initial_gate_fallback")
    }

    private var transitionSettlementTaskID: Pad18SettlementTaskID {
        Pad18SettlementTaskID(
            requestID: pageTransition.transition?.id,
            isLyricsEntrancePresented: pageTransition.isLyricsEntrancePresented
        )
    }

    private func presentPendingLyricsEntrance() async {
#if CLARIA_PAD18
        return
#endif
        guard let pendingEntrance = pageTransition.pendingLyricsEntrance else {
            return
        }
        let requestID = pendingEntrance.requestID
        let request = lyricsEntranceRequest

        await Task.yield()
        guard !Task.isCancelled,
              lyricsEntranceRequest == request,
              pageTransition.pendingLyricsEntrance?.requestID == requestID else {
            return
        }

        guard page == .lyrics, pageTransition.usesStagedLyricsEntrance else { return }
        // The deadline only exposes the panel. It must never mark a stale line as aligned.
        let ready = isLyricsContentPrepared
        let waiting = panelKind == .loading || (panelKind == .synced && !ready)
        let deadline = pendingEntrance.fallbackAt
        if waiting {
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { return }
        }
        guard !Task.isCancelled, page == .lyrics, lyricsEntranceRequest == request,
              pageTransition.pendingLyricsEntrance?.requestID == requestID else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = reduceMotion
        withTransaction(transaction) {
            pageTransition.presentLyricsEntrance(requestID: requestID, motion: NowPlayingPageTransition.motion)
        }
        let reason = ready ? "aligned" : (panelKind == .synced ? "boundedFallback" : panelKind.rawValue)
        PadLog.event("lyrics commit request=\(requestID.uuidString.prefix(8)) reason=\(reason)")
        Self.lyricsSignposter.emitEvent("Lyrics presentation committed", "request=\(requestID.uuidString) song=\(request?.songID ?? 0) reason=\(reason, privacy: .public)")
        #if DEBUG && targetEnvironment(simulator)
        if MeloXDesignPreview.isEnabled { print("PAD65 lyrics commit \(reason) size=\(panelSize)") }
        #endif
    }

    private func settlePageTransition() async {
#if CLARIA_PAD18
        return
#endif
        guard let transition = pageTransition.transition,
              pageTransition.isLyricsEntrancePresented else {
            return
        }

        let now = ContinuousClock.now
        let settlementDuration = reduceMotion
            ? 0
            : max(
                NowPlayingPageTransition.motion.settlementDuration(
                    for: transition
                ),
                pageTransition.activeMotionRemainingDuration(at: now)
            )
        if settlementDuration > 0 {
            do {
                try await Task.sleep(for: .seconds(settlementDuration))
            } catch {
                return
            }
        }
        guard !Task.isCancelled,
              let currentTransition = pageTransition.transition,
              currentTransition.id == transition.id else {
            return
        }

        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            pageTransition.settleTransition(requestID: transition.id)
        }
        if transition.destination == .lyrics {
            PadLog.event("lyrics settled request=\(transition.id.uuidString.prefix(8))")
            Self.lyricsSignposter.emitEvent("Lyrics transition settled", "request=\(transition.id.uuidString) song=\(player.currentSong?.id ?? 0)")
        }
    }

    @ViewBuilder
    private func panelContent(layout: Pad18PlayerLayout, height: CGFloat) -> some View {
        if page != .artwork, let song = player.currentSong {
            let request = lyricsEntranceRequest
            NowPlayingTabletPanels(
                pageTransition: pageTransition,
                song: song,
                lyrics: lyrics,
                lyricError: lyricError,
                highlightedLyricID: highlightedLyricID,
                artworkNamespace: artworkNamespace,
                focusAnchorOffset: layout.lyricsFocusAnchorOffset,
                mountsInactivePages: false,
                isPlayerVisible: panelsPlayerVisible,
                onLyricsContentMounted: {
                    guard let request, lyricsEntranceRequest == request else { return }
                    PadLog.event("lyrics mounted request=\(request.id.uuidString.prefix(8))")
                    Self.lyricsSignposter.emitEvent("Lyrics mounted", "request=\(request.id.uuidString) song=\(request.songID)")
                },
                onLyricsContentPrepared: {
                    guard let request, lyricsEntranceRequest == request,
                          panelKind == .synced else { return }
                    preparedLyricsRequest = request
                    PadLog.event("lyrics aligned request=\(request.id.uuidString.prefix(8))")
                    Self.lyricsSignposter.emitEvent("Lyrics focus preparation ended", "request=\(request.id.uuidString) song=\(request.songID)")
                }
            )
            .frame(width: layout.panelWidth, height: height)
            .position(x: layout.panelCenterX, y: height / 2)
            .opacity(showsFullScreenLyrics ? 0 : 1)
            .transition(.opacity)
        }
    }

    private var topGrabber: some View {
        VStack {
            Capsule()
                .fill(.white.opacity(0.55))
                .frame(width: 36, height: 5)
                .padding(.top, 30)
                .frame(maxWidth: .infinity)
                .frame(height: Pad18PlayerLayout.grabberHeight, alignment: .top)
                .contentShape(.rect)
                .onTapGesture { dismiss() }
                .accessibilityLabel("收起播放器")
            Spacer()
        }
    }

    private var bottomChrome: some View {
        VStack {
            Spacer()
            HStack(spacing: 18) {
                HStack(spacing: 12) {
                    Pad18RoutePickerRepresentable()
                        .frame(width: 28, height: 28)
                        .accessibilityLabel("隔空播放")
                    if let routeName, !routeName.isEmpty {
                        Text(routeName)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    ListenTogetherNowPlayingBadge()
                }

                Spacer(minLength: 12)

                if page == .lyrics {
                    if hasLyricsTranslations || hasLyricsRomanizations {
                        NowPlayingLyricsLanguageButton(
                            hasTranslations: hasLyricsTranslations,
                            hasRomanizations: hasLyricsRomanizations
                        )
                    }
                    if !lyrics.isEmpty {
                        bottomIconButton(
                            symbol: "arrow.up.left.and.arrow.down.right",
                            activeSymbol: "arrow.up.left.and.arrow.down.right",
                            isActive: false,
                            label: "全屏歌词"
                        ) {
                            openFullScreenLyrics()
                        }
                    }
                }

                FloatingLyricsButton()

                bottomIconButton(
                    symbol: "quote.bubble",
                    activeSymbol: "quote.bubble.fill",
                    isActive: page == .lyrics,
                    label: "歌词"
                ) {
                    togglePage(.lyrics)
                }

                if canShowComments {
                    bottomIconButton(
                        symbol: "text.bubble",
                        activeSymbol: "text.bubble.fill",
                        isActive: page == .comments,
                        label: "评论"
                    ) {
                        togglePage(.comments)
                    }
                }

                bottomIconButton(
                    symbol: "list.bullet",
                    activeSymbol: "list.bullet",
                    isActive: page == .queue,
                    label: "播放队列"
                ) {
                    togglePage(.queue)
                }
            }
            .padding(.leading, 62)
            .padding(.trailing, 46)
            .padding(.bottom, 27)
        }
    }

    private func bottomIconButton(
        symbol: String,
        activeSymbol: String,
        isActive: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: isActive ? activeSymbol : symbol)
                .font(.system(size: 23, weight: .regular))
                .foregroundStyle(.white.opacity(isActive ? 0.96 : 0.85))
                .frame(width: 40, height: 36)
                .background {
                    if isActive {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.white.opacity(0.18))
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(Pad18PressStyle())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: isActive)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func togglePage(_ target: NowPlayingPage) {
        let requestID = UUID()
        if target == .lyrics { Self.lyricsSignposter.emitEvent("Lyrics button tapped", "request=\(requestID.uuidString)") }
        PadLog.event("page_tap target=\(target) request=\(requestID.uuidString.prefix(8))")
        let next: NowPlayingPage = page == target ? .artwork : target
        navigate(to: next, requestID: requestID)
    }

    private func navigate(to next: NowPlayingPage, requestID: UUID = UUID()) {
        let previousPage = page
        guard next != previousPage else { return }
        if next == .comments && !canShowComments { return }
        if next == .lyrics {
            preparedLyricsRequest = nil
            let lines = lyrics
            let time = player.estimatedProgress() + settings.effectiveLyricsAdvanceTime(for: lines)
            highlightedLyricID = LyricPlaybackTimeline.position(at: time, in: lines).highlightedLyricID
            ensureLyricsLoaded()
        }
        pageTransition.select(
            next,
            usesAppleMusicLyrics: settings.lyricsStyle == .appleMusic,
            isQueueSongHeaderHidden: false,
            motion: NowPlayingPageTransition.motion,
            requestID: requestID
        )
        if let transition = pageTransition.transition {
            if next == .lyrics {
                lyricsTraceID = transition.id
                Self.lyricsSignposter.emitEvent("Lyrics selected", "request=\(transition.id.uuidString) song=\(player.currentSong?.id ?? 0)")
            } else if previousPage == .lyrics, let lyricsTraceID {
                Self.lyricsSignposter.emitEvent("Lyrics closed", "request=\(lyricsTraceID.uuidString) song=\(player.currentSong?.id ?? 0)")
                self.lyricsTraceID = nil
            }
        }
    }

    private var pageSelectionBinding: Binding<NowPlayingPage> {
        Binding(
            get: { page },
            set: { newPage in
                navigate(to: newPage)
            }
        )
    }

    private func openFullScreenLyrics() {
        guard page == .lyrics, !lyrics.isEmpty else { return }
        showsLyricsControls = true
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            showsFullScreenLyrics = true
        }
    }

    @ViewBuilder
    private func fullScreenLyrics(for song: Song) -> some View {
        if settings.lyricsStyle == .textPV {
            TextPVFullScreenPlayerView(
                page: pageSelectionBinding,
                showsControls: $showsLyricsControls,
                song: song,
                lyrics: lyrics,
                errorMessage: lyricError,
                highlightedLyricID: highlightedLyricID,
                onDismiss: {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        showsFullScreenLyrics = false
                    }
                },
                onToggleInterface: {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                        showsLyricsControls.toggle()
                    }
                }
            )
        } else {
            ZStack {
                Pad18BackgroundRepresentable(artworkURL: song.album?.artworkURL)
                    .ignoresSafeArea()
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                SkylineLyricsView(
                    artworkURL: song.album?.artworkURL,
                    lyrics: lyrics,
                    errorMessage: lyricError,
                    highlightedLyricID: highlightedLyricID,
                    onExit: {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            showsFullScreenLyrics = false
                        }
                    },
                    usesProvidedBackdrop: true
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
    }

    /// Entering lyrics from the artwork page must never be blocked while the
    /// store is still loading (or has not started loading yet). The lyrics page
    /// itself renders loading/error states and updates once lines arrive.
    private func ensureLyricsLoaded() {
        guard let song = player.currentSong, !song.isPodcastProgram else { return }
        guard lyricsStore.songID != song.id else { return }
        Task { await lyricsStore.load(for: song) }
    }
}

private struct Pad18LyricsEntranceTaskID: Equatable {
    let request: Pad18LyricsEntranceRequest?
    let kind: String
    let isContentPrepared: Bool
}

private struct Pad18LyricsEntranceRequest: Equatable {
    let id: UUID
    let songID: Song.ID
    let revision: UInt64
    let size: CGSize
    let type: DynamicTypeSize
}

private struct Pad18InitialLyricsGateTaskID: Equatable {
    let awaiting: Bool
    let page: NowPlayingPage
    let kind: String
    let songID: Int?
    let revision: UInt64
}

private struct Pad18SettlementTaskID: Equatable {
    let requestID: UUID?
    let isLyricsEntrancePresented: Bool
}

// MARK: - iPadOS 18 sidebar

enum Pad18SidebarItem: String, Identifiable, Hashable, CaseIterable {
    case home
    case radio
    case search
    case recent
    case artists
    case albums
    case songs
    case downloads
    case localMusic
    case cloud
    case playlists

    static let libraryItems: [Self] = [
        .recent, .artists, .albums, .songs, .downloads, .localMusic, .cloud
    ]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "主页"
        case .radio: "广播"
        case .search: "搜索"
        case .recent: "最近添加"
        case .artists: "艺人"
        case .albums: "专辑"
        case .songs: "歌曲"
        case .downloads: "已下载"
        case .localMusic: L10n.string("ui.local_music.title")
        case .cloud: L10n.string("ui.navigation.cloud")
        case .playlists: "所有播放列表"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .radio: "dot.radiowaves.left.and.right"
        case .search: "magnifyingglass"
        case .recent: "clock"
        case .artists: "music.mic"
        case .albums: "square.stack"
        case .songs: "music.note"
        case .downloads: "arrow.down.circle"
        case .localMusic: "folder"
        case .cloud: "icloud"
        case .playlists: "square.grid.2x2"
        }
    }
}

struct Pad18RecentAddedView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @AppStorage("library.recent.visible") private var showRecent = true

    private var orderedSongs: [Song] {
        let dates = library.favoriteAddedDates
        return Array(library.favoriteSongs.sorted {
            (dates[$0.id] ?? .distantPast) > (dates[$1.id] ?? .distantPast)
        }.prefix(30))
    }

    private var recentCollections: [RecentMusicCollection] {
        guard showRecent, settings.isContentFeatureEnabled(.listeningHistory) else {
            return []
        }
        return Array(library.recentCollections.prefix(12))
    }

    var body: some View {
        let songs = orderedSongs
        let recent = recentCollections
        let lists = library.favoritePlaylists.sorted {
            ($0.subscribedTime ?? 0) > ($1.subscribedTime ?? 0)
        }
        Group {
            if songs.isEmpty && recent.isEmpty && lists.isEmpty && library.favoriteAlbums.isEmpty {
                switch library.phase {
                case .loading: ProgressView()
                case .failed(let message):
                    ContentUnavailableView("资料库加载失败", systemImage: "wifi.exclamationmark",
                                           description: Text(message))
                case .loaded:
                    ContentUnavailableView("暂无最近添加", systemImage: "clock")
                }
            } else {
                List {
                    if !recent.isEmpty {
                        Section {
                            ScrollView(.horizontal) {
                                HStack(alignment: .top, spacing: 14) {
                                    ForEach(recent) { entry in
                                        recentCard(entry)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .scrollIndicators(.hidden)
                            .listRowInsets(
                                EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
                            )
                        } header: {
                            Text("ui.library.recently_listening")
                        }
                    }
                    if !songs.isEmpty {
                        Section(library.favoriteAddedDates.isEmpty ? "收藏的歌曲" : "最近添加的歌曲") {
                            ForEach(songs) { song in
                                TrackRowView(song: song, showsArtwork: true) {
                                    Task { await player.play(song, in: songs) }
                                }
                            }
                        }
                    }
                    if !lists.isEmpty {
                        Section("播放列表") {
                            ForEach(lists.prefix(30)) { playlist in
                                NavigationLink(value: MusicRoute.playlist(playlist)) {
                                    label(playlist.name, subtitle: playlist.creator?.nickname, artwork: playlist.artworkURL)
                                }
                            }
                        }
                    }
                    if !library.favoriteAlbums.isEmpty {
                        Section("收藏的专辑") {
                            ForEach(library.favoriteAlbums.prefix(30)) { album in
                                NavigationLink(value: MusicRoute.album(album)) {
                                    label(album.name, subtitle: album.artistText, artwork: album.artworkURL)
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("最近添加")
    }

    @ViewBuilder
    private func recentCard(_ entry: RecentMusicCollection) -> some View {
        switch entry.collection {
        case .album(let album):
            NavigationLink(value: MusicRoute.album(album)) {
                recentCardContent(
                    title: album.name,
                    subtitle: album.artistText,
                    artwork: album.artworkURL
                )
            }
            .buttonStyle(.plain)
        case .playlist(let playlist):
            NavigationLink(value: MusicRoute.playlist(playlist)) {
                recentCardContent(
                    title: playlist.id == library.likedPlaylistID
                        ? L10n.string("ui.library.playlists.favorite_songs")
                        : playlist.name,
                    subtitle: playlist.creator?.nickname ?? L10n.string("ui.common.playlist"),
                    artwork: playlist.artworkURL
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func recentCardContent(
        title: String,
        subtitle: String,
        artwork: URL?
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ArtworkImage(url: artwork, cornerRadius: 6)
                .frame(width: 132, height: 132)
            Text(title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 132, alignment: .leading)
    }

    private func label(_ title: String, subtitle: String?, artwork: URL?) -> some View {
        HStack(spacing: 12) {
            ArtworkImage(url: artwork, cornerRadius: 6, rowSize: 48)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
            }.lineLimit(2)
        }.padding(.vertical, 4)
    }
}
#endif
