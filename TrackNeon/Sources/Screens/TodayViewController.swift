import UIKit
import PhotosUI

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

    private func openNewSplit() {
        let sheet = AddSplitSheetController(initialTab: .new) { [weak self] split in
            self?.navigationController?.pushViewController(SplitViewController(splitId: split.id), animated: true)
        }
        present(sheet, animated: true)
    }
}

/// Unified split creation & import sheet: `New | Paste | AI`.
final class AddSplitSheetController: TrackSheetController, UITextViewDelegate, PHPickerViewControllerDelegate {
    enum Tab: Int, CaseIterable {
        case new = 0
        case paste = 1
        case ai = 2
    }

    private let initialTab: Tab
    private let onCreated: (Split) -> Void
    private let tabSeg: SegControl

    // New tab
    private let newContainer = UIStackView()
    private let nameField = SunkField(placeholder: "Name, like Push A")
    private let nameErrorLabel = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
    private let templateErrorLabel = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
    private let templatesSection = UIStackView()
    private let createBtn = PillButton(style: .primary, title: "Create split", wide: true)

    // Paste tab
    private let pasteContainer = UIStackView()
    private let pasteTextView = UITextView()
    private let pastePlaceholder = makeLabel("Track Split: Push A\n- Bench press · 3", font: Tokens.Font.t14, color: Tokens.Color.placeholder)
    private let pasteErrLbl = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
    private let pasteFootRow = UIStackView()
    private let importBtn = PillButton(style: .primary, title: "Import split", wide: true)

    // AI tab
    private let aiContainer = UIStackView()
    private var apiKey = ""
    private var showKey = false
    private var imageData: Data?
    private var mimeType = "image/jpeg"
    private var previewImage: UIImage?
    private var draft: AiWorkout?
    private var aiUnit: WeightUnit = TrackStore.shared.state.settings.unit
    private var aiBusy = false
    private var aiError = ""
    private let aiReadBtn = PillButton(style: .primary, title: "Read image", wide: true)
    private let aiDraftFootRow = UIStackView()
    private let aiSaveBtn = PillButton(style: .primary, title: "Save split", wide: true)

    private var activeTab: Tab { Tab(rawValue: tabSeg.selectedIndex) ?? .new }

    init(initialTab: Tab = .new, onCreated: @escaping (Split) -> Void) {
        self.initialTab = initialTab
        self.onCreated = onCreated
        self.tabSeg = SegControl(options: ["New", "Paste", "AI"], selected: initialTab.rawValue)
        super.init(title: "Add split", subtitle: Self.subtitle(for: initialTab))
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func subtitle(for tab: Tab) -> String {
        switch tab {
        case .new: return "Start from scratch or a template"
        case .paste: return "Paste a shared Track split"
        case .ai: return "Scan a workout photo or screenshot"
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        pinnedContainer.addArrangedSubview(spacer(0))
        pinnedContainer.addArrangedSubview(tabSeg)
        tabSeg.onChange = { [weak self] _ in
            self?.view.endEditing(true)
            self?.syncTab()
        }

        buildNewTab()
        buildPasteTab()
        buildAiTab()

        bodyStack.addArrangedSubview(newContainer)
        bodyStack.addArrangedSubview(pasteContainer)
        bodyStack.addArrangedSubview(aiContainer)

        footContainer.addArrangedSubview(createBtn)
        footContainer.addArrangedSubview(pasteFootRow)
        footContainer.addArrangedSubview(aiReadBtn)
        footContainer.addArrangedSubview(aiDraftFootRow)

        syncTab()
    }

    private func syncTab() {
        let tab = activeTab
        let reviewingAi = tab == .ai && draft != nil
        titleLabel.text = reviewingAi ? "Review your split" : "Add split"
        subtitleLabel.text = reviewingAi ? nil : Self.subtitle(for: tab)
        subtitleLabel.isHidden = reviewingAi
        tabSeg.isHidden = reviewingAi

        newContainer.isHidden = tab != .new
        pasteContainer.isHidden = tab != .paste
        aiContainer.isHidden = tab != .ai

        createBtn.isHidden = tab != .new
        pasteFootRow.isHidden = tab != .paste
        aiReadBtn.isHidden = !(tab == .ai && draft == nil)
        aiDraftFootRow.isHidden = !(tab == .ai && draft != nil)

        if tab == .ai { renderAiTab() }
    }

    // MARK: - New Tab

    private func buildNewTab() {
        newContainer.axis = .vertical
        newContainer.spacing = 0

        nameErrorLabel.isHidden = true
        templateErrorLabel.isHidden = true
        createBtn.isEnabled = false

        nameField.returnKeyType = .done
        nameField.addTarget(self, action: #selector(nameChanged), for: .editingChanged)
        nameField.addTarget(self, action: #selector(createTapped), for: .editingDidEndOnExit)
        nameField.addTarget(self, action: #selector(nameEditingBegan), for: .editingDidBegin)
        nameField.addTarget(self, action: #selector(nameEditingEnded), for: .editingDidEnd)
        createBtn.addTarget(self, action: #selector(createTapped), for: .touchUpInside)

        newContainer.addArrangedSubview(spacer(Tokens.Space.s3))
        newContainer.addArrangedSubview(nameField)
        newContainer.addArrangedSubview(spacer(Tokens.Space.s2))
        newContainer.addArrangedSubview(nameErrorLabel)

        templatesSection.axis = .vertical
        templatesSection.spacing = 0
        templatesSection.addArrangedSubview(spacer(Tokens.Space.s3))
        templatesSection.addArrangedSubview(makeLabel("Or start from a template", font: Tokens.Font.t14, color: Tokens.Color.muted))
        templatesSection.addArrangedSubview(spacer(Tokens.Space.s2))

        let templatesCard = CardGroupView(inSheet: true)
        let templates = TrackStore.shared.isDemoMode ? [SplitTemplates.tutorial] : SplitTemplates.all
        for tmpl in templates {
            let sub = Format.plural(tmpl.exercises.count, "exercise")
            let row = ListRowButton(title: tmpl.name, subtitle: sub, trailingIcon: Tokens.symbol("plus", size: Tokens.IconSize.medium), minHeight: Tokens.Size.row)
            row.addAction(UIAction { [weak self] _ in
                self?.create(SplitTemplates.makeSplit(tmpl), fromTemplate: true)
            }, for: .touchUpInside)
            templatesCard.addRow(row)
        }
        templatesSection.addArrangedSubview(templatesCard)
        templatesSection.addArrangedSubview(spacer(Tokens.Space.s2))
        templatesSection.addArrangedSubview(templateErrorLabel)
        newContainer.addArrangedSubview(templatesSection)
    }

    @objc private func nameEditingBegan() { setTemplatesHidden(true) }
    @objc private func nameEditingEnded() { setTemplatesHidden(false) }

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
        if nameField.markedTextRange != nil { return }
        let text = String((nameField.text ?? "").prefix(Limits.name))
        if nameField.text != text { nameField.text = text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = trimmed.isEmpty ? nil : TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: trimmed)
        nameErrorLabel.text = taken
        nameErrorLabel.isHidden = taken == nil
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
        guard TrackStore.shared.state.splits.count < Limits.splits else {
            ToastManager.shared.error("You’ve reached the \(Limits.splits)-split limit.")
            return
        }
        TrackStore.shared.commit { s in
            var n = s; n.splits.append(split); return n
        }
        dismiss(animated: true) { self.onCreated(split) }
    }

    // MARK: - Paste Tab

    private func buildPasteTab() {
        pasteContainer.axis = .vertical
        pasteContainer.spacing = 0

        let well = SunkWellView(radius: Tokens.Radius.inner)
        pasteTextView.backgroundColor = .clear
        pasteTextView.font = Tokens.Font.t14
        pasteTextView.textColor = Tokens.Color.text
        pasteTextView.tintColor = Tokens.Color.green
        pasteTextView.keyboardAppearance = .dark
        pasteTextView.textContainerInset = UIEdgeInsets(top: Tokens.Space.s3, left: Tokens.Space.s3, bottom: Tokens.Space.s3, right: Tokens.Space.s3)
        pasteTextView.delegate = self
        pasteTextView.translatesAutoresizingMaskIntoConstraints = false

        pastePlaceholder.isUserInteractionEnabled = false
        pastePlaceholder.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(pasteTextView)
        well.addSubview(pastePlaceholder)
        NSLayoutConstraint.activate([
            well.heightAnchor.constraint(equalToConstant: Tokens.Size.pasteBox),
            pasteTextView.topAnchor.constraint(equalTo: well.topAnchor),
            pasteTextView.bottomAnchor.constraint(equalTo: well.bottomAnchor),
            pasteTextView.leadingAnchor.constraint(equalTo: well.leadingAnchor),
            pasteTextView.trailingAnchor.constraint(equalTo: well.trailingAnchor),
            pastePlaceholder.topAnchor.constraint(equalTo: well.topAnchor, constant: Tokens.Space.s3),
            pastePlaceholder.leadingAnchor.constraint(equalTo: well.leadingAnchor, constant: Tokens.Space.s3 + Tokens.Space.s1),
            pastePlaceholder.trailingAnchor.constraint(equalTo: well.trailingAnchor, constant: -Tokens.Space.s3),
        ])

        pasteErrLbl.isHidden = true
        importBtn.isEnabled = false

        let clipBtn = ControlButton(icon: Tokens.symbol("doc.on.clipboard", size: Tokens.IconSize.regular, weight: .semibold), size: Tokens.Size.primary)
        clipBtn.accessibilityLabel = "Paste from clipboard"
        clipBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            guard let clip = UIPasteboard.general.string, !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                self.pasteErrLbl.text = "Clipboard is empty."
                self.pasteErrLbl.isHidden = false
                return
            }
            Haptics.tap()
            self.pasteTextView.text = clip
            self.syncPasteValidation(showError: true)
        }, for: .touchUpInside)

        importBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            do {
                var split = try Backup.parseSharedSplit(self.pasteTextView.text ?? "")
                split.name = Backup.uniqueSplitName(split.name, existing: TrackStore.shared.state.splits)
                guard TrackStore.shared.state.splits.count < Limits.splits else {
                    ToastManager.shared.error("You’ve reached the \(Limits.splits)-split limit.")
                    return
                }
                TrackStore.shared.commit { s in var n = s; n.splits.append(split); return n }
                self.dismiss(animated: true) {
                    self.onCreated(split)
                    ToastManager.shared.toast("Split imported")
                }
            } catch {
                self.pasteErrLbl.text = error.localizedDescription
                self.pasteErrLbl.isHidden = false
            }
        }, for: .touchUpInside)

        pasteFootRow.axis = .horizontal
        pasteFootRow.alignment = .center
        pasteFootRow.spacing = Tokens.Space.s2
        pasteFootRow.addArrangedSubview(clipBtn)
        pasteFootRow.addArrangedSubview(importBtn)

        pasteContainer.addArrangedSubview(spacer(Tokens.Space.s3))
        pasteContainer.addArrangedSubview(well)
        pasteContainer.addArrangedSubview(spacer(Tokens.Space.s2))
        pasteContainer.addArrangedSubview(pasteErrLbl)
        pasteContainer.addArrangedSubview(spacer(Tokens.Space.s2))
    }

    func textViewDidChange(_ textView: UITextView) {
        syncPasteValidation(showError: false)
    }

    private func syncPasteValidation(showError: Bool) {
        let raw = pasteTextView.text ?? ""
        let empty = raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        pastePlaceholder.isHidden = !raw.isEmpty
        if empty {
            importBtn.isEnabled = false
            pasteErrLbl.isHidden = true
            return
        }
        do {
            _ = try Backup.parseSharedSplit(raw)
            importBtn.isEnabled = true
            pasteErrLbl.isHidden = true
        } catch {
            importBtn.isEnabled = false
            if showError {
                pasteErrLbl.text = error.localizedDescription
                pasteErrLbl.isHidden = false
            } else {
                pasteErrLbl.isHidden = true
            }
        }
    }

    // MARK: - AI Tab

    private func buildAiTab() {
        aiContainer.axis = .vertical
        aiContainer.spacing = 0

        aiReadBtn.isEnabled = false
        aiReadBtn.addAction(UIAction { [weak self] _ in self?.runAiExtract() }, for: .touchUpInside)

        let againBtn = ControlButton(icon: Tokens.symbol("arrow.counterclockwise", size: Tokens.IconSize.regular, weight: .semibold), size: Tokens.Size.primary)
        againBtn.accessibilityLabel = "Another picture"
        againBtn.addAction(UIAction { [weak self] _ in
            self?.draft = nil
            self?.aiError = ""
            self?.syncTab()
        }, for: .touchUpInside)
        aiSaveBtn.addAction(UIAction { [weak self] _ in self?.saveAiDraft() }, for: .touchUpInside)

        aiDraftFootRow.axis = .horizontal
        aiDraftFootRow.alignment = .center
        aiDraftFootRow.spacing = Tokens.Space.s2
        aiDraftFootRow.addArrangedSubview(againBtn)
        aiDraftFootRow.addArrangedSubview(aiSaveBtn)
    }

    private func renderAiTab() {
        aiContainer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        aiContainer.addArrangedSubview(spacer(Tokens.Space.s3))

        if let current = draft {
            renderAiDraft(current)
        } else {
            renderAiPickerStage()
        }

        if !aiError.isEmpty {
            aiContainer.addArrangedSubview(spacer(Tokens.Space.s3))
            aiContainer.addArrangedSubview(makeLabel(aiError, font: Tokens.Font.t14, color: Tokens.Color.red))
        }
        aiContainer.addArrangedSubview(spacer(Tokens.Space.s2))
    }

    private func renderAiPickerStage() {
        let getKey = UIButton(type: .system)
        getKey.setTitle("Get key", for: .normal)
        getKey.setTitleColor(Tokens.Color.green, for: .normal)
        getKey.titleLabel?.font = Tokens.Font.t14Strong
        getKey.addAction(UIAction { _ in
            if let url = URL(string: "https://aistudio.google.com/apikey") { UIApplication.shared.open(url) }
        }, for: .touchUpInside)
        let keyHead = UIStackView(arrangedSubviews: [makeLabel("Gemini API key", font: Tokens.Font.t14, color: Tokens.Color.muted), UIView(), getKey])
        keyHead.axis = .horizontal; keyHead.alignment = .center
        aiContainer.addArrangedSubview(keyHead)
        aiContainer.addArrangedSubview(spacer(Tokens.Space.s2))

        aiReadBtn.title = aiBusy ? "Reading…" : "Read image"
        aiReadBtn.isEnabled = !aiBusy && imageData != nil && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let keyField = SunkField(placeholder: "Paste your Gemini key")
        keyField.isSecureTextEntry = !showKey
        keyField.text = apiKey
        keyField.isEnabled = !aiBusy
        keyField.addAction(UIAction { [weak self, weak keyField] _ in
            guard let self else { return }
            self.apiKey = keyField?.text ?? ""
            self.aiReadBtn.isEnabled = !self.aiBusy && self.imageData != nil && !self.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }, for: .editingChanged)
        let eye = ControlButton(icon: Tokens.symbol(showKey ? "eye.slash" : "eye", size: Tokens.IconSize.medium), flat: true)
        eye.accessibilityLabel = showKey ? "Hide key" : "Show key"
        eye.addAction(UIAction { [weak self] _ in
            self?.showKey.toggle()
            self?.renderAiTab()
        }, for: .touchUpInside)
        keyField.rightView = eye
        keyField.rightViewMode = .always
        aiContainer.addArrangedSubview(keyField)

        aiContainer.addArrangedSubview(spacer(Tokens.Space.s4 + Tokens.Space.s1))
        if let img = previewImage {
            let drop = UIControl()
            drop.backgroundColor = Tokens.Color.well
            drop.layer.cornerRadius = Tokens.Radius.inner
            drop.layer.cornerCurve = .continuous
            drop.layer.borderWidth = Tokens.Size.hairline
            drop.layer.borderColor = Tokens.Color.line.cgColor
            drop.heightAnchor.constraint(equalToConstant: Tokens.Size.dropPhoto).isActive = true
            drop.addAction(UIAction { [weak self] _ in self?.pickAiPhoto() }, for: .touchUpInside)
            let iv = UIImageView(image: img)
            iv.contentMode = .scaleAspectFit
            iv.isUserInteractionEnabled = false
            iv.translatesAutoresizingMaskIntoConstraints = false
            drop.addSubview(iv)
            NSLayoutConstraint.activate([
                iv.topAnchor.constraint(equalTo: drop.topAnchor, constant: Tokens.Space.s1),
                iv.bottomAnchor.constraint(equalTo: drop.bottomAnchor, constant: -Tokens.Space.s1),
                iv.leadingAnchor.constraint(equalTo: drop.leadingAnchor, constant: Tokens.Space.s1),
                iv.trailingAnchor.constraint(equalTo: drop.trailingAnchor, constant: -Tokens.Space.s1),
            ])
            aiContainer.addArrangedSubview(drop)
        } else {
            let pickBtn = PillButton(style: .secondary, title: "Choose workout photo", icon: Tokens.symbol("photo", size: Tokens.IconSize.small, weight: .semibold), wide: true)
            pickBtn.addAction(UIAction { [weak self] _ in self?.pickAiPhoto() }, for: .touchUpInside)
            aiContainer.addArrangedSubview(pickBtn)
        }
    }

    private func renderAiDraft(_ current: AiWorkout) {
        aiContainer.addArrangedSubview(makeLabel("Split name", font: Tokens.Font.t14, color: Tokens.Color.muted))
        aiContainer.addArrangedSubview(spacer(Tokens.Space.s2))
        let draftNameField = SunkField(placeholder: "Split name")
        draftNameField.text = current.name
        draftNameField.addAction(UIAction { [weak self, weak draftNameField] _ in
            self?.draft?.name = draftNameField?.text ?? ""
            self?.aiError = ""
        }, for: .editingChanged)
        aiContainer.addArrangedSubview(draftNameField)

        aiContainer.addArrangedSubview(spacer(Tokens.Space.s3))
        let unitCard = CardGroupView(inSheet: true)
        let uSeg = SegControl(options: ["kg", "lb"], selected: aiUnit == .kg ? 0 : 1, compact: true)
        uSeg.onChange = { [weak self] idx in
            guard let self else { return }
            let nextUnit: WeightUnit = idx == 0 ? .kg : .lb
            self.aiUnit = nextUnit
            if var d = self.draft {
                for ei in d.exercises.indices {
                    for si in d.exercises[ei].sets.indices {
                        d.exercises[ei].sets[si].unit = nextUnit
                    }
                }
                self.draft = d
            }
            self.renderAiTab()
        }
        unitCard.addRow(ListRowButton(title: "Weight unit", trailingView: uSeg, minHeight: Tokens.Size.row))
        aiContainer.addArrangedSubview(unitCard)

        aiContainer.addArrangedSubview(spacer(Tokens.Space.s3))
        for (ei, ex) in current.exercises.enumerated() {
            let card = GradientSurfaceView(kind: .float, radius: Tokens.Radius.card)
            let cs = UIStackView(); cs.axis = .vertical; cs.spacing = Tokens.Space.s2; cs.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(cs)
            NSLayoutConstraint.activate([
                cs.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s4),
                cs.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
                cs.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
                cs.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
            ])
            let exField = SunkField(placeholder: "Exercise name")
            exField.text = ex.name
            exField.addAction(UIAction { [weak self, weak exField] _ in self?.draft?.exercises[ei].name = exField?.text ?? "" }, for: .editingChanged)
            let remEx = ControlButton(icon: Tokens.symbol("trash", size: Tokens.IconSize.medium), flat: true)
            remEx.addAction(UIAction { [weak self] _ in
                self?.draft?.exercises.remove(at: ei)
                self?.renderAiTab()
            }, for: .touchUpInside)
            let h = UIStackView(arrangedSubviews: [exField, remEx])
            h.axis = .horizontal; h.spacing = Tokens.Space.s2
            cs.addArrangedSubview(h)

            for (si, s) in ex.sets.enumerated() {
                let kgVal = s.weight.map { s.unit == .lb ? $0 / Limits.lbPerKg : $0 }
                let wField = SunkField(placeholder: aiUnit.rawValue, keyboard: .decimalPad)
                wField.text = Format.displayWeight(kgVal, unit: aiUnit)
                wField.textAlignment = .center
                wField.addAction(UIAction { [weak self, weak wField] _ in
                    guard let self, ei < (self.draft?.exercises.count ?? 0), si < (self.draft?.exercises[ei].sets.count ?? 0) else { return }
                    let val = Double((wField?.text ?? "").replacingOccurrences(of: ",", with: "."))
                    self.draft?.exercises[ei].sets[si].weight = val
                    self.draft?.exercises[ei].sets[si].unit = self.aiUnit
                }, for: .editingChanged)

                let rField = SunkField(placeholder: "Reps", keyboard: .numberPad)
                rField.text = s.reps.map(String.init) ?? ""
                rField.textAlignment = .center
                rField.addAction(UIAction { [weak self, weak rField] _ in
                    guard let self, ei < (self.draft?.exercises.count ?? 0), si < (self.draft?.exercises[ei].sets.count ?? 0) else { return }
                    self.draft?.exercises[ei].sets[si].reps = Int(rField?.text ?? "")
                }, for: .editingChanged)

                let rirField = SunkField(placeholder: "RIR", keyboard: .numberPad)
                rirField.text = s.rir.map(String.init) ?? ""
                rirField.textAlignment = .center
                rirField.addAction(UIAction { [weak self, weak rirField] _ in
                    guard let self, ei < (self.draft?.exercises.count ?? 0), si < (self.draft?.exercises[ei].sets.count ?? 0) else { return }
                    self.draft?.exercises[ei].sets[si].rir = Int(rirField?.text ?? "")
                }, for: .editingChanged)

                let remSet = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.small), flat: true)
                remSet.accessibilityLabel = "Remove set \(si + 1)"
                remSet.addAction(UIAction { [weak self] _ in
                    guard let self, ei < (self.draft?.exercises.count ?? 0), si < (self.draft?.exercises[ei].sets.count ?? 0) else { return }
                    self.draft?.exercises[ei].sets.remove(at: si)
                    if self.draft?.exercises[ei].sets.isEmpty == true {
                        self.draft?.exercises.remove(at: ei)
                    }
                    self.renderAiTab()
                }, for: .touchUpInside)

                let idxLbl = makeLabel("\(si + 1)", font: Tokens.Font.t14Num, color: Tokens.Color.muted)
                idxLbl.widthAnchor.constraint(equalToConstant: Tokens.Size.colIndex).isActive = true
                let row = UIStackView(arrangedSubviews: [idxLbl, wField, rField, rirField, remSet])
                row.axis = .horizontal; row.alignment = .center; row.spacing = Tokens.Space.s2
                wField.widthAnchor.constraint(equalTo: rField.widthAnchor).isActive = true
                rField.widthAnchor.constraint(equalTo: rirField.widthAnchor).isActive = true
                cs.addArrangedSubview(row)
            }
            aiContainer.addArrangedSubview(card)
            aiContainer.addArrangedSubview(spacer(Tokens.Space.s3))
        }
        aiSaveBtn.isEnabled = !current.exercises.isEmpty
    }

    private func pickAiPhoto() {
        var cfg = PHPickerConfiguration()
        cfg.filter = .images
        cfg.selectionLimit = 1
        let picker = PHPickerViewController(configuration: cfg)
        picker.delegate = self
        var top: UIViewController = self
        while let next = top.presentedViewController { top = next }
        top.present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let item = results.first?.itemProvider, item.canLoadObject(ofClass: UIImage.self) else { return }
        Self.loadPickedImage(from: item) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let pair):
                    self.previewImage = pair.image
                    self.imageData = pair.data
                    self.mimeType = "image/jpeg"
                    self.aiError = ""
                case .failure(let err):
                    self.aiError = err.localizedDescription
                }
                self.renderAiTab()
            }
        }
    }

    nonisolated private static func loadPickedImage(
        from item: NSItemProvider,
        completion: @escaping @Sendable (Result<(image: UIImage, data: Data), Error>) -> Void
    ) {
        item.loadObject(ofClass: UIImage.self) { obj, err in
            guard let rawImg = obj as? UIImage else {
                completion(.failure(err ?? TrackError.message("Couldn’t load that photo. Try another picture.")))
                return
            }
            let img = downscale(rawImg, maxEdge: 2048)
            guard let data = img.jpegData(compressionQuality: 0.85) else {
                completion(.failure(TrackError.message("Couldn’t prepare that photo. Try another picture.")))
                return
            }
            completion(.success((img, data)))
        }
    }

    nonisolated private static func downscale(_ image: UIImage, maxEdge: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxEdge, longest > 0 else { return image }
        let ratio = maxEdge / longest
        let target = CGSize(width: floor(size.width * ratio), height: floor(size.height * ratio))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: target, format: fmt).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private func runAiExtract() {
        guard let data = imageData, !aiBusy else { return }
        aiBusy = true; aiError = ""; renderAiTab()
        let key = apiKey, u = aiUnit, mt = mimeType
        Task {
            do {
                let result = try await AiImport.extractWorkout(imageData: data, mimeType: mt, apiKey: key, unit: u)
                await MainActor.run {
                    self.aiBusy = false
                    self.imageData = nil
                    self.previewImage = nil
                    self.draft = result
                    self.syncTab()
                }
            } catch {
                await MainActor.run {
                    self.aiBusy = false
                    self.aiError = error.localizedDescription
                    self.renderAiTab()
                }
            }
        }
    }

    private func saveAiDraft() {
        guard let draft else { return }
        do {
            var split = try AiImport.toImportedSplit(draft)
            split.name = Backup.uniqueSplitName(split.name, existing: TrackStore.shared.state.splits)
            guard TrackStore.shared.state.splits.count < Limits.splits else {
                aiError = "You’ve reached the \(Limits.splits)-split limit."; renderAiTab(); return
            }
            TrackStore.shared.commit { s in var n = s; n.splits.append(split); return n }
            dismiss(animated: true) {
                self.onCreated(split)
                ToastManager.shared.toast("Split imported")
            }
        } catch {
            aiError = error.localizedDescription
            renderAiTab()
        }
    }
}
