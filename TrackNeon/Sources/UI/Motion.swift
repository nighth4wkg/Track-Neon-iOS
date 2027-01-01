import CoreHaptics
import UIKit

/// Stops a delayed `late` fade together with the main animator when interrupted.
@MainActor
private final class PairedAnimator: UIViewPropertyAnimator {
    var lateAnim: UIViewPropertyAnimator?

    override func stopAnimation(_ withoutFinishing: Bool) {
        if let lateAnim, lateAnim.state != .inactive {
            lateAnim.stopAnimation(withoutFinishing)
        }
        lateAnim = nil
        super.stopAnimation(withoutFinishing)
    }
}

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
    static let popKey = "track.pop"
    static let shakeKey = "transform.translation.x"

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
        let anim = PairedAnimator(duration: duration, timingParameters: timing)
        anim.addAnimations(animations)
        if let late {
            let delay = max(0, min(1, TimeInterval(lateFrom))) * duration
            let tail = max(0, duration - delay)
            if delay <= 0 {
                anim.addAnimations(late)
            } else {
                // UIViewPropertyAnimator.addAnimations(_:delayFactor:) maps through our front-loaded
                // cubic curve and fires early; a separate fade animator uses true wall-clock delay.
                let lateAnim = UIViewPropertyAnimator(duration: max(0.01, tail), timingParameters: fadeTiming)
                lateAnim.addAnimations(late)
                lateAnim.startAnimation(afterDelay: delay)
                anim.lateAnim = lateAnim
            }
        }
        anim.addCompletion { _ in
            anim.lateAnim = nil
            completion?()
        }
        anim.startAnimation()
        return anim
    }

    @discardableResult
    static func fade(_ duration: TimeInterval, after delay: TimeInterval = 0, animations: @escaping () -> Void, completion: (() -> Void)? = nil) -> UIViewPropertyAnimator {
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
        anim.startAnimation(afterDelay: delay)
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

    /// A row's bin or cross pops up where its arrow or button fades out, and back. Rows redraw often: only a real change moves.
    static func swap(_ old: UIView?, for new: UIView?, on: Bool) {
        guard let new, new.isHidden == on else { return }
        new.isHidden = !on
        if on { popIn(new) }
        fade(fast) { old?.alpha = on ? 0 : 1 }
    }

    static func shake(_ view: UIView) {
        guard !isReduced else { return }
        let shares: [CGFloat] = [0, -1, 1, -0.75, 0.75, -0.375, 0.375, 0]
        keyframes(view.layer, shakeKey, values: shares.map { $0 * shakeOffset }, duration: shake, timings: [CAMediaTimingFunction(name: .linear)])
    }

    /// Moves one layer property from `from` to the value the layer already has.
    static func tween(_ layer: CALayer, _ keyPath: String, from: Any?, duration: TimeInterval = standard, linear: Bool = false) {
        guard !isReduced else { return }
        let anim = CABasicAnimation(keyPath: keyPath)
        anim.fromValue = from
        anim.duration = duration
        anim.timingFunction = linear ? CAMediaTimingFunction(name: .linear) : caTiming
        layer.add(anim, forKey: keyPath)
    }

    /// One timing for the whole move, one for each step, or none when the values already hold the pace.
    static func keyframes(_ layer: CALayer, _ keyPath: String, values: [Any], keyTimes: [NSNumber]? = nil, duration: TimeInterval, timings: [CAMediaTimingFunction] = []) {
        let anim = CAKeyframeAnimation(keyPath: keyPath)
        anim.values = values
        anim.keyTimes = keyTimes
        anim.duration = duration
        if timings.count == 1 { anim.timingFunction = timings[0] } else if !timings.isEmpty { anim.timingFunctions = timings }
        layer.add(anim, forKey: keyPath)
    }

    /// A spring that never swings past its end. `kick` is the speed it starts with, in ways per whole move.
    static func spring(_ time: CGFloat, kick: CGFloat = 0) -> CGFloat {
        let stiffness: CGFloat = 8.5
        let slack = stiffness - min(stiffness, max(0, kick))
        func way(_ t: CGFloat) -> CGFloat { 1 - (1 + slack * t) * exp(-stiffness * t) }
        return way(time) / way(1)
    }

    /// Runs `changes` in step with the keyboard, on its own time and curve.
    static func withKeyboard(_ note: Notification, changes: @escaping () -> Void) {
        let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? fast
        guard duration > 0, !isReduced else { changes(); return }
        let curve = (note.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7
        UIView.animate(withDuration: duration, delay: 0, options: [UIView.AnimationOptions(rawValue: curve << 16), .beginFromCurrentState], animations: changes)
    }

    /// GPU FLIP list glider: snapshots keyed views (`accessibilityIdentifier`) before `changes`,
    /// runs one layout pass, then animates moved views via `transform`, glides resized cards'
    /// height with GPU clipping, and fades new views in.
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
        var before: [String: (view: UIView, place: CGRect)] = [:]
        for v in keyedViews(from: views()) {
            if let key = v.accessibilityIdentifier, !key.isEmpty {
                // Read exact visual frame on screen so a quick second tap continues from there.
                let place: CGRect
                if let shown = v.layer.presentation(), let parent = v.superview {
                    place = parent.convert(shown.frame, to: container)
                } else {
                    place = v.convert(v.bounds, to: container)
                }
                before[key] = (v, place)
            }
        }
        changes()
        container.layoutIfNeeded()

        var moves: [(view: UIView, dx: CGFloat, dy: CGFloat)] = []
        var resized: [(view: UIView, from: CGFloat, bounds: CGRect, center: CGPoint)] = []
        var lost: [UIView] = []
        var added: [UIView] = []
        var maxDist: CGFloat = 0

        for v in keyedViews(from: views()) {
            guard let key = v.accessibilityIdentifier, !key.isEmpty, !excluding.contains(key) else { continue }
            let after = v.convert(v.bounds, to: container)
            if let (oldView, old) = before[key] {
                let dx = old.minX - after.minX
                let dy = old.minY - after.minY
                let shrink = old.height - after.height
                if v.clipsToBounds, abs(shrink) >= 1 {
                    resized.append((v, old.height, v.bounds, v.center))
                    maxDist = max(maxDist, abs(shrink))
                    if shrink > 0, oldView !== v {
                        // Reuse the outgoing view inside a GPU-clipped strip of only the rows that leave
                        // (zero snapshotView overhead, zero CALayer.mask off-screen pass).
                        let strip = UIView(frame: CGRect(x: 0, y: after.height, width: old.width, height: shrink))
                        strip.clipsToBounds = true
                        strip.isUserInteractionEnabled = false
                        strip.accessibilityElementsHidden = true
                        oldView.layer.removeAllAnimations()
                        oldView.accessibilityIdentifier = nil
                        oldView.translatesAutoresizingMaskIntoConstraints = true
                        oldView.transform = .identity
                        oldView.frame = CGRect(x: 0, y: -after.height, width: old.width, height: oldView.bounds.height)
                        oldView.isUserInteractionEnabled = false
                        oldView.accessibilityElementsHidden = true
                        strip.addSubview(oldView)
                        v.addSubview(strip)
                        lost.append(strip)
                    }
                }
                if abs(dx) >= 1 || abs(dy) >= 1 {
                    moves.append((v, dx, dy))
                    maxDist = max(maxDist, abs(dx), abs(dy))
                }
            } else {
                added.append(v)
            }
        }

        if !moves.isEmpty || !resized.isEmpty {
            let dur = paced(maxDist)
            for view in moves.map(\.view) + resized.map(\.view) { view.layer.removeAllAnimations() }
            for r in resized {
                r.view.bounds.size.height = r.from
                r.view.center.y -= (r.bounds.height - r.from) / 2 // top edge stays pinned while height glides
            }
            for m in moves {
                m.view.transform = CGAffineTransform(translationX: m.dx, y: m.dy)
            }
            animate(dur) {
                for r in resized {
                    r.view.bounds = r.bounds
                    r.view.center = r.center
                }
                for m in moves { m.view.transform = .identity }
            }
        }
        if !lost.isEmpty {
            fade(fast) {
                for v in lost { v.alpha = 0 }
            } completion: {
                for v in lost { v.removeFromSuperview() }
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

    /// Springy pop-in for the green ring badge + upward double-rise for its inner UP arrow.
    static func levelUp(_ badge: UIView) {
        guard !isReduced else { return }
        let curve = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)

        keyframes(badge.layer, "transform.scale", values: [0.25, 1.18, 0.94, 1.03, 1.0], keyTimes: [0, 0.42, 0.68, 0.86, 1.0], duration: 0.56 * scale, timings: [curve])
        if let arrow = badge.subviews.first {
            keyframes(arrow.layer, "transform.translation.y", values: [10, -3, 1, -2, 0], keyTimes: [0, 0.42, 0.64, 0.82, 1.0], duration: 0.68 * scale, timings: [curve])
        }
    }

    /// Minimalist metallic gold confetti burst (GPU CAEmitterLayer, auto-removed after 0.9s).
    static func confetti(from source: UIView, in host: UIView) {
        guard !isReduced else { return }
        let origin = source.convert(CGPoint(x: source.bounds.midX, y: source.bounds.midY), to: host)
        let emitter = CAEmitterLayer()
        emitter.emitterPosition = origin
        emitter.emitterSize = CGSize(width: max(40, source.bounds.width * 0.6), height: 4)
        emitter.emitterShape = .line
        emitter.beginTime = CACurrentMediaTime()

        let dotImage = UIGraphicsImageRenderer(size: CGSize(width: 6, height: 6)).image { ctx in
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: 6, height: 6))
        }.cgImage

        let palette: [UIColor] = [
            Tokens.Color.gold,
            Tokens.Color.goldWarm,
            Tokens.Color.goldBright,
        ]
        // Few dots, and the same "random" ones each time, can all lean one way: each gold gets its own share of the fan.
        let share = CGFloat.pi * 0.85 / CGFloat(palette.count)
        emitter.emitterCells = palette.enumerated().map { i, color in
            let cell = CAEmitterCell()
            cell.contents = dotImage
            cell.color = color.cgColor
            cell.birthRate = 22
            cell.lifetime = 0.72
            cell.lifetimeRange = 0.2
            cell.velocity = 115
            cell.velocityRange = 45
            cell.emissionLongitude = share * (CGFloat(i) - CGFloat(palette.count - 1) / 2) // 0 is straight up from a line
            cell.emissionRange = share
            cell.yAcceleration = 260
            cell.scale = 0.65
            cell.scaleRange = 0.3
            cell.alphaSpeed = -1.35
            return cell
        }

        host.layer.addSublayer(emitter)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14 * scale) {
            emitter.birthRate = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.05 * scale) {
            emitter.removeFromSuperlayer()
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
