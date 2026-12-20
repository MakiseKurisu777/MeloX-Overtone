import SwiftUI

/// Routes the full-screen Now Playing presentation.
///
/// `CLARIA_PAD18` uses the same native full-screen cover transition as the
/// phone build. Only the player content swaps to the UIKit-rendered iPadOS 18
/// layout; the presentation itself stays on the system slide-up animation.
struct NowPlayingMiniPlayerFrameRecorder: ViewModifier {
    func body(content: Content) -> some View {
        #if CLARIA_PAD18
        if Pad18Build.isEnabled {
            content.modifier(Pad18MiniPlayerFrameRecorder())
        } else {
            content
        }
        #else
        content
        #endif
    }
}

struct NowPlayingCoverAdapter<Player: View>: ViewModifier {
    @Binding var presentation: PlayerPresentation?
    let onDismiss: () -> Void
    @ViewBuilder let player: (PlayerPresentation) -> Player

    func body(content: Content) -> some View {
        content.fullScreenCover(
            item: $presentation,
            onDismiss: onDismiss,
            content: player
        )
    }
}