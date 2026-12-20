import CoreGraphics
import Foundation

/// Apple Music 27.3（Music 3.1 / 4026.310.2）迷你播放器 ↔ NowPlaying 转场参数表。
///
/// 证据等级：
/// - A：Music 二进制静态证据（地址为 arm64e VA，VA = 文件偏移 + 0x100000000）；
/// - B：真机录屏逐帧实测 / 拟合；
/// - C：推断（Claria 侧映射假设或未闭合项）。
///
/// 本文件只放常量，不含状态与 UI。
enum PlayerTransitionSpec {

    // MARK: - 容器 sheet：交互式收起 / 归位弹簧 / 松手判定

    enum Container {
        /// 容器弹簧 response（秒）。UIKitCore 26.3 UIKit 同源值 [A/B]；27.3 按录屏时间线匹配 [B]
        static let response: Double = 0.3441442326
        /// 普通松手 ζ=1.0 [A]；高速分支 ζ=0.8 [A]
        static let dampingNormal: Double = 1.0
        static let dampingHighSpeed: Double = 0.8
        /// 高速分支阈值 |V| ≥ 1000 pt/s（UIKit 26.3 0x19fbb65b0 比较）[A]
        static let speedThreshold: CGFloat = 1000
        /// 投影系数 (0.99 / 0.01) / 1000 = 0.099（0x19fbb9e70）[A]
        static let projectionFactor: CGFloat = 0.099
        /// 交互式收起拖拽进度上限 0.99（0x578204）[A]
        static let progressCeiling: CGFloat = 0.99
        /// 交互/归位动画超时兜底 1.2s（0x36 比较）[A]
        static let timeout: Double = 1.2
        /// 帧率区间 CAFrameRateRange(min 80, preferred 120, max 120)
        static let frameRateMinimum: Float = 80
        static let frameRatePreferred: Float = 120
        static let frameRateMaximum: Float = 120
    }

    // MARK: - 全页下拉手势

    enum Gesture {
        /// UIPanGestureRecognizer `_setHysteresis:5.0`（0x10005cbc0）[A]；
        /// 私有 API，不可调用：公开实现依赖 UIPanGestureRecognizer 内建滞回近似
        static let hysteresis: CGFloat = 5.0
        /// |dy| > 0.5|dx|（0x100a9c3c4）⇒ 下行方向要求 dy > 2|dx| [A]
        static let verticalDominanceRatio: CGFloat = 2.0
        /// 最大触点数 1（0x100a9c3d8）[A]
        static let maximumTouches = 1
    }

    // MARK: - NP-A：NowPlayingViewController.AnimationData（0x10071f820）[A]

    enum NowPlayingA {
        /// Position 描述符：UISpringTimingParameters(1, 450, 45, v0=0)（0x10071f8a4–0x10071f8f0）。
        /// setup = setTransform(捕获 T)，animation = setTransform(identity)
        static let positionSpring = PlayerSpringSpec(mass: 1, stiffness: 450, damping: 45)
        /// x19 ≥ 0 分支：Position delay 0.07；x19 < 0 分支：Position delay 0.0
        static let positionDelayPrimary: Double = 0.07
        static let positionDelayAlternate: Double = 0.0
        static let positionReversedDelay: Double = 0.0
        /// 捕获 transform 的缩放分量 0x3fee666666666666 = 0.95；
        /// 属方向/视图相关校准项，不是通用缩放参数 [A/C]
        static let positionSetupScale: CGFloat = 0.95

        /// Opacity 描述符：同一 cubic 动画器同时给两个视图 setAlpha 0→1（0x10072e69c / 0x10072e6dc）。
        /// x19 ≥ 0：0.18s cp(0.42,0)(0.58,1)，delay 0.07
        static let opacityCubicPrimary = PlayerCubicSpec(
            duration: 0.18,
            c1: CGPoint(x: 0.42, y: 0),
            c2: CGPoint(x: 0.58, y: 1)
        )
        /// x19 < 0：0.3s 同控制点，delay 0.1
        static let opacityCubicAlternate = PlayerCubicSpec(
            duration: 0.30,
            c1: CGPoint(x: 0.42, y: 0),
            c2: CGPoint(x: 0.58, y: 1)
        )
        static let opacityDelayPrimary: Double = 0.07
        static let opacityDelayAlternate: Double = 0.10
        static let opacityReversedDelay: Double = 0.0
    }

    // MARK: - NP-B：NowPlayingVC 内部转场动画（0x1007201c8）[A]

    enum NowPlayingB {
        /// 主 cubic 动画器：0.18s cp(0.42,0)(0.58,1)
        static let alphaCubic = PlayerCubicSpec(
            duration: 0.18,
            c1: CGPoint(x: 0.42, y: 0),
            c2: CGPoint(x: 0.58, y: 1)
        )
        /// 第二 cubic：0.3s cp(0.33,0)(0.2,1)
        static let secondaryCubic = PlayerCubicSpec(
            duration: 0.30,
            c1: CGPoint(x: 0.33, y: 0),
            c2: CGPoint(x: 0.2, y: 1)
        )
        static let delay: Double = 0.0
        static let reversedDelay: Double = 0.1
        static let freezesLayoutMargins = true
        // 闭包目标对象未闭合 [C]，映射见 PlayerTransitionTimeline
    }

    // MARK: - Controls：播放控制层（0x1001eeeec / 0x1001f0ccc）[A]

    enum Controls {
        /// 顶部容器位置弹簧 1/350/40（不写到 NP Position）
        static let positionSpring = PlayerSpringSpec(mass: 1, stiffness: 350, damping: 40)
        /// firstPhase / secondPhase 透明度：0.18s cp(0.42,0)(0.58,1)
        static let phaseOpacity = PlayerCubicSpec(
            duration: 0.18,
            c1: CGPoint(x: 0.42, y: 0),
            c2: CGPoint(x: 0.58, y: 1)
        )
        /// 封面弹簧 / 布局弹簧 1/450/45
        static let artworkSpring = PlayerSpringSpec(mass: 1, stiffness: 450, damping: 45)
        static let layoutSpring = PlayerSpringSpec(mass: 1, stiffness: 450, damping: 45)
        // reverse path 1/2/3 状态机（0x1008158e8 / 0x100816ac0、secondPhaseStarted）[C] 未闭合
    }

    // MARK: - 非交互路径：PalettePresentationAnimationController（0x100619970）[A]

    enum PaletteClock {
        /// basicAnimator：0.5s，UICubicTimingParameters() 默认曲线
        /// （Apple 文档：based on the default Core Animation timing function → (0.25,0.1)(0.25,1.0)）
        static let basicDuration: Double = 0.5
        static let basicCubic = PlayerCubicSpec(
            duration: 0.5,
            c1: CGPoint(x: 0.25, y: 0.1),
            c2: CGPoint(x: 0.25, y: 1.0)
        )
        /// easingAnimator：spring 3/500/1000 + (0.1878,0.0023)(0.5399,0.9629)
        static let easingSpring = PlayerSpringSpec(mass: 3, stiffness: 500, damping: 1000)
        static let easingCubic = PlayerCubicSpec(
            duration: 0.5,
            c1: CGPoint(x: 0.1878, y: 0.0023),
            c2: CGPoint(x: 0.5399, y: 0.9629)
        )
        /// 关键帧透明度：0 → 50% × 0.5s = 0.25s
        static let keyframeAlphaWindow: Double = 0.25
    }

    // MARK: - 录屏标定 / 交互式收起编排（B 级）

    enum Visual {
        /// 压暗峰值：旧报告 0.20（186→149，B）；新录屏 sRGB 185→154≈0.17。
        /// 曲线 dimAlpha = dimPeak · 展开度 p（阶段 0 双向实测）
        static let dimPeak: CGFloat = 0.20
        /// 折叠头（迷你条替身）出现区间：关闭进度 d ∈ [0.11, 0.14]
        static let collapsedHeaderStart: CGFloat = 0.11
        static let collapsedHeaderEnd: CGFloat = 0.14
        /// 封面：d ≤ 0.138 随容器；0.138 → 0.545 收缩到 66.3%；之后收尾被裁
        static let artworkShrinkStart: CGFloat = 0.138
        static let artworkShrinkAnchor: CGFloat = 0.545
        static let artworkAnchorSizeFactor: CGFloat = 0.663
        /// 锚点 d=0.545 时对应的封面行程进度（Claria 迷你封面 32pt / 目标 273pt 派生）
        static let artworkAnchorProgress: CGFloat = 0.62
        /// 玻璃交叉区间 d ∈ [0.73, 1.0]
        static let glassStart: CGFloat = 0.73
        /// 卡片宽度收窄起始：d ≥ 0.86（AM p≈0.9）开始收窄到迷你条宽
        static let narrowStart: CGFloat = 0.86
        /// 设备圆角 displayCornerRadius：AM `layer.cornerRadius = displayCornerRadius`（continuous，A 级）
        /// 运动中恒定，旧报告 56–58pt 是 62pt 连续圆角的圆拟合值；iOS 26+ 用公开 API
        /// `.uniformCorners(radius: .containerConcentric())` + `effectiveRadius(corner:)` 实测
        /// （模拟器 iPhone 17 Pro Max / iOS 26.3 = 62.0，与私有 `_displayCornerRadius` 一致）。
        /// 下表仅作 iOS 18–25 无公开测量 API 时的兜底：逻辑屏幕尺寸 → pt。
        static let displayCornerFallback: [String: CGFloat] = [
            "440x956": 62,
            "402x874": 62,
            "430x932": 55,
            "393x852": 55,
            "390x844": 47.33,
            "375x812": 44
        ]
        /// 双胶囊拆分 d=0.99
        static let capsuleSplit: Double = 0.99
    }
}