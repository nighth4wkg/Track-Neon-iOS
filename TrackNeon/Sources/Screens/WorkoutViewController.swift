import UIKit

final class WorkoutViewController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private let headerContainer = UIView()
    private let backBtn = ControlButton(icon: Tokens.symbol("chevron.left", size: Tokens.IconSize.medium, weight: .semibold))
    private let titleBtn = UIControl()
    private let titleNameLabel = makeLabel("", font: Tokens.Font.t16)
    private let doneRoll = RollNumberView(font: Tokens.Font.t14Num, color: Tokens.Color.muted)
    private let metaSuffixLabel = makeLabel("", font: Tokens.Font.t14Num, color: Tokens.Color.muted)
    private let finishBtn = PillButton(style: .primaryCompact, title: "Finish")
    private let doneArrangeBtn = PillButton(style: .secondary, title: "Done")
    private let progressBar = BarView()

    private let scrollView = UIScrollView()
    private let cardsCanvas = UIView()
    private var cardsCanvasHeight: NSLayoutConstraint!
    private let arrangeStack = UIStackView()
    private let emptyLabel = makeLabel("No workout in progress.", font: Tokens.Font.t16)
    private let addExBtn = PillButton(style: .secondary, title: "Add exercise", icon: Tokens.symbol("plus", size: Tokens.IconSize.medium), wide: true)
    private var pinBehavior: PinHeaderBehavior!

    // Persistent card views (zero collision on expand/collapse)
    private var cardsById: [String: ExerciseCardView] = [:]
    private var cardOrder: [String] = []
    private var lastLayoutWidth: CGFloat = 0
    private var hasSetInitialInset = false
    private var hasScrolledToInitialActive = false
    private var cardAnimator: UIViewPropertyAnimator?

    // Floating Rest Timer + Keyboard Next/Done pill
    private let restPill = GradientSurfaceView(kind: .float, circular: true)
    private let restRing = RingView(size: Tokens.RingSpec.restSize, stroke: Tokens.RingSpec.restStroke)
    private let restTimeRoll = RollNumberView(font: Tokens.Font.t20Num, color: Tokens.Color.text)
    private let minusRestBtn = ControlButton(label: "−15s")
    private let plusRestBtn = ControlButton(label: "+15s")
    private let skipRestBtn = PillButton(style: .primaryCompact, title: "Skip")
    private let kbNextBtn = PillButton(style: .secondary, title: "Next")
    private let kbDoneBtn = PillButton(style: .primaryCompact, title: "Done")
    private let restSpacer = UIView()
    private var restBottomConstraint: NSLayoutConstraint!
    private var restExpandLeading: NSLayoutConstraint!
    private var restFromMs: Int64 = 0
    private var isShiftingRest = false
    private var restAnimToken = 0
    private var wasPillExpanded = false

    // Cached historical lookups (invalidated on any `.sessions` change -> makes Add set / set ticks < 1ms!)
    private var sessionsRevision: Int = 0
    private var cachedSessionsRevision: Int = -1
    private var cachedPreviousSession: Session? = nil
    private var cachedRecords: [String: Double] = [:]
    private var cachedLoggedBody: Set<String> = []
    private var cachedNewestByKey: [String: Exercise] = [:]
    private var cachedWeightSteps: [String: Double] = [:]

    // Floating Jump button (wrapped in holder so press-alpha never fights fade-out)
    private let jumpHolder = UIView()
    private let jumpBtn = ControlButton(icon: Tokens.symbol("chevron.up", size: Tokens.IconSize.regular, weight: .bold), surface: .float)
    private var jumpBottomConstraint: NSLayoutConstraint!

    nonisolated(unsafe) private var observerId: UUID?
    private var tickTimer: Timer?
    private var openedId: String?
    private var heldExerciseId: String?
    private var justCompletedSetId: String?
    private var arranging = false
    private var isExiting = false
    private var armedSetId: String?
    private var armedHeaderExId: String?
    private var swapFor: SwapScope = .today
    private var reorderController: StackReorderController?
    private weak var currentCardView: UIView?
    private var keyboardHeight: CGFloat = 0

    // Continuous hold-to-arrange state
    private var holdExerciseId: String?
    private weak var holdLiftedCard: ExerciseCardView?
    private var holdStartWindowPt: CGPoint = .zero
    private var holdCardStartTopY: CGFloat = 0
    private var holdDidDrag = false

    enum SwapScope { case today, split }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg
        setupLayout()
        setupRestPill()

        observerId = TrackStore.shared.observe([.active, .sessions, .settings, .rest]) { [weak self] change in
            guard let self, !self.isExiting else { return }
            if change.contains(.sessions) { self.sessionsRevision += 1 }
            if change.contains(.rest) { self.syncRestFrom() }
            if change.contains(.active) || change.contains(.settings) || change.contains(.sessions) {
                self.render(animated: true)
            } else {
                self.updateRestUI()
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(activeFieldChanged(_:)), name: .trackTypingChanged, object: nil)

        syncRestFrom()
        render(animated: false)
        startTimer()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let topInset = headerContainer.bounds.height
        let oldTop = scrollView.contentInset.top
        let delta = topInset - oldTop
        if abs(delta) > 0.5 {
            let wasAtTop = !hasSetInitialInset || scrollView.contentOffset.y <= -oldTop + 1
            scrollView.contentInset.top = topInset
            hasSetInitialInset = true
            scrollView.contentOffset.y = wasAtTop ? -topInset : max(-topInset, scrollView.contentOffset.y - delta)
        }
        let bottomPad = keyboardHeight > 0 ? keyboardHeight + Tokens.Space.s4 : Tokens.Size.dockBottom
        if abs(restBottomConstraint.constant + bottomPad) > 0.5 {
            restBottomConstraint.constant = -bottomPad
        }
        let innerW = max(0, scrollView.bounds.width - 2 * Tokens.Space.s4)
        if innerW > 0 && abs(innerW - lastLayoutWidth) > 0.5 && !arranging {
            lastLayoutWidth = innerW
            layoutCards(animated: false, toggledIds: [])
        }
        // Smart scroll on Continue workout: land directly on the active undone exercise right below the header
        if !hasScrolledToInitialActive && hasSetInitialInset && lastLayoutWidth > 0 {
            hasScrolledToInitialActive = true
            if let card = currentCardView, card.frame.minY > 4 {
                scrollView.layoutIfNeeded()
                let minY = -scrollView.contentInset.top
                let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
                let cardTopInScroll = card.convert(CGPoint.zero, to: scrollView).y
                let targetY = min(maxY, max(minY, cardTopInScroll - scrollView.contentInset.top - Tokens.Space.s2))
                scrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: false)
            }
        }
        updateJumpVisibility()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tickClock() // Sync timer immediately (zero 1-second lag)
        startTimer()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        tickTimer?.invalidate()
        tickTimer = nil
    }

    deinit {
        if let id = observerId { TrackStore.detachObserver(id) }
    }

    private func setupLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.keyboardDismissMode = .interactive
        scrollView.delegate = self
        view.addSubview(scrollView)

        cardsCanvas.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(cardsCanvas)
        cardsCanvasHeight = cardsCanvas.heightAnchor.constraint(equalToConstant: Tokens.Size.canvasSeed)

        arrangeStack.axis = .vertical
        arrangeStack.spacing = Tokens.Space.s3
        arrangeStack.translatesAutoresizingMaskIntoConstraints = false
        arrangeStack.isHidden = true
        scrollView.addSubview(arrangeStack)

        emptyLabel.isHidden = true
        cardsCanvas.addSubview(emptyLabel)

        addExBtn.accessibilityIdentifier = "addExercise"
        addExBtn.translatesAutoresizingMaskIntoConstraints = true
        addExBtn.addAction(UIAction { [weak self] _ in
            let picker = PickerSheetController { name in
                TrackStore.shared.commit { s in
                    guard var a = s.active else { return s }
                    a.exercises.append(Sets.withSets(Sets.newExercise(name)))
                    var n = s; n.active = a; return n
                }
            }
            self?.present(picker, animated: true)
        }, for: .touchUpInside)
        cardsCanvas.addSubview(addExBtn)

        // Single hold-to-arrange gesture on scrollView so swapping cards -> arrange rows never kills the touch
        let holdGesture = UILongPressGestureRecognizer(target: self, action: #selector(handleListHold(_:)))
        holdGesture.minimumPressDuration = Motion.hold
        holdGesture.allowableMovement = Tokens.Space.s2
        holdGesture.delegate = self
        scrollView.addGestureRecognizer(holdGesture)

        // Pinned header
        headerContainer.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.backgroundColor = Tokens.Color.bg
        view.addSubview(headerContainer)

        backBtn.accessibilityLabel = "Keep for later"
        backBtn.addAction(UIAction { [weak self] _ in
            self?.navigationController?.popToRootViewController(animated: true)
        }, for: .touchUpInside)

        let titleTop = UIStackView(arrangedSubviews: [titleNameLabel, UIImageView(image: Tokens.symbol("chevron.down", size: Tokens.IconSize.chevron, weight: .semibold))])
        titleTop.axis = .horizontal
        titleTop.alignment = .center
        titleTop.spacing = Tokens.Space.s1
        titleTop.isUserInteractionEnabled = false
        (titleTop.arrangedSubviews.last as? UIImageView)?.tintColor = Tokens.Color.muted

        let titleSub = UIStackView(arrangedSubviews: [doneRoll, metaSuffixLabel])
        titleSub.axis = .horizontal
        titleSub.alignment = .center
        titleSub.spacing = 0
        titleSub.isUserInteractionEnabled = false

        let titleStack = UIStackView(arrangedSubviews: [titleTop, titleSub])
        titleStack.axis = .vertical
        titleStack.alignment = .center
        titleStack.spacing = Tokens.Size.hairline
        titleStack.isUserInteractionEnabled = false
        titleStack.translatesAutoresizingMaskIntoConstraints = false
        titleBtn.addSubview(titleStack)
        NSLayoutConstraint.activate([
            titleStack.topAnchor.constraint(equalTo: titleBtn.topAnchor),
            titleStack.bottomAnchor.constraint(equalTo: titleBtn.bottomAnchor),
            titleStack.leadingAnchor.constraint(equalTo: titleBtn.leadingAnchor),
            titleStack.trailingAnchor.constraint(equalTo: titleBtn.trailingAnchor),
        ])
        titleBtn.addAction(UIAction { [weak self] _ in self?.openWorkoutOptions() }, for: .touchUpInside)

        finishBtn.addAction(UIAction { [weak self] _ in self?.finishTapped() }, for: .touchUpInside)
        doneArrangeBtn.isHidden = true
        doneArrangeBtn.addAction(UIAction { [weak self] _ in
            self?.arranging = false
            self?.render(animated: true)
        }, for: .touchUpInside)

        let headBar = UIView()
        headBar.translatesAutoresizingMaskIntoConstraints = false
        for sub in [backBtn, titleBtn, finishBtn, doneArrangeBtn] {
            sub.translatesAutoresizingMaskIntoConstraints = false
            headBar.addSubview(sub)
        }
        NSLayoutConstraint.activate([
            headBar.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.control),
            backBtn.leadingAnchor.constraint(equalTo: headBar.leadingAnchor),
            backBtn.centerYAnchor.constraint(equalTo: headBar.centerYAnchor),
            finishBtn.trailingAnchor.constraint(equalTo: headBar.trailingAnchor),
            finishBtn.centerYAnchor.constraint(equalTo: headBar.centerYAnchor),
            doneArrangeBtn.trailingAnchor.constraint(equalTo: headBar.trailingAnchor),
            doneArrangeBtn.centerYAnchor.constraint(equalTo: headBar.centerYAnchor),
            titleBtn.centerXAnchor.constraint(equalTo: headBar.centerXAnchor),
            titleBtn.centerYAnchor.constraint(equalTo: headBar.centerYAnchor),
            titleBtn.leadingAnchor.constraint(greaterThanOrEqualTo: backBtn.trailingAnchor, constant: Tokens.Space.s2),
            titleBtn.trailingAnchor.constraint(lessThanOrEqualTo: finishBtn.leadingAnchor, constant: -Tokens.Space.s2),
        ])

        headerContainer.addSubview(headBar)
        headerContainer.addSubview(progressBar)

        let bottomPad = Tokens.Size.nav + 4 * Tokens.Space.s4 + 44
        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: view.topAnchor),
            headerContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            headBar.topAnchor.constraint(equalTo: headerContainer.safeAreaLayoutGuide.topAnchor, constant: Tokens.Space.s4),
            headBar.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: Tokens.Space.s4),
            headBar.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -Tokens.Space.s4),

            progressBar.topAnchor.constraint(equalTo: headBar.bottomAnchor, constant: Tokens.Space.s3),
            progressBar.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: Tokens.Space.s4),
            progressBar.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -Tokens.Space.s4),
            progressBar.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor, constant: -Tokens.Space.s4),

            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            cardsCanvas.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            cardsCanvas.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            cardsCanvas.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),
            cardsCanvasHeight,
            cardsCanvas.bottomAnchor.constraint(lessThanOrEqualTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -bottomPad),

            arrangeStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            arrangeStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            arrangeStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),
            arrangeStack.bottomAnchor.constraint(lessThanOrEqualTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -bottomPad),
        ])
        // Ensure contentLayoutGuide.bottom matches whichever container is active
        let canvasBottom = cardsCanvas.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -bottomPad)
        canvasBottom.priority = .defaultHigh
        canvasBottom.isActive = true

        pinBehavior = PinHeaderBehavior(header: headerContainer)
        pinBehavior.onMove = { [weak self] in self?.updateJumpVisibility() }

        // Jump button inside holder
        jumpHolder.translatesAutoresizingMaskIntoConstraints = false
        jumpHolder.alpha = 0
        jumpHolder.isHidden = true
        jumpBtn.accessibilityLabel = "Go to the current set"
        jumpBtn.addAction(UIAction { [weak self] _ in self?.goToCurrent() }, for: .touchUpInside)
        jumpHolder.addSubview(jumpBtn)
        view.addSubview(jumpHolder)
        jumpBottomConstraint = jumpHolder.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -(Tokens.Space.s4 + (Tokens.Size.nav - Tokens.Size.control) / 2))
        NSLayoutConstraint.activate([
            jumpHolder.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -(2 * Tokens.Space.s4)),
            jumpBottomConstraint,
            jumpBtn.topAnchor.constraint(equalTo: jumpHolder.topAnchor),
            jumpBtn.bottomAnchor.constraint(equalTo: jumpHolder.bottomAnchor),
            jumpBtn.leadingAnchor.constraint(equalTo: jumpHolder.leadingAnchor),
            jumpBtn.trailingAnchor.constraint(equalTo: jumpHolder.trailingAnchor),
        ])
    }

    private func setupRestPill() {
        restPill.translatesAutoresizingMaskIntoConstraints = false
        restPill.isHidden = true
        view.addSubview(restPill)

        minusRestBtn.accessibilityLabel = "15 seconds less"
        minusRestBtn.addAction(UIAction { [weak self] _ in self?.shiftRest(-15_000) }, for: .touchUpInside)

        plusRestBtn.accessibilityLabel = "15 seconds more"
        plusRestBtn.addAction(UIAction { [weak self] _ in self?.shiftRest(15_000) }, for: .touchUpInside)

        skipRestBtn.addAction(UIAction { [weak self] _ in
            RestAlert.cancel()
            RestLive.idle()
            TrackStore.shared.commit { s in var n = s; n.restUntil = nil; return n }
            self?.updateRestUI()
        }, for: .touchUpInside)

        kbNextBtn.isHidden = true
        kbNextBtn.addAction(UIAction { [weak self] _ in
            Haptics.tap()
            SunkField.activeField?.onNextField?()
            self?.updateRestUI()
        }, for: .touchUpInside)

        kbDoneBtn.isHidden = true
        kbDoneBtn.addAction(UIAction { [weak self] _ in
            Haptics.tap()
            self?.view.endEditing(true)
        }, for: .touchUpInside)

        restSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        restSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [restRing, restTimeRoll, restSpacer, minusRestBtn, plusRestBtn, skipRestBtn, kbNextBtn, kbDoneBtn])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s2
        row.translatesAutoresizingMaskIntoConstraints = false
        restPill.addSubview(row)

        restBottomConstraint = restPill.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Tokens.Size.dockBottom)
        restExpandLeading = restPill.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Tokens.Space.s4)
        restExpandLeading.priority = .defaultHigh
        restExpandLeading.isActive = false

        let minLeading = restPill.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: Tokens.Space.s4)
        let maxW = restPill.widthAnchor.constraint(lessThanOrEqualToConstant: Tokens.Size.navWidth)

        NSLayoutConstraint.activate([
            restPill.heightAnchor.constraint(equalToConstant: Tokens.Size.nav),
            restPill.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Tokens.Space.s4),
            minLeading, maxW, restBottomConstraint,
            row.leadingAnchor.constraint(equalTo: restPill.leadingAnchor, constant: Tokens.Space.s2),
            row.trailingAnchor.constraint(equalTo: restPill.trailingAnchor, constant: -Tokens.Space.s2),
            row.centerYAnchor.constraint(equalTo: restPill.centerYAnchor),
        ])
    }

    private func startTimer() {
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickClock() }
        }
    }

    private func syncRestFrom() {
        let data = TrackStore.shared.state
        guard let until = data.restUntil else { restFromMs = 0; return }
        if !isShiftingRest {
            restFromMs = min(nowMs(), until - Int64(data.settings.restSeconds) * 1000)
        }
    }

    private func tickClock() {
        guard let active = TrackStore.shared.state.active else { return }
        let planned = Sets.plannedCount(active.exercises)
        let elapsed = max(0, Double(nowMs() - active.startedAt) / 1000)
        metaSuffixLabel.text = "/\(planned) sets\(Format.dot)\(Format.duration(elapsed))"
        updateRestUI()
    }

    private func updateRestUI(animateLayout: Bool = true) {
        let data = TrackStore.shared.state
        let now = nowMs()
        let leftMs = max(0, (data.restUntil ?? 0) - now)
        let isResting = leftMs > 0

        let isTyping = keyboardHeight > 0
        let shouldShowPill = isResting || isTyping

        if isResting {
            let total = max(1, Double((data.restUntil ?? 0) - restFromMs))
            let frac = CGFloat(min(1, max(0, Double(leftMs) / total)))
            let wasHidden = restPill.isHidden
            restRing.setValue(frac, animated: !wasHidden, duration: isShiftingRest ? Motion.standard : 0.95, linear: !isShiftingRest)
            restTimeRoll.setText(Format.duration(ceil(Double(leftMs) / 1000)), animated: !wasHidden)
        } else if data.restUntil != nil {
            Haptics.win()
            RestAlert.cancel()
            RestLive.idle()
            TrackStore.shared.commit { s in var n = s; n.restUntil = nil; return n }
        }

        // Unified Claude-style floating pill:
        // Typing (no rest): compact right-aligned [ Next  Done ] (zero dead space)
        // Typing + Resting: expands smoothly left -> [ Ring 2:58   Next  Done ]
        // Idle + Resting: full width [ Ring 2:55   −15s  +15s  Skip ]
        // Only reconfigure subviews while the pill is (or will be) visible; when hiding via Skip/finish,
        // keep subviews intact so the pill slides down & fades out smoothly instead of collapsing to 0x0.
        if shouldShowPill {
            let expandChanged = (wasPillExpanded != isResting)
            wasPillExpanded = isResting
            let applyPillLayout = {
                self.restExpandLeading.isActive = isResting
                self.restRing.isHidden = !isResting
                self.restTimeRoll.isHidden = !isResting
                self.restSpacer.isHidden = !isResting
                self.minusRestBtn.isHidden = isTyping || !isResting
                self.plusRestBtn.isHidden = isTyping || !isResting
                self.skipRestBtn.isHidden = isTyping || !isResting
                self.skipRestBtn.alpha = (isTyping || !isResting) ? 0 : 1
                self.kbNextBtn.isHidden = !isTyping || (SunkField.activeField?.onNextField == nil)
                self.kbDoneBtn.isHidden = !isTyping
            }
            if animateLayout && expandChanged && !restPill.isHidden && !Motion.isReduced {
                Motion.animate(Motion.standard) {
                    applyPillLayout()
                    self.view.layoutIfNeeded()
                }
            } else {
                applyPillLayout()
            }
        } else {
            wasPillExpanded = false
        }

        let restSlideOff = Tokens.Size.nav + Tokens.Size.dockBottom + Tokens.Space.s4
        if shouldShowPill {
            let wasHidden = restPill.isHidden
            if wasHidden || restPill.alpha < 0.99 {
                restAnimToken += 1
                if wasHidden {
                    restPill.isHidden = false
                    restPill.alpha = 0
                    restPill.transform = CGAffineTransform(translationX: 0, y: restSlideOff)
                }
                Motion.animate(Motion.standard) { self.restPill.transform = .identity }
                Motion.fade(Motion.standard) { self.restPill.alpha = 1 }
            }
            ToastManager.shared.setBottomBarHeight(Tokens.Size.nav)
        } else {
            if !restPill.isHidden {
                restAnimToken += 1
                let token = restAnimToken
                Motion.animate(Motion.standard) {
                    self.restPill.transform = CGAffineTransform(translationX: 0, y: restSlideOff)
                }
                Motion.fade(Motion.standard) {
                    self.restPill.alpha = 0
                } completion: { [weak self] in
                    guard let self, self.restAnimToken == token else { return }
                    self.restPill.isHidden = true
                    self.restPill.transform = .identity
                }
            }
            ToastManager.shared.setBottomBarHeight(0)
        }
        let extra = shouldShowPill ? (Tokens.Size.nav + Tokens.Space.s3) : 0
        jumpBottomConstraint.constant = -(keyboardHeight + Tokens.Space.s4 + (Tokens.Size.nav - Tokens.Size.control) / 2 + extra)
    }

    private func shiftRest(_ deltaMs: Int64) {
        isShiftingRest = true
        let deltaSeconds = Int(deltaMs / 1000)
        if let res = RestTimer.shift(deltaSeconds: deltaSeconds, currentFromMs: restFromMs > 0 ? restFromMs : nil) {
            restFromMs = res.fromMs
        }
        updateRestUI()
        isShiftingRest = false
    }

    @objc private func activeFieldChanged(_ note: Notification) {
        updateRestUI()
        if keyboardHeight > 0, let field = note.object as? SunkField, field.isFirstResponder {
            let rect = field.convert(field.bounds, to: scrollView).insetBy(dx: 0, dy: -(Tokens.Space.s4 + Tokens.Size.nav))
            scrollView.scrollRectToVisible(rect, animated: true)
        }
    }

    @objc private func keyboardChanged(_ note: Notification) {
        guard let endFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let frameInView = view.convert(endFrame, from: nil)
        keyboardHeight = max(0, view.bounds.maxY - frameInView.minY)
        restBottomConstraint.constant = -(keyboardHeight > 0 ? keyboardHeight + Tokens.Space.s2 : Tokens.Size.dockBottom)
        scrollView.contentInset.bottom = keyboardHeight > 0 ? (keyboardHeight + Tokens.Size.nav + Tokens.Space.s4) : 0
        scrollView.verticalScrollIndicatorInsets.bottom = scrollView.contentInset.bottom
        let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? Motion.fast
        let curveRaw = (note.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7
        let opts = UIView.AnimationOptions(rawValue: (curveRaw << 16) | UIView.AnimationOptions.beginFromCurrentState.rawValue)
        updateRestUI(animateLayout: false)
        if duration > 0 && !Motion.isReduced {
            UIView.animate(withDuration: duration, delay: 0, options: opts) {
                self.view.layoutIfNeeded()
            }
        } else {
            view.layoutIfNeeded()
        }
        if keyboardHeight > 0, let field = SunkField.activeField, field.isFirstResponder {
            let rect = field.convert(field.bounds, to: scrollView).insetBy(dx: 0, dy: -(Tokens.Space.s4 + Tokens.Size.nav))
            scrollView.scrollRectToVisible(rect, animated: true)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidScroll(scrollView) }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { pinBehavior.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate) }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidEndDecelerating(scrollView) }

    private func updateJumpVisibility() {
        guard let card = currentCardView, !arranging else {
            jumpHolder.isHidden = true
            return
        }
        let rect = card.convert(card.bounds, to: view)
        let topLimit = max(0, headerContainer.frame.maxY)
        let bottomLimit = restPill.isHidden ? view.bounds.height : restPill.frame.minY
        let offUp = rect.maxY <= topLimit
        let offDown = rect.minY >= bottomLimit
        if offUp || offDown {
            jumpHolder.isHidden = false
            Motion.animate(Motion.fast) {
                self.jumpHolder.alpha = 1
                self.jumpBtn.transform = offDown ? CGAffineTransform(rotationAngle: .pi) : .identity
            }
        } else if !jumpHolder.isHidden {
            Motion.fade(Motion.fast) { self.jumpHolder.alpha = 0 } completion: { self.jumpHolder.isHidden = true }
        }
    }

    private func goToCurrent() {
        if scrollView.isDecelerating { scrollView.setContentOffset(scrollView.contentOffset, animated: false) }
        if let active = TrackStore.shared.state.active,
           let cur = active.exercises.first(where: { $0.sets.contains(where: { !$0.done }) })?.id {
            if openedId != nil && openedId != cur {
                openedId = nil
                render(animated: true)
            }
        }
        guard let card = currentCardView else { return }
        let targetY = max(-scrollView.contentInset.top, card.frame.minY - headerContainer.bounds.height - Tokens.Space.s2)
        scrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: true)
    }

    // MARK: - Rendering (Persistent ExerciseCardViews -> zero collision)
    private func render(animated: Bool) {
        guard !isExiting else { return }
        let data = TrackStore.shared.state
        guard let workout = data.active else {
            titleNameLabel.text = "No workout"
            cardsCanvas.isHidden = false
            arrangeStack.isHidden = true
            emptyLabel.isHidden = false
            emptyLabel.frame = CGRect(x: 0, y: 0, width: max(200, scrollView.bounds.width - 2 * Tokens.Space.s4), height: 28)
            addExBtn.isHidden = true
            cardsById.values.forEach { $0.removeFromSuperview() }
            cardsById.removeAll()
            cardOrder.removeAll()
            return
        }
        emptyLabel.isHidden = true
        addExBtn.isHidden = false

        let unit = data.settings.unit
        let autoLog = data.settings.logSets != .manual
        let doneSets = workout.exercises.reduce(0) { $0 + Sets.doneCount($1.sets) }
        let planned = Sets.plannedCount(workout.exercises)
        let elapsed = max(0, Double(nowMs() - workout.startedAt) / 1000)

        titleNameLabel.text = workout.name
        doneRoll.setText("\(doneSets)", animated: animated)
        metaSuffixLabel.text = "/\(planned) sets\(Format.dot)\(Format.duration(elapsed))"
        progressBar.setValue(CGFloat(doneSets) / CGFloat(max(1, planned)), animated: animated)
        finishBtn.isHidden = arranging
        doneArrangeBtn.isHidden = !arranging
        updateRestUI()

        let currentExId = workout.exercises.first(where: { $0.sets.contains(where: { !$0.done }) })?.id
        let expandedId = openedId ?? heldExerciseId ?? currentExId

        // Rebuild history caches ONLY when sessions actually change (saves ~40-80ms on every Add set / set tick!)
        if cachedSessionsRevision != sessionsRevision {
            cachedSessionsRevision = sessionsRevision
            cachedPreviousSession = TrainingEngine.latestSplitSession(data.sessions, splitId: workout.splitId)
            cachedRecords = Dictionary(uniqueKeysWithValues: Metrics.personalRecords(data.sessions).map { (LiftDetection.shared.exerciseKey($0.name), $0.kg) })
            cachedLoggedBody = SuggestedSets.loggedBodyOnly(data.sessions)
            cachedWeightSteps = [:]
            var newest: [String: Exercise] = [:]
            for s in data.sessions {
                for ex in s.exercises {
                    let k = LiftDetection.shared.exerciseKey(ex.name)
                    if newest[k] == nil { newest[k] = ex }
                }
            }
            cachedNewestByKey = newest
        }

        let previousSession = cachedPreviousSession
        let records = cachedRecords
        let loggedBody = cachedLoggedBody
        let newestByKey = cachedNewestByKey

        func lastExercise(for ex: Exercise) -> Exercise? {
            if ex.was != nil { return newestByKey[LiftDetection.shared.exerciseKey(ex.name)] }
            return previousSession?.exercises.first { $0.id == ex.id || LiftDetection.shared.exerciseKey($0.name) == LiftDetection.shared.exerciseKey(ex.name) }
        }
        func lastSetObj(for ex: Exercise, at idx: Int) -> TrainingSet? {
            guard let sets = lastExercise(for: ex)?.sets else { return nil }
            if idx < sets.count { return sets[idx] }
            return ex.sets[idx].side != nil ? nil : sets.last
        }
        func lastSetText(for ex: Exercise, at idx: Int) -> String? {
            guard let sets = lastExercise(for: ex)?.sets, idx < sets.count else { return nil }
            let s = sets[idx]
            return TrainingEngine.validSet(s) ? "\(Format.displayWeight(s.kg, unit: unit))×\(s.reps!)" : nil
        }
        func stepFor(_ ex: Exercise) -> Double {
            let k = LiftDetection.shared.nameKey(ex.name)
            if let custom = data.settings.steps?[k] { return custom }
            let currentKg = ex.sets.compactMap(\.kg).last ?? lastExercise(for: ex)?.sets.compactMap(\.kg).last
            let cacheKey = "\(k)|\(unit.rawValue)|\(Int((currentKg ?? -1) * 10))"
            if let hit = cachedWeightSteps[cacheKey] { return hit }
            let computed = SuggestedSets.weightStep(sessions: data.sessions, active: workout, name: ex.name, unit: unit, currentKg: currentKg)
            cachedWeightSteps[cacheKey] = computed
            return computed
        }
        func isBodyOnly(_ name: String) -> Bool {
            LiftDetection.shared.isBodyweight(name) || loggedBody.contains(LiftDetection.shared.nameKey(name))
        }
        func isRepsOnly(_ name: String) -> Bool {
            LiftDetection.shared.isBodyOnly(name) || (loggedBody.contains(LiftDetection.shared.nameKey(name)) && !LiftDetection.shared.isBodyweight(name))
        }
        func suggested(for ex: Exercise, at idx: Int) -> SuggestedSets.Target? {
            guard data.settings.resolvedSuggest else { return nil }
            let repGoal = data.settings.resolvedRepGoal
            return SuggestedSets.targetForSet(
                exercise: ex,
                index: idx,
                lastSessionSet: lastSetObj(for: ex, at: idx),
                step: stepFor(ex),
                repGoal: repGoal,
                adapt: data.settings.adapt == true,
                bodyOnly: isRepsOnly(ex.name)
            )
        }

        if arranging {
            cardsCanvas.isHidden = true
            arrangeStack.isHidden = false
            arrangeStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            let rc = StackReorderController(stack: arrangeStack, scrollView: scrollView) { from, steps in
                TrackStore.shared.commit { s in
                    guard var a = s.active else { return s }
                    a.exercises = TrainingEngine.move(a.exercises, from: from, by: steps)
                    var n = s; n.active = a; return n
                }
            }
            self.reorderController = rc
            for (i, ex) in workout.exercises.enumerated() {
                let tile = TileRingView()
                tile.configure(number: i + 1, progress: CGFloat(Sets.doneCount(ex.sets)) / CGFloat(max(1, Sets.setCount(ex.sets))), isCurrent: ex.id == currentExId)
                var detail = "\(Sets.doneCount(ex.sets)) of \(Format.plural(Sets.setCount(ex.sets), "set"))"
                if let l = lastSetText(for: ex, at: 0) { detail += "\(Format.dot)last \(l)" }
                let row = ArrangeRowView(id: ex.id, lead: tile, name: ex.name, detail: detail) { [weak rc] r, gr in
                    rc?.handlePan(row: r, gr: gr)
                }
                row.accessibilityIdentifier = "ex.\(ex.id)"
                arrangeStack.addArrangedSubview(row)
            }
            scrollView.layoutIfNeeded()
            return
        }

        cardsCanvas.isHidden = false
        arrangeStack.isHidden = true

        let liveIds = Set(workout.exercises.map(\.id))
        for (id, view) in cardsById where !liveIds.contains(id) {
            view.removeFromSuperview()
            cardsById.removeValue(forKey: id)
        }

        var toggledIds: [String] = []
        cardOrder = workout.exercises.map(\.id)
        currentCardView = nil

        for (exIdx, ex) in workout.exercises.enumerated() {
            let isExpanded = ex.id == expandedId
            let card: ExerciseCardView
            let isNew: Bool
            if let existing = cardsById[ex.id] {
                card = existing
                isNew = false
            } else {
                card = ExerciseCardView(exerciseId: ex.id)
                cardsById[ex.id] = card
                cardsCanvas.addSubview(card)
                isNew = true
            }

            let step = stepFor(ex)
            let bodyOnlyFlag = isBodyOnly(ex.name)
            let repsOnlyFlag = isRepsOnly(ex.name)
            let muscleName = LiftDetection.shared.musclesFor(ex.name, choices: data.settings.lifts ?? [:]).first ?? "Exercise"
            let prKg = records[LiftDetection.shared.exerciseKey(ex.name)]
            let setupNote = data.settings.notes?[LiftDetection.shared.nameKey(ex.name)]

            let cfg = ExerciseCardView.Config(
                exercise: ex,
                index: exIdx,
                isExpanded: isExpanded,
                isCurrent: ex.id == currentExId,
                unit: unit,
                restSeconds: data.settings.restSeconds,
                autoLog: autoLog,
                muscle: muscleName,
                lastFirst: lastSetText(for: ex, at: 0),
                prKg: prKg,
                bodyOnly: bodyOnlyFlag,
                repsOnly: repsOnlyFlag,
                step: step,
                setupNote: setupNote,
                armedHeader: armedHeaderExId == ex.id,
                armedSetId: armedSetId,
                justCompletedSetId: justCompletedSetId,
                lastSetText: { lastSetText(for: ex, at: $0) },
                lastSetObj: { lastSetObj(for: ex, at: $0) },
                suggested: { suggested(for: ex, at: $0) }
            )

            let cbs = ExerciseCardView.Callbacks(
                onOpen: { [weak self] in
                    self?.openedId = ex.id
                    self?.render(animated: true)
                },
                onOptions: { [weak self] in self?.openExerciseOptions(ex, step: step) },
                onEditSetupNote: { [weak self] in self?.openSetupNoteSheet(ex) },
                onRemoveExercise: { [weak self] in self?.removeExercise(ex) },
                onArmHeader: { [weak self] on in
                    self?.armedHeaderExId = on ? ex.id : nil
                    self?.render(animated: false)
                },
                onArmSet: { [weak self] setId, on in
                    self?.armedSetId = on ? setId : nil
                    self?.render(animated: false)
                },
                onRemoveSet: { [weak self] setId in self?.removeSet(ex: ex, setId: setId) },
                onAddSet: {
                    TrackStore.shared.commit { s in
                        TrainingEngine.updateActiveExercise(s, exerciseId: ex.id) { cur in
                            var c = cur
                            let prevCount = cur.sets.count
                            c.sets = Sets.addSet(cur)
                            // Keep newly added sets blank when Auto-increase weight is ON so smart targets show immediately
                            if s.settings.resolvedSuggest {
                                for i in prevCount..<c.sets.count {
                                    c.sets[i].kg = nil
                                    c.sets[i].reps = nil
                                    c.sets[i].rir = nil
                                }
                            }
                            return c
                        }
                    }
                },
                onWhySet: { [weak self] label, lastObj, hint in
                    self?.openWhySheet(ex: ex, label: label, last: lastObj, target: hint, step: step, repsOnly: repsOnlyFlag, unit: unit)
                },
                onEditSet: { [weak self] set, typed, logs, hint in
                    self?.handleEditSet(ex: ex, set: set, typed: typed, logs: logs, hint: hint, unit: unit, bodyOnly: bodyOnlyFlag)
                },
                onToggleSet: { [weak self] set, typed, _, kgField, repsField in
                    self?.handleToggleSet(ex: ex, set: set, typed: typed, kgField: kgField, repsField: repsField, unit: unit, bodyOnly: bodyOnlyFlag)
                }
            )

            let didToggle = card.configure(cfg, callbacks: cbs, animateToggle: animated && !isNew)
            if !isNew && animated && didToggle {
                toggledIds.append(ex.id)
            }
            if ex.id == currentExId { currentCardView = card }
        }
        justCompletedSetId = nil
        cardsCanvas.bringSubviewToFront(addExBtn)

        layoutCards(animated: animated && view.window != nil, toggledIds: toggledIds)
    }

    /// Places every persistent ExerciseCardView + Add exercise button with exact frames.
    /// When `animated == true`, card heights and sibling Y positions animate in the SAME
    /// UIViewPropertyAnimator so the 12pt gap between every pair of cards is preserved on every frame (zero collision).
    private func layoutCards(animated: Bool, toggledIds: [String]) {
        let width = max(200, scrollView.bounds.width - 2 * Tokens.Space.s4)
        lastLayoutWidth = width

        var targets: [(view: UIView, frame: CGRect)] = []
        var y: CGFloat = 0
        var maxDist: CGFloat = 0

        for id in cardOrder {
            guard let card = cardsById[id] else { continue }
            let h = ceil(card.targetHeight(for: width))
            let target = CGRect(x: 0, y: y, width: width, height: h)
            if card.frame.width > 0 {
                maxDist = max(maxDist, abs(target.minY - card.frame.minY), abs(target.maxY - card.frame.maxY))
            }
            targets.append((card, target))
            y += h + Tokens.Space.s3
        }

        let addFrame = CGRect(x: 0, y: y, width: width, height: Tokens.Size.primary)
        if addExBtn.frame.width > 0 {
            maxDist = max(maxDist, abs(addFrame.minY - addExBtn.frame.minY))
        }
        targets.append((addExBtn, addFrame))
        let totalH = y + Tokens.Size.primary

        cardAnimator?.stopAnimation(true)
        cardAnimator = nil
        cardsCanvasHeight.constant = totalH

        if animated && maxDist >= 1 && !Motion.isReduced {
            let dur = Motion.paced(maxDist)
            let toggledViews = toggledIds.compactMap { cardsById[$0] }
            cardAnimator = Motion.animate(dur) {
                for item in targets { item.view.frame = item.frame }
                for tv in toggledViews { tv.applyToggleAlphas() }
                self.scrollView.layoutIfNeeded()
            } completion: { [weak self] in
                for tv in toggledViews { tv.finishToggleVisibility() }
                self?.cardAnimator = nil
                self?.updateJumpVisibility()
            }
        } else {
            UIView.performWithoutAnimation {
                for item in targets { item.view.frame = item.frame }
                for id in cardOrder { cardsById[id]?.finishToggleVisibility() }
                scrollView.layoutIfNeeded()
            }
            updateJumpVisibility()
        }
    }

    // MARK: - Set editing & completion
    private func handleEditSet(ex: Exercise, set: TrainingSet, typed: SetInput, logs: Bool, hint: SuggestedSets.Target?, unit: WeightUnit, bodyOnly: Bool) {
        let body = bodyOnly && (hint?.kg == nil || hint?.kg == 0)
        let beforeState = TrackStore.shared.state
        let parsedPreview = TrainingEngine.parseSetInput(set, input: typed, unit: unit, autoLog: logs, bodyweight: body)
        let newlyDone = !set.done && parsedPreview.done
        let undoneBefore = ex.sets.filter { !$0.done }.count
        let willCompleteExercise = newlyDone && undoneBefore == 1
        if newlyDone { justCompletedSetId = set.id }
        if willCompleteExercise {
            openedId = nil
            heldExerciseId = ex.id
        }
        TrackStore.shared.commit { state in
            let updated = TrainingEngine.updateActiveExercise(state, exerciseId: ex.id) { cur in
                var c = cur
                c.sets = cur.sets.map { $0.id == set.id ? TrainingEngine.parseSetInput($0, input: typed, unit: unit, autoLog: logs, bodyweight: body) : $0 }
                return c
            }
            return self.applyRestAndAdapt(before: beforeState, after: updated, setId: set.id)
        }
        if willCompleteExercise { scheduleHandoff(from: ex.id) }
    }

    private func handleToggleSet(ex: Exercise, set: TrainingSet, typed: SetInput, kgField: SunkField, repsField: SunkField, unit: WeightUnit, bodyOnly: Bool) {
        var read = TrainingEngine.typedSet(set, input: typed, unit: unit)
        if !set.done {
            if bodyOnly && read.kg == nil { read.kg = 0 }
            var empties: [SunkField] = []
            if read.kg == nil { empties.append(kgField) }
            if read.reps == nil { empties.append(repsField) }
            if !empties.isEmpty {
                for f in empties { f.cueInvalid() }
                empties.first?.becomeFirstResponder()
                Haptics.alert()
                return
            }
        }
        let beforeState = TrackStore.shared.state
        let undoneBefore = ex.sets.filter { !$0.done }.count
        let willCompleteExercise = !set.done && undoneBefore == 1
        do {
            var failed: Error? = nil
            if !set.done { justCompletedSetId = set.id }
            if willCompleteExercise {
                openedId = nil
                heldExerciseId = ex.id
            }
            TrackStore.shared.commit { state in
                let updated = TrainingEngine.updateActiveExercise(state, exerciseId: ex.id) { cur in
                    var c = cur
                    c.sets = cur.sets.map { s in
                        guard s.id == set.id else { return s }
                        if s.done { var u = s; u.done = false; return u }
                        do {
                            return try TrainingEngine.toggleDone(TrainingEngine.typedSet(s, input: typed, unit: unit), bodyweight: bodyOnly, unit: unit)
                        } catch {
                            failed = error
                            return s
                        }
                    }
                    return c
                }
                return self.applyRestAndAdapt(before: beforeState, after: updated, setId: set.id)
            }
            if let failed {
                heldExerciseId = nil
                justCompletedSetId = nil
                throw failed
            }
            if willCompleteExercise { scheduleHandoff(from: ex.id) }
        } catch {
            ToastManager.shared.error(error.localizedDescription)
        }
    }

    private func scheduleHandoff(from exId: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.standard + Motion.fast) { [weak self] in
            guard let self, self.heldExerciseId == exId else { return }
            self.view.endEditing(true)
            self.heldExerciseId = nil
            self.render(animated: true)
            if let card = self.currentCardView {
                let targetY = max(-self.scrollView.contentInset.top, card.frame.minY - self.headerContainer.bounds.height - Tokens.Space.s2)
                self.scrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: true)
            } else {
                self.pinBehavior.show(animated: true)
                self.scrollView.setContentOffset(CGPoint(x: 0, y: -self.scrollView.contentInset.top), animated: true)
            }
        }
    }

    // MARK: - Hold-to-Arrange (PWA 5-step continuous hold + drag)
    func gestureRecognizerShouldBegin(_ gr: UIGestureRecognizer) -> Bool {
        guard gr is UILongPressGestureRecognizer else { return true }
        guard !arranging, keyboardHeight == 0, (TrackStore.shared.state.active?.exercises.count ?? 0) >= 2 else { return false }
        let pt = gr.location(in: cardsCanvas)
        guard let hit = cardsCanvas.hitTest(pt, with: nil) else { return false }
        var cur: UIView? = hit
        while let v = cur, v !== cardsCanvas {
            if v is UITextField || v is UIButton || v is ControlButton || (v.accessibilityIdentifier?.hasPrefix("setRow") == true) {
                return false
            }
            cur = v.superview
        }
        return findCardForHold(at: pt) != nil
    }

    private func findCardForHold(at pointInCanvas: CGPoint) -> (id: String, card: ExerciseCardView)? {
        for id in cardOrder {
            if let card = cardsById[id], card.frame.contains(pointInCanvas) {
                return (id, card)
            }
        }
        return nil
    }

    @objc private func handleListHold(_ gr: UILongPressGestureRecognizer) {
        guard let win = view.window else { return }
        let winPt = gr.location(in: win)

        switch gr.state {
        case .began:
            let pt = gr.location(in: cardsCanvas)
            guard let found = findCardForHold(at: pt) else { return }
            holdExerciseId = found.id
            holdLiftedCard = found.card
            holdStartWindowPt = winPt
            holdCardStartTopY = found.card.convert(found.card.bounds, to: win).minY
            holdDidDrag = false

            Haptics.tap()
            scrollView.isScrollEnabled = false
            found.card.surface.surfaceKind = .float
            found.card.layer.zPosition = Tokens.Shadow.liftZ
            found.card.layer.shadowColor = UIColor.black.cgColor
            found.card.layer.shadowOpacity = Tokens.Shadow.liftOpacity
            found.card.layer.shadowRadius = Tokens.Shadow.liftRadius
            found.card.layer.shadowOffset = Tokens.Shadow.liftOffset
            found.card.layer.shadowPath = UIBezierPath(roundedRect: found.card.bounds, cornerRadius: Tokens.Radius.card).cgPath
            Motion.animate(Motion.fast) {
                found.card.transform = CGAffineTransform(scaleX: Tokens.Size.liftScale, y: Tokens.Size.liftScale)
            }

        case .changed:
            guard let exId = holdExerciseId else { return }
            if !holdDidDrag {
                let dist = hypot(winPt.x - holdStartWindowPt.x, winPt.y - holdStartWindowPt.y)
                guard dist > Tokens.Space.s2 else { return }
                holdDidDrag = true
                if let card = holdLiftedCard {
                    card.surface.surfaceKind = .card
                    card.layer.zPosition = 0
                    card.layer.shadowOpacity = 0
                    card.layer.shadowPath = nil
                    card.transform = .identity
                }
                holdLiftedCard = nil
                openedId = nil
                arranging = true
                render(animated: false)

                if let row = arrangeStack.arrangedSubviews.compactMap({ $0 as? ArrangeRowView }).first(where: { $0.itemId == exId }) {
                    let rowFrame = row.convert(row.bounds, to: win)
                    let into = max(0, winPt.y - holdCardStartTopY)
                    let wantTop = winPt.y - (into < rowFrame.height ? into : rowFrame.height / 2)
                    let minY = -scrollView.contentInset.top
                    let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
                    scrollView.contentOffset.y = min(maxY, max(minY, scrollView.contentOffset.y + (rowFrame.minY - wantTop)))
                    let actualTop = row.convert(row.bounds, to: win).minY
                    let lift = wantTop - actualTop
                    reorderController?.beginExternalDrag(row: row, fingerWindowY: winPt.y, initialLift: lift)
                }
            } else {
                reorderController?.updateExternalDrag(fingerWindowY: winPt.y)
            }

        case .ended, .cancelled:
            scrollView.isScrollEnabled = true
            let wasDragged = holdDidDrag
            let hadCard = holdExerciseId != nil
            if let card = holdLiftedCard {
                card.surface.surfaceKind = .card
                card.layer.zPosition = 0
                card.layer.shadowOpacity = 0
                card.layer.shadowPath = nil
                card.transform = .identity
            }
            holdLiftedCard = nil
            holdExerciseId = nil
            holdDidDrag = false

            if wasDragged {
                reorderController?.endExternalDrag { [weak self] in
                    self?.arranging = false
                    self?.render(animated: true)
                }
            } else if hadCard && gr.state == .ended {
                openedId = nil
                arranging = true
                render(animated: false)
            }
        default: break
        }
    }

    private func applyRestAndAdapt(before: Training, after: Training, setId: String) -> Training {
        let wasDone = before.active?.exercises.flatMap(\.sets).first(where: { $0.id == setId })?.done ?? false
        let nowSet = after.active?.exercises.flatMap(\.sets).first(where: { $0.id == setId })
        guard !wasDone, let isSet = nowSet, isSet.done else { return after }
        Haptics.done()

        if after.settings.resolvedSuggest,
           let ex = after.active?.exercises.first(where: { $0.sets.contains(where: { $0.id == setId }) }),
           let at = ex.sets.firstIndex(where: { $0.id == setId }) {
            let repGoal = after.settings.resolvedRepGoal
            let unit = after.settings.unit
            let k = LiftDetection.shared.nameKey(ex.name)
            let step = after.settings.steps?[k] ?? SuggestedSets.weightStep(sessions: after.sessions, active: after.active, name: ex.name, unit: unit, currentKg: isSet.kg)
            let stepStr = "\(Format.displayWeight(step, unit: unit)) \(unit.rawValue)"
            let group = Sets.setGroups(ex.sets).first(where: { $0.contains(where: { $0.id == setId }) }) ?? [isSet]
            let groupDone = group.allSatisfy(\.done)
            let hasNextBlank = ex.sets.enumerated().contains(where: { $0.offset > at && !$0.element.done && $0.element.kg == nil })

            if groupDone && hasNextBlank {
                let minRir = group.map { $0.rir ?? SuggestedSets.aim }.min() ?? SuggestedSets.aim
                let minReps = group.map { $0.reps ?? 0 }.min() ?? 0
                if after.settings.adapt == true && minRir <= SuggestedSets.hard && minReps < repGoal {
                    ToastManager.shared.toast("Back-off: −\(stepStr) next set")
                } else if minReps >= repGoal && (isSet.kg ?? 0) > 0 {
                    ToastManager.shared.toast("Hit \(repGoal) reps: +\(stepStr) next set")
                }
            }
        }
        var next = after
        let now = nowMs()
        let until = now + Int64(after.settings.restSeconds) * 1000
        next.restUntil = until
        RestAlert.schedule(untilMs: until)
        let exercises = after.active?.exercises ?? []
        RestLive.show(fromMs: now, untilMs: until, workout: after.active?.name ?? "Workout", sets: (Sets.loggedCount(exercises), Sets.plannedCount(exercises)))
        return next
    }

    private func removeSet(ex: Exercise, setId: String) {
        guard let removed = Sets.setGroups(ex.sets).first(where: { $0.contains(where: { $0.id == setId }) }) else { return }
        if Sets.setCount(ex.sets) == 1 {
            removeExercise(ex)
            return
        }
        guard let sessionId = TrackStore.shared.state.active?.id,
              let index = ex.sets.firstIndex(where: { $0.id == removed[0].id }) else { return }
        let ids = Set(removed.map(\.id))
        TrackStore.shared.commit { state in
            TrainingEngine.updateActiveExercise(state, exerciseId: ex.id) { cur in
                var c = cur; c.sets.removeAll { ids.contains($0.id) }; return c
            }
        }
        ToastManager.shared.offerUndo("Set removed.") {
            var restored: Training? = TrackStore.shared.state
            for (n, s) in removed.enumerated() {
                restored = restored.flatMap { TrainingEngine.restoreActiveSet($0, sessionId: sessionId, exerciseId: ex.id, set: s, at: index + n) }
            }
            guard let finalState = restored else { return false }
            TrackStore.shared.commit { _ in finalState }
            return true
        }
    }

    private func removeExercise(_ ex: Exercise) {
        guard let active = TrackStore.shared.state.active,
              let idx = active.exercises.firstIndex(where: { $0.id == ex.id }) else { return }
        let sessionId = active.id
        TrackStore.shared.commit { s in
            guard var a = s.active else { return s }
            a.exercises.removeAll { $0.id == ex.id }
            var n = s; n.active = a; return n
        }
        ToastManager.shared.offerUndo("Exercise removed.") {
            guard let restored = TrainingEngine.restoreActiveExercise(TrackStore.shared.state, sessionId: sessionId, exercise: ex, at: idx) else { return false }
            TrackStore.shared.commit { _ in restored }
            return true
        }
    }

    private func finishTapped() {
        view.endEditing(true)
        guard let active = TrackStore.shared.state.active else { return }
        let done = active.exercises.reduce(0) { $0 + Sets.doneCount($1.sets) }
        if done < Sets.plannedCount(active.exercises) {
            ToastManager.shared.error("Mark all exercises done first.")
            return
        }
        do {
            let finished = try TrainingEngine.finishSession(TrackStore.shared.state)
            let awarded = Metrics.awardLatestQuests(finished)
            guard let sessionId = awarded.sessions.first?.id else { return }
            isExiting = true
            RestAlert.cancel()
            RestLive.end()
            TrackStore.shared.commit { _ in awarded }
            var vcs = navigationController?.viewControllers ?? []
            if !vcs.isEmpty { vcs.removeLast() }
            vcs.append(CompleteViewController(sessionId: sessionId))
            navigationController?.setViewControllers(vcs, animated: true)
        } catch {
            isExiting = false
            ToastManager.shared.error(error.localizedDescription)
        }
    }

    // MARK: - Sheets
    private func openWorkoutOptions() {
        guard let workout = TrackStore.shared.state.active else { return }
        let sheet = TrackSheetController(title: workout.name)
        let card1 = CardGroupView(inSheet: true)

        let arrRow = ListRowButton(title: "Arrange exercises", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
        arrRow.isEnabled = workout.exercises.count >= 2
        arrRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismiss(animated: true)
            self?.openedId = nil
            self?.arranging = true
            self?.render(animated: false)
        }, for: .touchUpInside)
        card1.addRow(arrRow)

        let renRow = ListRowButton(title: "Rename workout", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
        renRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismissQuickly { self?.openRenameSheet() }
        }, for: .touchUpInside)
        card1.addRow(renRow)

        let unitSeg = SegControl(options: ["kg", "lb"], selected: TrackStore.shared.state.settings.unit == .kg ? 0 : 1, compact: true)
        unitSeg.onChange = { idx in
            TrackStore.shared.commit { s in var n = s; n.settings.unit = idx == 0 ? .kg : .lb; return n }
        }
        card1.addRow(ListRowButton(title: "Weight unit", trailingView: unitSeg, minHeight: Tokens.Size.rowControl))

        let card2 = CardGroupView(inSheet: true)
        let discRow = ListRowButton(title: "Discard workout", danger: true, trailingIcon: Tokens.symbol("trash", size: Tokens.IconSize.small))
        discRow.addAction(UIAction { [weak self, weak sheet] _ in
            guard let self, let sheet else { return }
            presentAsk(from: sheet, title: "Discard this workout?", message: "Logged sets won’t be saved.", action: "Discard workout", danger: true, immediateConfirm: true) { yes in
                guard yes, let kept = TrackStore.shared.state.active else { return }
                let keptRest = TrackStore.shared.state.restUntil
                self.isExiting = true
                RestAlert.cancel()
                RestLive.end()
                TrackStore.shared.commit { s in var n = s; n.active = nil; n.restUntil = nil; return n }
                // Position toast cleanly above Home's nav pill from frame 0
                ToastManager.shared.updateSheetTop(nil)
                ToastManager.shared.setBottomBarHeight(Tokens.Size.nav)
                self.dismiss(animated: true)
                self.navigationController?.popToRootViewController(animated: true)
                ToastManager.shared.offerUndo("Workout discarded.") {
                    guard TrackStore.shared.state.active == nil else { return false }
                    let now = nowMs()
                    let validRest: Int64? = (keptRest ?? 0) > now ? keptRest : nil
                    TrackStore.shared.commit { s in var n = s; n.active = kept; n.restUntil = validRest; return n }
                    if let until = validRest {
                        let from = RestTimer.fromMs(untilMs: until, restSeconds: TrackStore.shared.state.settings.restSeconds, now: now)
                        let sets = (done: Sets.loggedCount(kept.exercises), planned: Sets.plannedCount(kept.exercises))
                        RestAlert.schedule(untilMs: until)
                        RestLive.show(fromMs: from, untilMs: until, workout: kept.name, sets: sets)
                    }
                    return true
                }
            }
        }, for: .touchUpInside)
        card2.addRow(discRow)

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card1)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card2)
        present(sheet, animated: true)
    }

    private func openRenameSheet() {
        guard let workout = TrackStore.shared.state.active else { return }
        let sheet = TrackSheetController(title: "Rename workout")
        let field = SunkField(placeholder: "Workout name")
        field.text = workout.name
        let errLbl = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
        errLbl.isHidden = true
        let saveBtn = PillButton(style: .primary, title: "Save")

        field.addAction(UIAction { [weak field, weak errLbl, weak saveBtn] _ in
            if field?.markedTextRange != nil { return }
            let text = String((field?.text ?? "").prefix(Limits.name))
            if field?.text != text { field?.text = text }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let prob = trimmed.isEmpty ? nil : TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: trimmed, except: workout.splitId)
            errLbl?.text = prob
            errLbl?.isHidden = prob == nil
            saveBtn?.isEnabled = !trimmed.isEmpty && prob == nil
        }, for: .editingChanged)

        saveBtn.addAction(UIAction { [weak field, weak sheet] _ in
            let name = (field?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            TrackStore.shared.commit { s in
                guard var a = s.active else { return s }
                a.name = name
                var n = s; n.active = a
                n.splits = s.splits.map { sp in
                    guard sp.id == a.splitId else { return sp }
                    var c = sp; c.name = name; return c
                }
                return n
            }
            sheet?.dismiss(animated: true)
        }, for: .touchUpInside)

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(field)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
        sheet.bodyStack.addArrangedSubview(errLbl)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
        sheet.bodyStack.addArrangedSubview(saveBtn)
        present(sheet, animated: true)
    }

    private func openWhySheet(ex: Exercise, label: String, last: TrainingSet, target: SuggestedSets.Target, step: Double, repsOnly: Bool, unit: WeightUnit) {
        let sheet = TrackSheetController(title: "Set \(label) target", subtitle: ex.name)
        let card = CardGroupView(inSheet: true)
        let repGoal = TrackStore.shared.state.settings.resolvedRepGoal
        let kgStr = { (n: Double) in "\(Format.displayWeight(n, unit: unit)) \(unit.rawValue)" }
        let ruleText: String
        switch target.rule {
        case .weight: ruleText = "Hit \(repGoal) reps: +\(kgStr(step)), \(SuggestedSets.resetReps(for: repGoal)) reps"
        case .backoff: ruleText = "Rough set (0 RIR < \(repGoal)): −\(kgStr(step))"
        case .matchSide: ruleText = "Match other side"
        case .rep: ruleText = "Below \(repGoal) reps: +1 rep"
        case .same: ruleText = "At max reps: same again"
        }

        if let lkg = last.kg, let lreps = last.reps {
            card.addRow(ListRowButton(title: "Last time", value: "\(kgStr(lkg)) × \(lreps)\(Format.dot)RIR \(last.rir ?? 0)"))
        }
        card.addRow(ListRowButton(title: "Rule", value: ruleText))
        card.addRow(ListRowButton(title: "Target", value: "\(kgStr(target.kg)) × \(target.reps)", valueColor: Tokens.Color.green))

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    private func openExerciseOptions(_ ex: Exercise, step: Double) {
        let data = TrackStore.shared.state
        let unit = data.settings.unit
        let sheet = TrackSheetController(title: ex.name)
        let card1 = CardGroupView(inSheet: true)

        let liveExercise: () -> Exercise? = {
            TrackStore.shared.state.active?.exercises.first(where: { $0.id == ex.id })
        }

        let swapRow = ListRowButton(title: "Swap exercise", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
        swapRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismissQuickly {
                if let current = liveExercise() { self?.openSwapPicker(current) }
            }
        }, for: .touchUpInside)
        card1.addRow(swapRow)

        let noteKey = LiftDetection.shared.nameKey(ex.name)
        let currentNote = data.settings.notes?[noteKey] ?? ""
        let noteRow = ListRowButton(
            title: "Setup note",
            value: currentNote.isEmpty ? "Add" : currentNote,
            valueColor: Tokens.Color.muted,
            trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small)
        )
        noteRow.valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        noteRow.valueLabel.lineBreakMode = .byTruncatingTail
        noteRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismissQuickly {
                if let current = liveExercise() { self?.openSetupNoteSheet(current) }
            }
        }, for: .touchUpInside)
        card1.addRow(noteRow)

        let card2 = CardGroupView(inSheet: true)
        let remLast = ListRowButton(title: "Remove last set", trailingIcon: Tokens.symbol("minus", size: Tokens.IconSize.small))
        remLast.isEnabled = Sets.setCount(ex.sets) >= 2

        let sidesRow = ListRowButton(title: "Sides", value: Sets.sidesMode(ex).label)
        sidesRow.addAction(UIAction { [weak sidesRow, weak remLast] _ in
            TrackStore.shared.commit { s in
                TrainingEngine.updateActiveExercise(s, exerciseId: ex.id, Sets.cycleSides)
            }
            if let updated = liveExercise() {
                sidesRow?.valueLabel.text = Sets.sidesMode(updated).label
                remLast?.isEnabled = Sets.setCount(updated.sets) >= 2
            }
        }, for: .touchUpInside)
        card1.addRow(sidesRow)

        if data.settings.resolvedSuggest {
            let key = LiftDetection.shared.nameKey(ex.name)
            let isAuto = data.settings.steps?[key] == nil
            let stepRow = ListRowButton(title: "Weight step", value: "\(isAuto ? "Auto\(Format.dot)" : "")\(Format.displayWeight(step, unit: unit)) \(unit.rawValue)")
            stepRow.addAction(UIAction { [weak stepRow] _ in
                let choices: [Double] = unit == .lb ? SuggestedSets.stepsLb.map { $0 / Limits.lbPerKg } : SuggestedSets.stepsKg
                TrackStore.shared.commit { s in
                    var n = s
                    var steps = n.settings.steps ?? [:]
                    let own = steps[key]
                    let nextIdx = own == nil ? 0 : ((choices.firstIndex(where: { abs($0 - own!) < SuggestedSets.near }) ?? -1) + 1)
                    if nextIdx < choices.count { steps[key] = choices[nextIdx] } else { steps.removeValue(forKey: key) }
                    n.settings.steps = steps.isEmpty ? nil : steps
                    return n
                }
                let curState = TrackStore.shared.state
                let curKg = liveExercise()?.sets.compactMap(\.kg).last
                let updatedStep = curState.settings.steps?[key] ?? SuggestedSets.weightStep(sessions: curState.sessions, active: curState.active, name: ex.name, unit: unit, currentKg: curKg)
                let autoNow = TrackStore.shared.state.settings.steps?[key] == nil
                stepRow?.valueLabel.text = "\(autoNow ? "Auto\(Format.dot)" : "")\(Format.displayWeight(updatedStep, unit: unit)) \(unit.rawValue)"
            }, for: .touchUpInside)
            card1.addRow(stepRow)
        }

        remLast.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismissQuickly {
                guard let current = liveExercise(), let lastId = Sets.lastGroup(current).first?.id else { return }
                self?.removeSet(ex: current, setId: lastId)
            }
        }, for: .touchUpInside)
        card2.addRow(remLast)

        let remEx = ListRowButton(title: "Remove exercise", danger: true, trailingIcon: Tokens.symbol("trash", size: Tokens.IconSize.small))
        remEx.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismissQuickly {
                if let current = liveExercise() { self?.removeExercise(current) }
            }
        }, for: .touchUpInside)
        card2.addRow(remEx)

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card1)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card2)
        present(sheet, animated: true)
    }

    private func openSetupNoteSheet(_ ex: Exercise) {
        let key = LiftDetection.shared.nameKey(ex.name)
        let existing = TrackStore.shared.state.settings.notes?[key] ?? ""
        let sheet = TrackSheetController(title: "Setup note", subtitle: ex.name)
        let field = SunkField(placeholder: "Seat 4 · Wrist cuff · 1s pause")
        field.text = existing
        field.addAction(UIAction { [weak field] _ in
            guard let field, field.markedTextRange == nil, let t = field.text, t.count > Limits.cue else { return }
            field.text = String(t.prefix(Limits.cue))
        }, for: .editingChanged)

        let saveBtn = PillButton(style: .primary, title: "Save")
        saveBtn.addAction(UIAction { [weak sheet, weak field] _ in
            let text = (field?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            TrackStore.shared.commit { s in
                var n = s
                var map = n.settings.notes ?? [:]
                if text.isEmpty {
                    map.removeValue(forKey: key)
                } else {
                    map[key] = String(text.prefix(Limits.cue))
                }
                n.settings.notes = map.isEmpty ? nil : map
                return n
            }
            sheet?.dismiss(animated: true)
        }, for: .touchUpInside)

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(field)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(saveBtn)

        if !existing.isEmpty {
            let clearBtn = PillButton(style: .discard, title: "Clear note")
            clearBtn.addAction(UIAction { [weak sheet] _ in
                TrackStore.shared.commit { s in
                    var n = s
                    var map = n.settings.notes ?? [:]
                    map.removeValue(forKey: key)
                    n.settings.notes = map.isEmpty ? nil : map
                    return n
                }
                sheet?.dismiss(animated: true)
            }, for: .touchUpInside)
            sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
            sheet.bodyStack.addArrangedSubview(clearBtn)
        }

        present(sheet, animated: true) { field.becomeFirstResponder() }
    }

    private func openSwapPicker(_ target: Exercise) {
        let data = TrackStore.shared.state
        let inSplit = data.splits.first(where: { $0.id == data.active?.splitId })?.exercises.contains(where: { $0.id == target.id }) ?? false
        let muscle = LiftDetection.shared.musclesFor(target.name, choices: data.settings.lifts ?? [:]).first
        let unit = data.settings.unit

        var topSeg: UIView? = nil
        if inSplit {
            let seg = SegControl(options: ["Today only", "Always"], selected: swapFor == .today ? 0 : 1)
            seg.onChange = { [weak self] idx in self?.swapFor = idx == 0 ? .today : .split }
            topSeg = seg
        }

        let picker = PickerSheetController(
            title: "Swap exercise",
            subtitle: target.name,
            top: topSeg,
            match: muscle,
            detail: { name in
                let key = LiftDetection.shared.exerciseKey(name)
                if let set = TrackStore.shared.state.sessions.flatMap(\.exercises).first(where: { LiftDetection.shared.exerciseKey($0.name) == key })?.sets.first {
                    return "Last \(Format.displayWeight(set.kg, unit: unit)) \(unit.rawValue) × \(set.reps ?? 0)"
                }
                return nil
            },
            onPick: { [weak self] newName in
                self?.performSwap(target: target, newName: newName, inSplit: inSplit)
            }
        )
        present(picker, animated: true)
    }

    private func performSwap(target: Exercise, newName: String, inSplit: Bool) {
        let todayOnly = inSplit && swapFor == .today
        func apply() {
            guard let active = TrackStore.shared.state.active else { return }
            let splitId = active.splitId
            let before = active.exercises.first(where: { $0.id == target.id }) ?? target
            let keptId = newId()
            let splitName = todayOnly ? nil : TrackStore.shared.state.splits.first(where: { $0.id == splitId })?.exercises.first(where: { $0.id == target.id })?.name
            do {
                var swapped = try TrainingEngine.swapActiveExercise(TrackStore.shared.state, id: target.id, name: newName, was: todayOnly ? (before.was ?? before.name) : nil, keptId: keptId)
                if !todayOnly {
                    swapped.splits = swapped.splits.map { sp in
                        guard sp.id == splitId else { return sp }
                        var c = sp
                        c.exercises = sp.exercises.map { ex in
                            guard ex.id == target.id else { return ex }
                            var e = ex; e.name = newName; return e
                        }
                        return c
                    }
                }
                TrackStore.shared.commit { _ in swapped }
                self.openedId = target.id
                ToastManager.shared.offerUndo(todayOnly ? "Swapped for today." : "Swapped.") {
                    guard let restored = TrainingEngine.unswapActiveExercise(TrackStore.shared.state, sessionId: active.id, before: before, keptId: keptId, splitName: splitName) else { return false }
                    TrackStore.shared.commit { _ in restored }
                    return true
                }
            } catch {
                ToastManager.shared.error(error.localizedDescription)
            }
        }
        if !todayOnly && inSplit {
            presentAsk(from: self, title: "Use \(newName) instead?", message: "Your split changes too.", action: "Swap") { yes in
                if yes { apply() }
            }
        } else {
            apply()
        }
    }
}
