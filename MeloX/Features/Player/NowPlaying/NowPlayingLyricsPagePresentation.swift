import SwiftUI

private struct NowPlayingLyricsPagePresentationModifier: ViewModifier {
    let visualState: NowPlayingPageVisualState
    let opacityTransition: NowPlayingInterruptibleProgress
    let spatialTransition: NowPlayingInterruptibleSpringProgress
    let opacitySpec: NowPlayingAnimationSpec
    let presentationScale: CGFloat
    let reducesMotion: Bool

    func body(content: Content) -> some View {
        #if CLARIA_PAD18
        // Let SwiftUI interpolate the compositing properties. A running
        // TimelineView need not revisit the panel on each animation frame.
        let target = spatialTransition.targetProgress
        let scale = presentationScale + (1 - presentationScale) * CGFloat(target)
        content
            .offset(y: visualState.offsetY)
            .scaleEffect(scale)
            .animation(reducesMotion ? nil : .interpolatingSpring(mass:1, stiffness:350, damping:40), value:target)
            .opacity(opacityTransition.targetProgress)
            .animation(reducesMotion ? nil : opacitySpec.animation, value:opacityTransition.targetProgress)
        #else
        TimelineView(
            .animation(
                paused:
                    reducesMotion
                    || !opacityTransition.isAnimating
                        && !spatialTransition.isAnimating
            )
        ) { _ in
            let now = ContinuousClock.now
            let opacityProgress = reducesMotion
                ? opacityTransition.targetProgress
                : opacityTransition.progress(at: now)
            let spatialProgress = reducesMotion
                ? spatialTransition.targetProgress
                : spatialTransition.presentation(at: now).progress
            let scale = presentationScale
                + (1 - presentationScale) * CGFloat(spatialProgress)

            content
                .offset(y: visualState.offsetY)
                .scaleEffect(scale)
                .blur(radius: visualState.blurRadius)
                .opacity(
                    opacitySpec.transformedProgress(opacityProgress)
                )
        }
        #endif
    }
}

extension View {
    func nowPlayingLyricsPagePresentation(
        visualState: NowPlayingPageVisualState,
        opacityTransition: NowPlayingInterruptibleProgress,
        spatialTransition: NowPlayingInterruptibleSpringProgress,
        opacitySpec: NowPlayingAnimationSpec,
        presentationScale: CGFloat,
        reducesMotion: Bool
    ) -> some View {
        modifier(
            NowPlayingLyricsPagePresentationModifier(
                visualState: visualState,
                opacityTransition: opacityTransition,
                spatialTransition: spatialTransition,
                opacitySpec: opacitySpec,
                presentationScale: presentationScale,
                reducesMotion: reducesMotion
            )
        )
    }

    func nowPlayingQueuePagePresentation(
        visualState: NowPlayingPageVisualState,
        opacityTransition: NowPlayingInterruptibleProgress,
        spatialTransition: NowPlayingInterruptibleSpringProgress,
        opacitySpec: NowPlayingAnimationSpec,
        presentationScale: CGFloat,
        reducesMotion: Bool
    ) -> some View {
        modifier(
            NowPlayingLyricsPagePresentationModifier(
                visualState: visualState,
                opacityTransition: opacityTransition,
                spatialTransition: spatialTransition,
                opacitySpec: opacitySpec,
                presentationScale: presentationScale,
                reducesMotion: reducesMotion
            )
        )
    }
}
