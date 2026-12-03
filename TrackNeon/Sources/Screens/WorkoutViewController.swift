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
    private let listStack = UIStackView()
    private var pinBehavior: PinHeaderBehavior!

    // Floating Rest Timer pill
    private let restPill = GradientSurfaceView(kind: .float, circular: true)
    private let restRing = RingView(size: Tokens.RingSpec.restSize, stroke: Tokens.RingSpec.restStroke)
    private let restTimeLabel = makeLabel("", font: Tokens.Font.t20Num)
    private var restBottomConstraint: NSLayoutConstraint!
    private var restFromMs: Int64 = 0
    private var isShiftingRest = false

    // Floating Jump button
    private let jumpBtn = ControlButton(icon: Tokens.symbol("chevron.up", size: Tokens.IconSize.regular, weight: .bold), surface: .float)
    private var jumpBottomConstraint: NSLayoutConstraint!

    private var observerId: UUID?
    private var tickTimer: Timer?
    private var openedId: String?
    private var heldExerciseId: String?
    private var justCompletedSetId: String?
    private var arranging = false
    private var isExiting = false
    private var armedSetId: String?
    private var armedHeaderExId: String?
    private var swapFor: SwapScope = .today
    private var swipeHandlers: [SwipeArmHandler] = []
    private var reorderController: StackReorderController?
    private var currentCardView: UIView?
    private var keyboardHeight: CGFloat = 0

    // Continuous hold-to-arrange state (gesture lives on listStack so swapping cards->rows never kills the touch)
    private var holdExerciseId: String?
    private weak var holdLiftedCard: GradientSurfaceView?
    private var holdStartWindowPt: CGPoint = .zero
    private var holdCardStartTopY: CGFloat = 0
    private var holdDidDrag = false

    enum SwapScope { case today, split }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg
        setupLayout()
        setupRestPill()

        observerId = TrackStore.shared.observe([.active, .settings, .rest]) { [weak self] change in
            guard let self, !self.isExiting else { return }
            if change.contains(.rest) { self.syncRestFrom() }
            if change.contains(.active) || change.contains(.settings) {
                self.renderAnimated()
            } else {
                self.updateRestUI()
            }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)

        syncRestFrom()
        render()
        startTimer()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let topInset = headerContainer.bounds.height
        if scrollView.contentInset.top != topInset {
            scrollView.contentInset.top = topInset
            scrollView.contentOffset.y = -topInset
        }
        updateJumpVisibility()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        tickTimer?.invalidate()
        tickTimer = nil
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        startTimer()
    }

    deinit {
        if let id = observerId { TrackStore.shared.removeObserver(id) }
    }

    private func setupLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.keyboardDismissMode = .interactive
        scrollView.delegate = self
        view.addSubview(scrollView)

        listStack.axis = .vertical
        listStack.spacing = Tokens.Space.s3
        listStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(listStack)

        // Single hold-to-arrange gesture on listStack so swapping cards -> arrange rows mid-hold never cancels the touch
        let holdGesture = UILongPressGestureRecognizer(target: self, action: #selector(handleListHold(_:)))
        holdGesture.minimumPressDuration = Motion.hold
        holdGesture.allowableMovement = Tokens.Space.s2
        holdGesture.delegate = self
        listStack.addGestureRecognizer(holdGesture)

        // Pinned header
        headerContainer.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.backgroundColor = Tokens.Color.bg
        view.addSubview(headerContainer)

        backBtn.accessibilityLabel = "Keep for later"
        backBtn.addAction(UIAction { [weak self] _ in
            self?.navigationController?.popToRootViewController(animated: true)
        }, for: .touchUpInside)

        let titleTop = UIStackView(arrangedSubviews: [titleNameLabel, UIImageView(image: Tokens.symbol("chevron.down", size: 12, weight: .semibold))])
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
        titleStack.spacing = 1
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
            self?.renderAnimated()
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

            listStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -(Tokens.Size.nav + 4 * Tokens.Space.s4 + 44)),
            listStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            listStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        pinBehavior = PinHeaderBehavior(header: headerContainer)
        pinBehavior.onMove = { [weak self] in self?.updateJumpVisibility() }

        // Jump button
        jumpBtn.alpha = 0
        jumpBtn.isHidden = true
        jumpBtn.accessibilityLabel = "Go to the current set"
        jumpBtn.addAction(UIAction { [weak self] _ in self?.goToCurrent() }, for: .touchUpInside)
        view.addSubview(jumpBtn)
        jumpBottomConstraint = jumpBtn.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -(Tokens.Space.s4 + (Tokens.Size.nav - Tokens.Size.control) / 2))
        NSLayoutConstraint.activate([
            jumpBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -(2 * Tokens.Space.s4)),
            jumpBottomConstraint,
        ])
    }

    private func setupRestPill() {
        restPill.translatesAutoresizingMaskIntoConstraints = false
        restPill.isHidden = true
        view.addSubview(restPill)

        let minusBtn = ControlButton(label: "−15s")
        minusBtn.accessibilityLabel = "15 seconds less"
        minusBtn.addAction(UIAction { [weak self] _ in self?.shiftRest(-15_000) }, for: .touchUpInside)

        let plusBtn = ControlButton(label: "+15s")
        plusBtn.accessibilityLabel = "15 seconds more"
        plusBtn.addAction(UIAction { [weak self] _ in self?.shiftRest(15_000) }, for: .touchUpInside)

        let skipBtn = PillButton(style: .primaryCompact, title: "Skip")
        skipBtn.addAction(UIAction { [weak self] _ in
            TrackStore.shared.commit { s in var n = s; n.restUntil = nil; return n }
            self?.updateRestUI()
        }, for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [restRing, restTimeLabel, minusBtn, plusBtn, skipBtn])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s2
        row.translatesAutoresizingMaskIntoConstraints = false
        restPill.addSubview(row)

        restBottomConstraint = restPill.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Tokens.Space.s4)
        let maxW = restPill.widthAnchor.constraint(lessThanOrEqualToConstant: Tokens.Size.navWidth)
        let idealW = restPill.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -2 * Tokens.Space.s4)
        idealW.priority = .defaultHigh

        NSLayoutConstraint.activate([
            restPill.heightAnchor.constraint(equalToConstant: Tokens.Size.nav),
            restPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            maxW, idealW, restBottomConstraint,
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

    private func updateRestUI() {
        let data = TrackStore.shared.state
        let now = nowMs()
        let leftMs = max(0, (data.restUntil ?? 0) - now)
        let isResting = leftMs > 0

        if isResting {
            let total = max(1, Double((data.restUntil ?? 0) - restFromMs))
            restRing.setValue(CGFloat(Double(leftMs) / total), animated: false)
            restTimeLabel.text = Format.duration(ceil(Double(leftMs) / 1000))
            if restPill.isHidden {
                restPill.isHidden = false
                restPill.alpha = 0
                restPill.transform = CGAffineTransform(translationX: 0, y: 80)
                Motion.animate(Motion.standard) { self.restPill.transform = .identity }
                Motion.fade(Motion.standard) { self.restPill.alpha = 1 }
            }
            ToastManager.shared.setBottomBarHeight(Tokens.Size.nav)
        } else {
            if !restPill.isHidden {
                if data.restUntil != nil {
                    Haptics.alert()
                    TrackStore.shared.commit { s in var n = s; n.restUntil = nil; return n }
                }
                Motion.animate(Motion.standard) {
                    self.restPill.transform = CGAffineTransform(translationX: 0, y: 80)
                }
                Motion.fade(Motion.standard) {
                    self.restPill.alpha = 0
                } completion: {
                    self.restPill.isHidden = true
                    self.restPill.transform = .identity
                }
            }
            ToastManager.shared.setBottomBarHeight(0)
        }
        let extra = isResting ? (Tokens.Size.nav + Tokens.Space.s3) : 0
        jumpBottomConstraint.constant = -(keyboardHeight + Tokens.Space.s4 + (Tokens.Size.nav - Tokens.Size.control) / 2 + extra)
    }

    private func shiftRest(_ deltaMs: Int64) {
        isShiftingRest = true
        TrackStore.shared.commit { s in
            var n = s
            let until = (s.restUntil ?? nowMs()) + deltaMs
            n.restUntil = until > nowMs() ? until : nil
            return n
        }
        isShiftingRest = false
        updateRestUI()
    }

    @objc private func keyboardChanged(_ note: Notification) {
        guard let endFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        keyboardHeight = max(0, view.bounds.height - endFrame.minY)
        restBottomConstraint.constant = -(keyboardHeight + Tokens.Space.s4)
        scrollView.contentInset.bottom = keyboardHeight
        updateRestUI()
        Motion.animate(Motion.fast) { self.view.layoutIfNeeded() }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidScroll(scrollView) }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { pinBehavior.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate) }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidEndDecelerating(scrollView) }

    private func updateJumpVisibility() {
        guard let card = currentCardView, !arranging else {
            jumpBtn.isHidden = true
            return
        }
        let rect = card.convert(card.bounds, to: view)
        let topLimit = max(0, headerContainer.frame.maxY)
        let bottomLimit = restPill.isHidden ? view.bounds.height : restPill.frame.minY
        let offUp = rect.maxY <= topLimit
        let offDown = rect.minY >= bottomLimit
        if offUp || offDown {
            jumpBtn.isHidden = false
            Motion.animate(Motion.fast) {
                self.jumpBtn.alpha = 1
                self.jumpBtn.transform = offDown ? CGAffineTransform(rotationAngle: .pi) : .identity
            }
        } else if !jumpBtn.isHidden {
            Motion.fade(Motion.fast) { self.jumpBtn.alpha = 0 } completion: { self.jumpBtn.isHidden = true }
        }
    }

    private func goToCurrent() {
        if let active = TrackStore.shared.state.active,
           let cur = active.exercises.first(where: { $0.sets.contains(where: { !$0.done }) })?.id {
            if openedId != nil && openedId != cur {
                openedId = nil
                render()
            }
        }
        guard let card = currentCardView else { return }
        let targetY = max(-scrollView.contentInset.top, card.frame.minY - headerContainer.bounds.height - Tokens.Space.s2)
        scrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: true)
    }

    // MARK: - Rendering
    private func renderAnimated(excluding: Set<String> = []) {
        guard !isExiting else { return }
        Motion.glideList(in: scrollView, views: { self.listStack.arrangedSubviews }, excluding: excluding) {
            self.render()
        }
    }

    private func render() {
        guard !isExiting else { return }
        swipeHandlers = []
        currentCardView = nil
        listStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let data = TrackStore.shared.state
        guard let workout = data.active else {
            titleNameLabel.text = "No workout"
            listStack.addArrangedSubview(makeLabel("No workout in progress.", font: Tokens.Font.t16))
            return
        }

        let unit = data.settings.unit
        let doneSets = workout.exercises.reduce(0) { $0 + Sets.doneCount($1.sets) }
        let planned = Sets.plannedCount(workout.exercises)
        let elapsed = max(0, Double(nowMs() - workout.startedAt) / 1000)

        titleNameLabel.text = workout.name
        doneRoll.setText("\(doneSets)", animated: true)
        metaSuffixLabel.text = "/\(planned) sets\(Format.dot)\(Format.duration(elapsed))"
        progressBar.setValue(CGFloat(doneSets) / CGFloat(max(1, planned)), animated: true)
        finishBtn.isHidden = arranging
        doneArrangeBtn.isHidden = !arranging
        updateRestUI()

        let currentExId = workout.exercises.first(where: { $0.sets.contains(where: { !$0.done }) })?.id
        let expandedId = openedId ?? heldExerciseId ?? currentExId

        let previousSession = TrainingEngine.latestSplitSession(data.sessions, splitId: workout.splitId)
        let records = Dictionary(uniqueKeysWithValues: Metrics.personalRecords(data.sessions).map { (LiftDetection.shared.exerciseKey($0.name), $0.kg) })
        let loggedBody = SuggestedSets.loggedBodyOnly(data.sessions)

        var newestByKey: [String: Exercise] = [:]
        for s in data.sessions {
            for ex in s.exercises {
                let k = LiftDetection.shared.exerciseKey(ex.name)
                if newestByKey[k] == nil { newestByKey[k] = ex }
            }
        }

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

        func stepFor(_ name: String) -> Double {
            let k = LiftDetection.shared.nameKey(name)
            return data.settings.steps?[k] ?? SuggestedSets.weightStep(sessions: data.sessions, name: name)
        }

        func isBodyOnly(_ name: String) -> Bool {
            LiftDetection.shared.isBodyweight(name) || loggedBody.contains(LiftDetection.shared.nameKey(name))
        }

        func isRepsOnly(_ name: String) -> Bool {
            LiftDetection.shared.isBodyOnly(name) || (loggedBody.contains(LiftDetection.shared.nameKey(name)) && !LiftDetection.shared.isBodyweight(name))
        }

        func suggested(for ex: Exercise, at idx: Int) -> SuggestedSets.Target? {
            guard data.settings.suggest == true else { return nil }
            let shift = data.settings.adapt == true ? SuggestedSets.todayShift(sets: ex.sets, index: idx) : 0
            return SuggestedSets.suggestedSet(last: lastSetObj(for: ex, at: idx), step: stepFor(ex.name), shift: shift, bodyOnly: isRepsOnly(ex.name))
        }

        if arranging {
            let rc = StackReorderController(stack: listStack, scrollView: scrollView) { from, steps in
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
                listStack.addArrangedSubview(row)
            }
            return
        }

        for (exIdx, ex) in workout.exercises.enumerated() {
            let isExpanded = ex.id == expandedId
            if isExpanded {
                let card = makeExpandedCard(
                    ex: ex, unit: unit, data: data, records: records,
                    lastSetText: { lastSetText(for: ex, at: $0) },
                    lastSetObj: { lastSetObj(for: ex, at: $0) },
                    suggested: { suggested(for: ex, at: $0) },
                    bodyOnly: isBodyOnly(ex.name),
                    repsOnly: isRepsOnly(ex.name),
                    step: stepFor(ex.name)
                )
                card.accessibilityIdentifier = "ex.\(ex.id)"
                if ex.id == currentExId { currentCardView = card }
                listStack.addArrangedSubview(card)
            } else {
                let card = makeCollapsedCard(ex: ex, index: exIdx, isCurrent: ex.id == currentExId, lastFirst: lastSetText(for: ex, at: 0))
                card.accessibilityIdentifier = "ex.\(ex.id)"
                if ex.id == currentExId { currentCardView = card }
                listStack.addArrangedSubview(card)
            }
        }
        justCompletedSetId = nil

        let addExBtn = PillButton(style: .secondary, title: "Add exercise", icon: Tokens.symbol("plus", size: Tokens.IconSize.medium), wide: true)
        addExBtn.accessibilityIdentifier = "addExercise"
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
        listStack.addArrangedSubview(addExBtn)
    }

    private func makeCollapsedCard(ex: Exercise, index: Int, isCurrent: Bool, lastFirst: String?) -> UIView {
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let isFinished = Sets.setCount(ex.sets) > 0 && Sets.doneCount(ex.sets) == Sets.setCount(ex.sets)
        card.alpha = isFinished ? Tokens.Size.finishedAlpha : 1

        let btn = UIControl()
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.addAction(UIAction { [weak self] _ in
            self?.openedId = ex.id
            self?.renderAnimated()
        }, for: .touchUpInside)

        let tile = TileRingView()
        tile.configure(number: index + 1, progress: CGFloat(Sets.doneCount(ex.sets)) / CGFloat(max(1, Sets.setCount(ex.sets))), isCurrent: isCurrent)
        tile.isUserInteractionEnabled = false

        var sub = "\(Sets.doneCount(ex.sets)) of \(Format.plural(Sets.setCount(ex.sets), "set"))"
        if let lastFirst { sub += "\(Format.dot)last \(lastFirst)" }
        let titles = UIStackView(arrangedSubviews: [
            makeLabel(ex.name, font: Tokens.Font.t16),
            makeLabel(sub, font: Tokens.Font.t14, color: Tokens.Color.muted, lines: 1),
        ])
        titles.axis = .vertical
        titles.spacing = 2
        titles.isUserInteractionEnabled = false

        let chev = UIImageView(image: Tokens.symbol("chevron.down", size: Tokens.IconSize.medium, weight: .semibold))
        chev.tintColor = Tokens.Color.muted
        chev.setContentHuggingPriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [tile, titles, chev])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s3
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        btn.addSubview(row)
        card.addSubview(btn)

        NSLayoutConstraint.activate([
            card.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.control + 2 * Tokens.Space.s3),
            btn.topAnchor.constraint(equalTo: card.topAnchor),
            btn.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            btn.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            btn.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            row.topAnchor.constraint(equalTo: btn.topAnchor, constant: Tokens.Space.s3),
            row.bottomAnchor.constraint(equalTo: btn.bottomAnchor, constant: -Tokens.Space.s3),
            row.leadingAnchor.constraint(equalTo: btn.leadingAnchor, constant: Tokens.Space.s4),
            row.trailingAnchor.constraint(equalTo: btn.trailingAnchor, constant: -Tokens.Space.s4),
        ])
        return card
    }

    // MARK: - Hold-to-Arrange (PWA 5-step continuous hold + drag)
    func gestureRecognizerShouldBegin(_ gr: UIGestureRecognizer) -> Bool {
        guard gr is UILongPressGestureRecognizer else { return true }
        guard !arranging, keyboardHeight == 0, (TrackStore.shared.state.active?.exercises.count ?? 0) >= 2 else { return false }
        let pt = gr.location(in: listStack)
        guard let hit = listStack.hitTest(pt, with: nil) else { return false }
        // Ignore holds on text fields, buttons, or set rows (set rows have their own hold-to-delete)
        var cur: UIView? = hit
        while let v = cur, v !== listStack {
            if v is UITextField || v is UIButton || v is ControlButton || v.accessibilityIdentifier == "setRow" {
                return false
            }
            cur = v.superview
        }
        return findCardForHold(at: pt) != nil
    }

    private func findCardForHold(at pointInStack: CGPoint) -> (id: String, card: GradientSurfaceView)? {
        for sub in listStack.arrangedSubviews {
            guard sub.frame.contains(pointInStack),
                  let card = sub as? GradientSurfaceView,
                  let key = card.accessibilityIdentifier,
                  key.hasPrefix("ex.") else { continue }
            return (String(key.dropFirst(3)), card)
        }
        return nil
    }

    @objc private func handleListHold(_ gr: UILongPressGestureRecognizer) {
        guard let win = view.window else { return }
        let winPt = gr.location(in: win)

        switch gr.state {
        case .began:
            let pt = gr.location(in: listStack)
            guard let found = findCardForHold(at: pt) else { return }
            holdExerciseId = found.id
            holdLiftedCard = found.card
            holdStartWindowPt = winPt
            holdCardStartTopY = found.card.convert(found.card.bounds, to: win).minY
            holdDidDrag = false

            Haptics.tap()
            scrollView.isScrollEnabled = false
            found.card.surfaceKind = .float
            found.card.layer.zPosition = 10
            found.card.layer.shadowColor = UIColor.black.cgColor
            found.card.layer.shadowOpacity = 0.45
            found.card.layer.shadowRadius = 16
            found.card.layer.shadowOffset = CGSize(width: 0, height: 8)
            Motion.animate(Motion.fast) {
                found.card.transform = CGAffineTransform(scaleX: 1.02, y: 1.02)
            }

        case .changed:
            guard let exId = holdExerciseId else { return }
            if !holdDidDrag {
                let dist = hypot(winPt.x - holdStartWindowPt.x, winPt.y - holdStartWindowPt.y)
                guard dist > Tokens.Space.s2 else { return }
                holdDidDrag = true
                // Transition smoothly from cards to arrange rows; exclude the held row from glideList so it locks to the finger
                holdLiftedCard = nil
                openedId = nil
                arranging = true
                renderAnimated(excluding: ["ex.\(exId)"])

                if let row = listStack.arrangedSubviews.compactMap({ $0 as? ArrangeRowView }).first(where: { $0.itemId == exId }) {
                    // Scroll immediately so the held row lands right under the finger (matching PWA Workout.tsx:176-179)
                    let rowFrame = row.convert(row.bounds, to: win)
                    let into = max(0, winPt.y - holdCardStartTopY)
                    let wantTop = winPt.y - (into < rowFrame.height ? into : rowFrame.height / 2)
                    let minY = -scrollView.contentInset.top
                    let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
                    let targetOffset = min(maxY, max(minY, scrollView.contentOffset.y + (rowFrame.minY - wantTop)))
                    scrollView.contentOffset.y = targetOffset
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
                card.surfaceKind = .card
                card.layer.zPosition = 0
                card.layer.shadowOpacity = 0
                card.transform = .identity
            }
            holdLiftedCard = nil
            holdExerciseId = nil
            holdDidDrag = false

            if wasDragged {
                reorderController?.endExternalDrag { [weak self] in
                    self?.arranging = false
                    self?.renderAnimated()
                }
            } else if hadCard && gr.state == .ended {
                // Released without moving: stay in Arrange mode with grip handles + Done button
                openedId = nil
                arranging = true
                renderAnimated()
            }
        default: break
        }
    }

    private func makeExpandedCard(
        ex: Exercise, unit: WeightUnit, data: Training, records: [String: Double],
        lastSetText: (Int) -> String?, lastSetObj: (Int) -> TrainingSet?,
        suggested: (Int) -> SuggestedSets.Target?, bodyOnly: Bool, repsOnly: Bool, step: Double
    ) -> UIView {
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let cStack = UIStackView()
        cStack.axis = .vertical
        cStack.spacing = 0
        cStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(cStack)
        NSLayoutConstraint.activate([
            cStack.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s4),
            cStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
            cStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
            cStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        // Exercise header (swipe left to arm red X remove)
        let headerArmed = armedHeaderExId == ex.id
        let muscle = LiftDetection.shared.musclesFor(ex.name, choices: data.settings.lifts ?? [:]).first ?? "Exercise"
        let subText = ex.was.map { "Instead of \($0)" } ?? "\(muscle)\(Format.dot)Rest \(Format.duration(Double(data.settings.restSeconds)))"

        let headTitles = UIStackView(arrangedSubviews: [
            makeLabel(ex.name, font: Tokens.Font.t20),
            makeLabel(subText, font: Tokens.Font.t14, color: Tokens.Color.muted),
        ])
        headTitles.axis = .vertical
        headTitles.spacing = 2

        let headAction: ControlButton
        if headerArmed {
            headAction = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.regular, weight: .bold), flat: true, color: Tokens.Color.red)
            headAction.accessibilityLabel = "Remove \(ex.name)"
            headAction.addAction(UIAction { [weak self] _ in
                self?.armedHeaderExId = nil
                self?.removeExercise(ex)
            }, for: .touchUpInside)
        } else {
            headAction = ControlButton(icon: Tokens.symbol("ellipsis", size: Tokens.IconSize.regular), flat: true)
            headAction.accessibilityLabel = "\(ex.name) options"
            headAction.addAction(UIAction { [weak self] _ in self?.openExerciseOptions(ex, step: step) }, for: .touchUpInside)
        }

        let headRow = UIStackView(arrangedSubviews: [headTitles, headAction])
        headRow.axis = .horizontal
        headRow.alignment = .center
        headRow.spacing = Tokens.Space.s3
        let headerSwipe = SwipeArmHandler(view: headRow, allowHold: false, armed: { [weak self] in self?.armedHeaderExId == ex.id }, setArmed: { [weak self] on in
            self?.armedHeaderExId = on ? ex.id : nil
            self?.render()
        })
        swipeHandlers.append(headerSwipe)
        cStack.addArrangedSubview(headRow)

        // Column headers: Set | Last | kg/lb | Reps | RIR | Done
        cStack.addArrangedSubview(spacer(Tokens.Space.s4))
        cStack.addArrangedSubview(makeSetHeaderRow(unit: unit))
        cStack.addArrangedSubview(spacer(Tokens.Space.s2))

        // Set rows
        let labels = Sets.setLabels(ex.sets)
        let firstUndoneIdx = ex.sets.firstIndex(where: { !$0.done })
        let prKg = records[LiftDetection.shared.exerciseKey(ex.name)]

        let rowsStack = UIStackView()
        rowsStack.axis = .vertical
        rowsStack.spacing = Tokens.Space.s2
        cStack.addArrangedSubview(rowsStack)

        for (si, set) in ex.sets.enumerated() {
            let lbl = si < labels.count ? labels[si] : "\(si + 1)"
            let hint = set.done ? nil : suggested(si)
            let lastText = lastSetText(si)
            let lastObj = lastSetObj(si)
            let isNextSet = !set.done && firstUndoneIdx == si
            let rowView = makeSetRow(
                ex: ex, set: set, setIndex: si, label: lbl, isNext: isNextSet,
                lastText: lastText, lastObj: lastObj, hint: hint, unit: unit,
                bodyOnly: bodyOnly, repsOnly: repsOnly, step: step
            )
            rowsStack.addArrangedSubview(rowView)

            if set.done, let kg = set.kg, let pr = prKg, kg > pr {
                let badgeRow = UIStackView(arrangedSubviews: [
                    BadgeLabel(text: "New best"),
                    makeLabel("\(Format.displayWeight(kg, unit: unit)) \(unit.rawValue) beats \(Format.displayWeight(pr, unit: unit)) \(unit.rawValue)", font: Tokens.Font.t14, color: Tokens.Color.muted),
                    UIView(),
                ])
                badgeRow.axis = .horizontal
                badgeRow.alignment = .center
                badgeRow.spacing = Tokens.Space.s2
                rowsStack.addArrangedSubview(badgeRow)
            }
        }

        // + Add set link
        cStack.addArrangedSubview(spacer(Tokens.Space.s4))
        let addSetBtn = UIButton(type: .system)
        addSetBtn.setImage(Tokens.symbol("plus", size: Tokens.IconSize.small, weight: .semibold), for: .normal)
        addSetBtn.setTitle(" Add set", for: .normal)
        addSetBtn.titleLabel?.font = Tokens.Font.t14Strong
        addSetBtn.tintColor = Tokens.Color.green
        addSetBtn.heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
        addSetBtn.addAction(UIAction { _ in
            TrackStore.shared.commit { s in
                TrainingEngine.updateActiveExercise(s, exerciseId: ex.id) { cur in
                    var c = cur; c.sets = Sets.addSet(cur); return c
                }
            }
        }, for: .touchUpInside)
        cStack.addArrangedSubview(addSetBtn)

        return card
    }

    private func makeSetHeaderRow(unit: WeightUnit) -> UIView {
        let row = UIView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let cols: [(String, CGFloat?)] = [("Set", 24), ("Last", 48), (unit.rawValue, nil), ("Reps", nil), ("RIR", nil), ("Done", 44)]
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = Tokens.Space.s1
        stack.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: row.topAnchor),
            stack.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: row.trailingAnchor),
        ])
        var flexViews: [UIView] = []
        for (title, w) in cols {
            let l = makeLabel(title, font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
            l.textAlignment = .center
            if let w { l.widthAnchor.constraint(equalToConstant: w).isActive = true }
            else { flexViews.append(l) }
            stack.addArrangedSubview(l)
        }
        for i in 1..<flexViews.count {
            flexViews[i].widthAnchor.constraint(equalTo: flexViews[0].widthAnchor).isActive = true
        }
        return row
    }

    private func makeSetRow(
        ex: Exercise, set: TrainingSet, setIndex: Int, label: String, isNext: Bool,
        lastText: String?, lastObj: TrainingSet?, hint: SuggestedSets.Target?,
        unit: WeightUnit, bodyOnly: Bool, repsOnly: Bool, step: Double
    ) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s1
        row.accessibilityIdentifier = "setRow"

        let numLbl = makeLabel(label, font: Tokens.Font.t16Num, color: isNext ? Tokens.Color.green : Tokens.Color.text, lines: 1)
        numLbl.textAlignment = .center
        numLbl.widthAnchor.constraint(equalToConstant: 24).isActive = true
        row.addArrangedSubview(numLbl)

        // Last column (button if target exists -> Why sheet)
        let lastView: UIView
        if let hint, let lastObj {
            let btn = UIButton(type: .system)
            btn.setTitle(lastText ?? "–", for: .normal)
            btn.setTitleColor(Tokens.Color.muted, for: .normal)
            btn.titleLabel?.font = Tokens.Font.t12Num
            btn.titleLabel?.adjustsFontSizeToFitWidth = true
            btn.widthAnchor.constraint(equalToConstant: 48).isActive = true
            btn.heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
            btn.addAction(UIAction { [weak self] _ in
                self?.openWhySheet(ex: ex, label: label, last: lastObj, target: hint, step: step, repsOnly: repsOnly, unit: unit)
            }, for: .touchUpInside)
            lastView = btn
        } else {
            let l = makeLabel(lastText ?? "–", font: Tokens.Font.t12Num, color: Tokens.Color.muted, lines: 1)
            l.textAlignment = .center
            l.adjustsFontSizeToFitWidth = true
            l.widthAnchor.constraint(equalToConstant: 48).isActive = true
            lastView = l
        }
        row.addArrangedSubview(lastView)

        let kgField = SunkField(placeholder: hint.map { Format.displayWeight($0.kg, unit: unit) } ?? "", keyboard: .decimalPad, centered: true)
        kgField.text = Format.displayWeight(set.kg, unit: unit)
        kgField.accessibilityLabel = "\(unit.rawValue), set \(label)"

        let repsField = SunkField(placeholder: hint.map { "\($0.reps)" } ?? "", keyboard: .numberPad, centered: true)
        repsField.text = set.reps.map(String.init) ?? ""
        repsField.accessibilityLabel = "Reps, set \(label)"

        let rirField = SunkField(placeholder: "", keyboard: .numberPad, centered: true)
        rirField.text = set.rir.map(String.init) ?? ""
        rirField.accessibilityLabel = "Reps in reserve, set \(label)"

        row.addArrangedSubview(kgField)
        row.addArrangedSubview(repsField)
        row.addArrangedSubview(rirField)
        repsField.widthAnchor.constraint(equalTo: kgField.widthAnchor).isActive = true
        rirField.widthAnchor.constraint(equalTo: kgField.widthAnchor).isActive = true

        var rirTyped = false
        let autoLog = TrackStore.shared.state.settings.logSets != .manual

        func readInput(fillHint: Bool) -> SetInput {
            let w = (kgField.text ?? "").isEmpty && fillHint ? (kgField.placeholder ?? "") : (kgField.text ?? "")
            let r = (repsField.text ?? "").isEmpty && fillHint ? (repsField.placeholder ?? "") : (repsField.text ?? "")
            let i = rirField.text ?? ""
            return SetInput(weight: w, reps: r, rir: i)
        }

        func commitEdit(logs: Bool) {
            let typed = readInput(fillHint: false)
            let body = bodyOnly && (hint?.kg == nil || hint?.kg == 0)
            let beforeState = TrackStore.shared.state
            let parsedPreview = TrainingEngine.parseSetInput(set, input: typed, unit: unit, autoLog: logs, bodyweight: body)
            let newlyDone = !set.done && parsedPreview.done
            let undoneBefore = ex.sets.filter { !$0.done }.count
            let willCompleteExercise = newlyDone && undoneBefore == 1
            if newlyDone { self.justCompletedSetId = set.id }
            if willCompleteExercise {
                self.openedId = nil
                self.heldExerciseId = ex.id
            }
            TrackStore.shared.commit { state in
                let updated = TrainingEngine.updateActiveExercise(state, exerciseId: ex.id) { cur in
                    var c = cur
                    c.sets = cur.sets.map { $0.id == set.id ? TrainingEngine.parseSetInput($0, input: typed, unit: unit, autoLog: logs, bodyweight: body) : $0 }
                    return c
                }
                return self.applyRestAndAdapt(before: beforeState, after: updated, setId: set.id)
            }
            if willCompleteExercise {
                let exId = ex.id
                DispatchQueue.main.asyncAfter(deadline: .now() + Motion.standard + Motion.fast) { [weak self] in
                    guard let self, self.heldExerciseId == exId else { return }
                    self.heldExerciseId = nil
                    self.renderAnimated()
                    if let card = self.currentCardView {
                        let targetY = max(-self.scrollView.contentInset.top, card.frame.minY - self.headerContainer.bounds.height - Tokens.Space.s2)
                        self.scrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: true)
                    } else {
                        self.scrollView.setContentOffset(CGPoint(x: 0, y: -self.scrollView.contentInset.top), animated: true)
                    }
                }
            }
        }

        kgField.addAction(UIAction { _ in commitEdit(logs: autoLog && rirTyped) }, for: .editingDidEnd)
        repsField.addAction(UIAction { _ in commitEdit(logs: autoLog && rirTyped) }, for: .editingDidEnd)
        rirField.addAction(UIAction { _ in
            rirTyped = true
            let n = rirField.text ?? ""
            if autoLog && !n.isEmpty && n.allSatisfy(\.isNumber), let val = Int(n), val == 0 || val * 10 > Limits.rir {
                commitEdit(logs: true)
            }
        }, for: .editingChanged)
        rirField.addAction(UIAction { _ in commitEdit(logs: autoLog && rirTyped) }, for: .editingDidEnd)

        let armed = armedSetId == set.id
        let doneBtn: ControlButton
        if armed {
            doneBtn = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.regular, weight: .bold), flat: false, surface: .control, color: Tokens.Color.red, roundedSquare: true)
            doneBtn.accessibilityLabel = "Delete set \(label)"
            doneBtn.addAction(UIAction { [weak self] _ in
                self?.armedSetId = nil
                self?.removeSet(ex: ex, setId: set.id)
            }, for: .touchUpInside)
        } else {
            doneBtn = ControlButton(
                icon: Tokens.symbol("checkmark", size: Tokens.IconSize.regular, weight: .bold),
                surface: set.done ? .green : .control,
                color: set.done ? Tokens.Color.onGreen : Tokens.Color.muted,
                roundedSquare: true
            )
            doneBtn.accessibilityLabel = set.done ? "Set \(label) done" : "Mark set \(label) done"
            if set.done && set.id == justCompletedSetId {
                Motion.popIn(doneBtn)
            }
            doneBtn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                rirTyped = false
                let typed = readInput(fillHint: true)
                var read = TrainingEngine.typedSet(set, input: typed, unit: unit)
                if !set.done {
                    if bodyOnly && read.kg == nil { read.kg = 0 }
                    var empties: [SunkField] = []
                    if read.kg == nil { empties.append(kgField) }
                    if read.reps == nil { empties.append(repsField) }
                    if !empties.isEmpty {
                        // Empty weight or reps on check: turn red, shake, and focus (NO toast!)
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
                    if !set.done { self.justCompletedSetId = set.id }
                    if willCompleteExercise {
                        self.openedId = nil
                        self.heldExerciseId = ex.id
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
                        self.heldExerciseId = nil
                        self.justCompletedSetId = nil
                        throw failed
                    }
                    if willCompleteExercise {
                        let exId = ex.id
                        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.standard + Motion.fast) { [weak self] in
                            guard let self, self.heldExerciseId == exId else { return }
                            self.heldExerciseId = nil
                            self.renderAnimated()
                            if let card = self.currentCardView {
                                let targetY = max(-self.scrollView.contentInset.top, card.frame.minY - self.headerContainer.bounds.height - Tokens.Space.s2)
                                self.scrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: true)
                            } else {
                                self.scrollView.setContentOffset(CGPoint(x: 0, y: -self.scrollView.contentInset.top), animated: true)
                            }
                        }
                    }
                } catch {
                    ToastManager.shared.error(error.localizedDescription)
                }
            }, for: .touchUpInside)
        }
        row.addArrangedSubview(doneBtn)

        let swipe = SwipeArmHandler(view: row, armed: { [weak self] in self?.armedSetId == set.id }, setArmed: { [weak self] on in
            self?.armedSetId = on ? set.id : nil
            self?.render()
        })
        swipeHandlers.append(swipe)
        return row
    }

    private func applyRestAndAdapt(before: Training, after: Training, setId: String) -> Training {
        let wasDone = before.active?.exercises.flatMap(\.sets).first(where: { $0.id == setId })?.done ?? false
        let nowSet = after.active?.exercises.flatMap(\.sets).first(where: { $0.id == setId })
        guard !wasDone, let isSet = nowSet, isSet.done else { return after }
        Haptics.done()

        if after.settings.adapt == true, after.settings.suggest == true,
           let ex = after.active?.exercises.first(where: { $0.sets.contains(where: { $0.id == setId }) }),
           let at = ex.sets.firstIndex(where: { $0.id == setId }) {
            let rir = isSet.rir ?? SuggestedSets.aim
            let way: String? = rir <= SuggestedSets.hard ? "lighter" : (rir >= SuggestedSets.easy ? "heavier" : nil)
            if let way, ex.sets.enumerated().contains(where: { $0.offset > at && !$0.element.done && $0.element.kg == nil }) {
                ToastManager.shared.toast("Next sets \(way).")
            }
        }
        var next = after
        next.restUntil = nowMs() + Int64(after.settings.restSeconds) * 1000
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
            self?.renderAnimated()
        }, for: .touchUpInside)
        card1.addRow(arrRow)

        let renRow = ListRowButton(title: "Rename workout", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
        renRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismiss(animated: true) { self?.openRenameSheet() }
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
            // Stack AskSheet directly above options sheet (PWA behavior: no 500ms dead wait)
            presentAsk(from: sheet, title: "Discard this workout?", message: "Logged sets won’t be saved.", action: "Discard workout", danger: true, immediateConfirm: true) { yes in
                guard yes, let kept = TrackStore.shared.state.active else { return }
                self.isExiting = true
                TrackStore.shared.commit { s in var n = s; n.active = nil; n.restUntil = nil; return n }
                // Dismiss both sheets and pop immediately so there is zero serial delay
                self.dismiss(animated: true)
                self.navigationController?.popToRootViewController(animated: true)
                ToastManager.shared.offerUndo("Workout discarded.") {
                    guard TrackStore.shared.state.active == nil else { return false }
                    TrackStore.shared.commit { s in var n = s; n.active = kept; return n }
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
        let kgStr = { (n: Double) in "\(Format.displayWeight(n, unit: unit)) \(unit.rawValue)" }
        let baseTarget = SuggestedSets.suggestedSet(last: last, step: step, shift: 0, bodyOnly: repsOnly)!
        let shift = target.kg - baseTarget.kg
        let rule = SuggestedSets.nextRule(last: last, held: repsOnly && last.kg == 0)
        let ruleText: String
        switch rule {
        case .weight: ruleText = "\(last.reps!) reps: +\(kgStr(step)), \(SuggestedSets.bottom) reps"
        case .rep: ruleText = "\((last.rir ?? 0) < SuggestedSets.aim || (last.reps ?? 0) < SuggestedSets.top ? "RIR \(last.rir ?? 0)" : "\(last.reps!) reps"): one more rep"
        case .same: ruleText = "RIR \(last.rir ?? 0): same again"
        }

        card.addRow(ListRowButton(title: "Last time", value: "\(kgStr(last.kg!)) × \(last.reps!)\(Format.dot)RIR \(last.rir ?? 0)"))
        card.addRow(ListRowButton(title: "Rule", value: ruleText))
        if abs(shift) > 0.001 {
            card.addRow(ListRowButton(title: "Today", value: "Earlier sets: \(shift > 0 ? "+" : "−")\(kgStr(abs(shift)))"))
        }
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

        let swapRow = ListRowButton(title: "Swap exercise", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
        swapRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismiss(animated: true) { self?.openSwapPicker(ex) }
        }, for: .touchUpInside)
        card1.addRow(swapRow)

        let sidesRow = ListRowButton(title: "Sides", value: Sets.sidesMode(ex).label)
        sidesRow.addAction(UIAction { [weak sidesRow] _ in
            TrackStore.shared.commit { s in
                TrainingEngine.updateActiveExercise(s, exerciseId: ex.id, Sets.cycleSides)
            }
            if let updated = TrackStore.shared.state.active?.exercises.first(where: { $0.id == ex.id }) {
                sidesRow?.valueLabel.text = Sets.sidesMode(updated).label
            }
        }, for: .touchUpInside)
        card1.addRow(sidesRow)

        if data.settings.suggest == true {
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
                let updatedStep = TrackStore.shared.state.settings.steps?[key] ?? SuggestedSets.weightStep(sessions: TrackStore.shared.state.sessions, name: ex.name)
                let autoNow = TrackStore.shared.state.settings.steps?[key] == nil
                stepRow?.valueLabel.text = "\(autoNow ? "Auto\(Format.dot)" : "")\(Format.displayWeight(updatedStep, unit: unit)) \(unit.rawValue)"
            }, for: .touchUpInside)
            card1.addRow(stepRow)
        }

        let card2 = CardGroupView(inSheet: true)
        let remLast = ListRowButton(title: "Remove last set", trailingIcon: Tokens.symbol("minus", size: Tokens.IconSize.small))
        remLast.isEnabled = Sets.setCount(ex.sets) >= 2
        remLast.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismiss(animated: true) {
                if let lastId = Sets.lastGroup(ex).first?.id { self?.removeSet(ex: ex, setId: lastId) }
            }
        }, for: .touchUpInside)
        card2.addRow(remLast)

        let remEx = ListRowButton(title: "Remove exercise", danger: true, trailingIcon: Tokens.symbol("trash", size: Tokens.IconSize.small))
        remEx.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismiss(animated: true) { self?.removeExercise(ex) }
        }, for: .touchUpInside)
        card2.addRow(remEx)

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card1)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card2)
        present(sheet, animated: true)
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
