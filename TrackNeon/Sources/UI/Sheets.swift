import UIKit

/// Custom opaque bottom sheet: 28pt continuous top corners, grab handle, X close circle,
/// drag down to dismiss, tap dim to dismiss, 500ms slide on cubic-bezier(.32,.72,0,1).
class TrackSheetController: UIViewController, UIViewControllerTransitioningDelegate, UIGestureRecognizerDelegate, UIScrollViewDelegate {
    /// Strictly weaker than UILabel vertical compression resistance (.defaultHigh = 750)
    /// so sheets scroll instead of squashing labels when capped by the keyboard.
    private static let contentFitPriority = UILayoutPriority(UILayoutPriority.defaultHigh.rawValue - 1)

    let sheetTitle: String
    let sheetSubtitle: String?
    let isBare: Bool
    let isTall: Bool

    let surface = GradientSurfaceView(kind: .sheet, radius: Tokens.Radius.sheet)
    let grabZone = UIView()
    let handleBar = UIView()
    let titleLabel = UILabel()
    let subtitleLabel = UILabel()
    let closeButton = CloseButton()
    let pinnedContainer = UIStackView()
    let scrollView = UIScrollView()
    let topFade = TopFadeView(color: Tokens.Color.sheetTop)
    let bodyStack = UIStackView()
    let footContainer = UIStackView()

    private var surfaceLeadingConstraint: NSLayoutConstraint!
    private var surfaceTrailingConstraint: NSLayoutConstraint!
    private var surfaceBottomConstraint: NSLayoutConstraint!
    private var maxHeightConstraint: NSLayoutConstraint!
    private var footBottomConstraint: NSLayoutConstraint!
    private var dismissDurationOverride: TimeInterval?
    weak var activeField: UIView?
    var onDismissed: (() -> Void)?
    private var contentsAnimator: UIViewPropertyAnimator?
    private var contentsFadeAnimator: UIViewPropertyAnimator?
    private var contentsToken = 0
    private var leavingViews: [UIView] = []
    private var isChangingContents = false
    /// It lives on unseen under the sheet it turned into, and closes together with it.
    private var hasTurned = false

    /// What this sheet opened over, past any sheet that turned into it.
    private var page: UIViewController? {
        var below = presentingViewController
        while let sheet = below as? TrackSheetController, sheet.hasTurned { below = sheet.presentingViewController }
        return below
    }

    /// The sheet's big picture and the small one on the page it was opened from: set both and one flies into the other.
    var hero: UIImageView?
    weak var heroSource: UIView?

    func makeHeroFlight(in container: UIView, opening: Bool) -> HeroFlight? { HeroFlight(self, in: container) }

    private var bodyFitsWithoutScrolling: Bool {
        bodyStack.bounds.height <= scrollView.bounds.height - scrollView.adjustedContentInset.bottom + 0.5
    }

    init(title: String, subtitle: String? = nil, bare: Bool = false, tall: Bool = false) {
        self.sheetTitle = title
        self.sheetSubtitle = subtitle
        self.isBare = bare
        self.isTall = tall
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .custom
        transitioningDelegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        // Only top corners rounded to 28pt continuous
        surface.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        surface.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(surface)

        // Grab zone (handle + title row)
        grabZone.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(grabZone)

        handleBar.backgroundColor = Tokens.Color.handle
        handleBar.layer.cornerRadius = Tokens.Size.handleHeight / 2
        handleBar.layer.cornerCurve = .circular
        handleBar.translatesAutoresizingMaskIntoConstraints = false
        grabZone.addSubview(handleBar)

        titleLabel.text = sheetTitle
        titleLabel.font = Tokens.Font.t20
        titleLabel.textColor = Tokens.Color.text
        titleLabel.numberOfLines = 0

        subtitleLabel.text = sheetSubtitle
        subtitleLabel.font = Tokens.Font.t14
        subtitleLabel.textColor = Tokens.Color.muted
        subtitleLabel.numberOfLines = 0
        subtitleLabel.isHidden = sheetSubtitle == nil

        let titles = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        titles.axis = .vertical
        titles.spacing = Tokens.Space.tight

        closeButton.isHidden = isBare
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        let headRow = UIStackView(arrangedSubviews: [titles, closeButton])
        headRow.axis = .horizontal
        headRow.alignment = .center
        headRow.spacing = Tokens.Space.s3
        headRow.translatesAutoresizingMaskIntoConstraints = false
        grabZone.addSubview(headRow)

        pinnedContainer.axis = .vertical
        pinnedContainer.spacing = Tokens.Space.s3
        pinnedContainer.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(pinnedContainer)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.keyboardDismissMode = .interactive
        scrollView.delegate = self
        surface.addSubview(scrollView)

        topFade.alpha = 0
        topFade.isUserInteractionEnabled = false
        topFade.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(topFade)

        bodyStack.axis = .vertical
        bodyStack.spacing = 0
        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(bodyStack)

        footContainer.axis = .vertical
        footContainer.spacing = Tokens.Space.s3
        footContainer.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(footContainer)

        surfaceLeadingConstraint = surface.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        surfaceTrailingConstraint = surface.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        surfaceBottomConstraint = surface.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        maxHeightConstraint = surface.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: Tokens.Space.s2)

        let scrollHeightConstraint = scrollView.heightAnchor.constraint(equalTo: bodyStack.heightAnchor)
        scrollHeightConstraint.priority = isTall ? .defaultLow : Self.contentFitPriority
        let tallTopConstraint = surface.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Tokens.Space.s2)
        tallTopConstraint.isActive = isTall

        // A tall sheet's list runs to the screen's bottom edge and scrolls clear of the home bar.
        footBottomConstraint = footContainer.bottomAnchor.constraint(equalTo: isTall ? surface.bottomAnchor : surface.safeAreaLayoutGuide.bottomAnchor)
        footBottomConstraint.priority = UILayoutPriority(UILayoutPriority.required.rawValue - 1)
        if isTall {
            scrollView.contentInsetAdjustmentBehavior = .always
        } else {
            // Keeps a gap where there is no home bar: older phones, and a sheet lifted over the keyboard.
            footContainer.bottomAnchor.constraint(lessThanOrEqualTo: surface.bottomAnchor, constant: -Tokens.Space.s4).isActive = true
        }

        let constraints: [NSLayoutConstraint] = [
            surfaceLeadingConstraint,
            surfaceTrailingConstraint,
            surfaceBottomConstraint,
            maxHeightConstraint,

            grabZone.topAnchor.constraint(equalTo: surface.topAnchor),
            grabZone.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            grabZone.trailingAnchor.constraint(equalTo: surface.trailingAnchor),

            handleBar.topAnchor.constraint(equalTo: grabZone.topAnchor, constant: Tokens.Size.handleTop),
            handleBar.centerXAnchor.constraint(equalTo: grabZone.centerXAnchor),
            handleBar.widthAnchor.constraint(equalToConstant: Tokens.Size.handleWidth),
            handleBar.heightAnchor.constraint(equalToConstant: Tokens.Size.handleHeight),

            headRow.topAnchor.constraint(equalTo: handleBar.bottomAnchor, constant: Tokens.Space.s3),
            headRow.leadingAnchor.constraint(equalTo: grabZone.leadingAnchor, constant: Tokens.Space.s4),
            headRow.trailingAnchor.constraint(equalTo: grabZone.trailingAnchor, constant: -Tokens.Space.s4),
            headRow.bottomAnchor.constraint(equalTo: grabZone.bottomAnchor),
            headRow.heightAnchor.constraint(greaterThanOrEqualToConstant: isBare ? 28 : Tokens.Size.control),

            pinnedContainer.topAnchor.constraint(equalTo: grabZone.bottomAnchor),
            pinnedContainer.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: Tokens.Space.s4),
            pinnedContainer.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -Tokens.Space.s4),

            scrollView.topAnchor.constraint(equalTo: pinnedContainer.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            scrollHeightConstraint,

            topFade.topAnchor.constraint(equalTo: scrollView.topAnchor),
            topFade.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            topFade.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            topFade.heightAnchor.constraint(equalToConstant: Tokens.Space.s4),

            bodyStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            bodyStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -Tokens.Space.s4),
            bodyStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            bodyStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),

            footContainer.topAnchor.constraint(equalTo: scrollView.bottomAnchor),
            footContainer.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: Tokens.Space.s4),
            footContainer.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -Tokens.Space.s4),
            footBottomConstraint,
        ]
        NSLayoutConstraint.activate(constraints)

        // Tap anywhere outside the sheet surface (the dimmed area above it) to dismiss
        let bgTap = UITapGestureRecognizer(target: self, action: #selector(closeTapped))
        bgTap.cancelsTouchesInView = false
        bgTap.delegate = self
        view.addGestureRecognizer(bgTap)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleDrag(_:)))
        pan.delegate = self
        grabZone.addGestureRecognizer(pan)

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(fieldDidBeginEditing(_:)), name: UITextField.textDidBeginEditingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(fieldDidBeginEditing(_:)), name: UITextView.textDidBeginEditingNotification, object: nil)
    }

    /// Fades content out under the header once it scrolls, so nothing at rest is dimmed.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === self.scrollView else { return } // a sheet's text view reports here too
        topFade.alpha = min(1, max(0, scrollView.contentOffset.y / Tokens.Space.s4))
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer is UITapGestureRecognizer {
            // Only dismiss when tapping the dimmed space outside the sheet surface
            return !surface.bounds.contains(touch.location(in: surface))
        }
        return true
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        // Without buttons the space over the home bar is gap enough.
        footBottomConstraint.constant = footContainer.arrangedSubviews.contains { !$0.isHidden } ? -Tokens.Space.s4 : 0
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        surface.layoutIfNeeded()
        if !scrollView.isTracking && !scrollView.isDragging && !scrollView.isDecelerating
            && bodyFitsWithoutScrolling && scrollView.contentOffset.y != 0 {
            scrollView.setContentOffset(.zero, animated: false)
        }
        if !isBeingDismissed && !hasTurned && presentingViewController != nil && surface.bounds.height > 0 {
            ToastManager.shared.updateSheetTop(surface.frame.minY, animated: true)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed {
            let parentTop = (page as? TrackSheetController)?.surface.frame.minY
            ToastManager.shared.updateSheetTop(parentTop, animated: true)
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed {
            let parentTop = (page as? TrackSheetController)?.surface.frame.minY
            ToastManager.shared.updateSheetTop(parentTop, animated: true)
            heroSource?.alpha = 1
            onDismissed?()
        }
    }

    /// Everything a flying picture would cross on its way.
    fileprivate var wordsAroundHero: [UIView] {
        let body = bodyStack.arrangedSubviews.filter { hero?.isDescendant(of: $0) != true }
        return [titleLabel, subtitleLabel, closeButton] + pinnedContainer.arrangedSubviews + footContainer.arrangedSubviews + body
    }

    /// A sheet holding typed edits says so; X, dim tap and drag down then ask before closing.
    var hasUnsavedChanges: Bool { false }

    func requestClose() {
        guard hasUnsavedChanges else { dismiss(animated: true); return }
        view.endEditing(true)
        presentAsk(from: self, title: "Discard changes?", message: "Your edits won’t be saved.", action: "Discard changes", danger: true) { [weak self] yes in
            if yes { self?.dismiss(animated: true) }
        }
    }

    /// Changes what the sheet holds: the card glides to its new height while the old words make way for the new ones,
    /// timed like one sheet turning into the next. Not `fading`: the words stay put and only the height glides.
    func changeContents(fading: Bool = true, _ changes: () -> Void) {
        guard !Motion.isReduced, view.window != nil, !isBeingPresented, !isBeingDismissed, surface.transform.isIdentity else {
            changes()
            return
        }
        let parts: [UIView] = [surface, scrollView, footContainer]
        let starts = parts.map { ($0.layer.presentation() ?? $0.layer).frame }
        let startGrab = (grabZone.layer.presentation() ?? grabZone.layer).frame
        let startPinned = (pinnedContainer.layer.presentation() ?? pinnedContainer.layer).frame

        func snapPart(_ part: UIView) -> UIView? {
            guard fading, let shown = part.superview, !part.isHidden, part.bounds.width > 0, part.bounds.height > 0 else { return nil }
            let alpha = CGFloat((part.layer.presentation() ?? part.layer).opacity)
            guard alpha > 0.05, let snap = part.snapshotView(afterScreenUpdates: false) else { return nil }
            snap.frame = (part.layer.presentation() ?? part.layer).frame
            snap.frame.origin = shown.convert(snap.frame.origin, to: surface)
            snap.alpha = alpha
            snap.isUserInteractionEnabled = false
            return snap
        }

        let oldTitle = titleLabel.text
        let oldSubtitle = subtitleLabel.text
        let oldSubtitleHidden = subtitleLabel.isHidden
        let oldTitleSnap = snapPart(titleLabel)
        let oldSubSnap = snapPart(subtitleLabel)
        let oldBodySnap = snapPart(scrollView)
        let oldFootSnap = snapPart(footContainer)

        // On a quick second tap before new words faded in, keep fading the still-visible leaving views.
        let carryLeaving: [UIView] = (oldBodySnap == nil && fading) ? leavingViews.compactMap { v in
            let alpha = CGFloat((v.layer.presentation() ?? v.layer).opacity)
            guard alpha > 0.05 else { v.removeFromSuperview(); return nil }
            v.frame = (v.layer.presentation() ?? v.layer).frame
            v.layer.removeAllAnimations()
            v.alpha = alpha
            return v
        } : []
        if carryLeaving.isEmpty { leavingViews.forEach { $0.removeFromSuperview() } }

        contentsToken += 1
        let token = contentsToken
        contentsAnimator?.stopAnimation(true)
        contentsAnimator = nil
        contentsFadeAnimator?.stopAnimation(true)
        contentsFadeAnimator = nil
        parts.forEach { $0.layer.removeAllAnimations() }
        grabZone.layer.removeAllAnimations()
        pinnedContainer.layer.removeAllAnimations()
        [titleLabel, subtitleLabel, scrollView, footContainer].forEach { $0.alpha = 1 }

        isChangingContents = true
        changes()
        isChangingContents = false
        if fading {
            scrollView.setContentOffset(.zero, animated: false)
            topFade.alpha = 0
        }
        [view, surface].forEach { $0.setNeedsLayout() }
        view.layoutIfNeeded()

        let ends = parts.map(\.frame)
        let endGrab = grabZone.frame
        let endPinned = pinnedContainer.frame
        let widthChanged = abs(starts[0].width - ends[0].width) > 0.5
        let climb = max(abs(starts[0].minY - ends[0].minY), abs(starts[0].maxY - ends[0].maxY), abs(starts[0].width - ends[0].width))
        let titleChanged = titleLabel.text != oldTitle
        let subChanged = subtitleLabel.text != oldSubtitle || subtitleLabel.isHidden != oldSubtitleHidden

        var incoming: [UIView] = []
        if fading {
            incoming.append(contentsOf: [scrollView, footContainer])
            if titleChanged { incoming.append(titleLabel) }
            if subChanged && !subtitleLabel.isHidden { incoming.append(subtitleLabel) }
        }

        // Clip outgoing body to the gliding scrollView frame so shrinking rows never collide with footer buttons.
        var bodyClip: UIView?
        if let oldBodySnap {
            let clip = UIView(frame: starts[1])
            clip.clipsToBounds = true
            clip.isUserInteractionEnabled = false
            oldBodySnap.frame = CGRect(origin: .zero, size: starts[1].size)
            clip.addSubview(oldBodySnap)
            bodyClip = clip
        }

        let freshLeaving = [bodyClip, oldFootSnap, titleChanged ? oldTitleSnap : nil, subChanged ? oldSubSnap : nil].compactMap { $0 }
        freshLeaving.forEach { surface.addSubview($0) }
        leavingViews = carryLeaving + freshLeaving
        let leaving = leavingViews
        incoming.forEach { $0.alpha = 0 }

        zip(parts, starts).forEach { $0.frame = $1 }
        if widthChanged {
            grabZone.frame = startGrab
            pinnedContainer.frame = startPinned
            grabZone.layoutIfNeeded()
            pinnedContainer.layoutIfNeeded()
        }

        let duration = Motion.paced(climb)
        let swap = Motion.fast / 2
        if !leaving.isEmpty {
            contentsFadeAnimator = Motion.fade(swap) { leaving.forEach { $0.alpha = 0 } }
        }
        contentsAnimator = Motion.animate(duration, lateFrom: min(0.5, swap / duration)) {
            zip(parts, ends).forEach { $0.frame = $1 }
            bodyClip?.frame = ends[1]
            oldFootSnap?.frame.origin.y += ends[0].height - starts[0].height
            if widthChanged {
                self.grabZone.frame = endGrab
                self.pinnedContainer.frame = endPinned
                self.grabZone.layoutIfNeeded()
                self.pinnedContainer.layoutIfNeeded()
            }
        } late: {
            incoming.forEach { $0.alpha = 1 }
        } completion: { [weak self] in
            guard let self, self.contentsToken == token else { return }
            leaving.forEach { $0.removeFromSuperview() }
            self.leavingViews.removeAll()
            self.contentsAnimator = nil
            self.contentsFadeAnimator = nil
            incoming.forEach { $0.alpha = 1 }
        }
    }

    /// Becomes the sheet that `openNext` presents from `topMostPresenter`: the card stays and changes into it.
    func turnInto(_ openNext: @escaping () -> Void) {
        guard let handoff = SheetHandoff(self) else { dismissQuickly(completion: openNext); return }
        // UIKit holds on to a closed sheet for a moment, so this one stays below instead of making the next one wait.
        hasTurned = true
        NotificationCenter.default.removeObserver(self)
        presentationController?.containerView?.isHidden = true
        onDismissed?()
        onDismissed = nil
        openNext()
        if presentedViewController == nil {
            handoff.leave()
            dismiss(animated: false)
        }
    }

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        // Closing the page's whole stack takes the sheets that turned into this one along.
        if hasTurned || (presentedViewController == nil && page !== presentingViewController) {
            page?.dismiss(animated: flag, completion: completion)
        } else {
            super.dismiss(animated: flag, completion: completion)
        }
    }

    /// Snappy dismiss for a menu row that acts on the page (avoids a 500ms wait).
    func dismissQuickly(completion: (() -> Void)? = nil) {
        dismissDurationOverride = Motion.isReduced ? 0 : Motion.fast
        dismiss(animated: true, completion: completion)
    }

    @objc private func closeTapped() {
        requestClose()
    }

    @objc private func handleDrag(_ gr: UIPanGestureRecognizer) {
        let dy = max(0, gr.translation(in: view).y)
        let vy = gr.velocity(in: view).y
        switch gr.state {
        case .changed:
            surface.transform = CGAffineTransform(translationX: 0, y: dy)
            ToastManager.shared.updateSheetTop(surface.frame.minY, animated: false)
        case .ended, .cancelled:
            let pastLine = gr.state == .ended && (dy > surface.bounds.height * Tokens.Drag.dismissFraction || vy > Tokens.Drag.dismissVelocity)
            if pastLine && !hasUnsavedChanges {
                let remaining = max(1, surface.bounds.height + Tokens.Drag.offscreen - dy)
                let speed = max(vy, Tokens.Drag.dismissMinSpeed)
                dismissDurationOverride = Motion.isReduced ? 0 : min(Motion.travel, max(Tokens.Drag.dismissMinDuration, TimeInterval(remaining / speed)))
                dismiss(animated: true)
            } else {
                Motion.animate(Motion.fast) {
                    self.surface.transform = .identity
                } completion: {
                    ToastManager.shared.updateSheetTop(self.surface.frame.minY, animated: true)
                }
                if pastLine { requestClose() }
            }
        default: break
        }
    }

    @objc private func keyboardChanged(_ note: Notification) {
        guard let endFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let frameInView = view.convert(endFrame, from: nil)
        let overlap = max(0, view.bounds.maxY - frameInView.minY)
        let floating = overlap > 0
        surfaceLeadingConstraint.constant = floating ? Tokens.Space.s2 : 0
        surfaceTrailingConstraint.constant = floating ? -Tokens.Space.s2 : 0
        surfaceBottomConstraint.constant = floating ? -(overlap + Tokens.Space.s2) : 0
        surface.layer.maskedCorners = floating
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        if isChangingContents { return }
        if contentsAnimator?.isRunning == true {
            contentsToken += 1
            contentsAnimator?.stopAnimation(true)
            contentsAnimator = nil
            contentsFadeAnimator?.stopAnimation(true)
            contentsFadeAnimator = nil
            leavingViews.forEach { $0.removeFromSuperview() }
            leavingViews.removeAll()
            [titleLabel, subtitleLabel, scrollView, footContainer].forEach { $0.alpha = 1 }
            [view, surface].forEach { $0.setNeedsLayout() }
        }
        Motion.withKeyboard(note) {
            self.view.layoutIfNeeded()
            if floating {
                self.scrollFocusedIntoView(animated: false)
            } else if self.bodyFitsWithoutScrolling && self.scrollView.contentOffset.y != 0 {
                self.scrollView.setContentOffset(.zero, animated: false)
            }
        }
    }

    @objc private func fieldDidBeginEditing(_ note: Notification) {
        if let field = note.object as? UIView, field.isDescendant(of: scrollView) {
            activeField = field
        }
        guard surfaceBottomConstraint.constant < 0 else { return }
        scrollFocusedIntoView(animated: !Motion.isReduced)
    }

    func scrollFocusedIntoView(animated: Bool) {
        guard let focused = (activeField?.isDescendant(of: scrollView) == true ? activeField : nil) ?? Self.findFirstResponder(in: scrollView) else { return }
        scrollView.layoutIfNeeded()
        if bodyFitsWithoutScrolling {
            if scrollView.contentOffset.y != 0 {
                scrollView.setContentOffset(.zero, animated: animated)
            }
            return
        }
        let visibleH = scrollView.bounds.height
        let maxOffset = max(0, scrollView.contentSize.height - visibleH)
        guard maxOffset > 0 else { return }
        var target = focused.convert(focused.bounds, to: scrollView)
        if let form = focused.superview as? UIStackView,
           let action = form.arrangedSubviews.first(where: { $0 is PillButton && !$0.isHidden }) {
            target = target.union(action.convert(action.bounds, to: scrollView))
        }
        let paddedMaxY = target.maxY + Tokens.Space.s3
        let paddedMinY = max(0, target.minY - Tokens.Space.s3)
        if paddedMaxY > scrollView.contentOffset.y + visibleH {
            let y = min(maxOffset, paddedMaxY - visibleH)
            scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: animated)
        } else if paddedMinY < scrollView.contentOffset.y {
            scrollView.setContentOffset(CGPoint(x: 0, y: paddedMinY), animated: animated)
        }
    }

    private static func findFirstResponder(in root: UIView) -> UIView? {
        if root.isFirstResponder { return root }
        for sub in root.subviews {
            if let hit = findFirstResponder(in: sub) { return hit }
        }
        return nil
    }

    // MARK: - Transitioning Delegate
    func presentationController(forPresented presented: UIViewController, presenting: UIViewController?, source: UIViewController) -> UIPresentationController? {
        TrackSheetPresentationController(presentedViewController: presented, presenting: presenting)
    }

    func animationController(forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        SheetTransitionAnimator(presenting: true)
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        let dur = dismissDurationOverride
        dismissDurationOverride = nil
        return SheetTransitionAnimator(presenting: false, durationOverride: dur)
    }
}

/// The page behind darkens the moment a sheet opens and clears the moment it closes; only the sheet moves.
private final class TrackSheetPresentationController: UIPresentationController {
    private let dimView = UIView()
    private(set) var handoff: SheetHandoff?

    override func presentationTransitionWillBegin() {
        guard let container = containerView else { return }
        dimView.backgroundColor = Tokens.Color.scrim
        dimView.frame = container.bounds
        dimView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.insertSubview(dimView, at: 0)
        handoff = SheetHandoff.take(into: container)
    }

    override func dismissalTransitionWillBegin() {
        dimView.alpha = 0
    }

    override func dismissalTransitionDidEnd(_ completed: Bool) {
        if completed { dimView.removeFromSuperview() }
    }
}

private final class SheetTransitionAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    let presenting: Bool
    let durationOverride: TimeInterval?
    init(presenting: Bool, durationOverride: TimeInterval? = nil) {
        self.presenting = presenting
        self.durationOverride = durationOverride
    }

    func transitionDuration(using ctx: UIViewControllerContextTransitioning?) -> TimeInterval {
        durationOverride ?? Motion.travel
    }

    func animateTransition(using ctx: UIViewControllerContextTransitioning) {
        let key: UITransitionContextViewControllerKey = presenting ? .to : .from
        guard let vc = ctx.viewController(forKey: key) as? TrackSheetController else {
            ctx.completeTransition(false); return
        }
        let container = ctx.containerView
        let duration = transitionDuration(using: ctx)

        if presenting {
            vc.view.frame = container.bounds
            container.addSubview(vc.view)
            vc.view.layoutIfNeeded()
            if let handoff = (vc.presentationController as? TrackSheetPresentationController)?.handoff {
                handoff.morph(into: vc) {
                    ToastManager.shared.updateSheetTop(vc.surface.frame.minY)
                    ctx.completeTransition(!ctx.transitionWasCancelled)
                }
                return
            }
            let flight = vc.heroSource?.alpha == 1 ? vc.makeHeroFlight(in: container, opening: true) : nil
            let h = vc.surface.bounds.height + Tokens.Drag.offscreen // after the flight, which can settle the sheet's height
            let words = flight == nil ? [] : vc.wordsAroundHero
            words.forEach { $0.alpha = 0 }
            flight?.goHome()
            vc.surface.transform = CGAffineTransform(translationX: 0, y: h)
            flight?.changeWords(over: duration)
            Motion.animate(duration, lateFrom: 0.5) {
                vc.surface.transform = .identity
                flight?.goToSheet()
            } late: {
                words.forEach { $0.alpha = 1 }
            } completion: {
                flight?.land()
                ToastManager.shared.updateSheetTop(vc.surface.frame.minY)
                ctx.completeTransition(!ctx.transitionWasCancelled)
            }
        } else {
            let h = vc.surface.bounds.height + Tokens.Drag.offscreen
            let flight = vc.makeHeroFlight(in: container, opening: false)
            if flight == nil { vc.heroSource?.alpha = 1 } // nothing flies home, so no gap on the page meanwhile
            flight?.changeWords(over: duration)
            if flight != nil {
                let words = vc.wordsAroundHero
                Motion.fade(min(duration, Motion.fast / 4)) { words.forEach { $0.alpha = 0 } }
            }
            Motion.animate(duration) {
                vc.surface.transform = CGAffineTransform(translationX: 0, y: h)
                flight?.goHome()
            } completion: {
                vc.heroSource?.alpha = 1
                flight?.land()
                vc.view.removeFromSuperview()
                ctx.completeTransition(!ctx.transitionWasCancelled)
            }
        }
    }
}

/// Bare confirmation sheet ("AskSheet") that stacks above any open sheet.
final class AskSheetController: TrackSheetController {
    private let message: String
    private let actionTitle: String
    private let cancelTitle: String
    private let danger: Bool
    private let immediateConfirm: Bool
    private let onAnswer: (Bool) -> Void
    private var answered = false

    init(title: String, message: String, action: String, cancel: String = "Cancel", danger: Bool = false, immediateConfirm: Bool = false, onAnswer: @escaping (Bool) -> Void) {
        self.message = message
        self.actionTitle = action
        self.cancelTitle = cancel
        self.danger = danger
        self.immediateConfirm = immediateConfirm
        self.onAnswer = onAnswer
        super.init(title: title, bare: true)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let msg = UILabel()
        msg.text = message
        msg.font = Tokens.Font.t14
        msg.textColor = Tokens.Color.muted
        msg.numberOfLines = 0
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
        bodyStack.addArrangedSubview(msg)

        let confirmBtn = PillButton(style: danger ? .discard : .primary, title: actionTitle)
        confirmBtn.addTarget(self, action: #selector(confirmTapped), for: .touchUpInside)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
        bodyStack.addArrangedSubview(confirmBtn)

        let cancelBtn = PillButton(style: .secondary, title: cancelTitle, wide: true)
        cancelBtn.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(cancelBtn)

        onDismissed = { [weak self] in
            guard let self, !self.answered else { return }
            self.answered = true
            self.onAnswer(false)
        }
    }

    @objc private func confirmTapped() {
        answered = true
        if immediateConfirm {
            // Clear sheetTop BEFORE onAnswer so any Undo toast enters at the bottom, never mid-screen
            ToastManager.shared.updateSheetTop(nil)
            onAnswer(true)
            if !isBeingDismissed { dismiss(animated: true) }
        } else {
            dismiss(animated: true) { self.onAnswer(true) }
        }
    }

    @objc private func cancelTapped() {
        answered = true
        dismiss(animated: true) { self.onAnswer(false) }
    }
}

/// Card container inside sheets (uses .float surface) or pages (uses .card surface) with hairline dividers.
final class CardGroupView: GradientSurfaceView {
    let stack = UIStackView()

    init(inSheet: Bool = false) {
        super.init(kind: inSheet ? .float : .card, radius: Tokens.Radius.card)
        translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func addRow(_ view: UIView) {
        if !stack.arrangedSubviews.isEmpty {
            stack.addArrangedSubview(HairlineView())
        }
        stack.addArrangedSubview(view)
    }

    func clearRows() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    }
}

/// Standard tappable list row inside a card (56pt min height, instant --wash highlight, never scales).
final class ListRowButton: UIControl {
    let titleLabel = UILabel()
    let subtitleLabel = UILabel()
    let valueLabel = UILabel()
    private let trailingView: UIView?
    var suppressHighlight = false

    override var isEnabled: Bool {
        didSet {
            titleLabel.textColor = isEnabled ? (isDanger ? Tokens.Color.red : Tokens.Color.text) : Tokens.Color.muted
            sayWhetherEnabled()
        }
    }
    private let isDanger: Bool

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? smallControl(near: point) ?? hit : hit
    }

    override var isHighlighted: Bool {
        didSet {
            guard isEnabled && !suppressHighlight else { return }
            backgroundColor = isHighlighted ? Tokens.Color.wash : .clear
        }
    }

    init(title: String, eyebrow: String? = nil, subtitle: String? = nil, leadingView: UIView? = nil, value: String? = nil, valueColor: UIColor = Tokens.Color.muted, danger: Bool = false, trailingIcon: UIImage? = nil, trailingView: UIView? = nil, minHeight: CGFloat = Tokens.Size.row) {
        self.isDanger = danger
        self.trailingView = trailingView
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let trailingInteractive = trailingView?.isUserInteractionEnabled == true
        if !trailingInteractive {
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityLabel = title
        }

        titleLabel.text = title
        titleLabel.font = Tokens.Font.t16
        titleLabel.textColor = danger ? Tokens.Color.red : Tokens.Color.text
        titleLabel.numberOfLines = 0

        subtitleLabel.text = subtitle
        subtitleLabel.font = Tokens.Font.t14
        subtitleLabel.textColor = Tokens.Color.muted
        subtitleLabel.numberOfLines = 0
        subtitleLabel.isHidden = subtitle == nil

        let leftStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        leftStack.axis = .vertical
        leftStack.spacing = Tokens.Space.tight
        leftStack.isUserInteractionEnabled = false
        leftStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        if let eyebrow {
            leftStack.insertArrangedSubview(makeLabel(eyebrow, font: Tokens.Font.t12Regular, color: Tokens.Color.muted), at: 0)
        }

        let row = UIStackView(arrangedSubviews: [leadingView, leftStack].compactMap { $0 })
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s3
        row.isUserInteractionEnabled = trailingInteractive
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        if let value {
            valueLabel.text = value
            valueLabel.font = Tokens.Font.t14Num
            valueLabel.textColor = valueColor
            valueLabel.setContentHuggingPriority(.required, for: .horizontal)
            valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            row.addArrangedSubview(valueLabel)
        }
        if let trailingView {
            trailingView.setContentHuggingPriority(.required, for: .horizontal)
            trailingView.setContentCompressionResistancePriority(.required, for: .horizontal)
            row.addArrangedSubview(trailingView)
        } else if let trailingIcon {
            let iv = UIImageView(image: trailingIcon)
            iv.tintColor = Tokens.Color.muted
            iv.contentMode = .scaleAspectFit
            iv.isUserInteractionEnabled = false
            iv.setContentHuggingPriority(.required, for: .horizontal)
            row.addArrangedSubview(iv)
        }

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight),
            row.topAnchor.constraint(equalTo: topAnchor, constant: Tokens.Space.s3),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Tokens.Space.s3),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.Space.s4),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Tokens.Space.s4),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Tappable row on a card: instant wash highlight, never scales.
final class CardRowButton: UIControl {
    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? Tokens.Color.wash : .clear }
    }
}

extension UILabel {
    /// The grey line over a box says what is wrong, in red, and turns back once it is right. It never comes or goes,
    /// so nothing under it moves.
    func showProblem(_ problem: String?, else hint: String?) {
        text = problem ?? hint
        textColor = problem == nil ? Tokens.Color.muted : Tokens.Color.red
        accessibilityLabel = problem.map { "Not valid. \($0)" } ?? hint
    }
}

extension UIView {
    /// The small shrink of a held button.
    func showPress(_ pressed: Bool) {
        let s: CGFloat = pressed ? Tokens.Size.pressScale : 1
        Motion.animate(Motion.fast) { self.transform = CGAffineTransform(scaleX: s, y: s) }
    }

    /// Adds `content` with the standard card padding on every side.
    func addPadded(_ content: UIView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: Tokens.Space.s4),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Tokens.Space.s4),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.Space.s4),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Tokens.Space.s4),
        ])
    }
}

/// The arrow at the end of every row that opens something.
func makeChevron() -> UIImageView {
    let chev = UIImageView(image: Tokens.rowArrow)
    chev.tintColor = Tokens.Color.muted
    chev.contentMode = .scaleAspectFit
    chev.setContentHuggingPriority(.required, for: .horizontal)
    chev.setContentCompressionResistancePriority(.required, for: .horizontal)
    NSLayoutConstraint.activate([
        chev.widthAnchor.constraint(equalToConstant: Tokens.IconSize.small),
        chev.heightAnchor.constraint(equalToConstant: Tokens.IconSize.small),
    ])
    return chev
}

/// The green tick at the end of the chosen row in a list of choices.
func makeCheckmark() -> UIImageView {
    let check = UIImageView(image: Tokens.symbol("checkmark", size: Tokens.IconSize.medium, weight: .bold))
    check.tintColor = Tokens.Color.green
    return check
}

func spacer(_ height: CGFloat) -> UIView {
    let v = UIView()
    v.translatesAutoresizingMaskIntoConstraints = false
    v.isUserInteractionEnabled = false
    v.heightAnchor.constraint(equalToConstant: height).isActive = true
    return v
}

func makeLabel(_ text: String, font: UIFont, color: UIColor = Tokens.Color.text, lines: Int = 0) -> UILabel {
    let l = UILabel()
    l.text = text
    l.font = font
    l.adjustsFontForContentSizeCategory = true
    l.textColor = color
    l.numberOfLines = lines
    l.translatesAutoresizingMaskIntoConstraints = false
    return l
}

extension UIViewController {
    var topMostPresenter: UIViewController {
        var top: UIViewController = self
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    func applyKeyboardInset(from note: Notification, to scrollView: UIScrollView, extra: CGFloat = 0) {
        guard let endFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let overlap = max(0, view.bounds.maxY - view.convert(endFrame, from: nil).minY)
        let inset = overlap > 0 ? overlap + extra : 0
        scrollView.contentInset.bottom = inset
        scrollView.verticalScrollIndicatorInsets.bottom = inset
    }
}
