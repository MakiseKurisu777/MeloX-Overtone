import Nuke
import NukeUI
import QuartzCore
import SwiftUI
import UIKit

// MARK: - 帧驱动

/// CADisplayLink 封装：CAFrameRateRange(min 80, preferred 120, max 120)；
/// onTick 返回 false 时调用方停止。
@MainActor final class PlayerTransitionTicker {
    private final class Target: NSObject {
        var onTick: ((CFTimeInterval) -> Bool)?
        @objc func fire(_ link: CADisplayLink) {
            _ = onTick?(link.timestamp)
        }
    }

    private let target = Target()
    private var link: CADisplayLink?
    private let onTick: (CFTimeInterval) -> Bool

    init(onTick: @escaping (CFTimeInterval) -> Bool) {
        self.onTick = onTick
    }

    func start() {
        guard link == nil else { return }
        target.onTick = onTick
        let newLink = CADisplayLink(target: target, selector: #selector(Target.fire(_:)))
        newLink.preferredFrameRateRange = CAFrameRateRange(
            minimum: PlayerTransitionSpec.Container.frameRateMinimum,
            maximum: PlayerTransitionSpec.Container.frameRateMaximum,
            preferred: PlayerTransitionSpec.Container.frameRatePreferred
        )
        newLink.add(to: .main, forMode: .common)
        link = newLink
    }

    func stop() {
        link?.invalidate()
        link = nil
    }
}

// MARK: - 设备圆角

/// 设备 displayCornerRadius（连续圆角）。AM 用 traitCollection.displayCornerRadius；
/// 公开等价实现：iOS 26+ 全屏视图 `.uniformCorners(radius: .containerConcentric())` +
/// `effectiveRadius(corner:)` 实测（模拟器 iPhone 17 Pro Max / iOS 26.3 实测 62.0 == 私有值）；
/// iOS 18–25 回退到屏幕尺寸表。
@MainActor enum PlayerDisplayCorner {
    static private(set) var radius: CGFloat = 62

    static func store(_ measured: CGFloat) {
        guard measured.isFinite, measured > 0 else { return }
        radius = measured
    }

    /// 用 host surface 实测并落库（FullPlayerPresentation 布局期调用，宿主已是全屏圆角配置后）
    static func measure(_ view: UIView) -> CGFloat? {
        guard #available(iOS 26.0, *) else { return nil }
        let old = view.cornerConfiguration
        view.cornerConfiguration = .uniformCorners(radius: .containerConcentric())
        view.layoutIfNeeded()
        let measured = view.effectiveRadius(corner: .topLeft)
        view.cornerConfiguration = old
        guard measured.isFinite, measured > 0 else { return nil }
        store(measured)
        return measured
    }

    /// iOS 18–25 回退：逻辑屏幕尺寸表优先，未收录机型用安全区估算
    static func fallback(for size: CGSize, estimate: CGFloat) -> CGFloat {
        let key = "\(Int(min(size.width, size.height).rounded()))x\(Int(max(size.width, size.height).rounded()))"
        if let r = PlayerTransitionSpec.Visual.displayCornerFallback[key] { return r }
        return estimate > 0 ? estimate : radius
    }
}

// MARK: - 坐标与共享命名空间

enum PlayerCoordinates {
    static let name = "phonePlayerRestingFrame"
}

extension EnvironmentValues {
    @Entry var playerSheetOriginY: CGFloat = 0
}

// MARK: - 图层

/// 转场中的圆角裁切窗（连续圆角）
struct PlayerAperture: Shape {
    let box: CGRect
    let radius: CGFloat
    func path(in rect: CGRect) -> Path {
        Path(roundedRect: box, cornerRadius: radius, style: .continuous)
    }
}

/// 行进封面：底层 32pt 缓存缩略图 + 顶层恒定像素尺寸的高清图，整体按 side 缩放
struct TravellingArtwork: View {
    @Environment(PlayerStore.self) private var player
    let side: CGFloat

    var body: some View {
        let url = player.currentSong?.album?.artworkURL
        ZStack {
            ArtworkImage(url: url, cornerRadius: 0, rowSize: 32)
                .frame(width: 32, height: 32)
                .scaleEffect(side / 32)
            if let url {
                PlayerCoverImage(url: url, side: side)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct PlayerCoverImage: View {
    let url: URL
    let side: CGFloat

    var body: some View {
        var request = ImageRequest(url: url)
        request.thumbnail = ImageRequest.ThumbnailOptions(
            size: CGSize(width: side, height: side), contentMode: .aspectFill
        )
        return LazyImage(request: request) { state in
            if let image = state.image {
                image.resizable().scaledToFill().frame(width: side, height: side).clipped()
            }
        }
    }
}