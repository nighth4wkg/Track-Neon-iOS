import UIKit

final class SplitViewController: UIViewController, UIScrollViewDelegate {
    private let splitId: String
    private let titleBar = TitleBarView(title: "Split")
    private let moreBtn = ControlButton(icon: Tokens.symbol("ellipsis", size: Tokens.IconSize.medium))
    private let doneBtn = PillButton(style: .secondary, title: "Done")
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let dockBtn = PillButton(style: .primary, title: "Start workout", icon: Tokens.symbol("play.fill", size: Tokens.IconSize.small))
    private let fadeOverlay = BottomFadeView()
    private var pinBehavior: PinHeaderBehavior!
    nonisolated(unsafe) private var observerId: UUID?
    private var isDirty = false
    private var reorderController: StackReorderController?

    private var editingMode = false
    private var expandedExId: String?
    private var armedExId: String?
    private var exArmUpdaters: [String: (Bool) -> Void] = [:]
    private var exArrows: [String: UIImageView] = [:]
    private var swipeHandlers: [SwipeArmHandler] = []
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
        moreBtn.accessibilityLabel = "Split options"
        moreBtn.addAction(UIAction { [weak self] _ in self?.openSplitOptions() }, for: .touchUpInside)
        doneBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.view.endEditing(true)
            if self.editingMode && self.nameProblem != nil { return }
            self.editingMode = false
            Motion.glideList(in: self.scrollView, views: { self.stack.arrangedSubviews }) {
                self.render()
            }
        }, for: .touchUpInside)
        doneBtn.isHidden = true
        titleBar.addTrailing(moreBtn)
        titleBar.addTrailing(doneBtn)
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
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -(Tokens.Size.primary + 3 * Tokens.Space.s4 + Tokens.Size.scrollTail)),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),

            fadeOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            fadeOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            fadeOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            fadeOverlay.heightAnchor.constraint(equalToConstant: Tokens.Size.primary + 2 * Tokens.Space.s4 + Tokens.Size.navFadeTail),

            dockBtn.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Tokens.Space.s4),
            dockBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Tokens.Space.s4),
            dockBtn.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Tokens.Size.dockBottom),
        ])

        observerId = TrackStore.shared.observe([.splits, .sessions, .active, .settings]) { [weak self] _ in
            guard let self else { return }
            if self.view.window == nil { self.isDirty = true; return }
            Motion.glideList(in: self.scrollView, views: { self.stack.arrangedSubviews }) {
                self.render()
            }
        }
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if isDirty {
            isDirty = false
            render()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        pinBehavior.syncTopInset(for: scrollView)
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
        swipeHandlers.removeAll()
        exArmUpdaters.removeAll()
        exArrows.removeAll()
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let data = TrackStore.shared.state
        guard let split = data.splits.first(where: { $0.id == splitId }) else {
            titleBar.setTitle("Split", subtitle: "This split was deleted.")
            moreBtn.isHidden = true
            doneBtn.isHidden = true
            dockBtn.isHidden = true
            fadeOverlay.isHidden = true
            return
        }

        let live = data.active?.splitId == splitId
        let editing = editingMode && !live
        let unit = data.settings.unit
        let lastSession = TrainingEngine.latestSplitSession(data.sessions, splitId: splitId)
        let lastByLift = TrainingEngine.lastByLift(data.sessions, splitId: splitId)

        titleBar.setTitle(split.name, subtitle: "\(Format.plural(split.exercises.count, "exercise"))\(Format.dot)\(Format.plural(Sets.plannedCount(split.exercises), "set"))")
        moreBtn.isHidden = editing
        doneBtn.isHidden = !editing

        dockBtn.isHidden = editing
        fadeOverlay.isHidden = editing
        dockBtn.isEnabled = data.active != nil || !split.exercises.isEmpty
        dockBtn.title = data.active != nil ? "Workout in progress" : "Start workout"
        ToastManager.shared.setBottomBarHeight(editing ? 0 : Tokens.Size.primary)

        if editing {
            nameProblem = nil
            let line = makeLabel("Split name", font: Tokens.Font.t14, color: Tokens.Color.muted)
            line.accessibilityIdentifier = "splitNameLine"
            stack.addArrangedSubview(line)
            stack.addArrangedSubview(spacer(Tokens.Space.s2))
            let field = SunkField(placeholder: "Split name")
            field.accessibilityIdentifier = "splitNameField"
            field.text = split.name
            field.addAction(UIAction { [weak self, weak field, weak line] _ in
                guard let self, field?.markedTextRange == nil, let text = field?.text else { return }
                let clipped = String(text.prefix(Limits.name))
                if field?.text != clipped { field?.text = clipped }
                let prob = clipped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: clipped, except: self.splitId)
                self.nameProblem = prob
                line?.showProblem(prob, else: "Split name")
                field?.isInvalid = prob != nil
            }, for: .editingChanged)
            field.addAction(UIAction { [weak self, weak field] _ in
                guard let self, let name = field?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !name.isEmpty, self.nameProblem == nil else { return }
                self.updateSplit { var s = $0; s.name = name; return s }
            }, for: .editingDidEnd)
            stack.addArrangedSubview(field)
            stack.addArrangedSubview(spacer(Tokens.Space.s6))
        }

        if split.exercises.isEmpty {
            stack.addArrangedSubview(makeLabel("No exercises yet", font: Tokens.Font.t14, color: Tokens.Color.muted))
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
                    let top = topSetText(ex, last: lastByLift, unit: unit)
                    let detail = "\(Format.plural(Sets.setCount(ex.sets), "set"))\(Format.dot)\(top)"
                    let trash = ControlButton(icon: Tokens.symbol("trash", size: Tokens.IconSize.medium), flat: true, color: Tokens.Color.red)
                    trash.accessibilityLabel = "Remove \(ex.name)"
                    trash.addAction(UIAction { [weak self] _ in self?.confirmRemoveExercise(ex) }, for: .touchUpInside)
                    let row = ArrangeRowView(id: ex.id, name: ex.name, detail: detail, extraTrailing: trash) { [weak rc] r, gr in
                        rc?.handlePan(row: r, gr: gr)
                    }
                    row.accessibilityIdentifier = "splitEx.\(ex.id)"
                    listStack.addArrangedSubview(row)
                }
            } else {
                for (i, ex) in split.exercises.enumerated() {
                    let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
                    card.accessibilityIdentifier = "splitEx.\(ex.id)"
                    let isExpanded = !live && expandedExId == ex.id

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

                    let top = topSetText(ex, last: lastByLift, unit: unit)
                    let sidesSuffix = Sets.usesSides(ex) ? "\(Format.dot)\(Sets.sidesMode(ex) == .left ? "L/R" : "R/L")" : ""
                    let titles = UIStackView(arrangedSubviews: [
                        makeLabel(ex.name, font: Tokens.Font.t16),
                        makeLabel("\(Format.plural(Sets.setCount(ex.sets), "set"))\(sidesSuffix)\(Format.dot)\(top)", font: Tokens.Font.t14, color: Tokens.Color.muted, lines: 1),
                    ])
                    titles.axis = .vertical
                    titles.spacing = Tokens.Space.tight

                    let isArmed = armedExId == ex.id
                    let trashBtn = ControlButton(icon: Tokens.symbol("trash", size: Tokens.IconSize.medium), flat: true, color: Tokens.Color.red)
                    trashBtn.accessibilityLabel = "Remove \(ex.name)"
                    trashBtn.isHidden = !isArmed
                    trashBtn.addAction(UIAction { [weak self] _ in
                        self?.armedExId = nil
                        self?.exArmUpdaters[ex.id]?(false)
                        self?.confirmRemoveExercise(ex)
                    }, for: .touchUpInside)

                    let chev = UIImageView(image: Tokens.symbol("chevron.down", size: Tokens.IconSize.medium, weight: .semibold))
                    chev.tintColor = Tokens.Color.muted
                    chev.transform = isExpanded ? CGAffineTransform(rotationAngle: .pi) : .identity
                    chev.alpha = isArmed ? 0 : 1
                    chev.isHidden = live // rows don't open while a workout runs
                    exArrows[ex.id] = chev

                    let topRow = UIStackView(arrangedSubviews: [tile, titles])
                    topRow.axis = .horizontal
                    topRow.alignment = .center
                    topRow.spacing = Tokens.Space.s3

                    let headTap = UIControl()
                    headTap.translatesAutoresizingMaskIntoConstraints = false
                    topRow.isUserInteractionEnabled = false
                    let topWrap = UIView()
                    topWrap.translatesAutoresizingMaskIntoConstraints = false
                    topWrap.addSubview(headTap)
                    topWrap.addSubview(topRow)
                    topRow.translatesAutoresizingMaskIntoConstraints = false
                    NSLayoutConstraint.activate([
                        headTap.topAnchor.constraint(equalTo: topWrap.topAnchor),
                        headTap.bottomAnchor.constraint(equalTo: topWrap.bottomAnchor),
                        headTap.leadingAnchor.constraint(equalTo: topWrap.leadingAnchor),
                        headTap.trailingAnchor.constraint(equalTo: topWrap.trailingAnchor),
                        topRow.topAnchor.constraint(equalTo: topWrap.topAnchor),
                        topRow.bottomAnchor.constraint(equalTo: topWrap.bottomAnchor),
                        topRow.leadingAnchor.constraint(equalTo: topWrap.leadingAnchor),
                    ])

                    if !live {
                        headTap.addAction(UIAction { [weak self] _ in
                            guard let self else { return }
                            if let armed = self.armedExId {
                                self.armedExId = nil
                                self.render()
                                if armed == ex.id { return }
                            }
                            let closing = self.expandedExId
                            self.expandedExId = (closing == ex.id) ? nil : ex.id
                            Motion.glideList(in: self.scrollView, views: { self.stack.arrangedSubviews }) {
                                self.render()
                            }
                            self.turnArrow(of: closing, opening: false)
                            self.turnArrow(of: self.expandedExId, opening: true)
                        }, for: .touchUpInside)
                        exArmUpdaters[ex.id] = { [weak chev, weak trashBtn] on in Motion.swap(chev, for: trashBtn, on: on) }
                        let handler = SwipeArmHandler(
                            view: card,
                            armed: { [weak self] in self?.armedExId == ex.id },
                            setArmed: { [weak self] on in
                                guard let self else { return }
                                let prev = self.armedExId
                                let next = on ? ex.id : nil
                                self.armedExId = next
                                if let prev, prev != next { self.exArmUpdaters[prev]?(false) }
                                if let next { self.exArmUpdaters[next]?(true) } else { self.exArmUpdaters[ex.id]?(false) }
                            }
                        )
                        swipeHandlers.append(handler)
                    }

                    let cardStack = UIStackView(arrangedSubviews: [topWrap])
                    cardStack.axis = .vertical
                    cardStack.spacing = Tokens.Space.s3
                    cardStack.translatesAutoresizingMaskIntoConstraints = false

                    if isExpanded {
                        cardStack.addArrangedSubview(HairlineView())
                        let count = Sets.setCount(ex.sets)
                        let minus = ControlButton(icon: Tokens.symbol("minus", size: Tokens.IconSize.medium), flat: true)
                        minus.accessibilityLabel = "Decrease sets for \(ex.name)"
                        minus.isEnabled = count > 1
                        minus.addAction(UIAction { [weak self] _ in
                            self?.updateSplit { s in
                                var c = s
                                if let idx = c.exercises.firstIndex(where: { $0.id == ex.id }) {
                                    let drop = Sets.lastGroup(c.exercises[idx]).count
                                    if drop > 0 && c.exercises[idx].sets.count > drop {
                                        c.exercises[idx].sets.removeLast(drop)
                                    }
                                }
                                return c
                            }
                        }, for: .touchUpInside)
                        let countLbl = makeLabel("\(count) \(count == 1 ? "set" : "sets")", font: Tokens.Font.t14Num)
                        countLbl.textAlignment = .center
                        let plus = ControlButton(icon: Tokens.symbol("plus", size: Tokens.IconSize.medium), flat: true)
                        plus.accessibilityLabel = "Increase sets for \(ex.name)"
                        plus.isEnabled = count < Limits.sets
                        plus.addAction(UIAction { [weak self] _ in
                            self?.updateSplit { s in
                                var c = s
                                if let idx = c.exercises.firstIndex(where: { $0.id == ex.id }) {
                                    c.exercises[idx].sets = Sets.addSet(c.exercises[idx])
                                }
                                return c
                            }
                        }, for: .touchUpInside)
                        let stepper = UIStackView(arrangedSubviews: [minus, countLbl, plus])
                        stepper.axis = .horizontal; stepper.alignment = .center; stepper.spacing = Tokens.Space.s1

                        let modeTitle: String = {
                            switch Sets.sidesMode(ex) {
                            case .both: return "Both"
                            case .left: return "L / R"
                            case .right: return "R / L"
                            }
                        }()
                        let sidesBtn = PillButton(style: .secondary, title: modeTitle)
                        sidesBtn.addAction(UIAction { [weak self] _ in
                            self?.updateSplit { s in
                                var c = s
                                if let idx = c.exercises.firstIndex(where: { $0.id == ex.id }) {
                                    c.exercises[idx] = Sets.cycleSides(c.exercises[idx])
                                }
                                return c
                            }
                        }, for: .touchUpInside)

                        let swapBtn = PillButton(style: .secondary, title: "Swap")
                        swapBtn.addAction(UIAction { [weak self] _ in
                            let picker = PickerSheetController(title: "Swap exercise") { newName in
                                self?.updateSplit { s in
                                    var c = s
                                    if let idx = c.exercises.firstIndex(where: { $0.id == ex.id }) {
                                        let trimmed = String(newName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Limits.name))
                                        let count = Sets.setCount(c.exercises[idx].sets)
                                        c.exercises[idx].name = trimmed
                                        if let side = Sets.firstSide(trimmed), Sets.sidesMode(c.exercises[idx]) == .both {
                                            c.exercises[idx].sets = (0..<count).flatMap { _ in [TrainingSet(side: side), TrainingSet(side: side.other)] }
                                        }
                                    }
                                    return c
                                }
                            }
                            self?.present(picker, animated: true)
                        }, for: .touchUpInside)

                        let controls = UIStackView(arrangedSubviews: [stepper, UIView(), sidesBtn, swapBtn])
                        controls.axis = .horizontal
                        controls.alignment = .center
                        controls.spacing = Tokens.Space.s2
                        cardStack.addArrangedSubview(controls)
                    }

                    card.addSubview(cardStack)
                    card.addSubview(chev)
                    card.addSubview(trashBtn)
                    chev.translatesAutoresizingMaskIntoConstraints = false
                    trashBtn.translatesAutoresizingMaskIntoConstraints = false
                    NSLayoutConstraint.activate([
                        card.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.control + 2 * Tokens.Space.s3),
                        cardStack.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s3),
                        cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s3),
                        cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
                        cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
                        topRow.trailingAnchor.constraint(equalTo: trashBtn.leadingAnchor, constant: -Tokens.Space.s2),
                        trashBtn.centerYAnchor.constraint(equalTo: topWrap.centerYAnchor),
                        // On the same spot as the arrow at the end of other rows.
                        trashBtn.centerXAnchor.constraint(equalTo: topWrap.trailingAnchor, constant: -Tokens.IconSize.small / 2),
                        chev.centerXAnchor.constraint(equalTo: trashBtn.centerXAnchor),
                        chev.centerYAnchor.constraint(equalTo: trashBtn.centerYAnchor),
                    ])
                    listStack.addArrangedSubview(card)
                }
            }
        }

        if !live {
            stack.addArrangedSubview(spacer(Tokens.Space.s3))
            let addBtn = PillButton(style: .secondary, title: "Add exercise", icon: Tokens.symbol("plus", size: Tokens.IconSize.medium), wide: true)
            addBtn.addAction(UIAction { [weak self] _ in
                let picker = PickerSheetController(onAdd: { name in
                    let added = Sets.withSets(Sets.newExercise(name))
                    self?.updateSplit { s in
                        var c = s; c.exercises.append(added); return c
                    }
                    return {
                        self?.updateSplit { s in
                            var c = s; c.exercises.removeAll { $0.id == added.id }; return c
                        }
                    }
                })
                self?.present(picker, animated: true)
            }, for: .touchUpInside)
            addBtn.accessibilityIdentifier = "splitAdd"
            stack.addArrangedSubview(addBtn)
        }

        if editing {
            stack.addArrangedSubview(spacer(Tokens.Space.s6))
            let delBtn = PillButton(style: .discard, title: "Delete split")
            delBtn.addAction(UIAction { [weak self] _ in self?.confirmDeleteSplit(split) }, for: .touchUpInside)
            delBtn.accessibilityIdentifier = "splitDelete"
            stack.addArrangedSubview(delBtn)
        } else if let last = lastSession {
            stack.addArrangedSubview(spacer(Tokens.Space.s6))
            let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            card.accessibilityIdentifier = "splitLast"
            let left = UIStackView(arrangedSubviews: [
                makeLabel("Last time", font: Tokens.Font.t14, color: Tokens.Color.muted),
                makeLabel(Format.longDay(last.finishedAt!), font: Tokens.Font.t16),
            ])
            left.axis = .vertical
            left.spacing = Tokens.Space.tight
            let right = makeLabel("\(Format.hoursMinutes(Metrics.sessionMinutes(last)))\n\(Format.total(Metrics.volume(last), unit: unit)) \(unit.rawValue)", font: Tokens.Font.t14Num, color: Tokens.Color.muted)
            right.textAlignment = .right
            right.setContentHuggingPriority(.required, for: .horizontal)
            let row = UIStackView(arrangedSubviews: [left, right, makeChevron()])
            row.axis = .horizontal
            row.alignment = .center
            row.spacing = Tokens.Space.s3
            row.isUserInteractionEnabled = false
            row.translatesAutoresizingMaskIntoConstraints = false
            let btn = CardRowButton()
            btn.isAccessibilityElement = true
            btn.accessibilityTraits = .button
            btn.accessibilityLabel = "Last time, \(Format.longDay(last.finishedAt!))"
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.addAction(UIAction { [weak self] _ in
                self?.navigationController?.pushViewController(SessionViewController(sessionId: last.id, backLabel: "Back to split"), animated: true)
            }, for: .touchUpInside)
            btn.addSubview(row)
            card.addSubview(btn)
            NSLayoutConstraint.activate([
                btn.topAnchor.constraint(equalTo: card.topAnchor), btn.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                btn.leadingAnchor.constraint(equalTo: card.leadingAnchor), btn.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                row.topAnchor.constraint(equalTo: btn.topAnchor, constant: Tokens.Space.s3),
                row.bottomAnchor.constraint(equalTo: btn.bottomAnchor, constant: -Tokens.Space.s3),
                row.leadingAnchor.constraint(equalTo: btn.leadingAnchor, constant: Tokens.Space.s4),
                row.trailingAnchor.constraint(equalTo: btn.trailingAnchor, constant: -Tokens.Space.s4),
            ])
            stack.addArrangedSubview(card)
        }
    }

    private func topSetText(_ ex: Exercise, last: [String: [Exercise]], unit: WeightUnit) -> String {
        let sets = TrainingEngine.lastTime(of: ex, in: last)?.sets ?? []
        guard let best = Sets.bestSet(sets, of: ex.name) else { return "New" }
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

    /// A tap redraws the row with its arrow already turned, so the arrow turns from where it was.
    private func turnArrow(of id: String?, opening: Bool) {
        guard let id, let arrow = exArrows[id] else { return }
        let turned = CGAffineTransform(rotationAngle: .pi)
        arrow.transform = opening ? .identity : turned
        Motion.animate(Motion.standard) { arrow.transform = opening ? turned : .identity }
    }

    private func confirmRemoveExercise(_ ex: Exercise) {
        presentAsk(from: self, title: "Remove \(ex.name)?", message: "Past workouts stay.", action: "Remove", danger: true) { [weak self] yes in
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

    func openSplitOptions() {
        let data = TrackStore.shared.state
        guard let split = data.splits.first(where: { $0.id == splitId }) else { return }
        let live = data.active?.splitId == splitId
        let sheet = TrackSheetController(title: split.name)
        let card = CardGroupView(inSheet: true)

        if !live {
            let editRow = ListRowButton(title: "Edit split", trailingIcon: Tokens.symbol("pencil", size: Tokens.IconSize.small))
            editRow.addAction(UIAction { [weak self, weak sheet] _ in
                sheet?.dismissQuickly {
                    guard let self else { return }
                    self.editingMode = true
                    Motion.glideList(in: self.scrollView, views: { self.stack.arrangedSubviews }) {
                        self.render()
                    }
                }
            }, for: .touchUpInside)
            card.addRow(editRow)
        }

        let shareRow = ListRowButton(title: "Share split", trailingIcon: Tokens.symbol("square.and.arrow.up", size: Tokens.IconSize.small))
        shareRow.addAction(UIAction { [weak self, weak sheet] _ in
            let text = Backup.encodeSplit(split)
            sheet?.dismissQuickly {
                guard let self else { return }
                let act = UIActivityViewController(activityItems: [text], applicationActivities: nil)
                self.topMostPresenter.present(act, animated: true)
            }
        }, for: .touchUpInside)
        card.addRow(shareRow)

        if !live {
            let delRow = ListRowButton(title: "Delete split", danger: true, trailingIcon: Tokens.symbol("trash", size: Tokens.IconSize.small))
            delRow.addAction(UIAction { [weak self, weak sheet] _ in
                sheet?.turnInto { self?.confirmDeleteSplit(split) }
            }, for: .touchUpInside)
            card.addRow(delRow)
        }

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    private func confirmDeleteSplit(_ split: Split) {
        askToDelete(split, from: self) { [weak self] in
            self?.navigationController?.popViewController(animated: true)
        }
    }
}

/// `onDelete` runs before the Undo message shows.
@MainActor
func askToDelete(_ split: Split, from vc: UIViewController, immediateConfirm: Bool = false, onDelete: @escaping () -> Void = {}) {
    presentAsk(from: vc, title: "Delete \(split.name)?", message: "Past workouts stay.", action: "Delete split", danger: true, immediateConfirm: immediateConfirm) { yes in
        guard yes else { return }
        let index = TrackStore.shared.state.splits.firstIndex(where: { $0.id == split.id }) ?? 0
        TrackStore.shared.commit { s in var n = s; n.splits.removeAll { $0.id == split.id }; return n }
        onDelete()
        ToastManager.shared.offerUndo("Split deleted.") {
            guard !TrackStore.shared.state.splits.contains(where: { $0.id == split.id }) else { return false }
            TrackStore.shared.commit { s in var n = s; n.splits.insert(split, at: min(index, n.splits.count)); return n }
            return true
        }
    }
}
