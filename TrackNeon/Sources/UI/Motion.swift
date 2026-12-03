import UIKit

@MainActor
enum Motion {
    static let speeds: [(name: String, scale: Double)] = [
        ("Slower", 1.15),
        ("Slow", 1.07),
        ("Default", 1.0),
        ("Fast", 0.93),
        ("Faster", 0.87),
    ]

    private static let speedKey = "track.neon.motionScale"

    static var scale: Double {
        get {
            let v = UserDefaults.standard.double(forKey: speedKey)
            return speeds.contains(where: { $0.scale == v }) ? v : 1.0
        }
        set {
            UserDefaults.standard.set(newValue, forKey: speedKey)
        }
    }

    static var isReduced: Bool { UIAccessibility.isReduceMotionEnabled }

    static var fast: TimeInterval     { isReduced ? 0 : 0.25 * scale }
    static var standard: TimeInterval { isReduced ? 0 : 0.25 * scale }
    static var travel: TimeInterval   { isReduced ? 0 : 0.50 * scale }
    static let shake: TimeInterval    = 0.38
    static let hold: TimeInterval     = 0.50
    static let shakeOffset: CGFloat   = 8

    static let controlPoint1 = CGPoint(x: 0.32, y: 0.72)
    static let controlPoint2 = CGPoint(x: 0.0, y: 1.0)

    static var timing: UICubicTimingParameters {
        UICubicTimingParameters(controlPoint1: controlPoint1, controlPoint2: controlPoint2)
    }

    static var caTiming: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0.0, 1.0)
    }

    static var fadeTiming: UICubicTimingParameters {
        UICubicTimingParameters(animationCurve: .easeInOut)
    }

    static func paced(_ distance: CGFloat) -> TimeInterval {
        if isReduced { return 0 }
        let springPeak = (2 * Double.pi) / M_E
        let step: Double = 12.75
        let rate: Double = 60
        let raw = abs(Double(distance)) * springPeak / (step * rate) * scale
        return min(max(raw, standard), travel)
    }

    @discardableResult
    static func animate(_ duration: TimeInterval, animations: @escaping () -> Void, completion: (() -> Void)? = nil) -> UIViewPropertyAnimator {
        if duration <= 0 {
            animations()
            completion?()
            return UIViewPropertyAnimator(duration: 0, curve: .linear)
        }
        let anim = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
        anim.addAnimations(animations)
        if let completion {
            anim.addCompletion { _ in completion() }
        }
        anim.startAnimation()
        return anim
    }

    @discardableResult
    static func fade(_ duration: TimeInterval, animations: @escaping () -> Void, completion: (() -> Void)? = nil) -> UIViewPropertyAnimator {
        if duration <= 0 {
            animations()
            completion?()
            return UIViewPropertyAnimator(duration: 0, curve: .linear)
        }
        let anim = UIViewPropertyAnimator(duration: duration, timingParameters: fadeTiming)
        anim.addAnimations(animations)
        if let completion {
            anim.addCompletion { _ in completion() }
        }
        anim.startAnimation()
        return anim
    }

    static func popIn(_ view: UIView?) {
        guard let view, !isReduced else { return }
        let scaleAnim = CAKeyframeAnimation(keyPath: "transform.scale")
        scaleAnim.values = [0.6, 1.15, 1.0]
        scaleAnim.keyTimes = [0, 0.6, 1.0]
        scaleAnim.duration = standard
        scaleAnim.timingFunction = caTiming

        let opacityAnim = CABasicAnimation(keyPath: "opacity")
        opacityAnim.fromValue = 0
        opacityAnim.toValue = 1
        opacityAnim.duration = standard * 0.6

        let group = CAAnimationGroup()
        group.animations = [scaleAnim, opacityAnim]
        group.duration = standard
        view.layer.add(group, forKey: "track.pop")
    }

    static func shake(_ view: UIView) {
        guard !isReduced else { return }
        let shares: [CGFloat] = [0, -1, 1, -0.75, 0.75, -0.375, 0.375, 0]
        let anim = CAKeyframeAnimation(keyPath: "transform.translation.x")
        anim.values = shares.map { $0 * shakeOffset }
        anim.duration = shake
        anim.timingFunction = CAMediaTimingFunction(name: .linear)
        view.layer.add(anim, forKey: "track.shake")
    }

    /// GPU FLIP list glider: snapshots keyed views (`accessibilityIdentifier`) before `changes`,
    /// runs one layout pass, then animates moved views via `transform` and fades new views in.
    static func glideList(in container: UIView, views: () -> [UIView], excluding: Set<String> = [], changes: () -> Void) {
        if isReduced {
            changes()
            container.layoutIfNeeded()
            return
        }
        var before: [String: CGRect] = [:]
        for v in views() {
            if let key = v.accessibilityIdentifier, !key.isEmpty {
                before[key] = v.convert(v.bounds, to: container)
            }
        }
        changes()
        container.layoutIfNeeded()

        var moves: [(view: UIView, dx: CGFloat, dy: CGFloat)] = []
        var added: [UIView] = []
        var maxDist: CGFloat = 0

        for v in views() {
            guard let key = v.accessibilityIdentifier, !key.isEmpty, !excluding.contains(key) else { continue }
            let after = v.convert(v.bounds, to: container)
            if let old = before[key] {
                let dx = old.minX - after.minX
                let dy = old.minY - after.minY
                if abs(dx) >= 1 || abs(dy) >= 1 {
                    moves.append((v, dx, dy))
                    maxDist = max(maxDist, abs(dx), abs(dy))
                }
            } else {
                added.append(v)
            }
        }

        if !moves.isEmpty {
            let dur = paced(maxDist)
            for m in moves {
                m.view.transform = CGAffineTransform(translationX: m.dx, y: m.dy)
            }
            animate(dur) {
                for m in moves { m.view.transform = .identity }
            }
        }
        if !added.isEmpty {
            for v in added { v.alpha = 0 }
            fade(fast) {
                for v in added { v.alpha = 1 }
            }
        }
    }

    /// Staggered rise-in + fade for celebration screens (Complete, Monthly Recap), matching `.celebrate > *`.
    static func celebrate(_ views: [UIView], stepDelay: TimeInterval? = nil) {
        guard !isReduced else { return }
        let step = stepDelay ?? (fast / 2)
        for (i, v) in views.enumerated() {
            v.alpha = 0
            v.transform = CGAffineTransform(translationX: 0, y: Tokens.Space.s6)
            let delay = TimeInterval(i) * step
            let moveAnim = UIViewPropertyAnimator(duration: standard, timingParameters: timing)
            moveAnim.addAnimations { v.transform = .identity }
            moveAnim.startAnimation(afterDelay: delay)

            let fadeAnim = UIViewPropertyAnimator(duration: standard, timingParameters: fadeTiming)
            fadeAnim.addAnimations { v.alpha = 1 }
            fadeAnim.startAnimation(afterDelay: delay)
        }
    }
}

@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let notif = UINotificationFeedbackGenerator()

    static func tap()   { light.impactOccurred() }
    static func done()  { medium.impactOccurred() }
    static func alert() { notif.notificationOccurred(.error) }
    static func win()   { notif.notificationOccurred(.success) }
}

/// CADisplayLink frame-time profiler for measuring late frames (>16.67ms at 60Hz) during moves and gestures.
@MainActor
final class MotionProfiler {
    static let shared = MotionProfiler()
    struct SegmentResult: Codable {
        let name: String
        let frames: Int
        let lateFrames: Int
        let maxFrameMs: Double
        let avgFrameMs: Double
    }

    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var activeName: String?
    private var gapsMs: [Double] = []
    private(set) var results: [SegmentResult] = []

    func begin(_ name: String) {
        end()
        activeName = name
        gapsMs = []
        lastTimestamp = 0
        let dl = CADisplayLink(target: self, selector: #selector(tick(_:)))
        dl.add(to: .main, forMode: .common)
        link = dl
    }

    func end() {
        link?.invalidate()
        link = nil
        if let name = activeName, !gapsMs.isEmpty {
            let late = gapsMs.filter { $0 > 16.67 }.count
            let maxMs = gapsMs.max() ?? 0
            let avgMs = gapsMs.reduce(0, +) / Double(gapsMs.count)
            results.append(SegmentResult(name: name, frames: gapsMs.count, lateFrames: late, maxFrameMs: (maxMs * 100).rounded() / 100, avgFrameMs: (avgMs * 100).rounded() / 100))
        }
        activeName = nil
        gapsMs = []
    }

    @objc private func tick(_ dl: CADisplayLink) {
        if lastTimestamp > 0 {
            gapsMs.append((dl.timestamp - lastTimestamp) * 1000)
        }
        lastTimestamp = dl.timestamp
    }

    func exportJSON(to url: URL) {
        if let data = try? JSONEncoder().encode(results) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
