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

    /// A push that grows out of the tapped card, or slides when the card wasn't wholly in sight.
    func push(_ page: UIViewController, from lift: CardLift?) {
        self.lift = lift
        pushViewController(page, animated: true)
    }

    @discardableResult
    override func popViewController(animated: Bool) -> UIViewController? {
        MorphProbe.markTap("home-card-close")
        return super.popViewController(animated: animated)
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
        guard viewControllers.count > 1, presentedViewController == nil else { return false }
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
        let width = max(1, view.bounds.width)
        let tx = max(0, gr.translation(in: view).x)
        let vx = gr.velocity(in: view).x
        let progress = min(1, tx / width)

        switch gr.state {
        case .began:
            view.endEditing(true)
            let inter = UIPercentDrivenInteractiveTransition()
            inter.timingCurve = Motion.timing
            interactionController = inter
            popViewController(animated: true)
        case .changed:
            interactionController?.update(progress)
        case .ended, .cancelled:
            let shouldFinish = gr.state == .ended && (progress > Tokens.Drag.backFraction || vx > Tokens.Drag.backVelocity)
            if shouldFinish {
                interactionController?.completionSpeed = max(1, CGFloat(Motion.travel / max(0.01, Motion.fast)))
                interactionController?.finish()
            } else {
                interactionController?.completionSpeed = max(1, CGFloat(Motion.travel / max(0.01, Motion.fast)))
                interactionController?.cancel()
            }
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
        // A swiped page slides with the finger; the back button returns a running workout to its card.
        if operation == .pop, interactionController == nil, fromVC is WorkoutViewController,
           TrackStore.shared.state.active != nil, let tabs = toVC as? RootTabController {
            return CardTransitionAnimator(tabs: tabs, lift: nil)
        }
        return SlideTransitionAnimator(isPush: operation == .push && !slidesBack)
    }

    func navigationController(_ navigationController: UINavigationController, interactionControllerFor animationController: UIViewControllerAnimatedTransitioning) -> UIViewControllerInteractiveTransitioning? {
        interactionController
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

        let duration = transitionDuration(using: ctx)
        let animator = UIViewPropertyAnimator(duration: duration, timingParameters: Motion.timing)
        animator.addAnimations {
            if self.isPush {
                toVC.view.frame = finalFrame
                fromVC.view.frame = finalFrame.offsetBy(dx: -w * Tokens.Size.backDepth, dy: 0)
                shade.alpha = Tokens.Size.backShade
            } else {
                fromVC.view.frame = finalFrame.offsetBy(dx: w, dy: 0)
                toVC.view.frame = finalFrame
                shade.alpha = 0
            }
        }
        animator.addCompletion { _ in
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
        animator.startAnimation()
    }
}

/// Home's card opens like a window onto the workout page, and closes back into the card.
private final class CardTransitionAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let tabs: RootTabController
    private let lift: CardLift? // nil on the way back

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
              let page = lift == nil ? fromVC.view : toVC.view else {
            ctx.completeTransition(false)
            return
        }
        let container = ctx.containerView
        let full = ctx.finalFrame(for: toVC)
        toVC.view.frame = full
        // On screen before its first layout, which reads the safe area and scrolls to the current set.
        container.insertSubview(toVC.view, at: lift == nil ? 0 : container.subviews.count)
        toVC.view.layoutIfNeeded()

        let card = tabs.workoutCard
        guard let small = lift.map({ container.convert($0.frame, from: nil) }) ?? Morph.place(of: card, in: container) else {
            SlideTransitionAnimator(isPush: false).animateTransition(using: ctx)
            return
        }

        let shade = UIView(frame: full)
        shade.backgroundColor = Tokens.Color.scrim
        // Single GPU-clipped card shell: zero UIView.mask off-screen render pass.
        let shell = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        shell.clipsToBounds = true
        shell.layer.cornerCurve = .continuous
        container.addSubview(shade)
        container.addSubview(shell)
        shell.addSubview(page)

        func show(open: Bool) {
            let box = open ? full : small
            shell.frame = box
            shell.layer.cornerRadius = open ? 0 : Tokens.Radius.card
            page.frame = CGRect(x: full.minX - box.minX, y: full.minY - box.minY, width: full.width, height: full.height)
            shade.alpha = open ? Tokens.Size.backShade : 0
        }
        show(open: lift == nil)
        shell.layoutIfNeeded()
        if let words = lift?.words {
            shell.addSubview(words)
            page.alpha = 0
            card?.alpha = 0
            Motion.fade(Motion.fast / 2) { words.alpha = 0 }
        } else {
            Motion.fade(Motion.standard) { page.alpha = 0 }
        }

        let opening = lift != nil
        let endProbe = MorphProbe.begin(opening ? "home-card-open" : "home-card-close", in: container)
        Motion.animate(Motion.travel, lateFrom: opening ? 0.25 : 0.35) {
            show(open: opening)
        } late: {
            if opening { page.alpha = 1 } else { shell.alpha = 0 } // the real card is right under it
        } completion: {
            endProbe()
            if opening {
                container.addSubview(page)
                page.frame = full
            } else {
                page.removeFromSuperview()
            }
            page.alpha = 1
            card?.alpha = 1
            shade.removeFromSuperview()
            shell.removeFromSuperview()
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
            if offset < 0 {
                offset = 0
                Motion.animate(Motion.standard) {
                    header.transform = .identity
                    self.onMove?()
                }
            }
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
