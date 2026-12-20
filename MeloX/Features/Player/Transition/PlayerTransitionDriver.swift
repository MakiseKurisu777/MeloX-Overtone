import CoreGraphics
import Foundation

/// 转场状态机模式
enum PlayerTransitionMode: Equatable {
    case collapsed
    case presenting
    case expanded
    case dragging
    case settling
    case reversing
}

enum PlayerTransitionOutcome: Equatable {
    case expanded
    case collapsed
}

enum PlayerTransitionAnimation: Equatable {
    case none
    case presenting
    case interactiveSettle
    case reversing
}

/// 转场驱动器：唯一可写状态 = 展开度 p（容器）+ 每帧由三族时间线派生的元素进度。
/// 纯 Foundation/CoreGraphics，无 UIKit/SwiftUI 依赖，可在命令行自检。
///
/// 对应 Apple Music NowPlayingPresentationController：
/// - 交互式收起：拖拽 1:1，松手按 UIKit 两档 detent 判定 + response 0.3441 ζ1.0/0.8；
/// - 非交互关闭：reverse() 反向执行器（reversedDelay 生效）；
/// - 动画中接管：beginDrag 以当前帧为起点，不跳变；
/// - 非交互打开：三族元素时刻表由各自计时零点推导。
final class PlayerTransitionDriver {
    /// 全程行程（pt）：顶边从 source.minY 到 0，即 source.minY
    var travel: CGFloat

    private(set) var mode: PlayerTransitionMode = .collapsed
    private(set) var direction: PlayerTransitionDirection = .opening
    private(set) var frame = PlayerElementProgress()
    private(set) var isReversed = false

    var onFrame: ((PlayerElementProgress, PlayerTransitionDirection) -> Void)?
    var onSettled: ((PlayerTransitionOutcome) -> Void)?

    private var animation: PlayerTransitionAnimation = .none
    private var startTime: TimeInterval = 0
    private var spring: PlayerSpringSolution?
    private var targetProgress: CGFloat = 1
    private var dragBaseOffset: CGFloat = 0

    // reverse() 在动画运行中调用（UIViewPropertyAnimator.isReversed 取反语义）
    private var reversalFrom: PlayerElementProgress?
    private var reversalTargetExpanded = false
    private var reverseStartTime: TimeInterval = 0
    private let reverseClock = PlayerSpringSolution(
        from: 0, to: 1, velocity: 0,
        spec: PlayerSpringSpec.response(
            PlayerTransitionSpec.Container.response,
            dampingRatio: PlayerTransitionSpec.Container.dampingNormal
        )
    )

    init(travel: CGFloat) {
        self.travel = max(1, travel)
    }

    var canBeginPull: Bool {
        mode == .expanded || mode == .settling || mode == .reversing
    }

    var isAnimating: Bool {
        mode == .presenting || mode == .settling || mode == .reversing
    }

    var isExpanded: Bool { mode == .expanded }
    var isCollapsed: Bool { mode == .collapsed }

    /// 当前位移（pt，距展开态）
    var currentOffset: CGFloat {
        (1 - PlayerTransitionMath.clamp(frame.container)) * max(1, travel)
    }

    // MARK: - 正向执行器（非交互打开）

    @discardableResult
    func startPresenting(at time: TimeInterval) -> Bool {
        guard mode == .collapsed else { return false }
        isReversed = false
        animation = .presenting
        mode = .presenting
        direction = .opening
        startTime = time
        reversalFrom = nil
        frame = PlayerTransitionTimeline.presentingFrame(at: 0)
        emit()
        return true
    }

    // MARK: - 交互式收起

    @discardableResult
    func beginDrag(at time: TimeInterval) -> Bool {
        guard canBeginPull else { return false }
        dragBaseOffset = currentOffset
        animation = .none
        reversalFrom = nil
        mode = .dragging
        direction = .closing
        return true
    }

    func drag(translation: CGFloat, at time: TimeInterval) {
        guard mode == .dragging else { return }
        let travel = max(1, travel)
        let offset = min(max(dragBaseOffset + translation, 0),
                         PlayerTransitionSpec.Container.progressCeiling * travel)
        let p = 1 - offset / travel
        frame = PlayerTransitionTimeline.interactionFrame(progress: p)
        direction = .closing
        emit()
    }

    @discardableResult
    func endDrag(velocity: CGFloat, at time: TimeInterval) -> Bool {
        guard mode == .dragging else { return false }
        let release = PlayerDismissPolicy.release(offset: currentOffset, velocity: velocity, travel: travel)
        let p0 = PlayerTransitionMath.clamp(frame.container)
        let pTarget: CGFloat = release.targetDismissed ? 0 : 1
        let vProgress = -velocity / max(1, travel)
        spring = PlayerSpringSolution(
            from: p0, to: pTarget, velocity: vProgress,
            spec: PlayerTransitionTimeline.settleSpring(highSpeed: release.highSpeed)
        )
        targetProgress = pTarget
        startTime = time
        animation = .interactiveSettle
        mode = .settling
        direction = release.targetDismissed ? .closing : .opening
        return true
    }

    // MARK: - 反向执行器（非交互关闭）

    @discardableResult
    func startReversing(at time: TimeInterval) -> Bool {
        guard mode == .expanded else { return false }
        isReversed = true
        reversalTargetExpanded = false
        reversalFrom = nil
        animation = .reversing
        mode = .reversing
        direction = .closing
        startTime = time
        frame = PlayerTransitionTimeline.reversingFrame(at: 0)
        emit()
        return true
    }

    /// AnimationData.reverse() 语义（0x100818b18）：
    /// 翻转 isReversed → 运行中动画器取反方向；空闲且已完成 → 反向/正向执行器重跑；
    /// 空闲未完成（collapsed）→ no-op。
    @discardableResult
    func reverse(at time: TimeInterval) -> Bool {
        isReversed.toggle()
        switch mode {
        case .expanded:
            return isReversed ? startReversing(at: time) : false
        case .presenting, .settling, .reversing, .dragging:
            reversalFrom = frame
            reversalTargetExpanded = !isReversed
            reverseStartTime = time
            animation = .reversing
            mode = .reversing
            direction = reversalTargetExpanded ? .opening : .closing
            return true
        case .collapsed:
            return false
        }
    }

    /// 非交互关闭入口：确保朝折叠方向运行（reverse() 在 isReversed=false 时的分支）
    @discardableResult
    func reverseTowardsCollapsed(at time: TimeInterval) -> Bool {
        if mode == .collapsed { return false }
        if mode == .reversing && isReversed && !reversalTargetExpanded {
            if reversalFrom == nil { return true }
            return true
        }
        if mode == .expanded {
            if !isReversed { isReversed = true }
            return startReversing(at: time)
        }
        isReversed = true
        reversalFrom = frame
        reversalTargetExpanded = false
        reverseStartTime = time
        animation = .reversing
        mode = .reversing
        direction = .closing
        return true
    }

    // MARK: - 逐帧推进

    /// 返回 true 表示还需继续 tick
    @discardableResult
    func tick(at time: TimeInterval) -> Bool {
        let timeout = PlayerTransitionSpec.Container.timeout
        switch mode {
        case .presenting:
            let e = max(0, time - startTime)
            frame = PlayerTransitionTimeline.presentingFrame(at: e)
            emit()
            if e >= timeout || PlayerTransitionTimeline.presentingSettled(at: e) {
                finish(.expanded)
                return false
            }
            return true

        case .settling:
            let e = max(0, time - startTime)
            guard let spring else {
                finish(targetProgress >= 0.5 ? .expanded : .collapsed)
                return false
            }
            let p = PlayerTransitionMath.clamp(spring.value(at: e))
            frame = PlayerTransitionTimeline.interactionFrame(progress: p)
            emit()
            if e >= timeout || spring.hasSettled(at: e) {
                finish(targetProgress >= 0.5 ? .expanded : .collapsed)
                return false
            }
            return true

        case .reversing:
            if let from = reversalFrom {
                let e = max(0, time - reverseStartTime)
                let s = PlayerTransitionMath.clamp(reverseClock.value(at: e))
                let target = reversalTargetExpanded
                    ? PlayerTransitionTimeline.expandedFrame()
                    : PlayerTransitionTimeline.interactionFrame(progress: 0)
                frame = PlayerTransitionTimeline.lerpFrame(from: from, towards: target, progress: s)
                emit()
                if e >= timeout || reverseClock.hasSettled(at: e) {
                    finish(reversalTargetExpanded ? .expanded : .collapsed)
                    return false
                }
                return true
            } else {
                let e = max(0, time - startTime)
                frame = PlayerTransitionTimeline.reversingFrame(at: e)
                emit()
                if e >= timeout || PlayerTransitionTimeline.reversingSettled(at: e) {
                    finish(.collapsed)
                    return false
                }
                return true
            }

        default:
            return false
        }
    }

    // MARK: - 收尾

    private func finish(_ outcome: PlayerTransitionOutcome) {
        animation = .none
        reversalFrom = nil
        mode = outcome == .expanded ? .expanded : .collapsed
        direction = outcome == .expanded ? .opening : .closing
        frame = outcome == .expanded
            ? PlayerTransitionTimeline.expandedFrame()
            : PlayerTransitionTimeline.interactionFrame(progress: 0)
        emit()
        onSettled?(outcome)
    }

    private func emit() {
        onFrame?(frame, direction)
    }
}