import CoreGraphics
import Darwin
import Foundation

private var failures: [String] = []
private var checks = 0

private func expect(_ condition: Bool, _ message: String) {
    checks += 1
    if !condition {
        failures.append(message)
        print("FAIL: \(message)")
    }
}

private func near(_ a: CGFloat, _ b: CGFloat, _ tol: CGFloat = 0.001) -> Bool {
    abs(a - b) <= tol
}

private func near(_ a: Double, _ b: Double, _ tol: Double = 0.001) -> Bool {
    abs(a - b) <= tol
}

@main
struct PlayerTransitionChecks {
    static func main() {
        specChecks()
        mathChecks()
        policyChecks()
        driverOpenChecks()
        driverDragChecks()
        driverReverseChecks()
        geometryChecks()
        print("checks=\(checks) failures=\(failures.count)")
        if !failures.isEmpty { exit(1) }
    }

    // MARK: Spec

    static func specChecks() {
        let s = PlayerSpringSpec.response(PlayerTransitionSpec.Container.response, dampingRatio: 1.0)
        expect(near(s.dampingRatio, 1.0, 0.0001), "container spring ζ=1.0")
        expect(near(s.naturalFrequency, 2 * .pi / 0.3441442326, 0.0001), "container ω = 2π/response")

        let high = PlayerTransitionTimeline.settleSpring(highSpeed: true)
        expect(near(high.dampingRatio, 0.8, 0.0001), "high-speed ζ=0.8")
        expect(near(high.naturalFrequency, s.naturalFrequency, 0.0001), "high-speed same ω")

        // NP-A / Controls 弹簧阻尼比
        let np = PlayerTransitionSpec.NowPlayingA.positionSpring
        expect(near(np.dampingRatio, 45 / (2 * sqrt(450)), 0.0001), "NP Position ζ")
        let cpos = PlayerTransitionSpec.Controls.positionSpring
        expect(near(cpos.naturalFrequency, sqrt(350), 0.001), "Controls position ω=√350")
        expect(near(cpos.dampingRatio, 40 / (2 * sqrt(350)), 0.001), "Controls position ζ")

        // 投影系数
        expect(near(PlayerTransitionSpec.Container.projectionFactor, 0.099, 1e-9), "projection 0.099")
    }

    // MARK: 曲线

    static func mathChecks() {
        let cubic = PlayerTransitionSpec.NowPlayingA.opacityCubicPrimary
        expect(near(CGFloat(cubic.value(at: 0)), 0), "cubic start 0")
        expect(near(CGFloat(cubic.value(at: 1.0)), 1), "cubic end 1")
        expect(near(CGFloat(cubic.value(at: 0.09)), 0.5, 0.01), "symmetric cubic midpoint 0.5")
        expect(near(CGFloat(cubic.value(at: 0.06, delay: 0.07)), 0), "delay respected")
        expect(cubic.value(at: 0.12, delay: 0.07) > 0, "after delay progresses")
        // 单调
        var last = 0.0
        var monotonic = true
        for i in 0...100 {
            let v = cubic.value(at: Double(i) / 100 * cubic.duration)
            if v + 1e-9 < last { monotonic = false }
            last = v
        }
        expect(monotonic, "cubic monotonic")
        // 默认 cubic (0.25,0.1)(0.25,1) 在 0.5s 处收尾
        let basic = PlayerTransitionSpec.PaletteClock.basicCubic
        expect(near(CGFloat(basic.value(at: 0.5)), 1, 0.001), "basic cubic completes at 0.5s")

        // 临界阻尼解析解：t=response 时 > 0.5 且单调趋于 1
        let spec = PlayerSpringSpec.response(PlayerTransitionSpec.Container.response, dampingRatio: 1.0)
        let step = PlayerSpringSolution(from: 0, to: 1, velocity: 0, spec: spec)
        expect(near(step.value(at: 0), 0), "spring t=0")
        expect(step.value(at: 0.1) > 0.5, "crit spring fast rise")
        expect(step.value(at: 0.25) > 0.93, "crit spring nearly settled 0.25s")
        expect(step.value(at: 0.5) > 0.998, "crit spring settled 0.5s")
        var prev: CGFloat = -1
        var mono = true
        for i in 0...80 {
            let v = step.value(at: Double(i) * 0.01)
            if v + 1e-6 < prev { mono = false }
            prev = v
        }
        expect(mono, "crit spring monotonic")
        expect(step.hasSettled(at: 0.6), "crit spring settled flag")

        // 欠阻尼（高速 ζ0.8）有过冲
        let under = PlayerSpringSolution(from: 0, to: 1, velocity: 0, spec: PlayerSpringSpec.response(0.3441442326, dampingRatio: 0.8))
        var peak: CGFloat = 0
        for i in 1...100 { peak = max(peak, under.value(at: Double(i) * 0.01)) }
        expect(peak > 1.008 && peak < 1.03, "underdamped overshoot ~1.5% (peak=\(peak))")

        // 速度继承：向下甩（p 速度负）更快到达 0
        let slow = PlayerSpringSolution(from: 0.7, to: 0, velocity: 0, spec: PlayerTransitionTimeline.settleSpring(highSpeed: false))
        let fast = PlayerSpringSolution(from: 0.7, to: 0, velocity: -4.0, spec: PlayerTransitionTimeline.settleSpring(highSpeed: false))
        expect(fast.value(at: 0.12) < slow.value(at: 0.12), "inherited velocity accelerates settle")
    }

    // MARK: 松手判定

    static func policyChecks() {
        let travel: CGFloat = 824.7
        // 慢拖 20% 松手 → 取消
        let r1 = PlayerDismissPolicy.release(offset: 0.2 * travel, velocity: 0, travel: travel)
        expect(!r1.targetDismissed && !r1.highSpeed, "slow 20% cancels")
        // 慢拖 80% 松手 → 完成
        let r2 = PlayerDismissPolicy.release(offset: 0.8 * travel, velocity: 0, travel: travel)
        expect(r2.targetDismissed && !r2.highSpeed, "slow 80% completes")
        // 高速向下：0.3 行程 + 2500pt/s → 投影 0.3+0.30=0.60 → 完成
        let r3 = PlayerDismissPolicy.release(offset: 0.3 * travel, velocity: 2500, travel: travel)
        expect(r3.highSpeed && r3.targetDismissed, "high-speed flick from 30% completes")
        // 高速向下但投影未过中点：0.3 行程 + 1500pt/s → 投影 0.48 → 取消
        let r4 = PlayerDismissPolicy.release(offset: 0.3 * travel, velocity: 1500, travel: travel)
        expect(r4.highSpeed && !r4.targetDismissed, "high-speed flick below midpoint cancels")
        // 高速向上甩回：0.6 行程 −1500pt/s → 投影 0.42 → 取消
        let r5 = PlayerDismissPolicy.release(offset: 0.6 * travel, velocity: -1500, travel: travel)
        expect(r5.highSpeed && !r5.targetDismissed, "upward high-speed flick cancels")
        // 中速朝最近 detent 移动：0.4 行程 + 200pt/s（投影 0.424 仍展开区）→ 取消
        let r6 = PlayerDismissPolicy.release(offset: 0.4 * travel, velocity: 200, travel: travel)
        expect(!r6.highSpeed && !r6.targetDismissed, "mid-speed upward-lean cancels to nearest")
        // E8 样本：26% 慢拖后快甩（213pt，+2100pt/s）→ 投影 420.9 ≥ 412.35 → 完成
        let e8 = PlayerDismissPolicy.release(offset: 213, velocity: 2100, travel: travel)
        expect(e8.highSpeed && e8.targetDismissed, "E8 slow-drag then flick completes")
        // E8 临界：同位置 +2000 → 投影 411.0 < 412.35 → 取消（临界样本，帧量化敏感）
        let e8Edge = PlayerDismissPolicy.release(offset: 213, velocity: 2000, travel: travel)
        expect(!e8Edge.targetDismissed, "E8 borderline at 2000pt/s cancels")

        // 拖拽进度上限 0.99
        expect(near(PlayerDismissPolicy.dismissProgress(offset: 5000, travel: travel), 0.99), "drag progress capped 0.99")
    }

    // MARK: 驱动器：非交互打开

    static func driverOpenChecks() {
        var outcomes: [PlayerTransitionOutcome] = []
        let d = PlayerTransitionDriver(travel: 824.7)
        d.onSettled = { outcomes.append($0) }
        expect(d.mode == .collapsed && !d.canBeginPull, "initial collapsed")
        expect(d.startPresenting(at: 0), "startPresenting accepted")
        expect(d.mode == .presenting && !d.canBeginPull, "presenting rejects pull")
        // 打开过程中
        expect(d.tick(at: 0.06), "still ticking at 0.06")
        expect(near(d.frame.faceOpacity, 0, 0.001), "NP-A opacity delay 0.07 honored")
        expect(d.frame.headerAlpha > 0, "NP-B header alpha starts at delay 0")
        expect(near(d.frame.faceScaleProgress, 0, 0.001), "NP-A position delay 0.07 honored")
        expect(d.tick(at: 0.16), "ticking at 0.16")
        expect(d.frame.faceOpacity > 0 && d.frame.faceOpacity < 1, "NP-A opacity mid-flight")
        expect(d.frame.faceScaleProgress > 0, "NP-A scale mid-flight")
        expect(d.frame.headerOffsetProgress > 0, "NP-B offset mid-flight")
        // 收尾
        var t = 0.2
        var done = false
        while t < 1.0 {
            let keep = d.tick(at: t)
            if !keep { done = true; break }
            t += 0.0167
        }
        expect(done, "presenting finished before timeout")
        expect(d.mode == .expanded, "mode expanded after open")
        expect(outcomes == [.expanded], "expanded outcome emitted")
        expect(d.frame == PlayerTransitionTimeline.expandedFrame(), "settled frame equals expandedFrame")
        expect(d.frame.collapsedHeader == 0 && d.frame.faceOpacity == 1, "expanded alphas")
        expect(d.isExpanded && d.canBeginPull, "canBeginPull after settle")
        // 打开总时长接近 response 量级（录屏 0.33–0.36s 起动，弹簧尾收敛更慢）
        expect(t > 0.3 && t < 0.62, "open settle time \(t)")
    }

    // MARK: 驱动器：交互式收起

    static func driverDragChecks() {
        let travel: CGFloat = 824.7
        let d = PlayerTransitionDriver(travel: travel)
        var outcomes: [PlayerTransitionOutcome] = []
        d.onSettled = { outcomes.append($0) }
        d.startPresenting(at: 0)
        var t = 0.0
        while d.tick(at: t) { t += 0.0167 }

        // 开始拖拽，1:1 跟手
        expect(d.beginDrag(at: 10), "beginDrag accepted")
        expect(d.mode == .dragging && !d.canBeginPull, "dragging rejects second pull")
        d.drag(translation: 0, at: 10)
        expect(near(d.frame.container, 1), "drag start at p=1")
        d.drag(translation: 0.05 * travel, at: 10.05)
        expect(near(d.frame.collapsedHeader, 0, 0.001), "header hidden before d=0.11")
        d.drag(translation: 206.2, at: 10.1)
        expect(near(d.frame.container, 0.75, 0.001), "1:1 drag 25% -> p=0.75")
        expect(near(d.frame.dim, 0.75, 0.001), "dim tracks expandedness")
        d.drag(translation: 0.3 * travel, at: 10.2)   // d=0.30 → p=0.70
        expect(near(d.frame.collapsedHeader, 1, 0.001), "header visible after d≥0.14")

        // 松手取消（慢放 30%）→ 归位展开
        outcomes.removeAll()
        expect(d.endDrag(velocity: 0, at: 10.3), "endDrag ticks")
        expect(d.mode == .settling && d.direction == .opening, "settling towards expanded")
        var cancelledMid: CGFloat = 0
        var ticks = 0
        while d.tick(at: 10.3 + Double(ticks) * 0.0167) {
            ticks += 1
            if ticks == 3 { cancelledMid = d.frame.container }
            if ticks > 120 { break }
        }
        expect(outcomes == [.expanded], "cancel returns expanded")
        expect(d.mode == .expanded && d.frame == PlayerTransitionTimeline.expandedFrame(), "cancel final frame")
        expect(cancelledMid > 0.7 && cancelledMid <= 1.0, "cancel rebounds upward")

        // 动画中接管：取消回弹中途按下，不跳变
        expect(d.beginDrag(at: 20), "beginDrag")
        d.drag(translation: 0.3 * travel, at: 20.1)
        expect(d.endDrag(velocity: 0, at: 20.2), "endDrag cancel")
        d.tick(at: 20.25)
        d.tick(at: 20.30)
        let pMid = d.frame.container
        expect(pMid > 0.7 && pMid < 1, "rebound in flight p=\(pMid)")
        expect(d.beginDrag(at: 20.35), "retake during settle accepted")
        expect(near(d.frame.container, pMid, 1e-6), "retake no jump")
        d.drag(translation: 0, at: 20.36)
        expect(near(d.frame.container, pMid, 1e-6), "drag translation 0 keeps held frame")
        // 从接管点继续拖 40% 行程，基于当前偏移
        d.drag(translation: 0.4 * travel, at: 20.4)
        expect(near(d.frame.container, 1 - (1 - pMid) - 0.4, 0.001), "retake continues from captured offset")

        // 完成：高速甩出（高速 ζ0.8）
        outcomes.removeAll()
        expect(d.endDrag(velocity: 3000, at: 20.5), "flick endDrag")
        expect(d.mode == .settling && d.direction == .closing, "closing settle")
        var tt = 20.5
        var finished = false
        var steps = 0
        while steps < 200 {
            let keep = d.tick(at: tt)
            if !keep { finished = true; break }
            tt += 0.0167
            steps += 1
        }
        expect(finished && outcomes == [.collapsed], "flick completes collapse")
        expect(d.mode == .collapsed && !d.canBeginPull, "collapsed after flick")
        expect(d.frame.container == 0, "collapsed container 0")
        expect(d.frame.collapsedHeader == 1, "collapsed replica visible")

        // 拖拽上限 0.99 → p=0.01
        let d2 = PlayerTransitionDriver(travel: travel)
        d2.startPresenting(at: 0)
        var q = 0.0
        while d2.tick(at: q) { q += 0.02 }
        d2.beginDrag(at: 1)
        d2.drag(translation: 5000, at: 1.1)
        expect(near(d2.frame.container, 0.01, 0.0001), "drag ceiling leaves p=0.01")
    }

    // MARK: 驱动器：非交互关闭 / reverse()

    static func driverReverseChecks() {
        let travel: CGFloat = 824.7
        let d = PlayerTransitionDriver(travel: travel)
        var outcomes: [PlayerTransitionOutcome] = []
        d.onSettled = { outcomes.append($0) }
        d.startPresenting(at: 0)
        var t = 0.0
        while d.tick(at: t) { t += 0.0167 }
        expect(d.mode == .expanded, "ready for reverse")

        // reverse() on expanded idle + complete → 反向执行器
        expect(d.reverse(at: 100), "reverse accepted")
        expect(d.isReversed && d.mode == .reversing && d.direction == .closing, "reverse executor started")
        expect(d.tick(at: 100.05), "reversing tick 0.05")
        // NP-B reversedDelay 0.1：0.05s 时 header 不动
        expect(near(d.frame.headerAlpha, 1, 0.001), "NP-B reversedDelay 0.1 honored (alpha)")
        expect(near(d.frame.headerOffsetProgress, 1, 0.001), "NP-B reversedDelay 0.1 honored (offset)")
        // NP-A alternate variant：Opacity delay 0.1 → 0.05s 时仍 1；Position delay 0 已开始
        expect(near(d.frame.faceOpacity, 1, 0.001), "NP-A alternate opacity delay 0.1")
        expect(d.frame.faceScaleProgress < 1, "NP-A alternate position delay 0 starts")
        expect(d.frame.container < 1 && d.frame.container > 0.7, "container spring reversed")
        expect(d.tick(at: 100.25), "ticking 0.25")
        expect(d.frame.headerAlpha < 1, "header alpha fading after reversedDelay")
        expect(d.frame.faceOpacity < 1, "face opacity fading after delay")

        var tt = 100.3
        var done = false
        var steps = 0
        while steps < 200 {
            let keep = d.tick(at: tt)
            if !keep { done = true; break }
            tt += 0.0167
            steps += 1
        }
        expect(done && outcomes.last == .collapsed, "reverse executor completes collapsed")
        expect(d.mode == .collapsed && d.frame.container == 0, "collapsed after reverse")
        expect(d.frame.collapsedHeader == 1 && d.frame.faceOpacity == 0, "reverse end alphas")
        // 空闲且未完成 → reverse() no-op
        expect(!d.reverse(at: 200), "reverse on collapsed is no-op")
        expect(d.mode == .collapsed, "still collapsed")

        // 运行中 reverse()：打开到一半取反 → 从当前帧退回折叠
        let d2 = PlayerTransitionDriver(travel: travel)
        var out2: [PlayerTransitionOutcome] = []
        d2.onSettled = { out2.append($0) }
        d2.startPresenting(at: 0)
        d2.tick(at: 0.05)
        d2.tick(at: 0.10)
        let pMid = d2.frame.container
        expect(pMid > 0.3 && pMid < 1, "mid open p=\(pMid)")
        expect(d2.reverse(at: 0.12), "reverse while presenting")
        expect(d2.isReversed && d2.mode == .reversing, "in-flight reversal mode")
        expect(d2.tick(at: 0.16), "tick after reversal")
        expect(d2.frame.container < pMid, "in-flight reversal moves back toward collapsed")
        var tt2 = 0.2
        var done2 = false
        var steps2 = 0
        while steps2 < 300 {
            let keep = d2.tick(at: tt2)
            if !keep { done2 = true; break }
            tt2 += 0.0167
            steps2 += 1
        }
        expect(done2 && out2 == [.collapsed], "in-flight reversal finishes collapsed")

        // reverseTowardsCollapsed（关闭动画器入口）
        let d3 = PlayerTransitionDriver(travel: travel)
        d3.startPresenting(at: 0)
        var u = 0.0
        while d3.tick(at: u) { u += 0.0167 }
        expect(d3.reverseTowardsCollapsed(at: 50), "animator close starts")
        expect(d3.mode == .reversing && d3.direction == .closing, "animator close reversing")
        expect(d3.reverseTowardsCollapsed(at: 50.1), "repeat animator close keeps running")
    }

    // MARK: 几何

    static func geometryChecks() {
        let bounds = CGRect(x: 0, y: 0, width: 440, height: 956)
        let source = CGRect(x: 20, y: 824.7, width: 400, height: 60)
        let target = CGRect(x: 32, y: 137, width: 273, height: 273)

        // 展开静止
        let expanded = PlayerTransitionGeometry(
            bounds: bounds, source: source, artworkTarget: target,
            elements: PlayerTransitionTimeline.expandedFrame(), direction: .opening, settled: true, displayRadius: 62)
        expect(expanded.surface == bounds, "expanded surface == bounds")
        expect(expanded.cornerRadius == 0, "expanded settled radius handled by host")
        expect(near(expanded.artwork.midX, target.midX) && near(expanded.artwork.width, 273), "expanded artwork at target")
        expect(near(expanded.dimAlpha, 0.2), "expanded dim peak 0.2")
        expect(expanded.replicaOpacity == 0, "expanded replica hidden")
        expect(near(expanded.faceScale, 1), "expanded face scale 1")
        expect(near(expanded.titleShift, 0), "expanded no title shift")

        // 折叠静止
        let collapsed = PlayerTransitionGeometry(
            bounds: bounds, source: source, artworkTarget: target,
            elements: PlayerTransitionTimeline.interactionFrame(progress: 0), direction: .closing, settled: false, displayRadius: 62)
        expect(collapsed.surface == source, "collapsed surface == source bar")
        expect(near(collapsed.cornerRadius, 30), "collapsed radius capsule 30")
        expect(near(collapsed.artwork.minX, source.minX + 16) && near(collapsed.artwork.width, 32), "collapsed artwork mini")
        expect(collapsed.dimAlpha == 0, "collapsed dim 0")
        expect(collapsed.replicaOpacity == 1, "collapsed replica visible")

        // 1:1 跟手：p=0.5 → 顶边 = travel/2
        let half = PlayerTransitionGeometry(
            bounds: bounds, source: source, artworkTarget: target,
            elements: PlayerTransitionTimeline.interactionFrame(progress: 0.5), direction: .closing, settled: false, displayRadius: 62)
        expect(near(half.surface.minY, source.minY * 0.5, 0.01), "top edge 1:1 tracking")
        expect(near(half.dimAlpha, 0.1, 0.0001), "dim = dimPeak·p")
        // 关闭方向下缘贴屏底
        expect(near(half.surface.maxY, bounds.maxY, 0.5), "closing bottom pinned to screen bottom")
        expect(near(half.surface.width, bounds.width), "mid-drag card full width")
        // AM：运动中圆角恒为 displayCornerRadius（A：layer.cornerRadius = displayCornerRadius）
        expect(near(half.cornerRadius, 62), "mid-drag radius == displayCornerRadius 62 (got \(half.cornerRadius))")

        // 打开方向：p=0.5 下缘未伸出（从迷你条长出）
        let openingHalf = PlayerTransitionGeometry(
            bounds: bounds, source: source, artworkTarget: target,
            elements: PlayerTransitionTimeline.presentingFrame(at: 0.08), direction: .opening, settled: false, displayRadius: 62)
        let pOpen = openingHalf.expandedness
        expect(pOpen > 0.2 && pOpen < 0.7, "open mid sample p=\(pOpen)")
        expect(openingHalf.surface.maxY < bounds.maxY - 20, "opening grows from bar bottom (p=\(pOpen))")

        // 宽度收窄（d ≥ 0.86）
        let late = PlayerTransitionGeometry(
            bounds: bounds, source: source, artworkTarget: target,
            elements: PlayerTransitionTimeline.interactionFrame(progress: 0.07), direction: .closing, settled: false, displayRadius: 62)
        expect(late.surface.width > 400 && late.surface.width < 440, "width narrows near collapse (got \(late.surface.width))")
        expect(near(late.cornerRadius, 62), "radius stays 62 while card tall enough")
        // 高度不足时圆角按胶囊钳制到 surface.height/2
        let tail = PlayerTransitionGeometry(
            bounds: bounds, source: source, artworkTarget: target,
            elements: PlayerTransitionTimeline.interactionFrame(progress: 0.02), direction: .closing, settled: false, displayRadius: 62)
        expect(near(tail.cornerRadius, tail.surface.height / 2), "corner clamps to capsule when short")
        expect(tail.cornerRadius < 62, "capsule clamp active near collapsed")
        // 打开/收尾交接：p=0.98 圆角仍为 62，与宿主 settled 圆角一致，无跳变
        let nearFull = PlayerTransitionGeometry(
            bounds: bounds, source: source, artworkTarget: target,
            elements: PlayerTransitionTimeline.interactionFrame(progress: 0.98), direction: .closing, settled: false, displayRadius: 62)
        expect(near(nearFull.cornerRadius, 62), "no corner jump before settled handoff")

        // 封面锚点：d=0.545 → 尺寸 66.3% of full
        let q = PlayerTransitionTimeline.interactiveArtworkProgress(dismiss: 0.545)
        expect(near(q, 0.62, 0.001), "artwork anchor progress 0.62")
        let side = 32 + (273 - 32) * q
        expect(near(side / 273, 0.663, 0.005), "artwork anchor size factor 0.663 (got \(side / 273))")
        expect(PlayerTransitionTimeline.interactiveArtworkProgress(dismiss: 0.05) == 1, "artwork attached to container early")
        expect(PlayerTransitionTimeline.interactiveArtworkProgress(dismiss: 0.99) < 0.02, "artwork back at mini near end")

        // 折叠头区间
        expect(PlayerTransitionTimeline.interactionFrame(progress: 1 - 0.10).collapsedHeader == 0, "header hidden d=0.10")
        expect(PlayerTransitionTimeline.interactionFrame(progress: 1 - 0.15).collapsedHeader == 1, "header visible d=0.15")

        // 内容淡出（玻璃交叉）
        expect(PlayerTransitionTimeline.interactionFrame(progress: 0.5).contentOpacity == 1, "content opaque at p=0.5")
        expect(PlayerTransitionTimeline.interactionFrame(progress: 0.1).contentOpacity < 0.01, "content faded near glass tail")

        // NP-A 缩放 0.95 → 1
        let presented = PlayerTransitionTimeline.presentingFrame(at: 0)
        expect(near(presented.faceScaleProgress, 0, 0.0001), "face scale progress starts 0")
        let g0 = PlayerTransitionGeometry(bounds: bounds, source: source, artworkTarget: target,
                                          elements: presented, direction: .opening, settled: false, displayRadius: 62)
        expect(near(g0.faceScale, 0.95), "setup transform scale 0.95")
        expect(near(g0.dimAlpha, 0), "open start dim 0")

        // 正向打开 0.25s：dim = dimPeak·p
        let f = PlayerTransitionTimeline.presentingFrame(at: 0.25)
        let g = PlayerTransitionGeometry(bounds: bounds, source: source, artworkTarget: target,
                                         elements: f, direction: .opening, settled: false, displayRadius: 62)
        expect(near(g.dimAlpha, 0.2 * f.container, 0.0001), "open dim tracks container")
    }
}