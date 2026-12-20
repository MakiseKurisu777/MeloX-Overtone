import Combine
import SwiftUI
import UIKit

enum NowPlayingCommentsPresentation: Equatable {
    case portrait
    case landscape
    case tablet
}

struct NowPlayingCommentsPage: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @State private var presented = false

    let song: Song
    let presentation: NowPlayingCommentsPresentation
    var entersFromArtwork = false

    var body: some View {
        SongCommentsView(
            discussion: CommentDiscussion(
                threadID: "R_SO_4_\(song.id)",
                resource: .song(song)
            ),
            presentation: .player
        )
        .modifier(NowPlayingPanelKeyboardInset())
        .padding(.top, topInset)
        .padding(.bottom, bottomInset)
        .scaleEffect(
            presented || accessibilityReduceMotion ? 1 : 0.90,
            anchor: .center
        )
        .animation(
            entersFromArtwork && !accessibilityReduceMotion
                ? .interpolatingSpring(
                    mass: 1,
                    stiffness: 350,
                    damping: 40,
                    initialVelocity: 0
                )
                : nil,
            value: presented
        )
        .opacity(presented ? 1 : 0)
        .animation(
            accessibilityReduceMotion
                ? nil
                : entersFromArtwork
                    ? .timingCurve(0.42, 0, 0.58, 1, duration: 0.18)
                    : .easeInOut(duration: 0.24),
            value: presented
        )
        .task(id: song.id) {
            await present()
        }
    }

    private var topInset: CGFloat {
        presentation == .portrait ? NowPlayingSongHeader.referenceHeight + 8 : 0
    }

    private var bottomInset: CGFloat {
        presentation == .portrait ? NowPlayingBottomControls.compactHeight : 0
    }

    private func present() async {
        if accessibilityReduceMotion {
            presented = true
            return
        }
        presented = false
        await Task.yield()
        if entersFromArtwork {
            do {
                try await Task.sleep(for: .milliseconds(70))
            } catch {
                return
            }
        }
        presented = true
    }
}

private struct NowPlayingPanelKeyboardInset: ViewModifier {
    @State private var keyboardFrame = CGRect.null
    @State private var keyboardWindow = CGRect.zero

    func body(content: Content) -> some View {
        GeometryReader { geometry in
            content
                .padding(.bottom, Self.bottomInset(
                    column: geometry.frame(in: .global),
                    keyboard: keyboardFrame,
                    window: keyboardWindow
                ))
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) {
            update($0)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) {
            update($0, hiding: true)
        }
    }

    private func update(_ notification: Notification, hiding: Bool = false) {
        let info = notification.userInfo ?? [:]
        let duration = info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        let screenFrame = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .null
        guard !hiding, !screenFrame.isNull else {
            withAnimation(.easeOut(duration: duration)) { keyboardFrame = .null }
            return
        }
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .filter({ $0.activationState == .foregroundActive })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) else { return }
        withAnimation(.easeOut(duration: duration)) {
            keyboardWindow = window.bounds
            keyboardFrame = window.convert(screenFrame, from: window.screen.coordinateSpace)
        }
    }

    static func bottomInset(column: CGRect, keyboard: CGRect, window: CGRect) -> CGFloat {
        guard !keyboard.isNull, !keyboard.isEmpty, !window.isEmpty,
              keyboard.width >= window.width * 0.9,
              keyboard.maxY >= window.maxY - 1,
              column.intersects(keyboard) else { return 0 }
        return min(column.height, max(0, column.maxY - keyboard.minY + 12))
    }
}