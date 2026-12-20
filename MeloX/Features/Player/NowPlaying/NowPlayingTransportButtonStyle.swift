import SwiftUI

struct NowPlayingTransportButtonStyle: ButtonStyle {
    let reducesMotion: Bool
    var diameter: CGFloat = 64

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .scaleEffect(pressed && !reducesMotion ? 0.88 : 1)
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(.white.opacity(pressed ? 0.12 : 0)))
            .contentShape(.circle)
            .animation(pressed || reducesMotion ? nil : .easeOut(duration: 0.13), value: pressed)
    }
}
