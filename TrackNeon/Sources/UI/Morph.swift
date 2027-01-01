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
class HeroFlight {
    let flyer: UIView
    /// Its places on the page and in the sheet.
    let home: CGRect
    let end: CGRect
    private let sheet: TrackSheetController

    init?(_ sheet: TrackSheetController, in container: UIView, flyer: UIView? = nil) {
        guard let hero = sheet.hero, let source = sheet.heroSource,
              source.layer.animation(forKey: Motion.popKey) == nil, // still popping in
              let place = Morph.place(of: source, in: container) else { return nil }
        self.sheet = sheet
        self.flyer = flyer ?? UIImageView(image: hero.image)
        home = place
        end = hero.convert(hero.bounds, to: container)
        self.flyer.frame = end
        container.addSubview(self.flyer)
        hero.alpha = 0
        source.alpha = 0
    }

    func goHome() { flyer.transform = Morph.transform(from: end, to: home) }
    func goToSheet() { flyer.transform = .identity }
    /// For a flyer whose two ends don't look the same. Called as it sets off.
    func changeWords(over duration: TimeInterval) {}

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
        cover.backgroundColor = .clear // at once, as when any sheet closes
        Motion.animate(Motion.fast) {
            self.card.transform = CGAffineTransform(translationX: 0, y: self.card.bounds.height + Tokens.Drag.offscreen)
        } completion: {
            self.cover.removeFromSuperview()
        }
    }
}

/// What Home's workout card and the workout page both show, so it can travel from one to the other.
enum MorphTag {
    static let name = 7101
    static let button = 7102
}

extension UIView {
    /// Drawn from the layers, so it also works before the view has been on screen.
    func picture() -> UIImageView {
        UIImageView(image: UIGraphicsImageRenderer(bounds: bounds).image { self.layer.render(in: $0.cgContext) })
    }
}

/// Home's workout card as it looked when tapped, for the workout page to grow out of.
@MainActor
struct CardLift {
    /// The name or the green button, lifted off the card.
    struct Part {
        let tag: Int
        let picture: UIView
        let label: UIView? // a button's own words
        let text: String?
        let frame: CGRect // in the card
    }

    let words: UIView
    let parts: [Part]
    let frame: CGRect // in the window

    init?(_ card: UIView?) {
        guard let card, let window = card.window, let frame = Morph.place(of: card, in: window) else { return nil }
        let views = [MorphTag.name, MorphTag.button].compactMap { card.viewWithTag($0) }.filter { !$0.isHidden }
        parts = views.map {
            Part(tag: $0.tag, picture: $0.picture(), label: ($0 as? PillButton)?.stack.picture(),
                 text: ($0 as? UILabel)?.text, frame: $0.convert($0.bounds, to: card))
        }
        let alphas = views.map(\.alpha)
        views.forEach { $0.alpha = 0 }
        // Only what is on the card: its own background would show as a second card inside the growing one.
        words = UIImageView(image: UIGraphicsImageRenderer(bounds: card.bounds).image { draw in
            for part in card.subviews where !part.isHidden {
                draw.cgContext.saveGState()
                draw.cgContext.translateBy(x: part.frame.minX, y: part.frame.minY)
                part.layer.render(in: draw.cgContext)
                draw.cgContext.restoreGState()
            }
        })
        for (view, alpha) in zip(views, alphas) { view.alpha = alpha }
        self.frame = frame
    }
}
