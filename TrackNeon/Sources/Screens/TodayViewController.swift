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
    private var selectedSplitId: String?
    private var splitArmUpdaters: [String: (Bool) -> Void] = [:]
    private var splitDotUpdaters: [String: (Bool, Bool) -> Void] = [:]
    private var discardUpdater: ((Bool) -> Void)?
    private var swipeHandlers: [SwipeArmHandler] = []
    private var reorderController: StackReorderController?
    private weak var durationLabel: UILabel?
    private weak var upNextDetailsStack: UIStackView?
    private weak var upNextNameLabel: UILabel?
    private weak var upNextDetailLabel: UILabel?
    private weak var upNextLastLabel: UILabel?
    private var upNextAnimToken = 0
    private var isDirty = false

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
            if self.view.window == nil { self.isDirty = true; return }
            self.render()
        }
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if isDirty {
            isDirty = false
            render()
        }
        startClockIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        clockTimer?.invalidate()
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
        discardUpdater = nil
        durationLabel = nil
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
        let defaultNext = data.splits.sorted { a, b in
            let la = TrainingEngine.latestSplitSession(data.sessions, splitId: a.id)?.finishedAt ?? -1
            let lb = TrainingEngine.latestSplitSession(data.sessions, splitId: b.id)?.finishedAt ?? -1
            return la < lb
        }.first
        let nextSplit: Split?
        if let picked = selectedSplitId, let match = data.splits.first(where: { $0.id == picked }) {
            nextSplit = match
        } else {
            nextSplit = defaultNext
            selectedSplitId = defaultNext?.id
        }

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
                let arrBtn = ControlButton(icon: Tokens.symbol(arranging ? "checkmark" : "arrow.up.arrow.down", size: Tokens.IconSize.medium))
                arrBtn.accessibilityLabel = arranging ? "Done arranging splits" : "Arrange splits"
                arrBtn.addAction(UIAction { [weak self] _ in
                    guard let self else { return }
                    self.arranging.toggle()
                    self.armedSplitId = nil
                    Motion.glideList(in: self.scrollView, views: { self.stack.arrangedSubviews }) {
                        self.render()
                    }
                }, for: .touchUpInside)
                pair.addArrangedSubview(arrBtn)
            }
            if !arranging {
                let plusBtn = ControlButton(icon: Tokens.symbol("plus", size: Tokens.IconSize.medium))
                plusBtn.accessibilityLabel = "New split"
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
                    listStack.addArrangedSubview(row)
                }
            } else {
                let activeDotId = data.active == nil ? nextSplit?.id : nil
                for split in data.splits {
                    listStack.addArrangedSubview(makeSplitCard(split, isUpNext: split.id == activeDotId))
                }
            }
        }
    }

    private func makeUpNextCard(data: Training, nextSplit: Split?, weekDone: Int, goal: Int) -> UIView {
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let cardStack = UIStackView()
        cardStack.axis = .vertical
        cardStack.spacing = Tokens.Space.s4
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(cardStack)
        NSLayoutConstraint.activate([
            cardStack.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s4),
            cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
            cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
            cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
        ])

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
            info.addArrangedSubview(makeLabel(active.name, font: Tokens.Font.t20))
            let dur = makeLabel(Format.duration(max(0, Double(nowMs() - active.startedAt) / 1000)), font: Tokens.Font.t14Num, color: Tokens.Color.muted)
            self.durationLabel = dur
            info.addArrangedSubview(dur)
            let doneSets = active.exercises.reduce(0) { $0 + Sets.doneCount($1.sets) }
            let planned = Sets.plannedCount(active.exercises)
            info.addArrangedSubview(makeLabel("\(doneSets) of \(Format.plural(planned, "set")) done", font: Tokens.Font.t14Num, color: Tokens.Color.muted))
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
                self?.navigationController?.pushViewController(WorkoutViewController(), animated: true)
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
                UIView.transition(with: btnBox, duration: Motion.fast, options: [.transitionCrossDissolve, .allowUserInteraction]) {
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
                let picked = self.selectedSplitId.flatMap { id in TrackStore.shared.state.splits.first(where: { $0.id == id }) } ?? split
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
        let oldId = selectedSplitId
        let curIdx = oldId.flatMap { id in data.splits.firstIndex(where: { $0.id == id }) } ?? 0
        let nextIdx = (curIdx + delta + data.splits.count) % data.splits.count
        let nextSplit = data.splits[nextIdx]
        guard nextSplit.id != oldId else { return }

        selectedSplitId = nextSplit.id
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
        do {
            let next = try TrainingEngine.startSession(TrackStore.shared.state, split: split)
            TrackStore.shared.commit { _ in next }
            navigationController?.pushViewController(WorkoutViewController(), animated: true)
        } catch {
            ToastManager.shared.error(error.localizedDescription)
        }
    }

    private func confirmDiscard() {
        discardUpdater?(false)
        presentAsk(from: self, title: "Discard this workout?", message: "Logged sets won’t be saved.", action: "Discard workout", danger: true, immediateConfirm: true) { yes in
            guard yes, let active = TrackStore.shared.state.active else { return }
            RestAlert.cancel()
            RestLive.end()
            TrackStore.shared.commit { s in
                var next = s; next.active = nil; next.restUntil = nil; return next
            }
            ToastManager.shared.offerUndo("Workout discarded.") {
                guard TrackStore.shared.state.active == nil else { return false }
                TrackStore.shared.commit { s in var n = s; n.active = active; return n }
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

    private func openNewSplit() {
        let sheet = NewSplitSheetController(
            onCreated: { [weak self] split in
                self?.navigationController?.pushViewController(SplitViewController(splitId: split.id), animated: true)
            },
            onImport: { [weak self] in
                self?.openImportSplit()
            }
        )
        present(sheet, animated: true)
    }

    private func openImportSplit() {
        let sheet = ImportSplitSheetController { [weak self] split in
            guard let self else { return }
            let summary = "\(Format.plural(split.exercises.count, "exercise"))\(Format.dot)\(Format.plural(Sets.plannedCount(split.exercises), "set"))"
            presentAsk(from: self, title: "Import \(split.name)?", message: summary, action: "Import split", immediateConfirm: true) { [weak self] yes in
                guard let self, yes else { return }
                guard TrackStore.shared.state.splits.count < Limits.splits else {
                    ToastManager.shared.error("You’ve reached the \(Limits.splits)-split limit.")
                    return
                }
                TrackStore.shared.commit { s in var n = s; n.splits.append(split); return n }
                ToastManager.shared.toast("Split imported")
                self.navigationController?.pushViewController(SplitViewController(splitId: split.id), animated: true)
            }
        }
        present(sheet, animated: true)
    }
}

final class ImportSplitSheetController: TrackSheetController, UITextViewDelegate {
    private let textView = UITextView()
    private let placeholder = makeLabel("Track Split: Push A\n- Bench press · 3", font: Tokens.Font.t14, color: Tokens.Color.placeholder)
    private let errLbl = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
    private let importBtn = PillButton(style: .primary, title: "Import")
    private let onParsed: (Split) -> Void

    init(onParsed: @escaping (Split) -> Void) {
        self.onParsed = onParsed
        super.init(title: "Import split", subtitle: "Paste a shared split.")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let well = SunkWellView(radius: Tokens.Radius.inner)
        textView.backgroundColor = .clear
        textView.font = Tokens.Font.t14
        textView.textColor = Tokens.Color.text
        textView.tintColor = Tokens.Color.green
        textView.keyboardAppearance = .dark
        textView.textContainerInset = UIEdgeInsets(top: Tokens.Space.s3, left: Tokens.Space.s3, bottom: Tokens.Space.s3, right: Tokens.Space.s3)
        textView.delegate = self
        textView.translatesAutoresizingMaskIntoConstraints = false

        placeholder.isUserInteractionEnabled = false
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(textView)
        well.addSubview(placeholder)
        NSLayoutConstraint.activate([
            well.heightAnchor.constraint(equalToConstant: 132),
            textView.topAnchor.constraint(equalTo: well.topAnchor),
            textView.bottomAnchor.constraint(equalTo: well.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: well.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: well.trailingAnchor),
            placeholder.topAnchor.constraint(equalTo: well.topAnchor, constant: Tokens.Space.s3),
            placeholder.leadingAnchor.constraint(equalTo: well.leadingAnchor, constant: Tokens.Space.s3 + 4),
            placeholder.trailingAnchor.constraint(equalTo: well.trailingAnchor, constant: -Tokens.Space.s3),
        ])

        errLbl.isHidden = true
        importBtn.isEnabled = false

        let pasteBtn = PillButton(style: .secondary, title: "Paste from clipboard", icon: Tokens.symbol("doc.on.clipboard", size: Tokens.IconSize.small, weight: .semibold), wide: true)
        pasteBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            guard let clip = UIPasteboard.general.string, !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                self.errLbl.text = "Clipboard is empty."
                self.errLbl.isHidden = false
                return
            }
            Haptics.tap()
            self.textView.text = clip
            self.syncValidation(showError: true)
        }, for: .touchUpInside)

        importBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            do {
                var split = try Backup.parseSharedSplit(self.textView.text ?? "")
                split.name = Backup.uniqueSplitName(split.name, existing: TrackStore.shared.state.splits)
                self.dismissQuickly { self.onParsed(split) }
            } catch {
                self.errLbl.text = error.localizedDescription
                self.errLbl.isHidden = false
            }
        }, for: .touchUpInside)

        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(well)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
        bodyStack.addArrangedSubview(errLbl)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(pasteBtn)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
        bodyStack.addArrangedSubview(importBtn)
    }

    func textViewDidChange(_ textView: UITextView) {
        syncValidation(showError: false)
    }

    private func syncValidation(showError: Bool) {
        let raw = textView.text ?? ""
        let empty = raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        placeholder.isHidden = !raw.isEmpty
        if empty {
            importBtn.isEnabled = false
            errLbl.isHidden = true
            return
        }
        do {
            _ = try Backup.parseSharedSplit(raw)
            importBtn.isEnabled = true
            errLbl.isHidden = true
        } catch {
            importBtn.isEnabled = false
            if showError {
                errLbl.text = error.localizedDescription
                errLbl.isHidden = false
            } else {
                errLbl.isHidden = true
            }
        }
    }
}

final class NewSplitSheetController: TrackSheetController {
    private let nameField = SunkField(placeholder: "Name, like Push A")
    private let errorLabel = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
    private let templateErrorLabel = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
    private let createBtn = PillButton(style: .primary, title: "Create")
    private let templatesSection = UIStackView()
    private let onCreated: (Split) -> Void
    private let onImport: () -> Void

    init(onCreated: @escaping (Split) -> Void, onImport: @escaping () -> Void) {
        self.onCreated = onCreated
        self.onImport = onImport
        super.init(title: "New split")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        errorLabel.isHidden = true
        templateErrorLabel.isHidden = true
        createBtn.isEnabled = false

        nameField.returnKeyType = .done
        nameField.addTarget(self, action: #selector(nameChanged), for: .editingChanged)
        nameField.addTarget(self, action: #selector(createTapped), for: .editingDidEndOnExit)
        nameField.addTarget(self, action: #selector(nameEditingBegan), for: .editingDidBegin)
        nameField.addTarget(self, action: #selector(nameEditingEnded), for: .editingDidEnd)
        createBtn.addTarget(self, action: #selector(createTapped), for: .touchUpInside)

        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(nameField)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
        bodyStack.addArrangedSubview(errorLabel)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(createBtn)

        templatesSection.axis = .vertical
        templatesSection.spacing = 0
        templatesSection.addArrangedSubview(spacer(Tokens.Space.s6))
        templatesSection.addArrangedSubview(makeLabel("Or start from a template", font: Tokens.Font.t14, color: Tokens.Color.muted))
        templatesSection.addArrangedSubview(spacer(Tokens.Space.s3))

        let templatesStack = UIStackView()
        templatesStack.axis = .vertical
        templatesStack.spacing = Tokens.Space.s3
        let templates = TrackStore.shared.isDemoMode ? [SplitTemplates.tutorial] : SplitTemplates.all
        for tmpl in templates {
            let card = GradientSurfaceView(kind: .control, radius: Tokens.Radius.card)
            let row = ListRowButton(title: tmpl.name, trailingIcon: Tokens.symbol("plus", size: Tokens.IconSize.medium))
            row.addAction(UIAction { [weak self] _ in
                self?.create(SplitTemplates.makeSplit(tmpl), fromTemplate: true)
            }, for: .touchUpInside)
            row.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: card.topAnchor),
                row.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                row.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            ])
            templatesStack.addArrangedSubview(card)
        }
        templatesSection.addArrangedSubview(templatesStack)
        templatesSection.addArrangedSubview(spacer(Tokens.Space.s2))
        templatesSection.addArrangedSubview(templateErrorLabel)
        templatesSection.addArrangedSubview(spacer(Tokens.Space.s4))
        var cfg = UIButton.Configuration.plain()
        cfg.title = "Import shared split"
        cfg.image = Tokens.symbol("square.and.arrow.down", size: Tokens.IconSize.small, weight: .semibold)
        cfg.imagePadding = Tokens.Space.s2
        cfg.baseForegroundColor = Tokens.Color.green
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = Tokens.Font.t14
            return out
        }
        let importBtn = UIButton(configuration: cfg)
        importBtn.heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
        importBtn.addAction(UIAction { [weak self] _ in
            Haptics.tap()
            self?.dismissQuickly { self?.onImport() }
        }, for: .touchUpInside)
        templatesSection.addArrangedSubview(importBtn)
        bodyStack.addArrangedSubview(templatesSection)
    }

    @objc private func nameEditingBegan() {
        setTemplatesHidden(true)
    }

    @objc private func nameEditingEnded() {
        setTemplatesHidden(false)
    }

    private func setTemplatesHidden(_ hidden: Bool) {
        guard templatesSection.isHidden != hidden else { return }
        if Motion.isReduced {
            templatesSection.isHidden = hidden
            view.layoutIfNeeded()
        } else {
            Motion.animate(Motion.fast) {
                self.templatesSection.isHidden = hidden
                self.templatesSection.alpha = hidden ? 0 : 1
                self.view.layoutIfNeeded()
            }
        }
    }

    @objc private func nameChanged() {
        let text = String((nameField.text ?? "").prefix(Limits.name))
        if nameField.text != text { nameField.text = text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = trimmed.isEmpty ? nil : TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: trimmed)
        errorLabel.text = taken
        errorLabel.isHidden = taken == nil
        templateErrorLabel.isHidden = true
        createBtn.isEnabled = !trimmed.isEmpty && taken == nil
    }

    @objc private func createTapped() {
        let trimmed = (nameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: trimmed) == nil else { return }
        create(Split(name: trimmed), fromTemplate: false)
    }

    private func create(_ split: Split, fromTemplate: Bool) {
        if let taken = TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: split.name) {
            if fromTemplate {
                templateErrorLabel.text = taken
                templateErrorLabel.isHidden = false
            }
            return
        }
        TrackStore.shared.commit { s in
            var n = s; n.splits.append(split); return n
        }
        dismiss(animated: true) { self.onCreated(split) }
    }
}
