import UIKit

final class TodayViewController: UIViewController {
    private static let offerHiddenKey = "track.neon.importOfferHidden"

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    nonisolated(unsafe) private var observerId: UUID?
    private var clockTimer: Timer?
    private var arranging = false
    private var discarding = false
    private var armedSplitId: String?
    private var userPickedSplitId: String?
    private var displayedSplitId: String?
    private var splitArmUpdaters: [String: (Bool) -> Void] = [:]
    private var splitDotUpdaters: [String: (Bool, Bool) -> Void] = [:]
    private var discardUpdater: ((Bool) -> Void)?
    private var swipeHandlers: [SwipeArmHandler] = []
    private var reorderController: StackReorderController?
    /// Kept between renders, so its arrows can turn into the tick.
    private lazy var arrangeBtn: ControlButton = {
        let btn = ControlButton(icon: arrangeIcon)
        btn.accessibilityIdentifier = "arrangeSplits"
        btn.addAction(UIAction { [weak self] _ in self?.toggleArranging() }, for: .touchUpInside)
        return btn
    }()
    private(set) weak var workoutCard: UIView?
    /// Each split row's chevron, or its grip while arranging.
    private var rowMarks: [UIView] = []
    private weak var durationLabel: UILabel?
    private weak var activeNameLabel: UILabel?
    private weak var setsDoneLabel: UILabel?
    private weak var upNextDetailsStack: UIStackView?
    private weak var upNextNameLabel: UILabel?
    private weak var upNextDetailLabel: UILabel?
    private weak var upNextLastLabel: UILabel?
    private var upNextAnimToken = 0
    private var isDirty = false
    private var suppressNextRender = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        view.addSubview(scrollView)

        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: Tokens.Space.s4),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -(Tokens.Size.nav + 3 * Tokens.Space.s4 + Tokens.Size.scrollTail)),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        observerId = TrackStore.shared.observe([.splits, .sessions, .active, .settings]) { [weak self] _ in
            guard let self else { return }
            if TrackStore.shared.state.active != nil { self.userPickedSplitId = nil }
            if self.suppressNextRender {
                self.suppressNextRender = false
                self.isDirty = true
                return
            }
            if self.view.window == nil { self.isDirty = true; return }
            self.render()
        }
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if isDirty {
            isDirty = false
            // Back from the workout: only its card changed, so the rest of Home waits until the move is over.
            if let transitionCoordinator, let active = TrackStore.shared.state.active, durationLabel != nil {
                activeNameLabel?.text = active.name
                setsDoneLabel?.text = setsDoneText(active)
                transitionCoordinator.animate(alongsideTransition: nil) { [weak self] context in
                    if context.isCancelled { self?.isDirty = true } else { self?.render() }
                }
            } else {
                render()
            }
        }
        startClockIfNeeded()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isDirty {
            isDirty = false
            render()
        }
        clockTimer?.invalidate() // after render, which may start it
        clockTimer = nil
    }

    deinit {
        if let id = observerId { TrackStore.detachObserver(id) }
    }

    private func startClockIfNeeded() {
        clockTimer?.invalidate()
        guard let active = TrackStore.shared.state.active else { return }
        // Sync immediately on appear (zero 1-second lag when returning from Workout)
        durationLabel?.text = Format.duration(max(0, Double(nowMs() - active.startedAt) / 1000))
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let active = TrackStore.shared.state.active else { return }
                let elapsed = max(0, Double(nowMs() - active.startedAt) / 1000)
                self?.durationLabel?.text = Format.duration(elapsed)
            }
        }
    }

    private func render() {
        swipeHandlers = []
        splitArmUpdaters = [:]
        splitDotUpdaters = [:]
        rowMarks = []
        discardUpdater = nil
        durationLabel = nil
        activeNameLabel = nil
        setsDoneLabel = nil
        upNextDetailsStack = nil
        upNextNameLabel = nil
        upNextDetailLabel = nil
        upNextLastLabel = nil
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let data = TrackStore.shared.state
        let now = nowMs()
        let weekDone = Set(Metrics.weeklySessions(data.sessions, at: now).compactMap { $0.finishedAt.map(Metrics.dayKey) }).count
        let goal = data.settings.weeklyGoal

        // Header: mark + "track", Settings button
        let brandStack = UIStackView(arrangedSubviews: [TrackMarkView(), makeLabel("track", font: Tokens.Font.t20)])
        brandStack.axis = .horizontal
        brandStack.alignment = .center
        brandStack.spacing = Tokens.Space.s2

        let settingsBtn = ControlButton(icon: Tokens.symbol("gearshape", size: Tokens.IconSize.regular))
        settingsBtn.accessibilityLabel = "Settings"
        settingsBtn.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(SettingsViewController(), animated: true)
        }, for: .touchUpInside)

        let head = UIStackView(arrangedSubviews: [brandStack, UIView(), settingsBtn])
        head.axis = .horizontal
        head.alignment = .center
        stack.addArrangedSubview(head)

        // Date + headline
        stack.addArrangedSubview(spacer(Tokens.Space.s2))
        stack.addArrangedSubview(makeLabel(Format.longDay(now), font: Tokens.Font.t14, color: Tokens.Color.muted))
        stack.addArrangedSubview(makeLabel(data.active != nil ? "Keep going" : "Ready to train", font: Tokens.Font.t32))

        // Up next / In progress card
        stack.addArrangedSubview(spacer(Tokens.Space.s4))
        var lastFinishedBySplit: [String: Int64] = [:]
        for session in data.sessions {
            guard let fin = session.finishedAt else { continue }
            if let prev = lastFinishedBySplit[session.splitId], prev >= fin { continue }
            lastFinishedBySplit[session.splitId] = fin
        }
        let defaultNext = data.splits.sorted { a, b in
            (lastFinishedBySplit[a.id] ?? -1) < (lastFinishedBySplit[b.id] ?? -1)
        }.first
        let nextSplit: Split?
        if data.active != nil {
            userPickedSplitId = nil
            nextSplit = defaultNext
        } else if let picked = userPickedSplitId, let match = data.splits.first(where: { $0.id == picked }) {
            nextSplit = match
        } else {
            userPickedSplitId = nil
            nextSplit = defaultNext
        }
        displayedSplitId = nextSplit?.id
        if data.active != nil && clockTimer == nil { startClockIfNeeded() }

        stack.addArrangedSubview(makeUpNextCard(data: data, nextSplit: nextSplit, weekDone: weekDone, goal: goal))

        // Empty Home CSV import offer
        let offerHidden = UserDefaults.standard.bool(forKey: Self.offerHiddenKey)
        if !offerHidden && data.sessions.isEmpty && data.active == nil {
            stack.addArrangedSubview(spacer(Tokens.Space.s3))
            stack.addArrangedSubview(makeImportOfferCard())
        }

        // Your splits section
        if !data.splits.isEmpty {
            stack.addArrangedSubview(spacer(Tokens.Space.s6))
            let splitsTitle = makeLabel("Your splits", font: Tokens.Font.t20)
            let pair = UIStackView()
            pair.axis = .horizontal
            pair.spacing = Tokens.Space.s1
            if data.splits.count > 1 {
                arrangeBtn.accessibilityLabel = arranging ? "Done arranging splits" : "Arrange splits"
                pair.addArrangedSubview(arrangeBtn)
            }
            if !arranging {
                let plusBtn = ControlButton(icon: Tokens.symbol("plus", size: Tokens.IconSize.medium))
                plusBtn.accessibilityLabel = "New split"
                plusBtn.accessibilityIdentifier = "newSplit" // fades back in after arranging
                plusBtn.addAction(UIAction { [weak self] _ in self?.openNewSplit() }, for: .touchUpInside)
                pair.addArrangedSubview(plusBtn)
            }
            let splitsHead = UIStackView(arrangedSubviews: [splitsTitle, UIView(), pair])
            splitsHead.axis = .horizontal
            splitsHead.alignment = .center
            stack.addArrangedSubview(splitsHead)

            stack.addArrangedSubview(spacer(Tokens.Space.s3))
            let listStack = UIStackView()
            listStack.axis = .vertical
            listStack.spacing = Tokens.Space.s3
            stack.addArrangedSubview(listStack)

            if arranging {
                let rc = StackReorderController(stack: listStack) { from, steps in
                    TrackStore.shared.commit { state in
                        var next = state
                        next.splits = TrainingEngine.move(state.splits, from: from, by: steps)
                        return next
                    }
                }
                self.reorderController = rc
                for split in data.splits {
                    let detail = "\(Format.plural(split.exercises.count, "exercise"))\(Format.dot)\(Format.plural(Sets.plannedCount(split.exercises), "set"))"
                    let row = ArrangeRowView(id: split.id, name: split.name, detail: detail) { [weak rc] r, gr in
                        rc?.handlePan(row: r, gr: gr)
                    }
                    row.accessibilityIdentifier = "split.\(split.id)"
                    rowMarks.append(row.gripButton)
                    listStack.addArrangedSubview(row)
                }
            } else {
                let activeDotId = data.active == nil ? nextSplit?.id : nil
                for split in data.splits {
                    listStack.addArrangedSubview(makeSplitCard(split, isUpNext: split.id == activeDotId))
                }
            }
        } else if data.active == nil {
            stack.addArrangedSubview(spacer(Tokens.Space.s6))
            stack.addArrangedSubview(makeLabel("Ready-made splits", font: Tokens.Font.t20))
            stack.addArrangedSubview(spacer(Tokens.Space.s3))
            stack.addArrangedSubview(AddSplitSheetController.makeTemplatesCard(SplitTemplates.all, inSheet: false) { [weak self] split in
                self?.addFirstSplit(split)
            })
        }
    }

    private var arrangeIcon: UIImage? {
        Tokens.symbol(arranging ? "checkmark" : "arrow.up.arrow.down", size: Tokens.IconSize.medium)
    }

    private func toggleArranging() {
        MorphProbe.markTap("arrange-icon")
        arranging.toggle()
        armedSplitId = nil
        let doneProbe = MorphProbe.begin("arrange-icon", in: view)
        Motion.glideList(in: scrollView, views: { stack.arrangedSubviews }) { render() }
        if let icon = arrangeIcon { arrangeBtn.changeSymbol(to: icon) }
        let marks = rowMarks
        marks.forEach { $0.alpha = 0 }
        Motion.fade(Motion.fast) { marks.forEach { $0.alpha = 1 } } completion: { doneProbe() }
    }

    private func setsDoneText(_ active: Session) -> String {
        let done = active.exercises.reduce(0) { $0 + Sets.doneCount($1.sets) }
        return "\(done) of \(Format.plural(Sets.plannedCount(active.exercises), "set")) done"
    }

    private func makeUpNextCard(data: Training, nextSplit: Split?, weekDone: Int, goal: Int) -> UIView {
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        workoutCard = card
        let cardStack = UIStackView()
        cardStack.axis = .vertical
        cardStack.spacing = Tokens.Space.s4
        card.addPadded(cardStack)

        let topRow = UIStackView()
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = Tokens.Space.s4

        if data.active != nil || nextSplit != nil {
            let ring = RingView(size: Tokens.RingSpec.weekSize, stroke: Tokens.RingSpec.weekStroke, value: CGFloat(weekDone) / CGFloat(max(1, goal)))
            let countAttr = NSMutableAttributedString(string: "\(weekDone)", attributes: [.font: Tokens.Font.t28, .foregroundColor: Tokens.Color.text])
            countAttr.append(NSAttributedString(string: "/\(goal)", attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.muted]))
            let countLbl = UILabel()
            countLbl.attributedText = countAttr
            let subLbl = makeLabel("week", font: Tokens.Font.t12, color: Tokens.Color.muted)
            let centerStack = UIStackView(arrangedSubviews: [countLbl, subLbl])
            centerStack.axis = .vertical
            centerStack.alignment = .center
            centerStack.spacing = 0
            centerStack.translatesAutoresizingMaskIntoConstraints = false
            ring.addSubview(centerStack)
            NSLayoutConstraint.activate([
                centerStack.centerXAnchor.constraint(equalTo: ring.centerXAnchor),
                centerStack.centerYAnchor.constraint(equalTo: ring.centerYAnchor),
            ])
            topRow.addArrangedSubview(ring)
        }

        let info = UIStackView()
        info.axis = .vertical
        info.alignment = .leading
        info.spacing = Tokens.Space.s1

        if let active = data.active {
            info.addArrangedSubview(makeLabel("In progress", font: Tokens.Font.t14, color: Tokens.Color.muted))
            let nameLbl = makeLabel(active.name, font: Tokens.Font.t20)
            self.activeNameLabel = nameLbl
            info.addArrangedSubview(nameLbl)
            let dur = makeLabel(Format.duration(max(0, Double(nowMs() - active.startedAt) / 1000)), font: Tokens.Font.t14Num, color: Tokens.Color.muted)
            self.durationLabel = dur
            info.addArrangedSubview(dur)
            let setsLbl = makeLabel(setsDoneText(active), font: Tokens.Font.t14Num, color: Tokens.Color.muted)
            self.setsDoneLabel = setsLbl
            info.addArrangedSubview(setsLbl)
        } else if let split = nextSplit {
            info.addArrangedSubview(makeLabel("Up next", font: Tokens.Font.t14, color: Tokens.Color.muted))
            let nameLbl = makeLabel(split.name, font: Tokens.Font.t20)
            let detailLbl = makeLabel("\(Format.plural(split.exercises.count, "exercise"))\(Format.dot)\(Format.plural(Sets.plannedCount(split.exercises), "set"))", font: Tokens.Font.t14, color: Tokens.Color.muted)
            let lastFin = TrainingEngine.latestSplitSession(data.sessions, splitId: split.id)?.finishedAt
            let lastLbl = makeLabel(lastFin.map { Format.ago($0) } ?? "Not done yet", font: Tokens.Font.t14, color: Tokens.Color.muted)
            let detailsStack = UIStackView(arrangedSubviews: [nameLbl, detailLbl, lastLbl])
            detailsStack.axis = .vertical
            detailsStack.alignment = .leading
            detailsStack.spacing = Tokens.Space.s1
            info.addArrangedSubview(detailsStack)
            self.upNextDetailsStack = detailsStack
            self.upNextNameLabel = nameLbl
            self.upNextDetailLabel = detailLbl
            self.upNextLastLabel = lastLbl
        } else {
            info.addArrangedSubview(makeLabel("No splits yet", font: Tokens.Font.t20))
        }
        topRow.addArrangedSubview(info)
        cardStack.addArrangedSubview(topRow)

        if data.active != nil {
            let btnBox = UIView()
            let contBtn = PillButton(style: .primary, title: "Continue workout", icon: Tokens.symbol("play.fill", size: Tokens.IconSize.small))
            contBtn.addAction(UIAction { [weak self] _ in
                MorphProbe.markTap("home-card-open")
                self?.openWorkout(from: CardLift(self?.workoutCard))
            }, for: .touchUpInside)
            let discBtn = PillButton(style: .discard, title: "Discard workout", icon: Tokens.symbol("trash", size: Tokens.IconSize.small, weight: .bold))
            discBtn.addAction(UIAction { [weak self] _ in self?.confirmDiscard() }, for: .touchUpInside)

            contBtn.translatesAutoresizingMaskIntoConstraints = false
            discBtn.translatesAutoresizingMaskIntoConstraints = false
            btnBox.addSubview(contBtn)
            btnBox.addSubview(discBtn)
            NSLayoutConstraint.activate([
                contBtn.topAnchor.constraint(equalTo: btnBox.topAnchor),
                contBtn.bottomAnchor.constraint(equalTo: btnBox.bottomAnchor),
                contBtn.leadingAnchor.constraint(equalTo: btnBox.leadingAnchor),
                contBtn.trailingAnchor.constraint(equalTo: btnBox.trailingAnchor),
                discBtn.topAnchor.constraint(equalTo: btnBox.topAnchor),
                discBtn.bottomAnchor.constraint(equalTo: btnBox.bottomAnchor),
                discBtn.leadingAnchor.constraint(equalTo: btnBox.leadingAnchor),
                discBtn.trailingAnchor.constraint(equalTo: btnBox.trailingAnchor),
            ])
            contBtn.isHidden = discarding
            discBtn.isHidden = !discarding
            cardStack.addArrangedSubview(btnBox)

            let updateDiscard: (Bool) -> Void = { [weak self, weak btnBox, weak contBtn, weak discBtn] on in
                guard let self, let btnBox, let contBtn, let discBtn else { return }
                self.discarding = on
                Motion.crossFade(btnBox, animated: true) {
                    contBtn.isHidden = on
                    discBtn.isHidden = !on
                }
            }
            discardUpdater = updateDiscard

            let handler = SwipeArmHandler(view: card, armed: { [weak self] in self?.discarding ?? false }, setArmed: { on in
                updateDiscard(on)
            })
            swipeHandlers.append(handler)
        } else if let split = nextSplit {
            let btn = PillButton(style: .primary, title: "Start workout", icon: Tokens.symbol("play.fill", size: Tokens.IconSize.small))
            btn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                let picked = self.userPickedSplitId.flatMap { id in TrackStore.shared.state.splits.first(where: { $0.id == id }) } ?? split
                self.startWorkout(picked)
            }, for: .touchUpInside)
            cardStack.addArrangedSubview(btn)

            if data.splits.count > 1 {
                let left = UISwipeGestureRecognizer(target: self, action: #selector(swipeUpNextLeft))
                left.direction = .left
                let right = UISwipeGestureRecognizer(target: self, action: #selector(swipeUpNextRight))
                right.direction = .right
                card.addGestureRecognizer(left)
                card.addGestureRecognizer(right)
            }
        } else {
            let btn = PillButton(style: .primary, title: "New split", icon: Tokens.symbol("plus", size: Tokens.IconSize.small, weight: .bold))
            btn.addAction(UIAction { [weak self] _ in self?.openNewSplit() }, for: .touchUpInside)
            cardStack.addArrangedSubview(btn)
        }
        return card
    }

    private func makeImportOfferCard() -> UIView {
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let tapRow = UIControl()
        tapRow.addAction(UIAction { [weak self] _ in
            self?.present(CsvImportSheetController(), animated: true)
        }, for: .touchUpInside)

        let titles = UIStackView(arrangedSubviews: [
            makeLabel("Used another app?", font: Tokens.Font.t16),
            makeLabel("Import a CSV file", font: Tokens.Font.t14, color: Tokens.Color.muted),
        ])
        titles.axis = .vertical
        titles.spacing = Tokens.Space.tight
        titles.isUserInteractionEnabled = false

        let chev = UIImageView(image: Tokens.symbol("chevron.right", size: Tokens.IconSize.small, weight: .semibold))
        chev.tintColor = Tokens.Color.muted
        chev.setContentHuggingPriority(.required, for: .horizontal)

        let left = UIStackView(arrangedSubviews: [titles, chev])
        left.axis = .horizontal
        left.alignment = .center
        left.spacing = Tokens.Space.s3
        left.isUserInteractionEnabled = false
        left.translatesAutoresizingMaskIntoConstraints = false
        tapRow.addSubview(left)
        NSLayoutConstraint.activate([
            left.topAnchor.constraint(equalTo: tapRow.topAnchor, constant: Tokens.Space.s3),
            left.bottomAnchor.constraint(equalTo: tapRow.bottomAnchor, constant: -Tokens.Space.s3),
            left.leadingAnchor.constraint(equalTo: tapRow.leadingAnchor, constant: Tokens.Space.s4),
            left.trailingAnchor.constraint(equalTo: tapRow.trailingAnchor, constant: -Tokens.Space.s3),
        ])

        let close = CloseButton(accessibilityLabel: "Hide this")
        close.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            UserDefaults.standard.set(true, forKey: Self.offerHiddenKey)
            Motion.glideList(in: self.scrollView, views: { self.stack.arrangedSubviews }) {
                self.render()
            }
            ToastManager.shared.toast("Find it in Settings › Data.")
        }, for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [tapRow, close])
        row.axis = .horizontal
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s2),
        ])
        return card
    }

    @objc private func swipeUpNextLeft() { stepUpNext(by: 1) }
    @objc private func swipeUpNextRight() { stepUpNext(by: -1) }

    private func stepUpNext(by delta: Int) {
        let data = TrackStore.shared.state
        guard data.active == nil, data.splits.count > 1 else { return }
        let oldId = userPickedSplitId ?? displayedSplitId
        let curIdx = oldId.flatMap { id in data.splits.firstIndex(where: { $0.id == id }) } ?? 0
        let nextIdx = (curIdx + delta + data.splits.count) % data.splits.count
        let nextSplit = data.splits[nextIdx]
        guard nextSplit.id != oldId else { return }

        userPickedSplitId = nextSplit.id
        displayedSplitId = nextSplit.id
        Haptics.tap()
        if let oldId { splitDotUpdaters[oldId]?(false, true) }
        splitDotUpdaters[nextSplit.id]?(true, true)

        let applyText = {
            self.upNextNameLabel?.text = nextSplit.name
            self.upNextDetailLabel?.text = "\(Format.plural(nextSplit.exercises.count, "exercise"))\(Format.dot)\(Format.plural(Sets.plannedCount(nextSplit.exercises), "set"))"
            let lastFin = TrainingEngine.latestSplitSession(data.sessions, splitId: nextSplit.id)?.finishedAt
            self.upNextLastLabel?.text = lastFin.map { Format.ago($0) } ?? "Not done yet"
        }

        guard let box = upNextDetailsStack, !Motion.isReduced else {
            applyText()
            return
        }
        upNextAnimToken += 1
        let token = upNextAnimToken
        let shift: CGFloat = delta > 0 ? -Tokens.Space.s4 : Tokens.Space.s4
        UIView.animate(withDuration: Motion.fast * 0.45, delay: 0, options: [.curveEaseIn, .allowUserInteraction, .beginFromCurrentState]) {
            box.alpha = 0
            box.transform = CGAffineTransform(translationX: shift, y: 0)
        } completion: { [weak self] _ in
            guard let self, self.upNextAnimToken == token else { return }
            applyText()
            box.transform = CGAffineTransform(translationX: -shift, y: 0)
            Motion.animate(Motion.fast) {
                box.alpha = 1
                box.transform = .identity
            }
        }
    }

    private func makeSplitCard(_ split: Split, isUpNext: Bool) -> UIView {
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        card.accessibilityIdentifier = "split.\(split.id)"
        let armed = armedSplitId == split.id

        let detail = "\(Format.plural(split.exercises.count, "exercise"))\(Format.dot)\(Format.plural(Sets.plannedCount(split.exercises), "set"))"
        let dot = UIView()
        dot.backgroundColor = Tokens.Color.green
        dot.layer.cornerRadius = Tokens.Size.activeDot / 2
        dot.isUserInteractionEnabled = false
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: Tokens.Size.activeDot),
            dot.heightAnchor.constraint(equalToConstant: Tokens.Size.activeDot),
        ])
        dot.alpha = isUpNext ? 1 : 0
        dot.transform = isUpNext ? .identity : CGAffineTransform(scaleX: Tokens.Size.activeDotHiddenScale, y: Tokens.Size.activeDotHiddenScale)

        let chev = UIImageView(image: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
        chev.tintColor = Tokens.Color.muted
        chev.contentMode = .scaleAspectFit
        chev.isUserInteractionEnabled = false
        chev.translatesAutoresizingMaskIntoConstraints = false
        chev.setContentHuggingPriority(.required, for: .horizontal)
        chev.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            chev.widthAnchor.constraint(equalToConstant: Tokens.IconSize.small),
            chev.heightAnchor.constraint(equalToConstant: Tokens.IconSize.small),
        ])

        rowMarks.append(chev)

        let trailingGroup = UIStackView(arrangedSubviews: [dot, chev])
        trailingGroup.axis = .horizontal
        trailingGroup.alignment = .center
        trailingGroup.spacing = Tokens.Space.s2
        trailingGroup.isUserInteractionEnabled = false
        trailingGroup.setContentHuggingPriority(.required, for: .horizontal)
        trailingGroup.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailingGroup.alpha = armed ? 0 : 1

        let rowBtn = ListRowButton(title: split.name, subtitle: detail, trailingView: trailingGroup, minHeight: Tokens.Size.control + 2 * Tokens.Space.s3)
        rowBtn.addAction(UIAction { [weak self] _ in
            if let armedId = self?.armedSplitId {
                self?.setArmedSplit(nil)
                if armedId == split.id { return }
                return
            }
            self?.navigationController?.pushViewController(SplitViewController(splitId: split.id), animated: true)
        }, for: .touchUpInside)

        let trash = ControlButton(icon: Tokens.symbol("trash", size: Tokens.IconSize.medium), flat: true, color: Tokens.Color.red)
        trash.accessibilityLabel = "Delete \(split.name)"
        trash.addAction(UIAction { [weak self] _ in self?.confirmRemoveSplit(split) }, for: .touchUpInside)
        trash.isHidden = !armed
        trash.alpha = armed ? 1 : 0

        rowBtn.translatesAutoresizingMaskIntoConstraints = false
        trash.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(rowBtn)
        card.addSubview(trash)

        NSLayoutConstraint.activate([
            rowBtn.topAnchor.constraint(equalTo: card.topAnchor),
            rowBtn.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            rowBtn.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            rowBtn.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            trash.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            trash.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s2),
        ])

        splitDotUpdaters[split.id] = { [weak dot] active, animated in
            guard let dot else { return }
            let apply = {
                dot.alpha = active ? 1 : 0
                dot.transform = active ? .identity : CGAffineTransform(scaleX: Tokens.Size.activeDotHiddenScale, y: Tokens.Size.activeDotHiddenScale)
            }
            if animated && !Motion.isReduced {
                Motion.animate(Motion.fast) { apply() }
            } else {
                apply()
            }
        }

        splitArmUpdaters[split.id] = { [weak rowBtn, weak trash, weak trailingGroup] on in
            guard let trash else { return }
            if on {
                rowBtn?.cancelTracking(with: nil)
                rowBtn?.isHighlighted = false
                trash.isHidden = false
            }
            Motion.animate(Motion.fast) {
                trash.alpha = on ? 1 : 0
                trailingGroup?.alpha = on ? 0 : 1
            } completion: {
                if !on && trash.alpha == 0 { trash.isHidden = true }
            }
            if on { Motion.popIn(trash) }
        }

        let handler = SwipeArmHandler(view: card, armed: { [weak self] in self?.armedSplitId == split.id }, setArmed: { [weak self] on in
            self?.setArmedSplit(on ? split.id : nil)
        })
        swipeHandlers.append(handler)
        return card
    }

    private func setArmedSplit(_ id: String?) {
        let prev = armedSplitId
        guard prev != id else { return }
        armedSplitId = id
        if let prev { splitArmUpdaters[prev]?(false) }
        if let id { splitArmUpdaters[id]?(true) }
    }

    private func startWorkout(_ split: Split) {
        MorphProbe.markTap("home-card-open")
        do {
            let next = try TrainingEngine.startSession(TrackStore.shared.state, split: split)
            let lift = CardLift(workoutCard) // before the commit changes the card
            suppressNextRender = true
            TrackStore.shared.commit { _ in next }
            openWorkout(from: lift)
        } catch {
            ToastManager.shared.error(error.localizedDescription)
        }
    }

    private func openWorkout(from lift: CardLift?) {
        (navigationController as? TrackNavigationController)?.push(WorkoutViewController(), from: lift)
    }

    private func confirmDiscard() {
        discardUpdater?(false)
        presentAsk(from: self, title: "Discard this workout?", message: "Logged sets won’t be saved.", action: "Discard workout", danger: true, immediateConfirm: true) { yes in
            guard yes, let active = TrackStore.shared.state.active else { return }
            let keptRest = TrackStore.shared.state.restUntil
            RestAlert.cancel()
            RestLive.end()
            TrackStore.shared.commit { s in
                var next = s; next.active = nil; next.restUntil = nil; return next
            }
            ToastManager.shared.offerUndo("Workout discarded.") {
                guard TrackStore.shared.state.active == nil else { return false }
                let now = nowMs()
                let validRest: Int64? = (keptRest ?? 0) > now ? keptRest : nil
                TrackStore.shared.commit { s in var n = s; n.active = active; n.restUntil = validRest; return n }
                if let until = validRest {
                    let from = RestTimer.fromMs(untilMs: until, restSeconds: TrackStore.shared.state.settings.restSeconds, now: now)
                    let sets = (done: Sets.loggedCount(active.exercises), planned: Sets.plannedCount(active.exercises))
                    RestAlert.schedule(untilMs: until)
                    RestLive.show(fromMs: from, untilMs: until, workout: active.name, sets: sets)
                }
                return true
            }
        }
    }

    private func confirmRemoveSplit(_ split: Split) {
        setArmedSplit(nil)
        presentAsk(from: self, title: "Delete \(split.name)?", message: "Past workouts stay.", action: "Delete split", danger: true, immediateConfirm: true) { yes in
            guard yes else { return }
            let index = TrackStore.shared.state.splits.firstIndex(where: { $0.id == split.id }) ?? 0
            TrackStore.shared.commit { s in
                var n = s; n.splits.removeAll { $0.id == split.id }; return n
            }
            ToastManager.shared.offerUndo("Split deleted.") {
                guard !TrackStore.shared.state.splits.contains(where: { $0.id == split.id }) else { return false }
                TrackStore.shared.commit { s in
                    var n = s; n.splits.insert(split, at: min(index, n.splits.count)); return n
                }
                return true
            }
        }
    }

    private func addFirstSplit(_ split: Split) {
        guard TrackStore.shared.state.splits.isEmpty else { return }
        TrackStore.shared.commit { s in
            var n = s; n.splits.append(split); return n
        }
        navigationController?.pushViewController(SplitViewController(splitId: split.id), animated: true)
    }

    private func openNewSplit() {
        let sheet = AddSplitSheetController(initialTab: .new) { [weak self] split in
            self?.navigationController?.pushViewController(SplitViewController(splitId: split.id), animated: true)
        }
        present(sheet, animated: true)
    }
}
