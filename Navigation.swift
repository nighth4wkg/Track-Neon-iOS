import UIKit

@MainActor
protocol SwipeBackGuard: AnyObject {
    func shouldAllowSwipeBack() -> Bool
}

/// Custom UINavigationController with 500ms full-width slide (cubic-bezier .32,.72,0,1)
/// and full-screen interactive pan-right swipe-back gesture.
final class TrackNavigationController: UINavigationController, UINavigationControllerDelegate, UIGestureRecognizerDelegate {
    private var interactionController: UIPercentDrivenInteractiveTransition?
    private lazy var fullPan = UIPanGestureRecognizer(target: self, action: #selector(handleBackPan(_:)))
    private let topFadeOverlay = TopFadeView()
    private var slidesBack = false
    private var lift: CardLift?
    private var cardSwipe: CardSwipe?

    /// A push that grows out of the tapped card, or slides when the card wasn't wholly in sight.
    func push(_ page: UIViewController, from lift: CardLift?) {
        self.lift = lift
        pushViewController(page, animated: true)
    }

    /// `setViewControllers` with the slide of a back button, for pages that are no longer in the stack.
    func slideBack(to pages: [UIViewController]) {
        slidesBack = pages.last !== topViewController // the same page makes no slide to turn around
        setViewControllers(pages, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        isNavigationBarHidden = true
        view.backgroundColor = Tokens.Color.bg
        delegate = self
        interactivePopGestureRecognizer?.isEnabled = false
        fullPan.delegate = self
        view.addGestureRecognizer(fullPan)

        topFadeOverlay.translatesAutoresizingMaskIntoConstraints = false
        topFadeOverlay.isUserInteractionEnabled = false
        view.addSubview(topFadeOverlay)
        NSLayoutConstraint.activate([
            topFadeOverlay.topAnchor.constraint(equalTo: view.topAnchor),
            topFadeOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topFadeOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topFadeOverlay.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Tokens.Space.s4),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        view.bringSubviewToFront(topFadeOverlay)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === fullPan else { return true }
        guard viewControllers.count > 1, presentedViewController == nil, cardSwipe == nil else { return false }
        let vel = fullPan.velocity(in: view)
        guard vel.x > 0 && abs(vel.x) > abs(vel.y) else { return false }
        // Don't hijack drags inside controls, text inputs, reorder grips, or armed swipe-to-delete rows
        let pt = fullPan.location(in: view)
        if let hit = view.hitTest(pt, with: nil) {
            if SwipeArmHandler.hasArmedAncestor(hit) { return false }
            var cur: UIView? = hit
            while let v = cur {
                if v is SegControl || v is NavPillView || v is UITextField || v is UITextView || v.tag == GestureTag.noSwipeBack {
                    return false
                }
                cur = v.superview
            }
        }
        if let guarded = topViewController as? SwipeBackGuard, !guarded.shouldAllowSwipeBack() {
            return false
        }
        return true
    }

    @objc private func handleBackPan(_ gr: UIPanGestureRecognizer) {
        dragBack(gr.state, x: gr.translation(in: view).x, speed: gr.velocity(in: view).x)
    }

    /// Home, when the open page is a running workout that can shrink back into Home's card.
    private var homeWithCard: RootTabController? {
        guard !Motion.isReduced, topViewController is WorkoutViewController, TrackStore.shared.state.active != nil,
              let tabs = viewControllers.dropLast().last as? RootTabController, tabs.workoutCard != nil else { return nil }
        return tabs
    }

    /// One step of a swipe back, `x` points from where the finger came down.
    func dragBack(_ state: UIGestureRecognizer.State, x: CGFloat, speed vx: CGFloat) {
        let width = max(1, view.bounds.width)
        let tx = max(0, x)
        let progress = min(1, tx / width)

        switch state {
        case .began:
            view.endEditing(true)
            if let tabs = homeWithCard {
                cardSwipe = CardSwipe(tabs: tabs) { [weak self] in self?.cardSwipe = nil }
                if popViewController(animated: true) == nil { cardSwipe = nil }
                return
            }
            let inter = UIPercentDrivenInteractiveTransition()
            inter.timingCurve = Motion.timing
            interactionController = inter
            popViewController(animated: true)
        case .changed:
            cardSwipe?.move(to: tx)
            interactionController?.update(progress)
        case .ended, .cancelled:
            let shouldFinish = state == .ended && (progress > Tokens.Drag.backFraction || vx > Tokens.Drag.backVelocity)
            cardSwipe?.letGo(closing: shouldFinish)
            interactionController?.completionSpeed = max(1, CGFloat(Motion.travel / max(0.01, Motion.fast)))
            if shouldFinish { interactionController?.finish() } else { interactionController?.cancel() }
            interactionController = nil
        default:
            break
        }
    }

    func navigationController(_ navigationController: UINavigationController, animationControllerFor operation: UINavigationController.Operation, from fromVC: UIViewController, to toVC: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        ToastManager.shared.onScreenChanged()
        defer {
            slidesBack = false
            lift = nil
        }
        if operation == .push, let lift, let tabs = fromVC as? RootTabController {
            return CardTransitionAnimator(tabs: tabs, lift: lift)
        }
        // A running workout returns to its card, by the back button or by a swipe.
        if operation == .pop, interactionController == nil, fromVC is WorkoutViewController,
           TrackStore.shared.state.active != nil, let tabs = toVC as? RootTabController {
            return CardTransitionAnimator(tabs: tabs, lift: nil)
        }
        return SlideTransitionAnimator(isPush: operation == .push && !slidesBack)
    }

    func navigationController(_ navigationController: UINavigationController, interactionControllerFor animationController: UIViewControllerAnimatedTransitioning) -> UIViewControllerInteractiveTransitioning? {
        animationController is CardTransitionAnimator ? cardSwipe : interactionController
    }
}

private final class SlideTransitionAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    let isPush: Bool
    init(isPush: Bool) { self.isPush = isPush }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        Motion.travel
    }

    func animateTransition(using ctx: UIViewControllerContextTransitioning) {
        guard let fromVC = ctx.viewController(forKey: .from),
              let toVC = ctx.viewController(forKey: .to) else {
            ctx.completeTransition(false)
            return
        }
        let container = ctx.containerView
        let finalFrame = ctx.finalFrame(for: toVC)
        let w = finalFrame.width

        let shade = UIView(frame: finalFrame)
        shade.backgroundColor = Tokens.Color.scrim
        shade.isUserInteractionEnabled = false

        let topView: UIView
        let underView: UIView

        if isPush {
            toVC.view.frame = finalFrame.offsetBy(dx: w, dy: 0)
            container.addSubview(shade)
            container.addSubview(toVC.view)
            shade.alpha = 0
            topView = toVC.view
            underView = fromVC.view
        } else {
            toVC.view.frame = finalFrame.offsetBy(dx: -w * Tokens.Size.backDepth, dy: 0)
            container.insertSubview(toVC.view, belowSubview: fromVC.view)
            container.insertSubview(shade, aboveSubview: toVC.view)
            shade.alpha = Tokens.Size.backShade
            topView = fromVC.view
            underView = toVC.view
        }

        // Subtle left edge shadow on top sliding view
        topView.layer.shadowColor = UIColor.black.cgColor
        topView.layer.shadowOpacity = Tokens.Shadow.edgeOpacity
        topView.layer.shadowRadius = Tokens.Shadow.edgeRadius
        topView.layer.shadowOffset = Tokens.Shadow.edgeOffset
        topView.layer.shadowPath = UIBezierPath(rect: topView.bounds).cgPath

        Motion.animate(transitionDuration(using: ctx)) {
            if self.isPush {
                toVC.view.frame = finalFrame
                fromVC.view.frame = finalFrame.offsetBy(dx: -w * Tokens.Size.backDepth, dy: 0)
                shade.alpha = Tokens.Size.backShade
            } else {
                fromVC.view.frame = finalFrame.offsetBy(dx: w, dy: 0)
                toVC.view.frame = finalFrame
                shade.alpha = 0
            }
        } completion: {
            shade.removeFromSuperview()
            topView.layer.shadowOpacity = 0
            topView.layer.shadowPath = nil
            underView.frame = finalFrame
            if ctx.transitionWasCancelled {
                fromVC.view.frame = finalFrame
                toVC.view.removeFromSuperview()
            }
            ctx.completeTransition(!ctx.transitionWasCancelled)
        }
    }
}

/// The one card a workout page and Home's card turn into each other in, and the shade behind it.
@MainActor
private struct CardStage {
    let page: UIView
    let sheet: UIView // what rides in the card: the page, or a picture of it on the way back
    let full: CGRect
    let small: CGRect? // nil when Home's card is out of sight: the page then slides
    let top: CGFloat // the strip behind the clock, which a card has no use for
    let words: UIView?
    let card: UIView? // hidden meanwhile, so there is only ever one
    let shade = UIView()
    // Single GPU-clipped card shell: zero UIView.mask off-screen render pass.
    let shell = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)

    init(page: UIView, full: CGRect, opening: Bool, lift: CardLift?, card: UIView?, in container: UIView) {
        // A moved page gets another safe area and lays its header out again, so on the way back a picture moves.
        let picture = opening ? nil : page.snapshotView(afterScreenUpdates: false)
        self.page = page
        self.full = full
        sheet = picture ?? page
        small = lift.map { container.convert($0.frame, from: nil) }
        top = container.safeAreaInsets.top
        words = lift?.words
        self.card = lift == nil ? nil : card
        self.card?.alpha = 0
        if picture != nil { page.alpha = 0 }
        shade.frame = full
        shade.backgroundColor = Tokens.Color.scrim
        shell.clipsToBounds = true
        shell.autoresizesSubviews = false // or the page grows with the card and hangs half a screen off
        shell.layer.cornerCurve = .continuous
        container.addSubview(shade)
        container.addSubview(shell)
        shell.addSubview(sheet)
        if let words { shell.addSubview(words) }
    }

    /// 0 is the full page, 1 is Home's card.
    func show(_ share: CGFloat) {
        func between(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * share }
        let box = small.map {
            CGRect(x: between(full.minX, $0.minX), y: between(full.minY, $0.minY),
                   width: between(full.width, $0.width), height: between(full.height, $0.height))
        } ?? full.offsetBy(dx: full.width * share, dy: 0)
        let size = box.width / max(1, full.width)
        let cut = small == nil ? 0 : top * share
        shell.frame = box
        shell.layer.cornerRadius = small == nil ? 0 : Tokens.Radius.card * min(1, share / Tokens.Drag.backFraction)
        sheet.transform = CGAffineTransform(scaleX: size, y: size)
        sheet.center = CGPoint(x: box.width / 2, y: (full.height / 2 - cut) * size)
        shade.alpha = Tokens.Size.backShade * (1 - share)
    }

    /// The page is gone before the card's words come, so they never overlap.
    func mix(_ share: CGFloat) {
        guard let words else { return }
        func passed(_ part: ClosedRange<CGFloat>) -> CGFloat {
            min(1, max(0, (share - part.lowerBound) / (part.upperBound - part.lowerBound)))
        }
        sheet.alpha = 1 - passed(Tokens.Drag.pageLeaves)
        words.alpha = passed(Tokens.Drag.cardComes)
    }

    func close(completion: @escaping () -> Void) {
        // The size does most of its way at the start, so the words must not wait: the card would be blank.
        let gone = Motion.fast / 2 * sheet.alpha
        Motion.fade(gone) { sheet.alpha = 0 }
        Motion.fade(Motion.fast / 2, after: gone) { words?.alpha = 1 }
        Motion.animate(Motion.travel) {
            show(1)
        } completion: {
            remove()
            completion()
        }
    }

    func putBack(in container: UIView) {
        page.transform = .identity
        page.frame = full
        container.addSubview(page)
        remove()
    }

    func remove() {
        if page.superview === shell { page.removeFromSuperview() }
        page.alpha = 1
        card?.alpha = 1
        shade.removeFromSuperview()
        shell.removeFromSuperview()
    }
}

/// A swipe back from a running workout: the finger turns the page into Home's card, and back again.
private final class CardSwipe: NSObject, UIViewControllerInteractiveTransitioning {
    private let tabs: RootTabController
    private let onEnd: () -> Void
    private var ctx: UIViewControllerContextTransitioning?
    private var stage: CardStage?
    private var x: CGFloat = 0
    private var closing: Bool? // nil while the finger is down

    init(tabs: RootTabController, onEnd: @escaping () -> Void) {
        self.tabs = tabs
        self.onEnd = onEnd
    }

    func startInteractiveTransition(_ ctx: UIViewControllerContextTransitioning) {
        guard let page = ctx.viewController(forKey: .from)?.view, let home = ctx.viewController(forKey: .to) else {
            ctx.completeTransition(false)
            onEnd()
            return
        }
        let full = ctx.finalFrame(for: home)
        home.view.frame = full
        ctx.containerView.insertSubview(home.view, at: 0)
        home.view.layoutIfNeeded()
        let card = tabs.workoutCard
        let stage = CardStage(page: page, full: full, opening: false, lift: CardLift(card), card: card, in: ctx.containerView)
        self.ctx = ctx
        self.stage = stage
        move(to: x) // also when a quick flick is already over: without a place the card grows out of the corner
        settle()
    }

    func move(to x: CGFloat) {
        self.x = x
        guard let stage else { return }
        let share = min(1, x / max(1, stage.full.width))
        stage.show(share)
        stage.mix(share)
        ctx?.updateInteractiveTransition(share)
    }

    func letGo(closing: Bool) {
        self.closing = closing
        settle()
    }

    private func settle() {
        guard let ctx, let stage, let closing else { return }
        guard closing else {
            ctx.cancelInteractiveTransition()
            Motion.animate(Motion.fast) {
                stage.show(0)
                stage.mix(0)
            } completion: {
                stage.putBack(in: ctx.containerView)
                self.tabs.view.removeFromSuperview()
                self.end(false)
            }
            return
        }
        ctx.finishInteractiveTransition()
        if stage.small != nil {
            stage.close { self.end(true) }
        } else {
            Motion.animate(Motion.fast) {
                stage.show(1)
            } completion: {
                stage.remove()
                self.end(true)
            }
        }
    }

    private func end(_ done: Bool) {
        ctx?.completeTransition(done)
        ctx = nil
        stage = nil
        onEnd()
    }
}

/// Home's card opens like a window onto the workout page, and closes back into the card.
private final class CardTransitionAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let tabs: RootTabController
    private let lift: CardLift? // nil on the way back
    private var opening: Bool { lift != nil }

    init(tabs: RootTabController, lift: CardLift?) {
        self.tabs = tabs
        self.lift = lift
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        Motion.travel
    }

    func animateTransition(using ctx: UIViewControllerContextTransitioning) {
        guard let fromVC = ctx.viewController(forKey: .from),
              let toVC = ctx.viewController(forKey: .to),
              let page = opening ? toVC.view : fromVC.view else {
            ctx.completeTransition(false)
            return
        }
        let container = ctx.containerView
        let full = ctx.finalFrame(for: toVC)
        toVC.view.frame = full
        // On screen before its first layout, which reads the safe area and scrolls to the current set.
        container.insertSubview(toVC.view, at: opening ? container.subviews.count : 0)
        OpenClock.mark("layout starts")
        toVC.view.layoutIfNeeded()
        OpenClock.mark("layout done")

        let card = tabs.workoutCard
        guard let lift = lift ?? CardLift(card) else {
            SlideTransitionAnimator(isPush: false).animateTransition(using: ctx)
            return
        }

        let stage = CardStage(page: page, full: full, opening: opening, lift: lift, card: card, in: container)
        stage.show(opening ? 1 : 0)
        stage.mix(opening ? 1 : 0)
        guard opening else {
            stage.close { ctx.completeTransition(!ctx.transitionWasCancelled) }
            return
        }
        // No layout between here and the end place: the page keeps the safe area it was just laid out with.
        Motion.fade(Motion.fast / 4) { stage.words?.alpha = 0 }
        Motion.fade(Motion.fast / 2, after: Motion.fast / 4) { page.alpha = 1 }
        Motion.animate(Motion.travel) {
            stage.show(0)
        } completion: {
            stage.putBack(in: container)
            ctx.completeTransition(!ctx.transitionWasCancelled)
        }
    }
}

/// Reusable detail screen header: circular back button, title + optional subtitle, trailing views.
final class TitleBarView: UIView {
    let backButton = ControlButton(icon: Tokens.symbol("chevron.left", size: Tokens.IconSize.medium, weight: .semibold))
    let titleLabel = UILabel()
    let subtitleLabel = UILabel()
    private let trailingStack = UIStackView()

    init(title: String, subtitle: String? = nil, backLabel: String = "Back") {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backButton.accessibilityLabel = backLabel

        let bgFade = TopFadeView()
        bgFade.translatesAutoresizingMaskIntoConstraints = false
        bgFade.isUserInteractionEnabled = false
        addSubview(bgFade)
        NSLayoutConstraint.activate([
            bgFade.topAnchor.constraint(equalTo: topAnchor),
            bgFade.bottomAnchor.constraint(equalTo: bottomAnchor),
            bgFade.leadingAnchor.constraint(equalTo: leadingAnchor),
            bgFade.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        let titles = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        titles.axis = .vertical
        titles.spacing = Tokens.Space.tight
        titles.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titles.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        titleLabel.text = title
        titleLabel.font = Tokens.Font.t20
        titleLabel.textColor = Tokens.Color.text
        titleLabel.numberOfLines = 0

        subtitleLabel.text = subtitle
        subtitleLabel.font = Tokens.Font.t14
        subtitleLabel.textColor = Tokens.Color.muted
        subtitleLabel.numberOfLines = 0
        subtitleLabel.isHidden = subtitle == nil

        trailingStack.axis = .horizontal
        trailingStack.alignment = .center
        trailingStack.spacing = Tokens.Space.s2
        trailingStack.setContentHuggingPriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [backButton, titles, trailingStack])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s3
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: Tokens.Space.s4),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.Space.s4),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Tokens.Space.s4),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Tokens.Space.s4),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.control),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func addTrailing(_ view: UIView) {
        trailingStack.addArrangedSubview(view)
    }

    func setTitle(_ title: String, subtitle: String? = nil) {
        titleLabel.text = title
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = subtitle == nil
    }
}

/// Slides a pinned header away on scroll down and back on scroll up, settling smoothly when scroll stops.
@MainActor
final class PinHeaderBehavior {
    weak var headerView: UIView?
    private var lastY: CGFloat = 0
    private var offset: CGFloat = 0
    private var wentUp = false
    private var hasSetInitialInset = false
    var onMove: (() -> Void)?

    init(header: UIView) {
        self.headerView = header
    }

    /// Keeps `scrollView.contentInset.top` synced to the pinned header height without shifting scroll position.
    func syncTopInset(for scrollView: UIScrollView) {
        guard let header = headerView else { return }
        let topInset = header.bounds.height
        let oldTop = scrollView.contentInset.top
        let delta = topInset - oldTop
        if abs(delta) > 0.5 {
            let wasAtTop = !hasSetInitialInset || scrollView.contentOffset.y <= -oldTop + 1
            scrollView.contentInset.top = topInset
            hasSetInitialInset = true
            scrollView.contentOffset.y = wasAtTop ? -topInset : max(-topInset, scrollView.contentOffset.y - delta)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard let header = headerView else { return }
        let h = header.bounds.height
        guard h > 0 else { return }
        let maxScroll = max(0, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        let y = min(max(scrollView.contentOffset.y + scrollView.adjustedContentInset.top, 0), maxScroll)
        guard scrollView.isDragging || scrollView.isDecelerating else {
            lastY = y
            if y <= 0 && offset < 0 { show(animated: true) }
            onMove?()
            return
        }
        let dy = y - lastY
        if abs(dy) > 0.5 { wentUp = dy < 0 }
        offset = min(0, max(offset - dy, -h))
        if y <= 0 { offset = 0 }
        header.transform = CGAffineTransform(translationX: 0, y: offset)
        lastY = y
        onMove?()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settle(scrollView) }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        settle(scrollView)
    }

    func show(animated: Bool = true) {
        offset = 0
        let apply = { self.headerView?.transform = .identity; self.onMove?() }
        if animated { Motion.animate(Motion.standard, animations: apply) } else { apply() }
    }

    private func settle(_ scrollView: UIScrollView) {
        guard let header = headerView else { return }
        let h = header.bounds.height
        let y = max(0, scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
        // Never park the header partially hidden over the status bar when y < h.
        if y < h {
            if offset < 0 { show() }
            return
        }
        let away = -h
        if offset >= 0 || offset <= away { return }
        let target: CGFloat = wentUp ? 0 : away
        offset = target
        Motion.animate(Motion.standard) {
            header.transform = CGAffineTransform(translationX: 0, y: target)
            self.onMove?()
        }
    }
}
