import UIKit

final class CompleteViewController: UIViewController {
    private let sessionId: String
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let continueBtn = PillButton(style: .primary, title: "Continue")
    private let fadeOverlay = BottomFadeView()
    private var levelRoll: RollNumberView?
    private var xpRoll: RollNumberView?
    private var levelRing: RingView?
    private var targetRingValue: CGFloat = 0
    private var targetLevel = 1
    private var targetXP = 0
    private var hasCelebrated = false
    private weak var levelUpBadge: UIView?
    private weak var trophySource: UIView?
    private weak var xpCardView: UIView?
    private weak var newBadgesCard: UIView?
    private var newMedals: [MedalView] = []
    private weak var bestSetsStackView: UIView?

    init(sessionId: String) {
        self.sessionId = sessionId
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg
        Haptics.win()

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        view.addSubview(scrollView)

        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        fadeOverlay.translatesAutoresizingMaskIntoConstraints = false
        fadeOverlay.isUserInteractionEnabled = false
        view.addSubview(fadeOverlay)

        continueBtn.addAction(UIAction { [weak self] _ in
            self?.navigationController?.popToRootViewController(animated: true)
        }, for: .touchUpInside)
        view.addSubview(continueBtn)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: Tokens.Space.s4),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -(Tokens.Size.primary + 3 * Tokens.Space.s4 + Tokens.Size.scrollTail)),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),

            fadeOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            fadeOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            fadeOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            fadeOverlay.heightAnchor.constraint(equalToConstant: Tokens.Size.primary + 2 * Tokens.Space.s4 + Tokens.Size.navFadeTail),

            continueBtn.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Tokens.Space.s4),
            continueBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Tokens.Space.s4),
            continueBtn.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Tokens.Size.dockBottom),
        ])

        buildContent()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !hasCelebrated && !Motion.isReduced {
            for v in stack.arrangedSubviews where type(of: v) != UIView.self {
                v.alpha = 0
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        ToastManager.shared.setBottomBarHeight(Tokens.Size.primary)
        if !hasCelebrated {
            hasCelebrated = true
            if !Motion.isReduced {
                let sections = stack.arrangedSubviews.filter { type(of: $0) != UIView.self }
                Motion.celebrate(sections)
                levelRing?.setValue(targetRingValue, animated: true)
                let stepDelay = Motion.fast / 2
                if let badge = levelUpBadge {
                    badge.alpha = 0
                    let xpIdx = xpCardView.flatMap { sections.firstIndex(of: $0) } ?? 1
                    let delay = Double(xpIdx) * stepDelay + Motion.standard * 0.65
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak badge] in
                        guard let badge else { return }
                        badge.alpha = 1
                        BadgeLabel.animateLevelUp(badge)
                    }
                }
                if let card = newBadgesCard, let idx = sections.firstIndex(of: card) {
                    newMedals.forEach { $0.alpha = 0 }
                    for (i, medal) in newMedals.enumerated() {
                        let delay = Double(idx + i) * stepDelay + Motion.standard
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                            medal.alpha = 1
                            Motion.popIn(medal)
                            guard let self, let host = self.view.window, i == (self.newMedals.count - 1) / 2 else { return }
                            BadgeLabel.burstConfetti(from: medal, in: host)
                        }
                    }
                }
                if let src = trophySource {
                    let bestIdx = bestSetsStackView.flatMap { sections.firstIndex(of: $0) } ?? max(0, sections.count - 1)
                    let delay = Double(bestIdx) * stepDelay + Motion.standard
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak src] in
                        guard let self, let src, let host = self.view.window else { return }
                        Motion.popIn(src)
                        guard self.newMedals.isEmpty else { return } // one burst per workout
                        BadgeLabel.burstConfetti(from: src, in: host)
                    }
                }
            }
        }
        // Roll digits up from before -> after
        let rollDelay = Motion.isReduced ? 0 : Motion.fast * 0.2
        DispatchQueue.main.asyncAfter(deadline: .now() + rollDelay) { [weak self] in
            guard let self else { return }
            self.levelRoll?.setText("\(self.targetLevel)", animated: true)
            self.xpRoll?.setText("\(self.targetXP)", animated: true)
        }
    }

    private func buildContent() {
        let data = TrackStore.shared.state
        guard let session = data.sessions.first(where: { $0.id == sessionId }), let finishedAt = session.finishedAt else {
            stack.addArrangedSubview(makeLabel("Workout saved.", font: Tokens.Font.t16))
            return
        }
        let unit = data.settings.unit
        let prog = Metrics.progression(data.sessions)
        let earned = prog.rewards.first(where: { $0.sessionId == sessionId })?.earned ?? 0
        let level = Metrics.experienceProgress(prog.total)
        let levelBefore = Metrics.experienceProgress(prog.total - earned).level
        self.targetLevel = level.level
        self.targetXP = earned

        // Header
        let head = UIStackView(arrangedSubviews: [
            makeLabel("Workout complete", font: Tokens.Font.t14, color: Tokens.Color.muted),
            makeLabel("Nice workout!", font: Tokens.Font.t32),
            makeLabel("\(session.name)\(Format.dot)\(Format.longDay(finishedAt))", font: Tokens.Font.t14, color: Tokens.Color.muted),
        ])
        head.axis = .vertical
        head.spacing = Tokens.Space.tight
        let shareBtn = ControlButton(icon: Tokens.symbol("square.and.arrow.up", size: Tokens.IconSize.regular))
        shareBtn.accessibilityLabel = "Share workout"
        shareBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.present(WorkoutShareSheetController(sessionId: self.sessionId, showPhotoRowOnDark: true), animated: true)
        }, for: .touchUpInside)
        let headRow = UIStackView(arrangedSubviews: [head, shareBtn])
        headRow.axis = .horizontal
        headRow.alignment = .top
        headRow.spacing = Tokens.Space.s3
        stack.addArrangedSubview(headRow)

        // XP Card
        stack.addArrangedSubview(spacer(Tokens.Space.s4))
        let xpCard = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let ringTarget = CGFloat(level.current) / CGFloat(max(1, level.required))
        self.targetRingValue = ringTarget
        let ring = RingView(size: Tokens.RingSpec.levelSize, stroke: Tokens.RingSpec.levelStroke, value: Motion.isReduced ? ringTarget : 0)
        self.levelRing = ring
        let lvlRoll = RollNumberView(font: Tokens.Font.t28, color: Tokens.Color.text)
        lvlRoll.setText("\(levelBefore)", animated: false)
        self.levelRoll = lvlRoll

        let ringCenter = UIStackView(arrangedSubviews: [makeLabel("Level", font: Tokens.Font.t12, color: Tokens.Color.muted), lvlRoll])
        ringCenter.axis = .vertical
        ringCenter.alignment = .center
        ringCenter.translatesAutoresizingMaskIntoConstraints = false
        ring.addSubview(ringCenter)
        NSLayoutConstraint.activate([
            ringCenter.centerXAnchor.constraint(equalTo: ring.centerXAnchor),
            ringCenter.centerYAnchor.constraint(equalTo: ring.centerYAnchor),
        ])
        if level.level > levelBefore {
            let badge = BadgeLabel.makeLevelUpBadge()
            ring.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.trailingAnchor.constraint(equalTo: ring.trailingAnchor, constant: 2),
                badge.bottomAnchor.constraint(equalTo: ring.bottomAnchor, constant: 2),
            ])
            levelUpBadge = badge
        }

        let xpNumRoll = RollNumberView(font: Tokens.Font.t28, color: Tokens.Color.green)
        xpNumRoll.setText("0", animated: false)
        self.xpRoll = xpNumRoll

        let xpRow = UIStackView(arrangedSubviews: [
            makeLabel("+", font: Tokens.Font.t28, color: Tokens.Color.green),
            xpNumRoll,
            makeLabel(" XP", font: Tokens.Font.t28, color: Tokens.Color.green),
        ])
        xpRow.axis = .horizontal
        xpRow.alignment = .center
        xpRow.addArrangedSubview(UIView())

        let xpInfo = UIStackView(arrangedSubviews: [
            xpRow,
            makeLabel("\(level.required - level.current) XP to Level \(level.level + 1)", font: Tokens.Font.t14, color: Tokens.Color.muted),
        ])
        xpInfo.axis = .vertical
        xpInfo.spacing = Tokens.Space.s1

        let xpBody = UIStackView(arrangedSubviews: [ring, xpInfo])
        xpBody.axis = .horizontal
        xpBody.alignment = .center
        xpBody.spacing = Tokens.Space.s4
        xpCard.addPadded(xpBody)
        stack.addArrangedSubview(xpCard)
        xpCardView = xpCard

        // New badges, hardest first
        let fresh = Array(Metrics.questProgress(data.sessions).filter { $0.completed?.sessionId == sessionId }.reversed())
        if !fresh.isEmpty {
            let card = fresh.count == 1 ? makeNewBadgeCard(fresh[0]) : makeNewBadgesCard(fresh)
            stack.addArrangedSubview(spacer(Tokens.Space.s3))
            stack.addArrangedSubview(card)
            card.accessibilityIdentifier = "newBadges"
            newBadgesCard = card
        }

        // 2x2 Totals grid
        stack.addArrangedSubview(spacer(Tokens.Space.s3))
        let row1 = UIStackView(arrangedSubviews: [
            makeStatTile(title: "Duration", value: Format.hoursMinutes(Metrics.sessionMinutes(session)), unit: nil),
            makeStatTile(title: "Volume", value: Format.total(Metrics.volume(session), unit: unit, compact: true), unit: unit.rawValue),
        ])
        row1.axis = .horizontal; row1.distribution = .fillEqually; row1.spacing = Tokens.Space.s3
        let row2 = UIStackView(arrangedSubviews: [
            makeStatTile(title: "Sets", value: "\(Sets.loggedCount(session.exercises))", unit: nil),
            makeStatTile(title: "Streak", value: "\(Metrics.weeklyStreak(data.sessions, at: finishedAt))", unit: "wk"),
        ])
        row2.axis = .horizontal; row2.distribution = .fillEqually; row2.spacing = Tokens.Space.s3
        stack.addArrangedSubview(row1)
        stack.addArrangedSubview(spacer(Tokens.Space.s3))
        stack.addArrangedSubview(row2)

        // Best sets
        let freshIds = Metrics.freshBestIds(data.sessions, session: session)
        let bests = session.exercises.compactMap { ex -> (name: String, set: TrainingSet, fresh: Bool)? in
            guard let best = Sets.bestSet(ex.sets) else { return nil }
            return (ex.name, best, freshIds.contains(ex.id))
        }

        if !bests.isEmpty {
            stack.addArrangedSubview(spacer(Tokens.Space.s6))
            stack.addArrangedSubview(makeLabel("Best sets", font: Tokens.Font.t20))
            stack.addArrangedSubview(spacer(Tokens.Space.s3))
            let bStack = UIStackView()
            bStack.axis = .vertical
            bStack.spacing = Tokens.Space.s3
            for item in bests {
                let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
                let left = UIStackView(arrangedSubviews: [
                    makeLabel(item.name, font: Tokens.Font.t16),
                    makeLabel(Format.setText(kg: item.set.kg, reps: item.set.reps, unit: unit), font: Tokens.Font.t14Num, color: Tokens.Color.muted),
                ])
                left.axis = .vertical; left.spacing = Tokens.Space.tight
                let r = UIStackView(arrangedSubviews: [left])
                r.axis = .horizontal; r.alignment = .center; r.spacing = Tokens.Space.s3
                if item.fresh {
                    let trophy = BadgeLabel.makeTrophyIcon(size: Tokens.IconSize.medium)
                    r.addArrangedSubview(trophy)
                    if trophySource == nil { trophySource = trophy }
                }
                r.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(r)
                NSLayoutConstraint.activate([
                    card.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.row),
                    r.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s3),
                    r.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s3),
                    r.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
                    r.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
                ])
                bStack.addArrangedSubview(card)
            }
            stack.addArrangedSubview(bStack)
            bestSetsStackView = bStack
        }
    }

    private func openBadge(_ item: QuestProgressItem) {
        present(BadgeSheetController(item, count: item.quest.threshold), animated: true)
    }

    private func makeNewBadgeCard(_ item: QuestProgressItem) -> UIView {
        let medal = MedalView(quest: item.quest, earned: true, size: Tokens.Size.medalSmall)
        newMedals = [medal]
        let what = "\(item.quest.threshold) \(item.quest.unit)"
        let info = UIStackView(arrangedSubviews: [
            makeLabel("New badge", font: Tokens.Font.t12Regular, color: Tokens.Color.muted),
            makeLabel(what, font: Tokens.Font.t16),
        ])
        info.axis = .vertical
        info.spacing = Tokens.Space.tight
        let row = UIStackView(arrangedSubviews: [medal, info, makeChevron()])
        row.alignment = .center
        row.spacing = Tokens.Space.s3
        row.isUserInteractionEnabled = false

        let button = CardRowButton()
        button.isAccessibilityElement = true
        button.accessibilityTraits = .button
        button.accessibilityLabel = "New badge, \(item.quest.title)"
        button.accessibilityValue = what
        button.addAction(UIAction { [weak self] _ in self?.openBadge(item) }, for: .touchUpInside)
        button.addPadded(row)

        let card = CardGroupView()
        card.addRow(button)
        return card
    }

    /// The hardest few with their medals; when there are more, the top line opens all badges.
    private func makeNewBadgesCard(_ items: [QuestProgressItem]) -> UIView {
        let cells = items.prefix(BadgeCell.perRow).map { item in
            BadgeCell(item, count: item.quest.threshold) { [weak self] in self?.openBadge(item) }
        }
        newMedals = cells.map(\.medal)

        let title = "\(items.count) new badges"
        let head = UIStackView(arrangedSubviews: [makeLabel(title, font: Tokens.Font.t16), UIView()])
        head.alignment = .center
        head.spacing = Tokens.Space.s2
        head.isUserInteractionEnabled = false
        head.translatesAutoresizingMaskIntoConstraints = false
        let button = CardRowButton()
        button.isAccessibilityElement = true
        button.accessibilityLabel = title
        if items.count > cells.count {
            head.addArrangedSubview(makeLabel("Show all", font: Tokens.Font.t14, color: Tokens.Color.muted))
            head.addArrangedSubview(makeChevron())
            button.accessibilityTraits = .button
            button.accessibilityHint = "Show all"
            button.addAction(UIAction { [weak self] _ in self?.present(AchievementsSheetController(), animated: true) }, for: .touchUpInside)
        } else {
            button.isUserInteractionEnabled = false
            button.accessibilityTraits = .staticText
        }
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(head)

        let row = BadgeCell.row(cells)
        row.translatesAutoresizingMaskIntoConstraints = false
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        card.addSubview(button)
        card.addSubview(row)
        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: button.topAnchor, constant: Tokens.Space.s4),
            head.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -Tokens.Space.s3),
            head.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: Tokens.Space.s4),
            head.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -Tokens.Space.s4),
            button.topAnchor.constraint(equalTo: card.topAnchor),
            button.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            row.topAnchor.constraint(equalTo: button.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
        ])
        return card
    }
}

func makeStatTile(title: String, value: String, unit: String?) -> UIView {
    let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
    let attr = NSMutableAttributedString(string: value, attributes: [.font: Tokens.Font.t20Num, .foregroundColor: Tokens.Color.text])
    if let unit, !unit.isEmpty {
        attr.append(NSAttributedString(string: " \(unit)", attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.muted]))
    }
    let valLbl = UILabel()
    valLbl.attributedText = attr
    let s = UIStackView(arrangedSubviews: [
        makeLabel(title, font: Tokens.Font.t14, color: Tokens.Color.muted),
        valLbl,
    ])
    s.axis = .vertical
    s.spacing = Tokens.Space.s2
    s.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(s)
    NSLayoutConstraint.activate([
        s.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s3),
        s.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s3),
        s.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s3),
        s.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s3),
    ])
    return card
}

/// Tile inside a sheet: what it is, its value, and a small line under it.
func makeDetailTile(title: String, titleColor: UIColor = Tokens.Color.muted, value: String, valueColor: UIColor = Tokens.Color.text, detail: String) -> UIView {
    let card = GradientSurfaceView(kind: .float, radius: Tokens.Radius.card)
    let titleLbl = makeLabel(title, font: Tokens.Font.t12, color: titleColor)
    let valLbl = makeLabel(value, font: Tokens.Font.t20Num, color: valueColor)
    let detailLbl = makeLabel(detail, font: Tokens.Font.t12Regular, color: Tokens.Color.muted, lines: 2)
    let s = UIStackView(arrangedSubviews: [titleLbl, valLbl, detailLbl])
    s.axis = .vertical
    s.spacing = Tokens.Space.s1
    s.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(s)
    NSLayoutConstraint.activate([
        s.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s3),
        s.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s3),
        s.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s3),
        s.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s3),
    ])
    return card
}
