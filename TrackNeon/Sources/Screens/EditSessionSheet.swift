import UIKit

/// Edit a finished workout from History: 1:1 layout and gestures with WorkoutViewController & ExerciseCardView
/// (< | Title + meta | green Save pill, numbered TileRingView closed cards, open header with top-right ...,
/// Set | kg | Reps | RIR | Done grid where swipe-left swaps ✓ -> red × without shifting columns, centered + Add set,
/// smooth Motion.glideList animations, and Undo on set remove, exercise remove, and Save).
final class EditSessionSheetController: UIViewController, UIScrollViewDelegate, SwipeBackGuard {
    private let sessionId: String
    private let sessionName: String
    private let durationMinutes: Int
    private let unit: WeightUnit = TrackStore.shared.state.settings.unit
    private let original: [Exercise]
    private var exercises: [Exercise]
    private var texts: [String: SetInput] = [:]
    private var originalTexts: [String: SetInput] = [:]
    private var fields: [String: (weight: SunkField, reps: SunkField, rir: SunkField)] = [:]

    private let headerContainer = UIView()
    private let backBtn = ControlButton(icon: Tokens.symbol("chevron.left", size: Tokens.IconSize.medium, weight: .semibold))
    private let titleNameLabel = makeLabel("", font: Tokens.Font.t16, lines: 1)
    private let metaLabel = makeLabel("", font: Tokens.Font.t14Num, color: Tokens.Color.muted, lines: 1)
    private let saveBtn = PillButton(style: .primaryCompact, title: "Save")
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    let errorLabel = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
    private lazy var errorBox: UIStackView = {
        let s = UIStackView(arrangedSubviews: [errorLabel, spacer(Tokens.Space.s3)])
        s.axis = .vertical
        s.spacing = 0
        s.isHidden = true
        return s
    }()
    private var pinBehavior: PinHeaderBehavior!

    private struct CardSlot {
        let closedBtn: UIView
        let inner: UIView
        let height: NSLayoutConstraint

        func targetHeight(open: Bool, width: CGFloat) -> CGFloat {
            let target = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
            let h = (open ? inner : closedBtn).systemLayoutSizeFitting(
                target,
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height
            return ceil(open ? h : max(Tokens.Size.control + 2 * Tokens.Space.s3, h))
        }
    }

    private var openedExId: String?
    private var cardSlots: [String: CardSlot] = [:]
    private var cardAnimator: UIViewPropertyAnimator?
    private var lastLayoutWidth: CGFloat = 0
    private var armedHeaderExId: String?
    private var headerArmUpdaters: [String: (Bool) -> Void] = [:]
    private var armedSetId: String?
    private var setArmUpdaters: [String: (Bool) -> Void] = [:]
    private var swipeHandlers: [SwipeArmHandler] = []

    // Floating Keyboard Next / Done pill (matches WorkoutViewController)
    let kbPill = GradientSurfaceView(kind: .float, circular: true)
    let kbNextBtn = PillButton(style: .secondary, title: "Next")
    let kbDoneBtn = PillButton(style: .primaryCompact, title: "Done")
    private var kbBottomConstraint: NSLayoutConstraint!
    var keyboardHeight: CGFloat = 0

    private var errorText = "" {
        didSet {
            errorLabel.text = errorText
            errorBox.isHidden = errorText.isEmpty
        }
    }

    init(session: Session) {
        self.sessionId = session.id
        self.sessionName = session.name
        self.durationMinutes = Metrics.sessionMinutes(session)
        self.original = session.exercises
        self.exercises = session.exercises
        self.openedExId = session.exercises.first?.id
        super.init(nibName: nil, bundle: nil)
        for ex in session.exercises {
            for set in ex.sets { texts[set.id] = Self.text(for: set, unit: unit) }
        }
        originalTexts = texts
    }

    required init?(coder: NSCoder) { fatalError() }

    private var hasUnsavedChanges: Bool {
        exercises != original || texts.contains { !Self.same($0.value, originalTexts[$0.key]) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.keyboardDismissMode = .interactive
        scrollView.delegate = self
        view.addSubview(scrollView)

        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        setupHeader()
        setupKeyboardPill()

        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: view.topAnchor),
            headerContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -(Tokens.Size.dockBottom + 3 * Tokens.Space.s4 + Tokens.Size.scrollTail)),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(activeFieldChanged(_:)), name: .trackTypingChanged, object: nil)
        render(animated: false)
    }

    private func setupKeyboardPill() {
        kbPill.translatesAutoresizingMaskIntoConstraints = false
        kbPill.isHidden = true
        view.addSubview(kbPill)

        kbNextBtn.addAction(UIAction { [weak self] _ in
            Haptics.tap()
            SunkField.activeField?.onNextField?()
            self?.updateKeyboardPill()
        }, for: .touchUpInside)

        kbDoneBtn.addAction(UIAction { [weak self] _ in
            Haptics.tap()
            self?.view.endEditing(true)
        }, for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [kbNextBtn, kbDoneBtn])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s2
        row.translatesAutoresizingMaskIntoConstraints = false
        kbPill.addSubview(row)

        kbBottomConstraint = kbPill.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Tokens.Size.dockBottom)
        NSLayoutConstraint.activate([
            kbPill.heightAnchor.constraint(equalToConstant: Tokens.Size.nav),
            kbPill.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Tokens.Space.s4),
            kbPill.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: Tokens.Space.s4),
            kbBottomConstraint,
            row.leadingAnchor.constraint(equalTo: kbPill.leadingAnchor, constant: Tokens.Space.s2),
            row.trailingAnchor.constraint(equalTo: kbPill.trailingAnchor, constant: -Tokens.Space.s2),
            row.centerYAnchor.constraint(equalTo: kbPill.centerYAnchor),
        ])
    }

    func updateKeyboardPill() {
        let isTyping = keyboardHeight > 0 && SunkField.activeField != nil
        kbPill.isHidden = !isTyping
        kbNextBtn.isHidden = SunkField.activeField?.onNextField == nil
    }

    private func setupHeader() {
        headerContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerContainer)

        let headerFade = TopFadeView()
        headerFade.translatesAutoresizingMaskIntoConstraints = false
        headerFade.isUserInteractionEnabled = false
        headerContainer.addSubview(headerFade)
        NSLayoutConstraint.activate([
            headerFade.topAnchor.constraint(equalTo: headerContainer.topAnchor),
            headerFade.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            headerFade.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
            headerFade.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),
        ])

        backBtn.accessibilityLabel = "Back"
        backBtn.addAction(UIAction { [weak self] _ in self?.handleBack() }, for: .touchUpInside)

        titleNameLabel.text = sessionName
        titleNameLabel.textAlignment = .center
        metaLabel.textAlignment = .center

        let titleStack = UIStackView(arrangedSubviews: [titleNameLabel, metaLabel])
        titleStack.axis = .vertical
        titleStack.alignment = .center
        titleStack.spacing = Tokens.Size.hairline
        titleStack.translatesAutoresizingMaskIntoConstraints = false

        saveBtn.addAction(UIAction { [weak self] _ in self?.save() }, for: .touchUpInside)

        let headBar = UIView()
        headBar.translatesAutoresizingMaskIntoConstraints = false
        for sub in [backBtn, titleStack, saveBtn] {
            sub.translatesAutoresizingMaskIntoConstraints = false
            headBar.addSubview(sub)
        }
        headerContainer.addSubview(headBar)

        NSLayoutConstraint.activate([
            headBar.topAnchor.constraint(equalTo: headerContainer.safeAreaLayoutGuide.topAnchor, constant: Tokens.Space.s4),
            headBar.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor, constant: -Tokens.Space.s4),
            headBar.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: Tokens.Space.s4),
            headBar.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -Tokens.Space.s4),
            headBar.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.control),

            backBtn.leadingAnchor.constraint(equalTo: headBar.leadingAnchor),
            backBtn.centerYAnchor.constraint(equalTo: headBar.centerYAnchor),

            saveBtn.trailingAnchor.constraint(equalTo: headBar.trailingAnchor),
            saveBtn.centerYAnchor.constraint(equalTo: headBar.centerYAnchor),

            titleStack.centerXAnchor.constraint(equalTo: headBar.centerXAnchor),
            titleStack.centerYAnchor.constraint(equalTo: headBar.centerYAnchor),
            titleStack.leadingAnchor.constraint(greaterThanOrEqualTo: backBtn.trailingAnchor, constant: Tokens.Space.s2),
            titleStack.trailingAnchor.constraint(lessThanOrEqualTo: saveBtn.leadingAnchor, constant: -Tokens.Space.s2),
        ])
        pinBehavior = PinHeaderBehavior(header: headerContainer)
    }

    private var cardWidth: CGFloat { max(200, scrollView.bounds.width - 2 * Tokens.Space.s4) }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        pinBehavior.syncTopInset(for: scrollView)
        let innerW = max(0, scrollView.bounds.width - 2 * Tokens.Space.s4)
        if innerW > 0 && abs(innerW - lastLayoutWidth) > 0.5 {
            lastLayoutWidth = innerW
            for (id, slot) in cardSlots {
                slot.height.constant = slot.targetHeight(open: openedExId == id, width: innerW)
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        ToastManager.shared.setBottomBarHeight(0)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidScroll(scrollView) }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { pinBehavior.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate) }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidEndDecelerating(scrollView) }

    @objc private func activeFieldChanged(_ note: Notification) {
        updateKeyboardPill()
        if keyboardHeight > 0, let field = note.object as? SunkField, field.isFirstResponder {
            let rect = field.convert(field.bounds, to: scrollView).insetBy(dx: 0, dy: -(Tokens.Space.s4 + Tokens.Size.nav))
            scrollView.scrollRectToVisible(rect, animated: true)
        }
    }

    @objc private func keyboardChanged(_ note: Notification) {
        guard let endFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let frameInView = view.convert(endFrame, from: nil)
        keyboardHeight = max(0, view.bounds.maxY - frameInView.minY)
        kbBottomConstraint.constant = -(keyboardHeight > 0 ? keyboardHeight + Tokens.Space.s2 : Tokens.Size.dockBottom)
        scrollView.contentInset.bottom = keyboardHeight > 0 ? (keyboardHeight + Tokens.Size.nav + Tokens.Space.s4) : 0
        scrollView.verticalScrollIndicatorInsets.bottom = scrollView.contentInset.bottom
        let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? Motion.fast
        let curveRaw = (note.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7
        let opts = UIView.AnimationOptions(rawValue: (curveRaw << 16) | UIView.AnimationOptions.beginFromCurrentState.rawValue)
        updateKeyboardPill()
        if duration > 0 && !Motion.isReduced {
            UIView.animate(withDuration: duration, delay: 0, options: opts) { self.view.layoutIfNeeded() }
        } else {
            view.layoutIfNeeded()
        }
        if keyboardHeight > 0, let field = SunkField.activeField, field.isFirstResponder {
            let rect = field.convert(field.bounds, to: scrollView).insetBy(dx: 0, dy: -(Tokens.Space.s4 + Tokens.Size.nav))
            scrollView.scrollRectToVisible(rect, animated: true)
        }
    }

    func shouldAllowSwipeBack() -> Bool {
        guard hasUnsavedChanges else { return true }
        handleBack()
        return false
    }

    private func handleBack() {
        view.endEditing(true)
        guard hasUnsavedChanges else {
            navigationController?.popViewController(animated: true)
            return
        }
        presentAsk(from: self, title: "Discard changes?", message: "Your edits won’t be saved.", action: "Discard changes", danger: true) { [weak self] yes in
            if yes { self?.navigationController?.popViewController(animated: true) }
        }
    }

    private static func text(for set: TrainingSet, unit: WeightUnit) -> SetInput {
        SetInput(
            weight: Format.displayWeight(set.kg, unit: unit),
            reps: set.reps.map(String.init) ?? "",
            rir: set.rir.map(String.init) ?? ""
        )
    }

    private static func same(_ a: SetInput?, _ b: SetInput?) -> Bool {
        a?.weight == b?.weight && a?.reps == b?.reps && a?.rir == b?.rir
    }

    private func updateMeta() {
        let totalSets = Sets.plannedCount(exercises)
        let durText = Format.hoursMinutes(durationMinutes)
        metaLabel.text = "\(Format.plural(totalSets, "set"))\(Format.dot)\(durText)"
    }

    private func render(animated: Bool) {
        cardAnimator?.stopAnimation(true)
        cardAnimator = nil
        updateMeta()
        let rebuild = {
            self.stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            self.fields = [:]
            self.cardSlots = [:]
            self.armedHeaderExId = nil
            self.headerArmUpdaters = [:]
            self.armedSetId = nil
            self.setArmUpdaters = [:]
            self.swipeHandlers = []

            self.stack.addArrangedSubview(self.errorBox)
            self.errorBox.isHidden = self.errorText.isEmpty

            let list = UIStackView()
            list.axis = .vertical
            list.spacing = Tokens.Space.s3

            for (ei, ex) in self.exercises.enumerated() {
                list.addArrangedSubview(self.makeExerciseCard(ex, index: ei))
            }
            self.stack.addArrangedSubview(list)

            self.stack.addArrangedSubview(spacer(Tokens.Space.s3))
            let addExBtn = PillButton(style: .secondary, title: "Add exercise", icon: Tokens.symbol("plus", size: Tokens.IconSize.medium), wide: true)
            addExBtn.addAction(UIAction { [weak self] _ in
                self?.present(PickerSheetController { name in self?.addExercise(name) }, animated: true)
            }, for: .touchUpInside)
            self.stack.addArrangedSubview(addExBtn)
        }

        if animated && !Motion.isReduced {
            UIView.performWithoutAnimation {
                rebuild()
                self.stack.layoutIfNeeded()
            }
            Motion.animate(Motion.standard) {
                self.scrollView.layoutIfNeeded()
            }
        } else {
            rebuild()
        }
    }

    private func makeExerciseCard(_ ex: Exercise, index ei: Int) -> UIView {
        let isOpen = openedExId == ex.id
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        card.clipsToBounds = true
        card.accessibilityIdentifier = "editEx.\(ex.id)"

        // Closed view — 1:1 with ExerciseCardView (numbered TileRingView, title + muted detail, chevron.down)
        let closedBtn = UIControl()
        closedBtn.translatesAutoresizingMaskIntoConstraints = false
        closedBtn.addAction(UIAction { [weak self] _ in self?.toggleExercise(ex.id) }, for: .touchUpInside)

        let tile = TileRingView()
        tile.configure(number: ei + 1, progress: 0, isCurrent: false)
        tile.isUserInteractionEnabled = false

        let best = Sets.bestSet(ex.sets)
        let setCountStr = Format.plural(Sets.setCount(ex.sets), "set")
        let detailText = best.map { "\(setCountStr)\(Format.dot)\(Format.setText(kg: $0.kg, reps: $0.reps, unit: unit))" } ?? setCountStr
        let titles = UIStackView(arrangedSubviews: [
            makeLabel(ex.name, font: Tokens.Font.t16),
            makeLabel(detailText, font: Tokens.Font.t14, color: Tokens.Color.muted, lines: 1),
        ])
        titles.axis = .vertical
        titles.spacing = Tokens.Space.tight
        titles.isUserInteractionEnabled = false

        let chev = UIImageView(image: Tokens.symbol("chevron.down", size: Tokens.IconSize.medium, weight: .semibold))
        chev.tintColor = Tokens.Color.muted
        chev.setContentHuggingPriority(.required, for: .horizontal)

        let closedRow = UIStackView(arrangedSubviews: [tile, titles, chev])
        closedRow.axis = .horizontal
        closedRow.alignment = .center
        closedRow.spacing = Tokens.Space.s3
        closedRow.isUserInteractionEnabled = false
        closedRow.translatesAutoresizingMaskIntoConstraints = false
        closedBtn.addSubview(closedRow)
        card.addSubview(closedBtn)
        NSLayoutConstraint.activate([
            closedBtn.topAnchor.constraint(equalTo: card.topAnchor),
            closedBtn.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            closedBtn.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            closedBtn.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.control + 2 * Tokens.Space.s3),
            closedRow.topAnchor.constraint(equalTo: closedBtn.topAnchor, constant: Tokens.Space.s3),
            closedRow.bottomAnchor.constraint(equalTo: closedBtn.bottomAnchor, constant: -Tokens.Space.s3),
            closedRow.leadingAnchor.constraint(equalTo: closedBtn.leadingAnchor, constant: Tokens.Space.s4),
            closedRow.trailingAnchor.constraint(equalTo: closedBtn.trailingAnchor, constant: -Tokens.Space.s4),
        ])
        closedBtn.isHidden = isOpen
        closedBtn.alpha = isOpen ? 0 : 1
        closedBtn.isUserInteractionEnabled = !isOpen

        // Open view — 1:1 with ExerciseCardView (t20 title + muscle subtitle + top-right ..., Set|kg|Reps|RIR|Done, centered + Add set)
        let inner = UIStackView()
        inner.translatesAutoresizingMaskIntoConstraints = false
        inner.axis = .vertical
        inner.spacing = Tokens.Space.s2
        inner.isLayoutMarginsRelativeArrangement = true
        inner.layoutMargins = UIEdgeInsets(top: Tokens.Space.s4, left: Tokens.Space.s4, bottom: Tokens.Space.s3, right: Tokens.Space.s4)

        let muscle = LiftDetection.shared.musclesFor(ex.name, choices: TrackStore.shared.state.settings.lifts ?? [:]).first
        let subText = muscle.map { "\($0)\(Format.dot)\(setCountStr)" } ?? setCountStr

        let headTap = UIControl()
        let headTitles = UIStackView(arrangedSubviews: [
            makeLabel(ex.name, font: Tokens.Font.t20),
            makeLabel(subText, font: Tokens.Font.t14, color: Tokens.Color.muted),
        ])
        headTitles.axis = .vertical
        headTitles.spacing = Tokens.Space.tight
        headTitles.isUserInteractionEnabled = false
        headTitles.translatesAutoresizingMaskIntoConstraints = false
        headTap.addSubview(headTitles)
        headTap.addAction(UIAction { [weak self] _ in self?.toggleExercise(ex.id) }, for: .touchUpInside)
        NSLayoutConstraint.activate([
            headTitles.topAnchor.constraint(equalTo: headTap.topAnchor),
            headTitles.bottomAnchor.constraint(equalTo: headTap.bottomAnchor),
            headTitles.leadingAnchor.constraint(equalTo: headTap.leadingAnchor),
            headTitles.trailingAnchor.constraint(equalTo: headTap.trailingAnchor),
        ])

        let moreBtn = ControlButton(icon: Tokens.symbol("ellipsis", size: Tokens.IconSize.regular), flat: true)
        moreBtn.accessibilityLabel = "Exercise options for \(ex.name)"
        moreBtn.addAction(UIAction { [weak self] _ in self?.openExerciseOptions(ex, index: ei) }, for: .touchUpInside)

        let remExBtn = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.regular, weight: .bold), flat: true, color: Tokens.Color.red)
        remExBtn.accessibilityLabel = "Remove \(ex.name)"
        remExBtn.isHidden = true
        remExBtn.addAction(UIAction { [weak self] _ in
            self?.setArmedHeader(nil)
            self?.removeExercise(at: ei)
        }, for: .touchUpInside)

        let headAction = UIView()
        headAction.translatesAutoresizingMaskIntoConstraints = false
        headAction.addSubview(moreBtn)
        headAction.addSubview(remExBtn)
        NSLayoutConstraint.activate([
            headAction.widthAnchor.constraint(equalToConstant: Tokens.Size.control),
            headAction.heightAnchor.constraint(equalToConstant: Tokens.Size.control),
            moreBtn.centerXAnchor.constraint(equalTo: headAction.centerXAnchor),
            moreBtn.centerYAnchor.constraint(equalTo: headAction.centerYAnchor),
            remExBtn.centerXAnchor.constraint(equalTo: headAction.centerXAnchor),
            remExBtn.centerYAnchor.constraint(equalTo: headAction.centerYAnchor),
        ])

        let headRow = UIStackView(arrangedSubviews: [headTap, headAction])
        headRow.axis = .horizontal
        headRow.alignment = .top
        headRow.spacing = Tokens.Space.s2
        inner.addArrangedSubview(headRow)
        inner.setCustomSpacing(Tokens.Space.s3, after: headRow)

        headerArmUpdaters[ex.id] = { [weak moreBtn, weak remExBtn] on in
            moreBtn?.isHidden = on
            remExBtn?.isHidden = !on
            if on, let remExBtn { Motion.popIn(remExBtn) }
        }
        swipeHandlers.append(SwipeArmHandler(view: headRow, allowHold: false, armed: { [weak self] in self?.armedHeaderExId == ex.id }, setArmed: { [weak self] on in
            self?.setArmedHeader(on ? ex.id : nil)
        }))

        inner.addArrangedSubview(columnHeader())

        let labels = Sets.setLabels(ex.sets)
        for (si, set) in ex.sets.enumerated() {
            let label = si < labels.count ? labels[si] : "\(si + 1)"
            inner.addArrangedSubview(makeSetRow(set, label: label, exerciseIndex: ei))
        }
        let orderedFields: [SunkField] = ex.sets.flatMap { set -> [SunkField] in
            guard let f = fields[set.id] else { return [] }
            return [f.weight, f.reps, f.rir]
        }
        for i in orderedFields.indices {
            let nextField = i + 1 < orderedFields.count ? orderedFields[i + 1] : nil
            orderedFields[i].onNextField = nextField.map { nf in { [weak nf] in nf?.becomeFirstResponder() } }
        }

        // Centered + Add set — 1:1 with ExerciseCardView
        let addBtn = UIButton(type: .system)
        addBtn.setImage(Tokens.symbol("plus", size: Tokens.IconSize.small, weight: .semibold), for: .normal)
        addBtn.setTitle(" Add set", for: .normal)
        addBtn.titleLabel?.font = Tokens.Font.t14Strong
        addBtn.tintColor = Tokens.Color.green
        addBtn.heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
        addBtn.addAction(UIAction { [weak self] _ in self?.addSet(to: ei) }, for: .touchUpInside)
        if let lastRow = inner.arrangedSubviews.last { inner.setCustomSpacing(Tokens.Space.s3, after: lastRow) }
        inner.addArrangedSubview(addBtn)

        inner.isHidden = !isOpen
        inner.alpha = isOpen ? 1 : 0
        inner.isUserInteractionEnabled = isOpen
        card.addSubview(inner)
        let heightConstraint = card.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: card.topAnchor),
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            heightConstraint,
        ])

        let slot = CardSlot(closedBtn: closedBtn, inner: inner, height: heightConstraint)
        heightConstraint.constant = slot.targetHeight(open: isOpen, width: cardWidth)
        cardSlots[ex.id] = slot
        return card
    }

    private func toggleExercise(_ id: String) {
        view.endEditing(true)
        setArmedHeader(nil)
        setArmedSet(nil)
        cardAnimator?.stopAnimation(true)
        cardAnimator = nil

        let prev = openedExId
        let next = (prev == id) ? nil : id
        openedExId = next

        let w = cardWidth
        // Heal any previously interrupted card that isn't part of this toggle
        for (slotId, slot) in cardSlots where slotId != prev && slotId != next {
            let isOpen = (slotId == next)
            slot.height.constant = slot.targetHeight(open: isOpen, width: w)
            slot.closedBtn.isHidden = isOpen
            slot.closedBtn.alpha = isOpen ? 0 : 1
            slot.inner.isHidden = !isOpen
            slot.inner.alpha = isOpen ? 1 : 0
        }
        let prevSlot = prev.flatMap { cardSlots[$0] }
        let nextSlot = next.flatMap { cardSlots[$0] }
        let prevTarget = prevSlot?.targetHeight(open: false, width: w)
        let nextTarget = nextSlot?.targetHeight(open: true, width: w)

        var maxDist: CGFloat = 0
        if let prevSlot, let prevTarget { maxDist = max(maxDist, abs(prevTarget - prevSlot.height.constant)) }
        if let nextSlot, let nextTarget { maxDist = max(maxDist, abs(nextTarget - nextSlot.height.constant)) }

        prevSlot?.closedBtn.isUserInteractionEnabled = true
        prevSlot?.inner.isUserInteractionEnabled = false
        nextSlot?.closedBtn.isUserInteractionEnabled = false
        nextSlot?.inner.isUserInteractionEnabled = true

        if Motion.isReduced || maxDist < 1 {
            if let prevSlot, let prevTarget {
                prevSlot.height.constant = prevTarget
                prevSlot.closedBtn.isHidden = false
                prevSlot.closedBtn.alpha = 1
                prevSlot.inner.isHidden = true
                prevSlot.inner.alpha = 0
            }
            if let nextSlot, let nextTarget {
                nextSlot.height.constant = nextTarget
                nextSlot.closedBtn.isHidden = true
                nextSlot.closedBtn.alpha = 0
                nextSlot.inner.isHidden = false
                nextSlot.inner.alpha = 1
            }
            scrollView.layoutIfNeeded()
        } else {
            // Match WorkoutViewController.layoutCards: keep both views visible during the paced glide so they cross-fade cleanly
            for slot in [prevSlot, nextSlot].compactMap({ $0 }) {
                slot.closedBtn.isHidden = false
                slot.inner.isHidden = false
            }
            cardAnimator = Motion.animate(Motion.paced(maxDist)) {
                if let prevSlot, let prevTarget {
                    prevSlot.height.constant = prevTarget
                    prevSlot.closedBtn.alpha = 1
                    prevSlot.inner.alpha = 0
                }
                if let nextSlot, let nextTarget {
                    nextSlot.height.constant = nextTarget
                    nextSlot.closedBtn.alpha = 0
                    nextSlot.inner.alpha = 1
                }
                self.scrollView.layoutIfNeeded()
            } completion: { [weak self] in
                prevSlot?.closedBtn.isHidden = false
                prevSlot?.inner.isHidden = true
                nextSlot?.closedBtn.isHidden = true
                nextSlot?.inner.isHidden = false
                self?.cardAnimator = nil
            }
        }
    }

    private func makeSetRow(_ set: TrainingSet, label: String, exerciseIndex ei: Int) -> UIView {
        let typed = texts[set.id] ?? Self.text(for: set, unit: unit)
        let setId = set.id

        let wField = SunkField(placeholder: "", keyboard: .decimalPad, centered: true)
        wField.text = typed.weight
        wField.accessibilityLabel = "\(unit.rawValue), set \(label)"
        wField.addAction(UIAction { [weak self, weak wField] _ in
            self?.texts[setId]?.weight = wField?.text ?? ""
        }, for: .editingChanged)

        let rField = SunkField(placeholder: "", keyboard: .numberPad, centered: true)
        rField.text = typed.reps
        rField.accessibilityLabel = "Reps, set \(label)"
        rField.addAction(UIAction { [weak self, weak rField] _ in
            self?.texts[setId]?.reps = rField?.text ?? ""
        }, for: .editingChanged)

        let rirField = SunkField(placeholder: "", keyboard: .numberPad, centered: true)
        rirField.text = typed.rir
        rirField.accessibilityLabel = "Reps in reserve, set \(label)"
        rirField.addAction(UIAction { [weak self, weak rirField] _ in
            self?.texts[setId]?.rir = rirField?.text ?? ""
        }, for: .editingChanged)

        let idxLbl = makeLabel(label, font: Tokens.Font.t16Num, lines: 1)
        idxLbl.textAlignment = .center
        idxLbl.widthAnchor.constraint(equalToConstant: Tokens.Size.colSet).isActive = true

        // Fixed colDone slot: shows green ✓ normally, swaps in-place to red × on swipe-left (zero column shift!)
        let checkBtn = ControlButton(icon: Tokens.symbol("checkmark", size: Tokens.IconSize.regular, weight: .bold), surface: .green, color: Tokens.Color.onGreen, roundedSquare: true)
        checkBtn.isUserInteractionEnabled = false

        let removeBtn = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.regular, weight: .bold), surface: .control, color: Tokens.Color.red, roundedSquare: true)
        removeBtn.accessibilityLabel = "Delete set \(label)"
        removeBtn.isHidden = true
        removeBtn.addAction(UIAction { [weak self] _ in
            self?.setArmedSet(nil)
            self?.removeSet(setId, from: ei)
        }, for: .touchUpInside)

        let actionBox = UIView()
        actionBox.translatesAutoresizingMaskIntoConstraints = false
        for btn in [checkBtn, removeBtn] {
            btn.translatesAutoresizingMaskIntoConstraints = false
            actionBox.addSubview(btn)
            NSLayoutConstraint.activate([
                btn.topAnchor.constraint(equalTo: actionBox.topAnchor),
                btn.bottomAnchor.constraint(equalTo: actionBox.bottomAnchor),
                btn.leadingAnchor.constraint(equalTo: actionBox.leadingAnchor),
                btn.trailingAnchor.constraint(equalTo: actionBox.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            actionBox.widthAnchor.constraint(equalToConstant: Tokens.Size.colDone),
            actionBox.heightAnchor.constraint(equalToConstant: Tokens.Size.control),
        ])

        let row = UIStackView(arrangedSubviews: [idxLbl, wField, rField, rirField, actionBox])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s1
        row.accessibilityIdentifier = "editSet.\(setId)"
        rField.widthAnchor.constraint(equalTo: wField.widthAnchor).isActive = true
        rirField.widthAnchor.constraint(equalTo: wField.widthAnchor).isActive = true
        fields[setId] = (wField, rField, rirField)

        setArmUpdaters[setId] = { [weak checkBtn, weak removeBtn] on in
            checkBtn?.isHidden = on
            removeBtn?.isHidden = !on
            if on, let removeBtn { Motion.popIn(removeBtn) }
        }

        swipeHandlers.append(SwipeArmHandler(view: row, armed: { [weak self] in self?.armedSetId == setId }, setArmed: { [weak self] on in
            self?.setArmedSet(on ? setId : nil)
        }))
        return row
    }

    private func setArmedHeader(_ id: String?) {
        let prev = armedHeaderExId
        guard prev != id else { return }
        armedHeaderExId = id
        if let prev { headerArmUpdaters[prev]?(false) }
        if let id { headerArmUpdaters[id]?(true) }
    }

    private func setArmedSet(_ id: String?) {
        let prev = armedSetId
        guard prev != id else { return }
        armedSetId = id
        if let prev { setArmUpdaters[prev]?(false) }
        if let id { setArmUpdaters[id]?(true) }
    }

    private func columnHeader() -> UIView {
        SetColumnHeaderView(unit: unit, includeLast: false)
    }

    private func openExerciseOptions(_ ex: Exercise, index ei: Int) {
        view.endEditing(true)
        let sheet = TrackSheetController(title: ex.name)
        let card = CardGroupView(inSheet: true)
        let rename = ListRowButton(title: "Rename exercise", trailingIcon: Tokens.symbol("pencil", size: Tokens.IconSize.small))
        rename.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismissQuickly { self?.openRename(ex) }
        }, for: .touchUpInside)
        card.addRow(rename)

        let remove = ListRowButton(title: "Remove exercise", danger: true, trailingIcon: Tokens.symbol("trash", size: Tokens.IconSize.small))
        remove.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismissQuickly { self?.removeExercise(at: ei) }
        }, for: .touchUpInside)
        card.addRow(remove)

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    private func openRename(_ ex: Exercise) {
        let data = TrackStore.shared.state
        let muscle = LiftDetection.shared.musclesFor(ex.name, choices: data.settings.lifts ?? [:]).first
        let picker = PickerSheetController(title: "Rename exercise", subtitle: ex.name, match: muscle) { [weak self] name in
            guard let self, let at = self.exercises.firstIndex(where: { $0.id == ex.id }) else { return }
            let trimmed = Sets.newExercise(name).name
            self.exercises[at].name = trimmed
            if self.exercises[at].was == trimmed { self.exercises[at].was = nil }
            self.errorText = ""
            self.render(animated: true)
        }
        present(picker, animated: true)
    }

    private func addExercise(_ name: String) {
        var ex = Sets.newExercise(name)
        if ex.sets.first?.side != nil { ex.sets.append(Sets.nextSet(ex)) }
        ex.sets = ex.sets.map { set in var copy = set; copy.done = true; return copy }
        for set in ex.sets { texts[set.id] = SetInput(weight: "", reps: "", rir: "") }
        exercises.append(ex)
        openedExId = ex.id
        errorText = ""
        render(animated: true)
    }

    private func addSet(to ei: Int) {
        guard ei < exercises.count else { return }
        Haptics.tap()
        let source = Sets.lastGroup(exercises[ei])
        let next = Sets.repeatLastGroup(exercises[ei])
        for (src, added) in zip(source, next.suffix(source.count)) {
            texts[added.id] = texts[src.id] ?? Self.text(for: src, unit: unit)
        }
        exercises[ei].sets = next
        errorText = ""
        render(animated: true)
    }

    private func removeSet(_ setId: String, from ei: Int) {
        guard ei < exercises.count else { return }
        let snapExercises = exercises
        let snapTexts = texts
        let snapOpen = openedExId
        exercises[ei].sets = Sets.removingGroup(exercises[ei].sets, containing: setId)
        if exercises[ei].sets.isEmpty {
            if openedExId == exercises[ei].id { openedExId = nil }
            exercises.remove(at: ei)
        }
        errorText = ""
        render(animated: true)
        ToastManager.shared.offerUndo("Set removed.") { [weak self] in
            guard let self else { return false }
            self.exercises = snapExercises
            self.texts = snapTexts
            self.openedExId = snapOpen
            self.render(animated: true)
            return true
        }
    }

    private func removeExercise(at ei: Int) {
        guard ei < exercises.count else { return }
        let snapExercises = exercises
        let snapTexts = texts
        let snapOpen = openedExId
        if openedExId == exercises[ei].id { openedExId = nil }
        exercises.remove(at: ei)
        errorText = ""
        render(animated: true)
        ToastManager.shared.offerUndo("Exercise removed.") { [weak self] in
            guard let self else { return false }
            self.exercises = snapExercises
            self.texts = snapTexts
            self.openedExId = snapOpen
            self.render(animated: true)
            return true
        }
    }

    private func save() {
        view.endEditing(true)
        let originalIds = Set(original.flatMap { $0.sets.map(\.id) })
        var problem: String?
        var invalidExId: String?
        var edited: [Exercise] = []

        for ex in exercises {
            let labels = Sets.setLabels(ex.sets)
            var copy = ex
            copy.sets = ex.sets.enumerated().map { si, set in
                let typed = texts[set.id] ?? Self.text(for: set, unit: unit)
                if originalIds.contains(set.id) && Self.same(typed, originalTexts[set.id]) { return set }
                let isBw = LiftDetection.shared.isBodyweight(ex.name)
                var parsed = TrainingEngine.typedSet(set, input: typed, unit: unit, bodyweight: isBw)
                if isBw && parsed.kg == nil && typed.weight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    parsed.kg = 0
                }
                if let issue = TrainingEngine.setProblem(parsed, unit: unit) {
                    if let f = fields[set.id] {
                        if parsed.kg == nil || !TrainingEngine.fitsKg(parsed.kg!) { f.weight.cueInvalid() }
                        else if parsed.reps == nil || !TrainingEngine.fitsReps(parsed.reps!) { f.reps.cueInvalid() }
                        else { f.rir.cueInvalid() }
                    }
                    if problem == nil {
                        problem = "\(ex.name), set \(si < labels.count ? labels[si] : "\(si + 1)"): \(issue)"
                        invalidExId = ex.id
                    }
                }
                return parsed
            }
            edited.append(copy)
        }

        if problem == nil && edited.allSatisfy({ $0.sets.isEmpty }) {
            problem = "Keep at least one set, or delete the workout instead."
        }
        if let problem {
            Haptics.alert()
            errorText = problem
            if let invalidExId, openedExId != invalidExId {
                toggleExercise(invalidExId)
            }
            return
        }
        if edited == original {
            navigationController?.popViewController(animated: true)
            return
        }

        let state = TrackStore.shared.state
        let result = Metrics.editHistorySession(state.sessions, id: sessionId, exercises: edited)
        guard let before = result.before else {
            errorText = "This workout was deleted."
            render(animated: false)
            return
        }
        var candidate = state
        candidate.sessions = result.sessions
        do {
            try validateTraining(candidate)
        } catch {
            errorText = error.localizedDescription
            render(animated: false)
            return
        }

        let id = sessionId
        TrackStore.shared.commit { s in
            var n = s; n.sessions = Metrics.editHistorySession(s.sessions, id: id, exercises: edited).sessions; return n
        }
        navigationController?.popViewController(animated: true)
        DispatchQueue.main.async {
            ToastManager.shared.offerUndo("Workout updated.") {
                TrackStore.shared.commit { s in
                    var n = s; n.sessions = s.sessions.map { $0.id == id ? before : $0 }; return n
                }
                return true
            }
        }
    }
}
