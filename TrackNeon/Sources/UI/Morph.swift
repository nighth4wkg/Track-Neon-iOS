import UIKit

/// One thing turning into another, for the page and sheet animations to use.
/// With Reduce Motion on, or when either end can't be seen, they play their plain slide instead.
@MainActor
enum Morph {
    /// Where `view` sits in `space`, or nil when it isn't wholly in sight.
    static func place(of view: UIView?, in space: UIView) -> CGRect? {
        guard !Motion.isReduced, let view, let window = view.window else { return nil }
        let rect = view.convert(view.bounds, to: nil)
        guard window.bounds.contains(rect) else { return nil }
        for parent in sequence(first: view, next: \.superview).dropFirst() {
            if parent.isHidden || parent.alpha == 0 { return nil }
            let edge = parent.convert(parent.bounds, to: nil).insetBy(dx: -Tokens.Size.hairline, dy: -Tokens.Size.hairline)
            if parent.clipsToBounds, !edge.contains(rect) { return nil }
        }
        return space.convert(rect, from: nil)
    }

    /// Makes a view laid out at `rect` show at `place`.
    static func transform(from rect: CGRect, to place: CGRect) -> CGAffineTransform {
        CGAffineTransform(translationX: place.midX - rect.midX, y: place.midY - rect.midY)
            .scaledBy(x: place.width / max(1, rect.width), y: place.height / max(1, rect.height))
    }
}

/// A picture flying between a page and the sheet that shows it big, one copy on screen the whole way.
@MainActor
final class HeroFlight {
    private let sheet: TrackSheetController
    private let flyer: UIImageView
    private let home: CGAffineTransform

    init?(_ sheet: TrackSheetController, in container: UIView) {
        guard let hero = sheet.hero, let source = sheet.heroSource,
              source.layer.animation(forKey: Motion.popKey) == nil, // still popping in
              let place = Morph.place(of: source, in: container) else { return nil }
        self.sheet = sheet
        flyer = UIImageView(image: hero.image)
        flyer.frame = hero.convert(hero.bounds, to: container)
        home = Morph.transform(from: flyer.frame, to: place)
        container.addSubview(flyer)
        hero.alpha = 0
        source.alpha = 0
    }

    func goHome() { flyer.transform = home }
    func goToSheet() { flyer.transform = .identity }

    func land() {
        sheet.hero?.alpha = 1
        flyer.removeFromSuperview()
    }
}

/// Holds a closing sheet's card on screen until the next sheet takes it over and becomes it.
@MainActor
final class SheetHandoff {
    private static var waiting: SheetHandoff?

    /// Stands in for the closed sheet: the dimmed page with its card.
    private let cover = UIView()
    private let card = GradientSurfaceView(kind: .sheet, radius: Tokens.Radius.sheet)
    private let words: UIView

    init?(_ sheet: TrackSheetController) {
        guard !Motion.isReduced, let window = sheet.view.window,
              let words = sheet.surface.snapshotView(afterScreenUpdates: false) else { return nil }
        self.words = words
        cover.frame = window.bounds
        cover.backgroundColor = Tokens.Color.scrim
        card.frame = sheet.surface.convert(sheet.surface.bounds, to: window)
        card.layer.maskedCorners = sheet.surface.layer.maskedCorners
        card.addSubview(words)
        cover.addSubview(card)
        window.addSubview(cover)
        Self.waiting = self
    }

    static func take(into container: UIView) -> SheetHandoff? {
        guard let handoff = waiting else { return nil }
        waiting = nil
        container.addSubview(handoff.card)
        handoff.cover.removeFromSuperview()
        return handoff
    }

    func morph(into sheet: TrackSheetController, completion: @escaping () -> Void) {
        let surface = sheet.surface
        let end = surface.frame
        let start = card.frame
        let climb = start.minY - end.minY
        let incoming = surface.subviews.filter { $0.alpha > 0 } // the top fade shows only once the sheet scrolls
        incoming.forEach { $0.alpha = 0 }

        // Single-surface morph: animate the real sheet surface from the old card's exact frame
        // instead of cross-fading two stacked GradientSurfaceViews on top of each other.
        words.removeFromSuperview()
        words.frame = CGRect(origin: .zero, size: start.size)
        surface.addSubview(words)
        card.removeFromSuperview()

        surface.frame = start
        surface.alpha = 1
        let duration = Motion.paced(climb), swap = Motion.fast / 2
        Motion.fade(swap) { self.words.alpha = 0 }
        Motion.animate(duration, lateFrom: swap / duration) { // the new words wait for the old ones to go
            surface.frame = end
        } late: {
            incoming.forEach { $0.alpha = 1 }
        } completion: {
            self.words.removeFromSuperview()
            incoming.forEach { $0.alpha = 1 }
            completion()
        }
    }

    /// No sheet came: the card slides away as it would have.
    func leave() {
        Self.waiting = nil
        Motion.animate(Motion.fast) {
            self.card.transform = CGAffineTransform(translationX: 0, y: self.card.bounds.height + Tokens.Drag.offscreen)
            self.cover.backgroundColor = .clear
        } completion: {
            self.cover.removeFromSuperview()
        }
    }
}

/// Home's workout card as it looked when tapped, for the workout page to grow out of.
@MainActor
struct CardLift {
    let words: UIView
    let frame: CGRect // in the window

    init?(_ card: UIView?) {
        guard let card, let window = card.window, let frame = Morph.place(of: card, in: window),
              let words = card.snapshotView(afterScreenUpdates: false) else { return nil }
        self.words = words
        self.frame = frame
    }
}

/// Lightweight on-device frame profiler for morph animations.
/// Measures real tap-to-start stall, tap-to-first-frame latency, and missed vsyncs at the phone's native Hz.
@MainActor
final class MorphProbe {
    struct Sample {
        let name: String
        let hz: Int
        let tapToStartMs: Double
        let tapToFirstFrameMs: Double
        let frames: Int
        let missed: Int
        let worstMs: Double
        let totalMs: Double
    }

    private(set) static var samples: [Sample] = []
    private static var pendingTap: [String: CFTimeInterval] = [:]

    private let name: String
    private let hz: Int
    private let tapTime: CFTimeInterval
    private let startTime: CFTimeInterval
    private var link: CADisplayLink?
    private var firstFrameTime: CFTimeInterval?
    private var lastFrameTime: CFTimeInterval?
    private var frames = 0
    private var missed = 0
    private var worstMs: Double = 0
    private var finished = false

    static func markTap(_ name: String) {
        pendingTap[name] = CACurrentMediaTime()
    }

    static func begin(_ name: String, in view: UIView?) -> () -> Void {
        let now = CACurrentMediaTime()
        let tap = pendingTap.removeValue(forKey: name) ?? now
        let hz = view?.window?.screen.maximumFramesPerSecond ?? UIScreen.main.maximumFramesPerSecond
        let probe = MorphProbe(name: name, hz: max(60, hz), tapTime: tap, startTime: now)
        probe.start()
        return { [probe] in probe.finish() }
    }

    static func reset() {
        samples.removeAll()
        pendingTap.removeAll()
    }

    static func reportMarkdown() -> String {
        guard !samples.isEmpty else { return "No morphs recorded yet. Trigger each morph first, then tap Copy morph timings." }
        var lines = [
            "| Morph | Hz | Tap→Anim | Tap→Frame1 | Frames | Missed | Worst | Total |",
            "| --- | --- | --- | --- | --- | --- | --- | --- |",
        ]
        for s in samples {
            lines.append(String(
                format: "| %@ | %d | %.1f ms | %.1f ms | %d | %d | %.1f ms | %.0f ms |",
                s.name, s.hz, s.tapToStartMs, s.tapToFirstFrameMs, s.frames, s.missed, s.worstMs, s.totalMs
            ))
        }
        return lines.joined(separator: "\n")
    }

    private init(name: String, hz: Int, tapTime: CFTimeInterval, startTime: CFTimeInterval) {
        self.name = name
        self.hz = hz
        self.tapTime = tapTime
        self.startTime = startTime
    }

    private func start() {
        let dl = CADisplayLink(target: self, selector: #selector(tick(_:)))
        let rate = Float(hz)
        dl.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        dl.add(to: .main, forMode: .common)
        link = dl
    }

    @objc private func tick(_ dl: CADisplayLink) {
        let now = CACurrentMediaTime()
        if firstFrameTime == nil { firstFrameTime = now }
        if let prev = lastFrameTime {
            let dtMs = (now - prev) * 1000.0
            let budgetMs = 1000.0 / Double(hz)
            if dtMs > worstMs { worstMs = dtMs }
            if dtMs > budgetMs * 1.5 {
                missed += max(1, Int((dtMs / budgetMs).rounded()) - 1)
            }
        }
        lastFrameTime = now
        frames += 1
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        link?.invalidate()
        link = nil
        let end = CACurrentMediaTime()
        let first = firstFrameTime ?? end
        Self.samples.append(Sample(
            name: name,
            hz: hz,
            tapToStartMs: max(0, (startTime - tapTime) * 1000.0),
            tapToFirstFrameMs: max(0, (first - tapTime) * 1000.0),
            frames: frames,
            missed: missed,
            worstMs: worstMs,
            totalMs: max(0, (end - tapTime) * 1000.0)
        ))
        if Self.samples.count > 40 { Self.samples.removeFirst(Self.samples.count - 40) }
    }
}
