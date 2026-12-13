import UIKit

/// Edit a finished workout from History: native full-screen layout matching SessionViewController & WorkoutViewController
/// (TitleBarView, collapsible .card exercise cards, swipe-to-delete sets with Undo, BottomFadeView + floating Save button).
final class EditSessionSheetController: UIViewController, UIScrollViewDelegate {
    private let sessionId: String
    private let sessionName: String
    private let unit: WeightUnit = TrackStore.shared.state.settings.unit
    private let original: [Exercise]
    private var exercises: [Exercise]
    private var texts: [String: SetInput] = [:]
    private var originalTexts: [String: SetInput] = [:]
    private var fields: [String: (weight: SunkField, reps: SunkField, rir: SunkField)] = [:]

    private let titleBar = TitleBarView(title: "Edit workout", backLabel: "Back")
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let fadeOverlay = BottomFadeView()
    private let saveBtn = PillButton(style: .primary, title: "Save changes", wide: true)
    private let errorLabel = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
    private var pinBehavior: PinHeaderBehavior!

    private var openedExId: String?
    private var exTogglers: [String: (Bool) -> Void] = [:]
    private var armedSetId: String?
    private var setArmUpdaters: [String: (Bool) -> Void] = [:]
    private var swipeHandlers: [SwipeArmHandler] = []

    private var errorText = "" {
        didSet {
            errorLabel.text = errorText
            errorLabel.isHidden = errorText.isEmpty
        }
    }

    init(session: Session) {
        self.sessionId = session.id
        self.sessionName = session.name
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

        titleBar.setTitle("Edit workout", subtitle: sessionName)
        titleBar.backButton.addAction(UIAction { [weak self] _ in self?.handleBack() }, for: .touchUpInside)
        view.addSubview(titleBar)
        pinBehavior = PinHeaderBehavior(header: titleBar)

        fadeOverlay.translatesAutoresizingMaskIntoConstraints = false
        fadeOverlay.isUserInteractionEnabled = false
        view.addSubview(fadeOverlay)

        saveBtn.addAction(UIAction { [weak self] _ in self?.save() }, for: .touchUpInside)
        view.addSubview(saveBtn)

        errorLabel.isHidden = true

        NSLayoutConstraint.activate([
            titleBar.topAnchor.constraint(equalTo: view.topAnchor),
            titleBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            titleBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -(Tokens.Size.primary + 3 * Tokens.Space.s4 + Tokens.Size.scrollTail)),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),

            fadeOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            fadeOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            fadeOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            fadeOverlay.heightAnchor.constraint(equalToConstant: Tokens.Size.primary + 2 * Tokens.Space.s4 + Tokens.Size.navFadeTail),

            saveBtn.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Tokens.Space.s4),
            saveBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Tokens.Space.s4),
            saveBtn.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Tokens.Size.dockBottom),
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        render(animated: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        pinBehavior.syncTopInset(for: scrollView)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        ToastManager.shared.setBottomBarHeight(Tokens.Size.primary)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidScroll(scrollView) }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { pinBehavior.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate) }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidEndDecelerating(scrollView) }

    @objc private func keyboardChanged(_ note: Notification) {
        guard let endFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let overlap = max(0, view.bounds.maxY - view.convert(endFrame, from: nil).minY)
        scrollView.contentInset.bottom = overlap
        scrollView.verticalScrollIndicatorInsets.bottom = overlap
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

    private func render(animated: Bool) {
        let rebuild = {
            self.stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            self.fields = [:]
            self.exTogglers = [:]
            self.armedSetId = nil
            self.setArmUpdaters = [:]
            self.swipeHandlers = []

            self.stack.addArrangedSubview(self.errorLabel)
            if !self.errorText.isEmpty {
                self.stack.addArrangedSubview(spacer(Tokens.Space.s3))
            }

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
            Motion.glideList(in: scrollView, views: { [weak self] in self?.stack.arrangedSubviews ?? [] }) {
                rebuild()
                self.scrollView.layoutIfNeeded()
            }
        } else {
            rebuild()
        }
    }

    private func makeExerciseCard(_ ex: Exercise, index ei: Int) -> UIView {
        let isOpen = openedExId == ex.id
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        card.accessibilityIdentifier = "editEx.\(ex.id)"

        let cStack = UIStackView()
        cStack.axis = .vertical
        cStack.spacing = 0
        cStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(cStack)
        NSLayoutConstraint.activate([
            cStack.topAnchor.constraint(equalTo: card.topAnchor),
            cStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            cStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            cStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])

        // Collapsible header matching SessionViewController
        let best = Sets.bestSet(ex.sets)
        let setCountStr = Format.plural(Sets.setCount(ex.sets), "set")
        let subText = best.map { "\(setCountStr)\(Format.dot)\(Format.setText(kg: $0.kg, reps: $0.reps, unit: unit))" } ?? setCountStr
        let chev = UIImageView(image: Tokens.symbol("chevron.down", size: Tokens.IconSize.small, weight: .semibold))
        chev.tintColor = Tokens.Color.muted
        chev.transform = isOpen ? CGAffineTransform(rotationAngle: .pi) : .identity
        let headBtn = ListRowButton(title: ex.name, subtitle: subText, trailingView: chev)
        headBtn.addAction(UIAction { [weak self] _ in self?.toggleExercise(ex.id) }, for: .touchUpInside)
        cStack.addArrangedSubview(headBtn)

        // Expandable edit body
        let bodyWrap = UIStackView()
        bodyWrap.axis = .vertical
        bodyWrap.spacing = 0
        bodyWrap.addArrangedSubview(HairlineView())

        let inner = UIStackView()
        inner.axis = .vertical
        inner.spacing = Tokens.Space.s2
        inner.isLayoutMarginsRelativeArrangement = true
        inner.layoutMargins = UIEdgeInsets(top: Tokens.Space.s3, left: Tokens.Space.s4, bottom: Tokens.Space.s3, right: Tokens.Space.s4)

        inner.addArrangedSubview(columnHeader())

        let labels = Sets.setLabels(ex.sets)
        for (si, set) in ex.sets.enumerated() {
            let label = si < labels.count ? labels[si] : "\(si + 1)"
            inner.addArrangedSubview(makeSetRow(set, label: label, exerciseIndex: ei))
        }

        // Card footer: + Add set (left) & Options ... (right)
        let addBtn = UIButton(type: .system)
        addBtn.setImage(Tokens.symbol("plus", size: Tokens.IconSize.small, weight: .semibold), for: .normal)
        addBtn.setTitle(" Add set", for: .normal)
        addBtn.titleLabel?.font = Tokens.Font.t14Strong
        addBtn.tintColor = Tokens.Color.green
        addBtn.heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
        addBtn.addAction(UIAction { [weak self] _ in self?.addSet(to: ei) }, for: .touchUpInside)

        let moreBtn = ControlButton(icon: Tokens.symbol("ellipsis", size: Tokens.IconSize.regular), flat: true)
        moreBtn.accessibilityLabel = "Exercise options for \(ex.name)"
        moreBtn.addAction(UIAction { [weak self] _ in self?.openExerciseOptions(ex, index: ei) }, for: .touchUpInside)

        let foot = UIStackView(arrangedSubviews: [addBtn, UIView(), moreBtn])
        foot.axis = .horizontal
        foot.alignment = .center
        if let lastRow = inner.arrangedSubviews.last { inner.setCustomSpacing(Tokens.Space.s3, after: lastRow) }
        inner.addArrangedSubview(foot)

        bodyWrap.addArrangedSubview(inner)
        bodyWrap.isHidden = !isOpen
        bodyWrap.alpha = isOpen ? 1 : 0
        cStack.addArrangedSubview(bodyWrap)

        exTogglers[ex.id] = { [weak bodyWrap, weak chev] open in
            bodyWrap?.isHidden = !open
            bodyWrap?.alpha = open ? 1 : 0
            chev?.transform = open ? CGAffineTransform(rotationAngle: .pi) : .identity
        }
        return card
    }

    private func toggleExercise(_ id: String) {
        view.endEditing(true)
        setArmedSet(nil)
        let prev = openedExId
        let next = (prev == id) ? nil : id
        openedExId = next
        if Motion.isReduced {
            if let prev { exTogglers[prev]?(false) }
            if let next { exTogglers[next]?(true) }
            scrollView.layoutIfNeeded()
        } else {
            Motion.animate(Motion.standard) {
                if let prev { self.exTogglers[prev]?(false) }
                if let next { self.exTogglers[next]?(true) }
                self.scrollView.layoutIfNeeded()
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

        let trashBtn = ControlButton(icon: Tokens.symbol("trash", size: Tokens.IconSize.medium), flat: true, color: Tokens.Color.red)
        trashBtn.accessibilityLabel = "Delete set \(label)"
        trashBtn.isHidden = true
        trashBtn.alpha = 0
        trashBtn.addAction(UIAction { [weak self] _ in
            self?.setArmedSet(nil)
            self?.removeSet(setId, from: ei)
        }, for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [idxLbl, wField, rField, rirField, trashBtn])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s1
        row.accessibilityIdentifier = "editSet.\(setId)"
        rField.widthAnchor.constraint(equalTo: wField.widthAnchor).isActive = true
        rirField.widthAnchor.constraint(equalTo: wField.widthAnchor).isActive = true
        fields[setId] = (wField, rField, rirField)

        setArmUpdaters[setId] = { [weak trashBtn, weak self] on in
            guard let trashBtn else { return }
            if on { trashBtn.isHidden = false }
            Motion.animate(Motion.fast) {
                trashBtn.alpha = on ? 1 : 0
                trashBtn.isHidden = !on
                self?.scrollView.layoutIfNeeded()
            }
            if on { Motion.popIn(trashBtn) }
        }

        let handler = SwipeArmHandler(view: row, armed: { [weak self] in self?.armedSetId == setId }, setArmed: { [weak self] on in
            self?.setArmedSet(on ? setId : nil)
        })
        swipeHandlers.append(handler)
        return row
    }

    private func setArmedSet(_ id: String?) {
        let prev = armedSetId
        guard prev != id else { return }
        armedSetId = id
        if let prev { setArmUpdaters[prev]?(false) }
        if let id { setArmUpdaters[id]?(true) }
    }

    private func columnHeader() -> UIView {
        let setLbl = makeLabel("Set", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let unitLbl = makeLabel(unit.rawValue, font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let repsLbl = makeLabel("Reps", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let rirLbl = makeLabel("RIR", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let stack = UIStackView(arrangedSubviews: [setLbl, unitLbl, repsLbl, rirLbl])
        stack.axis = .horizontal
        stack.spacing = Tokens.Space.s1
        for l in [setLbl, unitLbl, repsLbl, rirLbl] { l.textAlignment = .center }
        NSLayoutConstraint.activate([
            setLbl.widthAnchor.constraint(equalToConstant: Tokens.Size.colSet),
            repsLbl.widthAnchor.constraint(equalTo: unitLbl.widthAnchor),
            rirLbl.widthAnchor.constraint(equalTo: unitLbl.widthAnchor),
        ])
        return stack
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
                let parsed = TrainingEngine.typedSet(set, input: typed, unit: unit)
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
        let nav = navigationController
        nav?.popViewController(animated: true)
        // Fire Undo toast after TrackNavigationController's onScreenChanged() runs so it is never dismissed immediately.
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
