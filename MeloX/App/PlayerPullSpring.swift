import Foundation

/// Downward screen-point coordinates. Solving directly for displacement
/// preserves release velocity even when the remaining distance is zero.
struct PlayerPullSpring {
    let start: CGFloat
    let target: CGFloat
    let velocity: CGFloat
    static let speedThreshold: CGFloat = 1000
    static let response: CGFloat = 0.3441442326

    static func shouldDismiss(offset: CGFloat, velocity: CGFloat, travel: CGFloat) -> Bool {
        let projected = offset + velocity * 0.099
        // Local two-stop policy. The system's detent boundaries aren't public.
        let threshold = min(150, travel * 0.18)
        if velocity <= -speedThreshold { return false }
        if velocity >= speedThreshold { return projected >= threshold * 0.70 }
        return projected >= threshold
    }

    // Preserve gentle releases, progressively limit extreme one-frame flicks.
    static func launchSpeed(_ raw: CGFloat, distance: CGFloat) -> CGFloat {
        let knee: CGFloat = 1000
        let span = max(240, abs(distance) * 1.8)
        let excess = max(0, abs(raw) - knee)
        let magnitude = min(knee, abs(raw)) + span * tanh(excess / span)
        return raw < 0 ? -magnitude : magnitude
    }

    func hasSettled(at seconds: CGFloat) -> Bool {
        let delta: CGFloat = 0.001
        let speed = (offset(at: seconds + delta) - offset(at: seconds - delta)) / (2 * delta)
        return abs(offset(at: seconds) - target) < 0.5 && abs(speed) < 12
    }

    // Blend the two damping regimes without a step at 1000 pt/s.
    var dampingRatio: CGFloat {
        let u = min(1, max(0, (abs(velocity) - 180) / (Self.speedThreshold - 180)))
        return 1 - 0.2 * u * u * (3 - 2 * u)
    }

    func offset(at seconds: CGFloat) -> CGFloat {
        let w = 2 * CGFloat.pi / Self.response
        let x = start - target
        let t = max(0, seconds)
        let ratio = dampingRatio
        if ratio >= 0.999999 {
            return target + (x + (velocity + w * x) * t) * exp(-w * t)
        }
        let decay = w * ratio
        let frequency = w * sqrt(1 - ratio * ratio)
        let sine = (velocity + decay * x) / frequency
        return target + exp(-decay * t) *
            (x * cos(frequency * t) + sine * sin(frequency * t))
    }
}

// A gesture may deliver several samples before the next screen refresh.
// Follow normal drags directly, limiting only steps beyond the frame budget.
struct PlayerPullTracker {
    var position: CGFloat
    var target: CGFloat
    let travel: CGFloat
    private(set) var age: CGFloat = 0
    private(set) var speed: CGFloat = 0

    mutating func step(_ interval: CGFloat) -> CGFloat {
        let dt = min(1.0 / 60, max(0, interval))
        guard dt > 0 else { return position }
        let limit = travel * dt * min(7.5, 1.5 + age * 90)
        let change = min(limit, max(-limit, target - position))
        position += change
        speed = change / dt
        age += dt
        return position
    }

    func releaseSpeed(_ raw: CGFloat, destination: CGFloat) -> CGFloat {
        let distance = destination - position
        let handoff = speed * raw > 0 ? 0.7 * raw + 0.3 * speed : raw
        let launch = PlayerPullSpring.launchSpeed(handoff, distance: distance)
        // A very short swipe may finish before its first display tick.
        let limit = travel * min(4, 1.5 + age * 35)
        return min(limit, max(-limit, launch))
    }
}
