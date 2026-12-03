import UIKit

final class SplitViewController: UIViewController, UIScrollViewDelegate {
    private let splitId: String
    private let titleBar = TitleBarView(title: "Split")
    private let editBtn = PillButton(style: .secondary, title: "Edit")
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let dockBtn = PillButton(style: .primary, title: "Start workout", icon: Tokens.symbol("play.fill", size: Tokens.IconSize.small))
    private let fadeOverlay = BottomFadeView()
    private var pinBehavior: PinHeaderBehavior!
    nonisolated(unsafe) private var observerId: UUID?
    private var reorderController: StackReorderController?

    private var editingMode = false
    private var hasSetInitialInset = false
    private var nameProblem: String?

    init(splitId: String) {
        self.splitId = splitId
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.delegate = self
        view.addSubview(scrollView)

        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        titleBar.backButton.addAction(UIAction { [weak self] _ in
            self?.navigationController?.popViewController(animated: true)
        }, for: .touchUpInside)
        editBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.view.endEditing(true)
            if self.editingMode && self.nameProblem != nil { return }
            self.editingMode.toggle()
            Motion.glideList(in: self.scrollView, views: { self.stack.arrangedSubviews }) {
                self.render()
            }
        }, for: .touchUpInside)
        titleBar.addTrailing(editBtn)
        view.addSubview(titleBar)
        pinBehavior = PinHeaderBehavior(header: titleBar)

        fadeOverlay.translatesAutoresizingMaskIntoConstraints = false
        fadeOverlay.isUserInteractionEnabled = false
        view.addSubview(fadeOverlay)

        dockBtn.addAction(UIAction { [weak self] _ in self?.startOrContinue() }, for: .touchUpInside)
        view.addSubview(dockBtn)

        NSLayoutConstraint.activate([
            titleBar.topAnchor.constraint(equalTo: view.topAnchor),
            titleBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            titleBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -(Tokens.Size.primary + 3 * Tokens.Space.s4 + 24)),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),

            fadeOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            fadeOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            fadeOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            fadeOverlay.heightAnchor.constraint(equalToConstant: Tokens.Size.primary + 2 * Tokens.Space.s4 + 20),

            dockBtn.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Tokens.Space.s4),
            dockBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Tokens.Space.s4),
            dockBtn.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Tokens.Space.s1),
        ])

        observerId = TrackStore.shared.observe([.splits, .sessions, .active, .settings]) { [weak self] _ in
            self?.render()
        }
        render()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let topInset = titleBar.bounds.height
        let oldTop = scrollView.contentInset.top
        let delta = topInset - oldTop
        if abs(delta) > 0.5 {
            let wasAtTop = !hasSetInitialInset || scrollView.contentOffset.y <= -oldTop + 1
            scrollView.contentInset.top = topInset
            hasSetInitialInset = true
            scrollView.contentOffset.y = wasAtTop ? -topInset : max(-topInset, scrollView.contentOffset.y - delta)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        ToastManager.shared.setBottomBarHeight(editingMode ? 0 : Tokens.Size.primary)
    }

    deinit {
        if let id = observerId { TrackStore.detachObserver(id) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidScroll(scrollView) }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { pinBehavior.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate) }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidEndDecelerating(scrollView) }

    private func render() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let data = TrackStore.shared.state
        guard let split = data.splits.first(where: { $0.id == splitId }) else {
            titleBar.setTitle("Split", subtitle: "This split no longer exists.")
            editBtn.isHidden = true
            dockBtn.isHidden = true
            fadeOverlay.isHidden = true
            return
        }

        let live = data.active?.splitId == splitId
        let editing = editingMode && !live
        let unit = data.settings.unit
        let lastSession = TrainingEngine.latestSplitSession(data.sessions, splitId: splitId)

        titleBar.setTitle(split.name, subtitle: "\(Format.plural(split.exercises.count, "exercise"))\(Format.dot)\(Format.plural(Sets.plannedCount(split.exercises), "set"))")
        editBtn.isHidden = live
        editBtn.title = editing ? "Done" : "Edit"

        dockBtn.isHidden = editing
        fadeOverlay.isHidden = editing
        dockBtn.isEnabled = !split.exercises.isEmpty
        dockBtn.title = data.active != nil ? "Workout in progress" : "Start workout"
        ToastManager.shared.setBottomBarHeight(editing ? 0 : Tokens.Size.primary)

        if editing {
            stack.addArrangedSubview(makeLabel("Split name", font: Tokens.Font.t14, color: Tokens.Color.muted))
            stack.addArrangedSubview(spacer(Tokens.Space.s2))
            let field = SunkField(placeholder: "Split name")
            field.text = split.name
            let errLbl = makeLabel(nameProblem ?? "", font: Tokens.Font.t14, color: Tokens.Color.red)
            errLbl.isHidden = nameProblem == nil
            field.addAction(UIAction { [weak self, weak field, weak errLbl] _ in
                guard let self, let text = field?.text else { return }
                let clipped = String(text.prefix(Limits.name))
                if field?.text != clipped { field?.text = clipped }
                let prob = clipped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: clipped, except: self.splitId)
                self.nameProblem = prob
                errLbl?.text = prob
                errLbl?.isHidden = prob == nil
            }, for: .editingChanged)
            field.addAction(UIAction { [weak self, weak field] _ in
                guard let self, let name = field?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !name.isEmpty, self.nameProblem == nil else { return }
                self.updateSplit { var s = $0; s.name = name; return s }
            }, for: .editingDidEnd)
            stack.addArrangedSubview(field)
            stack.addArrangedSubview(spacer(Tokens.Space.s2))
            stack.addArrangedSubview(errLbl)
            stack.addArrangedSubview(spacer(Tokens.Space.s4))
        }

        if split.exercises.isEmpty {
            stack.addArrangedSubview(makeLabel("No exercises yet. Add the first one.", font: Tokens.Font.t14, color: Tokens.Color.muted))
        } else {
            let listStack = UIStackView()
            listStack.axis = .vertical
            listStack.spacing = Tokens.Space.s3
            stack.addArrangedSubview(listStack)

            if editing {
                let rc = StackReorderController(stack: listStack) { [weak self] from, steps in
                    self?.updateSplit { s in
                        var c = s; c.exercises = TrainingEngine.move(s.exercises, from: from, by: steps); return c
                    }
                }
                self.reorderController = rc
                for ex in split.exercises {
                    let top = topSetText(ex, last: lastSession, unit: unit)
                    let detail = "\(Format.plural(Sets.setCount(ex.sets), "set"))\(Format.dot)\(top)"
                    let trash = ControlButton(icon: Tokens.symbol("trash", size: Tokens.IconSize.medium), flat: true)
                    trash.accessibilityLabel = "Remove \(ex.name)"
                    trash.addAction(UIAction { [weak self] _ in self?.confirmRemoveExercise(ex) }, for: .touchUpInside)
                    let row = ArrangeRowView(id: ex.id, name: ex.name, detail: detail, extraTrailing: trash) { [weak rc] r, gr in
                        rc?.handlePan(row: r, gr: gr)
                    }
                    listStack.addArrangedSubview(row)
                }
            } else {
                for (i, ex) in split.exercises.enumerated() {
                    let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
                    card.accessibilityIdentifier = "splitEx.\(ex.id)"
                    let tile = UIView()
                    tile.translatesAutoresizingMaskIntoConstraints = false
                    NSLayoutConstraint.activate([
                        tile.widthAnchor.constraint(equalToConstant: Tokens.Size.tile),
                        tile.heightAnchor.constraint(equalToConstant: Tokens.Size.tile),
                    ])
                    let numLbl = makeLabel("\(i + 1)", font: Tokens.Font.t16Num)
                    numLbl.translatesAutoresizingMaskIntoConstraints = false
                    tile.addSubview(numLbl)
                    NSLayoutConstraint.activate([
                        numLbl.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
                        numLbl.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
                    ])

                    let top = topSetText(ex, last: lastSession, unit: unit)
                    let titles = UIStackView(arrangedSubviews: [
                        makeLabel(ex.name, font: Tokens.Font.t16),
                        makeLabel("\(Format.plural(Sets.setCount(ex.sets), "set"))\(Format.dot)\(top)", font: Tokens.Font.t14, color: Tokens.Color.muted, lines: 1),
                    ])
                    titles.axis = .vertical
                    titles.spacing = 2

                    let row = UIStackView(arrangedSubviews: [tile, titles])
                    row.axis = .horizontal
                    row.alignment = .center
                    row.spacing = Tokens.Space.s3
                    row.translatesAutoresizingMaskIntoConstraints = false
                    card.addSubview(row)
                    NSLayoutConstraint.activate([
                        card.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.control + 2 * Tokens.Space.s3),
                        row.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s3),
                        row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s3),
                        row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
                        row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
                    ])
                    listStack.addArrangedSubview(card)
                }
            }
        }

        if !live {
            stack.addArrangedSubview(spacer(Tokens.Space.s3))
            let addBtn = PillButton(style: .secondary, title: "Add exercise", icon: Tokens.symbol("plus", size: Tokens.IconSize.medium), wide: true)
            addBtn.addAction(UIAction { [weak self] _ in
                let picker = PickerSheetController { name in
                    self?.updateSplit { s in
                        var c = s; c.exercises.append(Sets.withSets(Sets.newExercise(name))); return c
                    }
                }
                self?.present(picker, animated: true)
            }, for: .touchUpInside)
            stack.addArrangedSubview(addBtn)
        }

        if editing {
            stack.addArrangedSubview(spacer(Tokens.Space.s6))
            let delBtn = PillButton(style: .discard, title: "Delete split")
            delBtn.addAction(UIAction { [weak self] _ in self?.confirmDeleteSplit(split) }, for: .touchUpInside)
            stack.addArrangedSubview(delBtn)
        } else if let last = lastSession {
            stack.addArrangedSubview(spacer(Tokens.Space.s6))
            let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            let left = UIStackView(arrangedSubviews: [
                makeLabel("Last time", font: Tokens.Font.t14, color: Tokens.Color.muted),
                makeLabel(Format.longDay(last.finishedAt!), font: Tokens.Font.t16),
            ])
            left.axis = .vertical
            left.spacing = 2
            let right = makeLabel("\(Metrics.sessionMinutes(last)) min\n\(Format.total(Metrics.volume(last), unit: unit)) \(unit.rawValue)", font: Tokens.Font.t14Num, color: Tokens.Color.muted)
            right.textAlignment = .right
            right.setContentHuggingPriority(.required, for: .horizontal)
            let row = UIStackView(arrangedSubviews: [left, right])
            row.axis = .horizontal
            row.alignment = .center
            row.spacing = Tokens.Space.s3
            row.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s3),
                row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s3),
                row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
                row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
            ])
            stack.addArrangedSubview(card)
        }
    }

    private func topSetText(_ ex: Exercise, last: Session?, unit: WeightUnit) -> String {
        let sets = last?.exercises.first(where: { $0.id == ex.id || LiftDetection.shared.exerciseKey($0.name) == LiftDetection.shared.exerciseKey(ex.name) })?.sets ?? []
        guard let best = Sets.bestSet(sets) else { return "New" }
        return Format.setText(kg: best.kg, reps: best.reps, unit: unit)
    }

    private func updateSplit(_ transform: (Split) -> Split) {
        TrackStore.shared.commit { s in
            var n = s
            n.splits = s.splits.map { $0.id == splitId ? transform($0) : $0 }
            return n
        }
    }

    private func startOrContinue() {
        if TrackStore.shared.state.active != nil {
            navigationController?.pushViewController(WorkoutViewController(), animated: true)
            return
        }
        guard let split = TrackStore.shared.state.splits.first(where: { $0.id == splitId }) else { return }
        do {
            let next = try TrainingEngine.startSession(TrackStore.shared.state, split: split)
            TrackStore.shared.commit { _ in next }
            var vcs = navigationController?.viewControllers ?? []
            if !vcs.isEmpty { vcs.removeLast() }
            vcs.append(WorkoutViewController())
            navigationController?.setViewControllers(vcs, animated: true)
        } catch {
            ToastManager.shared.error(error.localizedDescription)
        }
    }

    private func confirmRemoveExercise(_ ex: Exercise) {
        presentAsk(from: self, title: "Remove \(ex.name)?", message: "Past workouts keep it.", action: "Remove", danger: true) { [weak self] yes in
            guard let self, yes,
                  let split = TrackStore.shared.state.splits.first(where: { $0.id == self.splitId }),
                  let idx = split.exercises.firstIndex(where: { $0.id == ex.id }) else { return }
            self.updateSplit { s in var c = s; c.exercises.removeAll { $0.id == ex.id }; return c }
            ToastManager.shared.offerUndo("Exercise removed.") {
                guard let owner = TrackStore.shared.state.splits.first(where: { $0.id == self.splitId }),
                      !owner.exercises.contains(where: { $0.id == ex.id }) else { return false }
                self.updateSplit { s in var c = s; c.exercises.insert(ex, at: min(idx, c.exercises.count)); return c }
                return true
            }
        }
    }

    private func confirmDeleteSplit(_ split: Split) {
        presentAsk(from: self, title: "Delete \(split.name)?", message: "Past workouts stay.", action: "Delete split", danger: true) { [weak self] yes in
            guard let self, yes else { return }
            let idx = TrackStore.shared.state.splits.firstIndex(where: { $0.id == split.id }) ?? 0
            TrackStore.shared.commit { s in var n = s; n.splits.removeAll { $0.id == split.id }; return n }
            self.navigationController?.popViewController(animated: true)
            ToastManager.shared.offerUndo("Split deleted.") {
                guard !TrackStore.shared.state.splits.contains(where: { $0.id == split.id }) else { return false }
                TrackStore.shared.commit { s in var n = s; n.splits.insert(split, at: min(idx, n.splits.count)); return n }
                return true
            }
        }
    }
}
