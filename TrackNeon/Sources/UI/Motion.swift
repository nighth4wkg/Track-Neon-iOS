import CoreHaptics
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
    /// What Apple's symbol change takes at speed 1, timed on an iPhone recording.
    private static let symbolChange: TimeInterval = 0.75
    /// Makes that change end with everything else that moves.
    static var symbolSpeed: Double    { symbolChange / (0.25 * scale) }
    static let shake: TimeInterval    = 0.38
    static let hold: TimeInterval     = 0.50
    static let shakeOffset: CGFloat   = 8
    static let popKey = "track.pop"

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

    /// `late` joins in once `lateFrom` of the time has passed and ends with the rest.
    @discardableResult
    static func animate(_ duration: TimeInterval, lateFrom: CGFloat = 0, animations: @escaping () -> Void, late: (() -> Void)? = nil, completion: (() -> Void)? = nil) -> UIViewPropertyAnimator {
        if duration <= 0 {
            animations()
            late?()
            completion?()
            return UIViewPropertyAnimator(duration: 0, curve: .linear)
        }
        let anim = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
        anim.addAnimations(animations)
        if let late { anim.addAnimations(late, delayFactor: lateFrom) }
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

    /// Fades `host` from what it shows now to what `build` puts there; does it at once when not `animated`.
    static func crossFade(_ host: UIView, animated: Bool, build: @escaping () -> Void) {
        guard animated, !isReduced else { build(); return }
        UIView.transition(with: host, duration: fast, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            UIView.performWithoutAnimation {
                build()
                host.layoutIfNeeded()
            }
        }
    }

    /// `fromLeading` grows a word from its left edge, where the text before it ends.
    static func popIn(_ view: UIView?, fromLeading: Bool = false) {
        guard let view, !isReduced else { return }
        let scales: [CGFloat] = [0.6, 1.15, 1.0]
        let scaleAnim = CAKeyframeAnimation(keyPath: "transform.scale")
        scaleAnim.values = scales
        scaleAnim.keyTimes = [0, 0.6, 1.0]
        scaleAnim.duration = standard
        scaleAnim.timingFunction = caTiming

        let opacityAnim = CABasicAnimation(keyPath: "opacity")
        opacityAnim.fromValue = 0
        opacityAnim.toValue = 1
        opacityAnim.duration = standard * 0.6

        let group = CAAnimationGroup()
        group.animations = [scaleAnim, opacityAnim]
        if fromLeading {
            view.superview?.layoutIfNeeded()
            let moveAnim = CAKeyframeAnimation(keyPath: "transform.translation.x")
            moveAnim.values = scales.map { ($0 - 1) * view.bounds.width / 2 }
            moveAnim.keyTimes = scaleAnim.keyTimes
            moveAnim.duration = scaleAnim.duration
            moveAnim.timingFunction = scaleAnim.timingFunction
            group.animations?.append(moveAnim)
        }
        group.duration = standard
        view.layer.add(group, forKey: popKey)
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
        func keyedViews(from roots: [UIView]) -> [UIView] {
            var out: [UIView] = []
            func walk(_ v: UIView) {
                if let key = v.accessibilityIdentifier, !key.isEmpty {
                    out.append(v)
                    return
                }
                for sub in v.subviews { walk(sub) }
            }
            for r in roots { walk(r) }
            return out
        }
        var before: [String: CGRect] = [:]
        for v in keyedViews(from: views()) {
            if let key = v.accessibilityIdentifier, !key.isEmpty {
                before[key] = v.convert(v.bounds, to: container)
            }
        }
        changes()
        container.layoutIfNeeded()

        var moves: [(view: UIView, dx: CGFloat, dy: CGFloat)] = []
        var added: [UIView] = []
        var maxDist: CGFloat = 0

        for v in keyedViews(from: views()) {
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

    private static var engine: CHHapticEngine?

    /// One hum that grows from nothing to full strength, a beat of silence, then a boom on the last hit that dies away over `tail`.
    static func rise(hits: [TimeInterval], tail: TimeInterval) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let engine = try CHHapticEngine()
            engine.playsHapticsOnly = true
            try engine.start()
            try engine.makePlayer(with: risePattern(hits: hits, tail: tail)).start(atTime: CHHapticTimeImmediate)
            self.engine = engine // it goes quiet if nothing holds it
        } catch {
            engine = nil // only the feel is lost
        }
    }

    static func stopRise() {
        engine?.stop()
        engine = nil
    }

    static func risePattern(hits: [TimeInterval], tail: TimeInterval) throws -> CHHapticPattern {
        func feel(_ intensity: Float, _ sharpness: Float) -> [CHHapticEventParameter] {
            [CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
             CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)]
        }
        func curve(_ id: CHHapticDynamicParameter.ID, _ points: [(TimeInterval, Float)]) -> CHHapticParameterCurve {
            CHHapticParameterCurve(parameterID: id, controlPoints: points.map { .init(relativeTime: $0.0, value: $0.1) }, relativeTime: 0)
        }
        let boom = hits.last ?? 0
        let peak = boom - Motion.fast / 2 // the silence after it makes the boom land harder
        let end = boom + tail
        var events = hits.map { CHHapticEvent(eventType: .hapticTransient, parameters: feel(1, 0.5), relativeTime: $0) }
        events.append(CHHapticEvent(eventType: .hapticContinuous, parameters: feel(1, 0.3), relativeTime: 0, duration: peak))
        events.append(CHHapticEvent(eventType: .hapticContinuous, parameters: feel(1, 0.1), relativeTime: boom, duration: tail))
        return try CHHapticPattern(events: events, parameterCurves: [
            curve(.hapticIntensityControl, [(0, 0), (peak, 1), (boom + tail / 2, 1), (end, 0)]),
            curve(.hapticSharpnessControl, [(0, 0), (peak, 0.5), (boom, 0)]), // the hum also gets keener as it grows
        ])
    }
}
