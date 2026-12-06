import UIKit

/// Edit a finished workout from History: weight, reps and RIR per set, add or remove sets, rename or add exercises.
/// Volume, sets, Avg RIR and bests are read from the sets; XP is counted again only when the set count changes.
final class EditSessionSheetController: TrackSheetController {
    private let sessionId: String
    private let unit: WeightUnit = TrackStore.shared.state.settings.unit
    private let original: [Exercise]
    private var exercises: [Exercise]
    private var texts: [String: SetInput] = [:]
    private var originalTexts: [String: SetInput] = [:]
    private var fields: [String: (weight: SunkField, reps: SunkField, rir: SunkField)] = [:]
    private let errorLabel = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
    private var errorText = "" {
        didSet {
            errorLabel.text = errorText
            errorLabel.isHidden = errorText.isEmpty
        }
    }

    init(session: Session) {
        self.sessionId = session.id
        self.original = session.exercises
        self.exercises = session.exercises
        super.init(title: "Edit workout", subtitle: session.name, tall: true)
        for ex in session.exercises {
            for set in ex.sets { texts[set.id] = Self.text(for: set, unit: unit) }
        }
        originalTexts = texts
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        errorLabel.isHidden = true
        footContainer.addArrangedSubview(errorLabel)
        let saveBtn = PillButton(style: .primary, title: "Save changes")
        saveBtn.addAction(UIAction { [weak self] _ in self?.save() }, for: .touchUpInside)
        footContainer.addArrangedSubview(saveBtn)
        render()
    }

    override var hasUnsavedChanges: Bool {
        exercises != original || texts.contains { !Self.same($0.value, originalTexts[$0.key]) }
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

    private func render() {
        bodyStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        fields = [:]
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))

        for (ei, ex) in exercises.enumerated() {
            let card = GradientSurfaceView(kind: .control, radius: Tokens.Radius.card)
            let cs = UIStackView(); cs.axis = .vertical; cs.spacing = Tokens.Space.s2; cs.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(cs)
            NSLayoutConstraint.activate([
                cs.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s4),
                cs.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
                cs.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
                cs.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
            ])
            // Same title, column header, set labels and Add set as the workout card; only Done becomes delete.
            let renameBtn = ControlButton(icon: Tokens.symbol("pencil", size: Tokens.IconSize.medium), flat: true)
            renameBtn.accessibilityLabel = "Rename \(ex.name)"
            renameBtn.addAction(UIAction { [weak self] _ in self?.openRename(ex) }, for: .touchUpInside)
            let title = UIStackView(arrangedSubviews: [makeLabel(ex.name, font: Tokens.Font.t20), UIView(), renameBtn])
            title.axis = .horizontal; title.alignment = .center; title.spacing = Tokens.Space.s2
            cs.addArrangedSubview(title)
            cs.setCustomSpacing(Tokens.Space.s4, after: title)
            cs.addArrangedSubview(columnHeader())

            let labels = Sets.setLabels(ex.sets)
            for (si, set) in ex.sets.enumerated() {
                let label = si < labels.count ? labels[si] : "\(si + 1)"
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

                let remSet = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.regular, weight: .bold), flat: false, surface: .control, color: Tokens.Color.red, roundedSquare: true)
                remSet.accessibilityLabel = "Delete set \(label)"
                remSet.addAction(UIAction { [weak self] _ in self?.removeSet(setId, from: ei) }, for: .touchUpInside)
                NSLayoutConstraint.activate([
                    remSet.widthAnchor.constraint(equalToConstant: Tokens.Size.colDone),
                    remSet.heightAnchor.constraint(equalToConstant: Tokens.Size.control),
                ])

                let idxLbl = makeLabel(label, font: Tokens.Font.t16Num, lines: 1)
                idxLbl.textAlignment = .center
                idxLbl.widthAnchor.constraint(equalToConstant: Tokens.Size.colSet).isActive = true
                let row = UIStackView(arrangedSubviews: [idxLbl, wField, rField, rirField, remSet])
                row.axis = .horizontal; row.alignment = .center; row.spacing = Tokens.Space.s1
                rField.widthAnchor.constraint(equalTo: wField.widthAnchor).isActive = true
                rirField.widthAnchor.constraint(equalTo: wField.widthAnchor).isActive = true
                cs.addArrangedSubview(row)
                fields[setId] = (wField, rField, rirField)
            }

            let addBtn = UIButton(type: .system)
            addBtn.setImage(Tokens.symbol("plus", size: Tokens.IconSize.small, weight: .semibold), for: .normal)
            addBtn.setTitle(" Add set", for: .normal)
            addBtn.titleLabel?.font = Tokens.Font.t14Strong
            addBtn.tintColor = Tokens.Color.green
            addBtn.heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
            addBtn.addAction(UIAction { [weak self] _ in self?.addSet(to: ei) }, for: .touchUpInside)
            if let lastRow = cs.arrangedSubviews.last { cs.setCustomSpacing(Tokens.Space.s4, after: lastRow) }
            cs.addArrangedSubview(addBtn)

            bodyStack.addArrangedSubview(card)
            bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        }

        let addExBtn = PillButton(style: .secondary, title: "Add exercise", icon: Tokens.symbol("plus", size: Tokens.IconSize.medium), wide: true)
        addExBtn.addAction(UIAction { [weak self] _ in
            self?.present(PickerSheetController { name in self?.addExercise(name) }, animated: true)
        }, for: .touchUpInside)
        bodyStack.addArrangedSubview(addExBtn)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
    }

    /// The workout card's column header, with the Done column left blank above the delete buttons.
    private func columnHeader() -> UIView {
        let setLbl = makeLabel("Set", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let unitLbl = makeLabel(unit.rawValue, font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let repsLbl = makeLabel("Reps", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let rirLbl = makeLabel("RIR", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let doneGap = UIView()
        let stack = UIStackView(arrangedSubviews: [setLbl, unitLbl, repsLbl, rirLbl, doneGap])
        stack.axis = .horizontal
        stack.spacing = Tokens.Space.s1
        for l in [setLbl, unitLbl, repsLbl, rirLbl] { l.textAlignment = .center }
        NSLayoutConstraint.activate([
            setLbl.widthAnchor.constraint(equalToConstant: Tokens.Size.colSet),
            doneGap.widthAnchor.constraint(equalToConstant: Tokens.Size.colDone),
            repsLbl.widthAnchor.constraint(equalTo: unitLbl.widthAnchor),
            rirLbl.widthAnchor.constraint(equalTo: unitLbl.widthAnchor),
        ])
        return stack
    }

    /// Same picker as Swap exercise; the sets stay, only the name changes.
    private func openRename(_ ex: Exercise) {
        let data = TrackStore.shared.state
        let muscle = LiftDetection.shared.musclesFor(ex.name, choices: data.settings.lifts ?? [:]).first
        let picker = PickerSheetController(title: "Rename exercise", subtitle: ex.name, match: muscle) { [weak self] name in
            guard let self, let at = self.exercises.firstIndex(where: { $0.id == ex.id }) else { return }
            let trimmed = Sets.newExercise(name).name
            self.exercises[at].name = trimmed
            if self.exercises[at].was == trimmed { self.exercises[at].was = nil }
            self.errorText = ""
            self.render()
        }
        present(picker, animated: true)
    }

    /// One empty set (a pair for one-sided lifts), already done, so Save asks for its numbers.
    private func addExercise(_ name: String) {
        var ex = Sets.newExercise(name)
        if ex.sets.first?.side != nil { ex.sets.append(Sets.nextSet(ex)) }
        ex.sets = ex.sets.map { set in var copy = set; copy.done = true; return copy }
        for set in ex.sets { texts[set.id] = SetInput(weight: "", reps: "", rir: "") }
        exercises.append(ex)
        errorText = ""
        render()
    }

    private func addSet(to ei: Int) {
        guard ei < exercises.count else { return }
        let source = Sets.lastGroup(exercises[ei])
        let next = Sets.repeatLastGroup(exercises[ei])
        // New sets start from what is typed in the set they repeat, not only what was saved.
        for (src, added) in zip(source, next.suffix(source.count)) {
            texts[added.id] = texts[src.id] ?? Self.text(for: src, unit: unit)
        }
        exercises[ei].sets = next
        errorText = ""
        render()
    }

    private func removeSet(_ setId: String, from ei: Int) {
        guard ei < exercises.count else { return }
        exercises[ei].sets = Sets.removingGroup(exercises[ei].sets, containing: setId)
        if exercises[ei].sets.isEmpty { exercises.remove(at: ei) }
        errorText = ""
        render()
    }

    private func save() {
        view.endEditing(true)
        let originalIds = Set(original.flatMap { $0.sets.map(\.id) })
        var problem: String?
        var edited: [Exercise] = []

        for ex in exercises {
            let labels = Sets.setLabels(ex.sets)
            var copy = ex
            copy.sets = ex.sets.enumerated().map { si, set in
                let typed = texts[set.id] ?? Self.text(for: set, unit: unit)
                // Untouched saved sets stay exactly as logged (older imports may hold sets the editor would refuse).
                if originalIds.contains(set.id) && Self.same(typed, originalTexts[set.id]) { return set }
                let parsed = TrainingEngine.typedSet(set, input: typed, unit: unit)
                if let issue = TrainingEngine.setProblem(parsed, unit: unit) {
                    if let f = fields[set.id] {
                        if parsed.kg == nil || !TrainingEngine.fitsKg(parsed.kg!) { f.weight.cueInvalid() }
                        else if parsed.reps == nil || !TrainingEngine.fitsReps(parsed.reps!) { f.reps.cueInvalid() }
                        else { f.rir.cueInvalid() }
                    }
                    if problem == nil { problem = "\(ex.name), set \(si < labels.count ? labels[si] : "\(si + 1)"): \(issue)" }
                }
                return parsed
            }
            edited.append(copy)
        }

        if problem == nil && edited.allSatisfy({ $0.sets.isEmpty }) {
            problem = "Keep at least one set, or delete the workout instead."
        }
        if let problem {
            Haptics.tap()
            errorText = problem
            return
        }
        if edited == original {
            dismiss(animated: true)
            return
        }

        let state = TrackStore.shared.state
        let result = Metrics.editHistorySession(state.sessions, id: sessionId, exercises: edited)
        guard let before = result.before else {
            errorText = "This workout was deleted."
            render()
            return
        }
        var candidate = state
        candidate.sessions = result.sessions
        // Same guard as restoring a backup: never save a history that would fail to load next launch.
        do {
            try validateTraining(candidate)
        } catch {
            errorText = error.localizedDescription
            render()
            return
        }

        let id = sessionId
        TrackStore.shared.commit { s in
            var n = s; n.sessions = Metrics.editHistorySession(s.sessions, id: id, exercises: edited).sessions; return n
        }
        dismiss(animated: true) {
            ToastManager.shared.offerUndo("Workout updated.") {
                // Put the saved copy back whole, so its XP returns exactly as it was.
                TrackStore.shared.commit { s in
                    var n = s; n.sessions = s.sessions.map { $0.id == id ? before : $0 }; return n
                }
                return true
            }
        }
    }
}
