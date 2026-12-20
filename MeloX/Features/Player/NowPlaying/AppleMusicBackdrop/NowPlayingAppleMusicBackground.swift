import SwiftUI

struct NowPlayingAppleMusicBackground: View {
    @Environment(PlayerStore.self) private var player
    @Environment(\.accessibilityDimFlashingLights)
    private var accessibilityDimFlashingLights
    @Environment(\.accessibilityReduceMotion)
    private var accessibilityReduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @Environment(\.scenePhase) private var scenePhase

    let artworkURL: URL?
    let isBehindLyrics: Bool
    let motionIntensity: Double
    let saturation: Double
    let audioResponseEnabled: Bool

    @State private var meshIndex = Int.random(in: 0..<5)
    @State private var pinchMix: Float
    @State private var foregroundGeneration = 0

    init(
        artworkURL: URL?,
        isBehindLyrics: Bool,
        motionIntensity: Double,
        saturation: Double,
        audioResponseEnabled: Bool
    ) {
        self.artworkURL = artworkURL
        self.isBehindLyrics = isBehindLyrics
        self.motionIntensity = motionIntensity
        self.saturation = saturation
        self.audioResponseEnabled = audioResponseEnabled
        _pinchMix = State(initialValue: isBehindLyrics ? 1 : 0)
    }

    var body: some View {
        GeometryReader { proxy in
            // Both mesh shaders use normalized coordinates. Only the diffuse
            // layer is rasterized here, never the cover, lyrics or controls.
            #if CLARIA_PAD18
            // A fixed offscreen resolution avoids recreating both mesh textures on lyrics entry.
            // Only the blurred, normalized mesh is downsampled; text and artwork remain native.
            let scale: CGFloat = 0.5
            #else
            let scale: CGFloat = UIDevice.current.userInterfaceIdiom == .phone ? 0.5 : 1
            #endif
            let renderSize = CGSize(width: max(1, proxy.size.width * scale),
                                    height: max(1, proxy.size.height * scale))
            let backdrop = artwork(in: renderSize)
            TimelineView(
                .animation(
                    minimumInterval:
                        isBehindLyrics
                        ? 1.0 / 30.0
                        : 1.0 / 60.0,
                    paused: pausesAnimation
                )
            ) { context in
                let spectrum = effectiveSpectrum
                let time = animationTime(at: context.date)

                ZStack {
                    Color(
                        red: 0.18,
                        green: 0.18,
                        blue: 0.18
                    )

                    backdrop
                        .layerEffect(
                            AppleMusicBackdropShader.rotation(
                                size: renderSize,
                                time: time,
                                spectrum: spectrum,
                                saturation: saturation,
                                blackScrimAlpha:
                                    colorScheme == .dark
                                    ? 0.5
                                    : 0.35,
                                motionIntensity:
                                    motionIntensity
                            ),
                            maxSampleOffset: renderSize
                        )
                        .blur(radius: 80 * scale, opaque: true)
                        .layerEffect(
                            AppleMusicBackdropShader.pinch(
                                size: renderSize,
                                time: time,
                                pinchMix: pinchMix,
                                meshIndex: meshIndex
                            ),
                            maxSampleOffset: renderSize
                        )

                    Color.white.opacity(0.1)

                    LinearGradient(
                        colors: [
                            .black.opacity(0),
                            .black,
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .opacity(0.4)
                }
                .frame(
                    width: renderSize.width,
                    height: renderSize.height
                )
                .clipped()
                .drawingGroup(opaque: true)
            }
            .frame(width: renderSize.width, height: renderSize.height)
            .scaleEffect(1 / scale, anchor: .topLeading)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .clipped()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { foregroundGeneration &+= 1 }
        }
        .onChange(of: isBehindLyrics) { _, newValue in
            withAnimation(
                accessibilityReduceMotion
                    ? nil
                    : .timingCurve(
                        0.42,
                        0,
                        0.58,
                        1,
                        duration: 0.4
                    )
            ) {
                pinchMix = newValue ? 1 : 0
            }
        }
    }

    @ViewBuilder
    private func artwork(in size: CGSize) -> some View {
        AsyncImage(
            url: artworkURL,
            transaction: Transaction(
                animation: accessibilityReduceMotion
                    ? nil
                    : .timingCurve(
                        0,
                        0,
                        0.3,
                        1,
                        duration: 0.8
                    )
            )
        ) { phase in
            if case .success(let image) = phase {
                image
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else {
                Color(
                    red: 0.18,
                    green: 0.18,
                    blue: 0.18
                )
            }
        }
        .id("\(artworkURL?.absoluteString ?? "")|\(foregroundGeneration)")
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private var pausesAnimation: Bool {
        accessibilityReduceMotion
            || isLuminanceReduced
            || scenePhase != .active
            || !player.isPlaying
    }

    private var effectiveSpectrum:
        PlaybackAudioSpectrumSnapshot {
        guard audioResponseEnabled, scenePhase == .active, player.isPlaying,
              !accessibilityReduceMotion,
              !accessibilityDimFlashingLights,
              !isLuminanceReduced else {
            return .zero
        }
        return player.currentAudioSpectrum
    }

    private func animationTime(
        at date: Date
    ) -> TimeInterval {
        guard !pausesAnimation else {
            return player.estimatedProgress()
        }
        return player.estimatedProgress(at: date)
    }
}
