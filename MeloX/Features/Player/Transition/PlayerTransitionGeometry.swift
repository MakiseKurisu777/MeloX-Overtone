import CoreGraphics
import Foundation

/// 运动方向：决定下缘延伸与圆角出现方式（open：由迷你条长出；closing：下缘贴屏底并保持顶圆角）
enum PlayerTransitionDirection {
    case opening
    case closing
}

/// 表面几何：把单帧元素进度映射为 SwiftUI 布局（坐标系 = PhonePlayerSheet 屏幕坐标系：
/// 原点在屏幕左上角，source 为迷你条在屏幕坐标系中的位置，artworkTarget 为全屏封面在屏幕坐标系中的位置）。
struct PlayerTransitionGeometry {
    let bounds: CGRect
    let source: CGRect
    let artworkTarget: CGRect
    let elements: PlayerElementProgress
    let direction: PlayerTransitionDirection
    let settled: Bool
    /// 设备 displayCornerRadius（iPhone 17 Pro Max = 62pt），运行中通过公开 API 实测
    let displayRadius: CGFloat

    var expandedness: CGFloat { PlayerTransitionMath.clamp(elements.container) }
    var dismissProgress: CGFloat { 1 - expandedness }
    var artworkProgress: CGFloat { PlayerTransitionMath.clamp(elements.artwork) }

    /// 卡片矩形：顶边 1:1 跟手（travel = source.minY）；
    /// 宽度在关闭进度 0.86→1.0 收窄（B：AM p≈0.9）；关闭方向下缘延伸至屏底（旧逻辑保留）
    var surface: CGRect {
        let p = expandedness
        let d = dismissProgress
        let narrow = PlayerTransitionMath.smoothstep(d, PlayerTransitionSpec.Visual.narrowStart, 1)
        let width = bounds.width + (source.width - bounds.width) * narrow
        let x = bounds.minX + (source.minX - bounds.minX) * narrow
        let y = source.minY + (bounds.minY - source.minY) * p
        var height = source.height + (bounds.height - source.height) * p
        if direction == .closing {
            let extra = (bounds.maxY - source.maxY) * (1 - p) * PlayerTransitionMath.smoothstep(p, 0, 0.22)
            height += max(0, extra)
        }
        return CGRect(x: x, y: y, width: max(0, width), height: max(0, height))
    }

    /// 顶圆角：= 设备 displayCornerRadius（AM `layer.cornerRadius = displayCornerRadius`，continuous），
    /// 运动全程恒定、不随展开度插值；仅当卡片高度不足时按胶囊钳制到 surface.height/2。
    /// settled 时由宿主圆角（同一 displayCornerRadius）接管，返回 0，交接无跳变。
    var cornerRadius: CGFloat {
        if settled { return 0 }
        return min(surface.height / 2, displayRadius)
    }

    /// 行进封面：迷你条封面（source.minX+16, midY−16, 32×32）→ 全屏封面矩形
    var artwork: CGRect {
        let q = artworkProgress
        let side = PlayerTransitionMath.mix(32, artworkTarget.width, q)
        let x = PlayerTransitionMath.mix(source.minX + 16, artworkTarget.minX, q)
        let y = PlayerTransitionMath.mix(source.midY - 16, artworkTarget.minY, q)
        return CGRect(x: x, y: y, width: max(0, side), height: max(0, side))
    }

    /// 行进封面裁切圆角：作用在 fullSide 尺寸的 TravellingArtwork 上，缩放后视觉圆角恒为 6→10pt
    func artworkClipRadius(fullSide: CGFloat) -> CGFloat {
        let r = PlayerTransitionMath.mix(6, 10, artworkProgress)
        return r * fullSide / max(1, artwork.width)
    }

    /// 折叠头 / 迷你条替身 alpha（B：d 0.11→0.14 阶跃出现）
    var replicaOpacity: CGFloat {
        PlayerTransitionMath.clamp(elements.collapsedHeader)
    }

    /// 压暗层 alpha：dimPeak × 展开度（双向实测 dim = dimPeak·p）
    var dimAlpha: CGFloat {
        PlayerTransitionSpec.Visual.dimPeak * PlayerTransitionMath.clamp(elements.dim)
    }

    /// NP-A Position setup 捕获的缩放（0.95 → 1）
    var faceScale: CGFloat {
        let s = PlayerTransitionSpec.NowPlayingA.positionSetupScale
        return s + (1 - s) * PlayerTransitionMath.clamp(elements.faceScaleProgress)
    }

    /// 控制层位置系数：offset y = (source.minY − originY − top) × (1 − controlsPosition)
    var controlsOffsetFactor: CGFloat {
        1 - PlayerTransitionMath.clamp(elements.controlsPosition)
    }

    /// 迷你条文字随封面右移的避让量（沿用旧公式）
    var titleShift: CGFloat {
        let cover = artwork
        let intrusion = max(0, cover.maxX - (source.minX + 48))
        let clearance = (cover.minY - surface.minY - 8) / max(1, source.height - 8)
        return intrusion * (1 - PlayerTransitionMath.clamp(clearance))
    }
}