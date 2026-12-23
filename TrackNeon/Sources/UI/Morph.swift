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
