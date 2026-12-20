import CoreGraphics
import Foundation

// MARK: - 曲线描述

struct PlayerSpringSpec: Equatable {
    var mass: CGFloat
    var stiffness: CGFloat
    var damping: CGFloat
    /// 归一化初速度（UISpringTimingParameters.initialVelocity，单位：行程/秒）
    var initialVelocity: CGFloat

    init(mass: CGFloat, stiffness: CGFloat, damping: CGFloat, initialVelocity: CGFloat = 0) {
        self.mass = mass
        self.stiffness = stiffness
        self.damping = damping
        self.initialVelocity = initialVelocity
    }

    var naturalFrequency: CGFloat { sqrt(stiffness / mass) }
    var dampingRatio: CGFloat { damping / (2 * sqrt(stiffness * mass)) }

    /// UIKit 同源写法：response = 2π/ω，dampingRatio = c / (2√(km))，m=1
    static func response(_ response: Double, dampingRatio: Double, initialVelocity: CGFloat = 0) -> PlayerSpringSpec {
        let omega = 2 * Double.pi / response
        return PlayerSpringSpec(
            mass: 1,
            stiffness: CGFloat(omega * omega),
            damping: CGFloat(2 * dampingRatio * omega),
            initialVelocity: initialVelocity
        )
    }
}

struct PlayerCubicSpec: Equatable {
    var duration: Double
    var c1: CGPoint
    var c2: CGPoint

    /// 归一化进度（0…1），t 从动画开始计时
    func value(at elapsed: Double) -> Double {
        guard elapsed > 0 else { return 0 }
        let x = min(1, elapsed / duration)
        return PlayerCubicBezier.value(atX: x, c1: c1, c2: c2)
    }

    /// 带延迟的进度
    func value(at elapsed: Double, delay: Double) -> Double {
        guard elapsed > delay else { return 0 }
        return value(at: elapsed - delay)
    }
}

enum PlayerCubicBezier {
    /// 求解 x(s)=x 的参数 s，再返回 y(s)
    static func value(atX x: Double, c1: CGPoint, c2: CGPoint) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let x1 = Double(c1.x), y1 = Double(c1.y)
        let x2 = Double(c2.x), y2 = Double(c2.y)
        func sample(_ s: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - s
            return 3 * u * u * s * a + 3 * u * s * s * b + s * s * s
        }
        func slope(_ s: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - s
            return 3 * u * u * a + 6 * u * s * (b - a) + 3 * s * s * (1 - b)
        }
        var s = x
        for _ in 0..<8 {
            let f = sample(s, x1, x2) - x
            if abs(f) < 1e-7 { break }
            let d = slope(s, x1, x2)
            if abs(d) < 1e-6 { break }
            s -= f / d
            if s < 0 { s = 0 } else if s > 1 { s = 1 }
        }
        if abs(sample(s, x1, x2) - x) > 1e-4 {
            var lo = 0.0, hi = 1.0
            for _ in 0..<30 {
                s = (lo + hi) / 2
                if sample(s, x1, x2) < x { lo = s } else { hi = s }
            }
        }
        return sample(s, y1, y2)
    }
}

// MARK: - 弹簧解析解

/// x'' + 2ζωx' + ω²x = 0，x(0)=from−to，x'(0)=velocity（单位与 from/to 一致，每秒）
struct PlayerSpringSolution {
    let from: CGFloat
    let to: CGFloat
    let velocity: CGFloat
    let spec: PlayerSpringSpec

    init(from: CGFloat, to: CGFloat, velocity: CGFloat, spec: PlayerSpringSpec) {
        self.from = from
        self.to = to
        self.velocity = velocity
        self.spec = spec
    }

    func value(at t: Double) -> CGFloat {
        guard t > 0 else { return from }
        let x0 = from - to
        let v0 = velocity
        let omega = spec.naturalFrequency
        let zeta = spec.dampingRatio
        let tt = CGFloat(t)
        if zeta < 1 {
            let wd = omega * sqrt(1 - zeta * zeta)
            let b = (v0 + zeta * omega * x0) / wd
            let decay = exp(-zeta * omega * tt)
            return to + decay * (x0 * cos(wd * tt) + b * sin(wd * tt))
        } else if zeta == 1 {
            let decay = exp(-omega * tt)
            return to + decay * (x0 + (v0 + omega * x0) * tt)
        } else {
            let root = sqrt(zeta * zeta - 1)
            let r1 = omega * (-zeta + root)
            let r2 = omega * (-zeta - root)
            let a = (v0 - r2 * x0) / (r1 - r2)
            let b = x0 - a
            return to + a * exp(r1 * tt) + b * exp(r2 * tt)
        }
    }

    func velocity(at t: Double) -> CGFloat {
        guard t > 0 else { return velocity }
        let x0 = from - to
        let v0 = velocity
        let omega = spec.naturalFrequency
        let zeta = spec.dampingRatio
        let tt = CGFloat(t)
        if zeta < 1 {
            let wd = omega * sqrt(1 - zeta * zeta)
            let b = (v0 + zeta * omega * x0) / wd
            let decay = exp(-zeta * omega * tt)
            let c = -zeta * omega * x0 + b * wd
            let s = -zeta * omega * b - wd * x0
            return decay * (c * cos(wd * tt) + s * sin(wd * tt))
        } else if zeta == 1 {
            let decay = exp(-omega * tt)
            return decay * (v0 - omega * (v0 + omega * x0) * tt)
        } else {
            let root = sqrt(zeta * zeta - 1)
            let r1 = omega * (-zeta + root)
            let r2 = omega * (-zeta - root)
            let a = (v0 - r2 * x0) / (r1 - r2)
            let b = x0 - a
            return a * r1 * exp(r1 * tt) + b * r2 * exp(r2 * tt)
        }
    }

    func hasSettled(at t: Double, tolerance: CGFloat = 0.0015, speedTolerance: CGFloat = 0.05) -> Bool {
        guard t > 0 else { return false }
        return abs(value(at: t) - to) <= tolerance && abs(velocity(at: t)) <= speedTolerance
    }
}

enum PlayerTransitionMath {
    static func clamp(_ x: CGFloat, _ lo: CGFloat = 0, _ hi: CGFloat = 1) -> CGFloat {
        min(max(x, lo), hi)
    }

    static func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    static func smoothstep(_ x: CGFloat, _ e0: CGFloat, _ e1: CGFloat) -> CGFloat {
        guard e1 > e0 else { return x >= e1 ? 1 : 0 }
        let t = clamp((x - e0) / (e1 - e0))
        return t * t * (3 - 2 * t)
    }
}

// MARK: - 松手判定（UIKit 26.3 同源算法，0x578204）

struct PlayerDismissRelease: Equatable {
    /// true = 判完成（收起到迷你条）；false = 取消（回弹展开）
    let targetDismissed: Bool
    let highSpeed: Bool
    let projectedOffset: CGFloat
}

enum PlayerDismissPolicy {
    /// offset：当前位移（pt，向下为正）；velocity：松手速度（pt/s，向下为正）；travel：全程行程（pt）
    ///
    /// 算法：
    /// 1. idxCur = 最近 detent(0 / travel)
    /// 2. P_proj = offset + velocity × 0.099，idxProj = P_proj 最近 detent
    /// 3. |v| ≥ 1000 且 idxCur ≠ idxProj → target = idxProj
    /// 4. 否则若速度方向朝最近 detent → target = idxCur ± 1（两档 detent 下即 idxCur）
    /// 5. 否则 target = idxProj
    static func release(offset: CGFloat, velocity: CGFloat, travel: CGFloat) -> PlayerDismissRelease {
        let travel = max(1, travel)
        let highSpeed = abs(velocity) >= PlayerTransitionSpec.Container.speedThreshold
        let projected = offset + velocity * PlayerTransitionSpec.Container.projectionFactor
        let idxCur = offset < travel / 2 ? 0 : 1
        let idxProj = projected < travel / 2 ? 0 : 1
        let targetIdx: Int
        if highSpeed && idxCur != idxProj {
            targetIdx = idxProj
        } else {
            let nearest = idxCur == 0 ? 0 : travel
            let movingTowardNearest = (offset < nearest && velocity > 0) || (offset > nearest && velocity < 0)
            if movingTowardNearest {
                targetIdx = min(max(idxCur + (velocity < 0 ? -1 : 1), 0), 1)
            } else {
                targetIdx = idxProj
            }
        }
        return PlayerDismissRelease(targetDismissed: targetIdx == 1, highSpeed: highSpeed, projectedOffset: projected)
    }

    /// 交互拖拽：关闭进度 d = clamp(offset / travel, 0, 0.99)
    static func dismissProgress(offset: CGFloat, travel: CGFloat) -> CGFloat {
        PlayerTransitionMath.clamp(offset / max(1, travel), 0, PlayerTransitionSpec.Container.progressCeiling)
    }
}

// MARK: - 三族时间线

/// 单帧元素进度（0 = 折叠态 / 迷你条，1 = 全屏态）。`p = container` 为唯一真源。
struct PlayerElementProgress: Equatable {
    var container: CGFloat = 0
    var artwork: CGFloat = 0
    var faceOpacity: CGFloat = 0
    var backdropOpacity: CGFloat = 0
    var contentOpacity: CGFloat = 0
    var faceScaleProgress: CGFloat = 0
    var headerAlpha: CGFloat = 0
    var headerOffsetProgress: CGFloat = 0
    var controlsPosition: CGFloat = 0
    var firstPhaseOpacity: CGFloat = 0
    var secondPhaseOpacity: CGFloat = 0
    var collapsedHeader: CGFloat = 0
    var dim: CGFloat = 0
    var namedElementProgress: CGFloat = 0
    var easingProgress: CGFloat = 0
    var artworkSpring: CGFloat = 0
    var layoutProgress: CGFloat = 0

    static func lerp(_ a: PlayerElementProgress, _ b: PlayerElementProgress, _ t: CGFloat) -> PlayerElementProgress {
        let u = 1 - t
        return PlayerElementProgress(
            container: a.container * u + b.container * t,
            artwork: a.artwork * u + b.artwork * t,
            faceOpacity: a.faceOpacity * u + b.faceOpacity * t,
            backdropOpacity: a.backdropOpacity * u + b.backdropOpacity * t,
            contentOpacity: a.contentOpacity * u + b.contentOpacity * t,
            faceScaleProgress: a.faceScaleProgress * u + b.faceScaleProgress * t,
            headerAlpha: a.headerAlpha * u + b.headerAlpha * t,
            headerOffsetProgress: a.headerOffsetProgress * u + b.headerOffsetProgress * t,
            controlsPosition: a.controlsPosition * u + b.controlsPosition * t,
            firstPhaseOpacity: a.firstPhaseOpacity * u + b.firstPhaseOpacity * t,
            secondPhaseOpacity: a.secondPhaseOpacity * u + b.secondPhaseOpacity * t,
            collapsedHeader: a.collapsedHeader * u + b.collapsedHeader * t,
            dim: a.dim * u + b.dim * t,
            namedElementProgress: a.namedElementProgress * u + b.namedElementProgress * t,
            easingProgress: a.easingProgress * u + b.easingProgress * t,
            artworkSpring: a.artworkSpring * u + b.artworkSpring * t,
            layoutProgress: a.layoutProgress * u + b.layoutProgress * t
        )
    }
}

enum PlayerTransitionTimeline {

    // 预构建的弹簧/采样器
    private static let containerSpring = PlayerSpringSpec.response(
        PlayerTransitionSpec.Container.response,
        dampingRatio: PlayerTransitionSpec.Container.dampingNormal
    )
    private static let openContainer = PlayerSpringSolution(from: 0, to: 1, velocity: 0, spec: containerSpring)

    private static func springValue(_ spec: PlayerSpringSpec, at t: Double) -> CGFloat {
        PlayerSpringSolution(from: 0, to: 1, velocity: 0, spec: spec).value(at: t)
    }

    private static func clamp01(_ x: CGFloat) -> CGFloat { PlayerTransitionMath.clamp(x) }

    // MARK: 静态帧

    static func collapsedFrame() -> PlayerElementProgress {
        interactionFrame(progress: 0)
    }

    static func expandedFrame() -> PlayerElementProgress {
        var f = PlayerElementProgress()
        f.container = 1
        f.artwork = 1
        f.faceOpacity = 1
        f.backdropOpacity = 1
        f.contentOpacity = 1
        f.faceScaleProgress = 1
        f.headerAlpha = 1
        f.headerOffsetProgress = 1
        f.controlsPosition = 1
        f.firstPhaseOpacity = 1
        f.secondPhaseOpacity = 1
        f.collapsedHeader = 0
        f.dim = 1
        f.namedElementProgress = 1
        f.easingProgress = 1
        f.artworkSpring = 1
        f.layoutProgress = 1
        return f
    }

    // MARK: 容器开启时间线（非交互 presenting，正向执行器）

    /// 容器开启时间线（非交互 presenting，正向执行器）

    static func presentingContainer(at t: Double) -> CGFloat {
        clamp01(openContainer.value(at: t))
    }

    static func presentingSettled(at t: Double) -> Bool {
        openContainer.hasSettled(at: t)
    }

    /// 反向执行器与正向共用同一容器弹簧，只是 from/to 对调
    static func reversingSettled(at t: Double) -> Bool {
        openContainer.hasSettled(at: t)
    }

    /// 正向执行器：容器 spring 0.3441 ζ1.0；容器级 initialVelocity=0；
    /// NP-A（Position 450/45 delay 0.07；Opacity 0.18s delay 0.07）、
    /// NP-B（alpha cubic 0.18 / offset cubic 0.3、delay 0 / reversedDelay 0.1）、
    /// Controls（350/40 位置、两段 0.18 透明度、450/45 封面/布局）、
    /// Palette（basic 0.5s 默认 cubic、easing 3/500/1000）。
    static func presentingFrame(at t: Double) -> PlayerElementProgress {
        typealias A = PlayerTransitionSpec.NowPlayingA
        typealias B = PlayerTransitionSpec.NowPlayingB
        typealias C = PlayerTransitionSpec.Controls
        typealias P = PlayerTransitionSpec.PaletteClock
        let a = A.self
        let b = B.self
        let c = C.self
        let palette = P.self

        let p = presentingContainer(at: t)
        let basic = CGFloat(palette.basicCubic.value(at: t))
        let faceOpacity = CGFloat(a.opacityCubicPrimary.value(at: t, delay: a.opacityDelayPrimary))
        let phaseOpacity = CGFloat(c.phaseOpacity.value(at: t))
        let headerAlpha = CGFloat(b.alphaCubic.value(at: t, delay: b.delay))
        let headerOffset = CGFloat(b.secondaryCubic.value(at: t, delay: b.delay))
        let faceScale = springValue(a.positionSpring, at: t - a.positionDelayPrimary)
        let controlsPos = springValue(c.positionSpring, at: t)
        let artworkSpring = springValue(c.artworkSpring, at: t)
        let layout = springValue(c.layoutSpring, at: t)
        let easing = springValue(palette.easingSpring, at: t)

        var f = PlayerElementProgress()
        f.container = p
        f.artwork = basic
        f.faceOpacity = faceOpacity
        f.backdropOpacity = faceOpacity
        f.contentOpacity = faceOpacity
        f.faceScaleProgress = clamp01(faceScale)
        f.headerAlpha = headerAlpha
        f.headerOffsetProgress = headerOffset
        f.controlsPosition = clamp01(controlsPos)
        f.firstPhaseOpacity = clamp01(phaseOpacity)
        f.secondPhaseOpacity = clamp01(phaseOpacity)
        f.collapsedHeader = clamp01(1 - phaseOpacity)
        f.dim = p
        f.namedElementProgress = basic
        f.easingProgress = clamp01(easing)
        f.artworkSpring = clamp01(artworkSpring)
        f.layoutProgress = clamp01(layout)
        return f
    }

    // MARK: 非交互关闭时间线（reverse() 反向执行器：setup / animation 对调，用 reversedDelay）

    static func reversingContainer(at t: Double) -> CGFloat {
        clamp01(1 - openContainer.value(at: t))
    }

    /// 反向执行器：直接调 animation 闭包（全屏态），再 addAnimations(setup)（折叠态），
    /// startAnimationAfterDelay(reversedDelay)。采用 x19 < 0 变体：
    /// NP-A Position delay 0.0 弹簧 450/45、Opacity cubic 0.3 delay 0.1；
    /// NP-B reversedDelay 0.1（alpha 0.18 / offset 0.3）；
    /// Controls reversedDelay 0（[C] 未闭合项按 0）；Palette 反向 delay 0。
    static func reversingFrame(at t: Double) -> PlayerElementProgress {
        typealias A = PlayerTransitionSpec.NowPlayingA
        typealias B = PlayerTransitionSpec.NowPlayingB
        typealias C = PlayerTransitionSpec.Controls
        typealias P = PlayerTransitionSpec.PaletteClock
        let a = A.self
        let b = B.self
        let c = C.self
        let palette = P.self

        let p = reversingContainer(at: t)
        let basic = CGFloat(palette.basicCubic.value(at: t))
        let faceOpacity = CGFloat(a.opacityCubicAlternate.value(at: t, delay: a.opacityDelayAlternate))
        let phaseOpacity = CGFloat(c.phaseOpacity.value(at: t))
        let headerAlpha = CGFloat(b.alphaCubic.value(at: t, delay: b.reversedDelay))
        let headerOffset = CGFloat(b.secondaryCubic.value(at: t, delay: b.reversedDelay))
        let faceScale = springValue(a.positionSpring, at: t - a.positionDelayAlternate)
        let controlsPos = springValue(c.positionSpring, at: t)
        let artworkSpring = springValue(c.artworkSpring, at: t)
        let layout = springValue(c.layoutSpring, at: t)
        let easing = springValue(palette.easingSpring, at: t)

        var f = PlayerElementProgress()
        f.container = p
        f.artwork = clamp01(1 - basic)
        f.faceOpacity = clamp01(1 - faceOpacity)
        f.backdropOpacity = clamp01(1 - faceOpacity)
        f.contentOpacity = clamp01(1 - faceOpacity)
        f.faceScaleProgress = clamp01(1 - faceScale)
        f.headerAlpha = clamp01(1 - headerAlpha)
        f.headerOffsetProgress = clamp01(1 - headerOffset)
        f.controlsPosition = clamp01(1 - controlsPos)
        f.firstPhaseOpacity = clamp01(1 - phaseOpacity)
        f.secondPhaseOpacity = clamp01(1 - phaseOpacity)
        f.collapsedHeader = clamp01(phaseOpacity)
        f.dim = p
        f.namedElementProgress = clamp01(1 - basic)
        f.easingProgress = clamp01(1 - easing)
        f.artworkSpring = clamp01(1 - artworkSpring)
        f.layoutProgress = clamp01(1 - layout)
        return f
    }

    // MARK: 交互式路径（拖动 / 取消回弹 / 完成收尾）—— B 级几何编排

    /// 封面行程进度：d≤0.138 跟随容器；0.138→0.545 收缩至锚点 0.62；0.545→1 收到迷你封面
    static func interactiveArtworkProgress(dismiss d: CGFloat) -> CGFloat {
        let v = PlayerTransitionSpec.Visual.self
        let d = PlayerTransitionMath.clamp(d)
        if d <= v.artworkShrinkStart { return 1 }
        if d <= v.artworkShrinkAnchor {
            let t = (d - v.artworkShrinkStart) / (v.artworkShrinkAnchor - v.artworkShrinkStart)
            return 1 - (1 - v.artworkAnchorProgress) * t
        }
        let t = (d - v.artworkShrinkAnchor) / (1 - v.artworkShrinkAnchor)
        return v.artworkAnchorProgress * (1 - t)
    }

    /// 交互路径所有元素由展开度 p 唯一决定
    static func interactionFrame(progress p: CGFloat) -> PlayerElementProgress {
        let v = PlayerTransitionSpec.Visual.self
        let p = clamp01(p)
        let d = 1 - p

        let content = 1 - PlayerTransitionMath.smoothstep(d, 0.62, 0.78)   // 玻璃交叉前内容淡出（C 映射）
        let header = PlayerTransitionMath.smoothstep(d, v.collapsedHeaderStart, v.collapsedHeaderEnd)

        var f = PlayerElementProgress()
        f.container = p
        f.artwork = interactiveArtworkProgress(dismiss: d)
        f.faceOpacity = content
        f.backdropOpacity = 1
        f.contentOpacity = content
        f.faceScaleProgress = 1
        f.headerAlpha = 0
        f.headerOffsetProgress = 1
        f.controlsPosition = p
        f.firstPhaseOpacity = 1 - header
        f.secondPhaseOpacity = content
        f.collapsedHeader = header
        f.dim = p
        f.namedElementProgress = f.artwork
        f.easingProgress = p
        f.artworkSpring = p
        f.layoutProgress = p
        return f
    }

    /// 取消回弹 & 完成收尾共用弹簧：response 0.3441442326，ζ 普通 1.0 / 高速 0.8
    static func settleSpring(highSpeed: Bool) -> PlayerSpringSpec {
        PlayerSpringSpec.response(
            PlayerTransitionSpec.Container.response,
            dampingRatio: highSpeed ? PlayerTransitionSpec.Container.dampingHighSpeed : PlayerTransitionSpec.Container.dampingNormal
        )
    }

    /// 实时反向（动画中 reverse()）：运行中的动画器 isReversed 取反，从当前帧向目标回退
    static func lerpFrame(from: PlayerElementProgress, towards target: PlayerElementProgress, progress s: CGFloat) -> PlayerElementProgress {
        PlayerElementProgress.lerp(from, target, clamp01(s))
    }
}