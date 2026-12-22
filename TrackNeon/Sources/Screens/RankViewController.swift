import UIKit

final class RankViewController: UIViewController {
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    nonisolated(unsafe) private var observerId: UUID?
    private var isDirty = false
    private var cachedRanksKey: (rev: Int, bw: Double, choices: [String: String])?
    private var cachedRanks: [MuscleRank] = []

    private func ranksFor(sessions: [Session], bw: Double, choices: [String: String]) -> [MuscleRank] {
        let rev = TrackStore.shared.currentSessionsRevision
        if let k = cachedRanksKey, k.rev == rev, k.bw == bw, k.choices == choices {
            return cachedRanks
        }
        let computed = MuscleRanks.compute(sessions, bodyweightKg: bw, choices: choices)
        cachedRanksKey = (rev, bw, choices)
        cachedRanks = computed
        return computed
    }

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

        observerId = TrackStore.shared.observe([.sessions, .settings]) { [weak self] _ in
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
    }

    deinit {
        if let id = observerId { TrackStore.detachObserver(id) }
    }

    private func toGo(_ rank: Int, _ progress: Double) -> String {
        if rank >= MuscleRanks.ranks.count - 1 { return "Top rank" }
        if progress < 0.01 { return "Just reached \(MuscleRanks.ranks[rank])" }
        return "\(max(1, Int(ceil((1 - progress) * 100))))% left to \(MuscleRanks.ranks[rank + 1])"
    }

    /// Thin 5-tier ladder: how full each tier's bar is, and whether its name shows in the tier's colour.
    private func makeLadder(_ tier: (Int) -> (fill: CGFloat, lit: Bool)) -> UIView {
        let barRow = UIStackView(); barRow.axis = .horizontal; barRow.distribution = .fillEqually; barRow.spacing = Tokens.Space.s1
        let nameRow = UIStackView(); nameRow.axis = .horizontal; nameRow.distribution = .fillEqually; nameRow.spacing = Tokens.Space.s1
        for (i, tierName) in MuscleRanks.ranks.enumerated() {
            let (fill, lit) = tier(i)
            barRow.addArrangedSubview(BarView(value: fill, color: Tokens.Color.rank[i], height: Tokens.Size.thinBar))
            let l = makeLabel(tierName, font: Tokens.Font.t12, color: lit ? Tokens.Color.rank[i] : Tokens.Color.placeholder)
            l.textAlignment = .center
            nameRow.addArrangedSubview(l)
        }
        let ladder = UIStackView(arrangedSubviews: [barRow, nameRow])
        ladder.axis = .vertical; ladder.spacing = Tokens.Space.s2
        return ladder
    }

    /// What ranks look like, for someone who has not entered a bodyweight yet.
    private func makeBodyCard() -> UIView {
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let cStack = UIStackView(); cStack.axis = .vertical; cStack.spacing = 0
        cStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(cStack)

        let front = BodyView(side: .front)
        let bodies = UIStackView(arrangedSubviews: [front, BodyView(side: .back)])
        bodies.axis = .horizontal; bodies.distribution = .fillEqually; bodies.spacing = Tokens.Space.s2
        bodies.translatesAutoresizingMaskIntoConstraints = false
        let bodyHost = UIView()
        bodyHost.addSubview(bodies)
        let bodyHeight = front.heightAnchor.constraint(equalToConstant: Tokens.Size.body)
        bodyHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            cStack.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s4),
            cStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
            cStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
            cStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
            bodies.topAnchor.constraint(equalTo: bodyHost.topAnchor),
            bodies.bottomAnchor.constraint(equalTo: bodyHost.bottomAnchor),
            bodies.centerXAnchor.constraint(equalTo: bodyHost.centerXAnchor),
            bodies.widthAnchor.constraint(lessThanOrEqualTo: bodyHost.widthAnchor),
            bodyHeight,
        ])

        cStack.addArrangedSubview(makeLabel("Every muscle gets a rank", font: Tokens.Font.t20))
        cStack.addArrangedSubview(spacer(Tokens.Space.s1))
        cStack.addArrangedSubview(makeLabel("Muscles light up as you get stronger.", font: Tokens.Font.t14, color: Tokens.Color.muted))
        cStack.addArrangedSubview(spacer(Tokens.Space.s4))
        cStack.addArrangedSubview(bodyHost)
        cStack.addArrangedSubview(spacer(Tokens.Space.s4))
        cStack.addArrangedSubview(makeLadder { _ in (1, true) })
        return card
    }

    private func render() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let data = TrackStore.shared.state
        let unit = data.settings.unit
        let bw = data.settings.bodyweight
        let choices = data.settings.lifts ?? [:]
        let ranks = bw.map { ranksFor(sessions: data.sessions, bw: $0, choices: choices) } ?? []
        let ranked = ranks.filter { $0.best != nil }

        // Header
        let head = UIStackView(arrangedSubviews: [makeLabel("Rank", font: Tokens.Font.t32), UIView()])
        head.axis = .horizontal; head.alignment = .center; head.spacing = Tokens.Space.s2
        head.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.control).isActive = true
        if let bw {
            if !ranked.isEmpty {
                let shareBtn = ControlButton(icon: Tokens.symbol("square.and.arrow.up", size: Tokens.IconSize.regular))
                shareBtn.accessibilityLabel = "Share your rank"
                shareBtn.addAction(UIAction { [weak self] _ in self?.openShare(muscle: nil) }, for: .touchUpInside)
                head.addArrangedSubview(shareBtn)
            }
            let bwBtn = PillButton(style: .secondary, title: Format.weight(bw, unit: unit))
            bwBtn.accessibilityLabel = "Bodyweight \(Format.weight(bw, unit: unit)), edit"
            bwBtn.addAction(UIAction { [weak self] _ in self?.openBodyweightSheet() }, for: .touchUpInside)
            head.addArrangedSubview(bwBtn)
        }
        stack.addArrangedSubview(head)

        guard bw != nil else {
            stack.addArrangedSubview(spacer(Tokens.Space.s4))
            let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            let cStack = UIStackView(); cStack.axis = .vertical; cStack.spacing = Tokens.Space.s4
            cStack.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(cStack)
            NSLayoutConstraint.activate([
                cStack.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s4),
                cStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
                cStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
                cStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
            ])
            cStack.addArrangedSubview(makeLabel("Unlock your ranks", font: Tokens.Font.t20))
            cStack.addArrangedSubview(Self.makeBodyweightForm(onDone: nil))
            stack.addArrangedSubview(card)
            stack.addArrangedSubview(spacer(Tokens.Space.s3))
            stack.addArrangedSubview(makeBodyCard())
            return
        }

        // Hero Overall Rank card
        let (overall, part) = MuscleRanks.overallRank(ranked)
        let closest = MuscleRanks.closestWin(ranked)
        let accent = ranked.isEmpty ? Tokens.Color.muted : Tokens.Color.rank[overall]

        stack.addArrangedSubview(spacer(Tokens.Space.s4))
        let overallCard = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let oStack = UIStackView(); oStack.axis = .vertical; oStack.spacing = 0
        oStack.translatesAutoresizingMaskIntoConstraints = false
        overallCard.addSubview(oStack)
        NSLayoutConstraint.activate([
            oStack.topAnchor.constraint(equalTo: overallCard.topAnchor, constant: Tokens.Space.s4 + Tokens.Space.s1),
            oStack.bottomAnchor.constraint(equalTo: overallCard.bottomAnchor, constant: -Tokens.Space.s4),
            oStack.leadingAnchor.constraint(equalTo: overallCard.leadingAnchor, constant: Tokens.Space.s4),
            oStack.trailingAnchor.constraint(equalTo: overallCard.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        let kicker = makeLabel("Overall rank", font: Tokens.Font.t14, color: Tokens.Color.muted)
        kicker.textAlignment = .center
        oStack.addArrangedSubview(kicker)
        oStack.addArrangedSubview(spacer(Tokens.Space.s1))

        let tierLbl = makeLabel(ranked.isEmpty ? "Unranked" : MuscleRanks.ranks[overall], font: Tokens.Font.t36, color: ranked.isEmpty ? Tokens.Color.text : accent)
        tierLbl.textAlignment = .center
        oStack.addArrangedSubview(tierLbl)
        oStack.addArrangedSubview(spacer(Tokens.Space.s1))

        let subLbl = makeLabel(ranked.isEmpty ? "Log a lift to get ranked" : toGo(overall, part), font: Tokens.Font.t14, color: Tokens.Color.muted)
        subLbl.textAlignment = .center
        oStack.addArrangedSubview(subLbl)

        // Thin 5-tier ladder
        oStack.addArrangedSubview(spacer(Tokens.Space.s4))
        oStack.addArrangedSubview(makeLadder { i in
            let val: CGFloat = ranked.isEmpty || i > overall ? 0 : (i < overall ? 1 : CGFloat(floor(part * 100) / 100))
            return (val, !ranked.isEmpty && i == overall)
        })

        if let win = closest, let next = win.next, let best = win.best {
            oStack.addArrangedSubview(spacer(Tokens.Space.s4))
            oStack.addArrangedSubview(HairlineView())
            oStack.addArrangedSubview(spacer(Tokens.Space.s3))

            let leftAttr = NSMutableAttributedString(string: "Closest win\(Format.dot)", attributes: [.font: Tokens.Font.t12Regular, .foregroundColor: Tokens.Color.muted])
            leftAttr.append(NSAttributedString(string: "\(win.muscle) → \(MuscleRanks.ranks[win.rank + 1])", attributes: [.font: Tokens.Font.t12, .foregroundColor: Tokens.Color.text]))
            let leftLbl = UILabel()
            leftLbl.attributedText = leftAttr
            leftLbl.lineBreakMode = .byTruncatingTail
            leftLbl.setContentHuggingPriority(.defaultLow, for: .horizontal)
            leftLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let valLbl = makeLabel("\(Format.liftWeight(next.kg, kind: best.kind, unit: unit, target: true))\(Format.times)\(next.reps)", font: Tokens.Font.t14NumStr)
            valLbl.setContentHuggingPriority(.required, for: .horizontal)
            valLbl.setContentCompressionResistancePriority(.required, for: .horizontal)

            let nextRow = UIStackView(arrangedSubviews: [leftLbl, valLbl])
            nextRow.axis = .horizontal; nextRow.alignment = .center; nextRow.spacing = Tokens.Space.s2
            oStack.addArrangedSubview(nextRow)
        }
        stack.addArrangedSubview(overallCard)

        // Separated Muscle cards
        stack.addArrangedSubview(spacer(Tokens.Space.s6))
        stack.addArrangedSubview(makeLabel("Muscles", font: Tokens.Font.t20))
        stack.addArrangedSubview(spacer(Tokens.Space.s3))

        let counted = MuscleRanks.countedNames(data.sessions, choices: choices)
        let sortedRanks = ranks.sorted { a, b in
            let aHas = a.best != nil, bHas = b.best != nil
            if aHas != bHas { return aHas }
            if aHas { return Double(a.rank) + a.progress > Double(b.rank) + b.progress }
            return a.muscle < b.muscle
        }

        let musclesStack = UIStackView()
        musclesStack.axis = .vertical
        musclesStack.spacing = Tokens.Space.s3
        musclesStack.accessibilityIdentifier = "musclesStack"
        for rank in sortedRanks {
            let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            card.clipsToBounds = true
            let row = makeMuscleRow(rank, unit: unit)
            row.translatesAutoresizingMaskIntoConstraints = false
            row.addAction(UIAction { [weak self] _ in
                self?.openMuscleSheet(rank, counted: counted, unit: unit)
            }, for: .touchUpInside)
            card.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: card.topAnchor),
                row.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                row.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            ])
            musclesStack.addArrangedSubview(card)
        }
        stack.addArrangedSubview(musclesStack)

        // Compact Not counted disclosure row
        let uncounted = counted.filter { $0.groups.isEmpty && (!$0.known || $0.chosen) }
        if !uncounted.isEmpty {
            stack.addArrangedSubview(spacer(Tokens.Space.s3))
            let card = CardGroupView()
            let row = ListRowButton(
                title: "Not counted",
                value: Format.plural(uncounted.count, "exercise"),
                trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.chevron, weight: .semibold),
                minHeight: Tokens.Size.row
            )
            row.addAction(UIAction { [weak self] _ in
                self?.openNotCountedSheet(uncounted)
            }, for: .touchUpInside)
            card.addRow(row)
            stack.addArrangedSubview(card)
        }
    }

    private func makeMuscleRow(_ rank: MuscleRank, unit: WeightUnit) -> UIControl {
        let row = MuscleRankRowButton()
        row.accessibilityIdentifier = "muscle.\(rank.muscle)"
        row.isAccessibilityElement = true
        row.accessibilityTraits = .button
        row.accessibilityLabel = rank.muscle

        let nameLbl = makeLabel(rank.muscle, font: Tokens.Font.t16)
        let detailText: String
        if let best = rank.best {
            detailText = "\(best.exercise)\(Format.dot)\(Format.liftWeight(best.kg, kind: best.kind, unit: unit))\(Format.times)\(best.reps)"
        } else {
            detailText = MuscleRanks.unrankedHint(rank) ?? "No lift logged yet"
        }
        let detailLbl = makeLabel(detailText, font: Tokens.Font.t12Regular, color: Tokens.Color.muted, lines: 1)

        let leftStack = UIStackView(arrangedSubviews: [nameLbl, detailLbl])
        leftStack.axis = .vertical
        leftStack.spacing = Tokens.Space.tight
        leftStack.isUserInteractionEnabled = false
        leftStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        leftStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let tierText = rank.best != nil ? MuscleRanks.ranks[rank.rank] : "Unranked"
        let tierColor = rank.best != nil ? Tokens.Color.rank[rank.rank] : Tokens.Color.muted
        let tierLbl = makeLabel(tierText, font: Tokens.Font.t14Strong, color: tierColor)
        tierLbl.setContentHuggingPriority(.required, for: .horizontal)
        tierLbl.setContentCompressionResistancePriority(.required, for: .horizontal)

        let chev = UIImageView(image: Tokens.symbol("chevron.right", size: Tokens.IconSize.chevron, weight: .semibold))
        chev.tintColor = Tokens.Color.placeholder
        chev.contentMode = .scaleAspectFit
        chev.setContentHuggingPriority(.required, for: .horizontal)
        chev.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            chev.widthAnchor.constraint(equalToConstant: Tokens.IconSize.chevron),
            chev.heightAnchor.constraint(equalToConstant: Tokens.IconSize.chevron),
        ])

        let rightCluster = UIStackView(arrangedSubviews: [tierLbl, chev])
        rightCluster.axis = .horizontal
        rightCluster.alignment = .center
        rightCluster.spacing = Tokens.Space.s2
        rightCluster.isUserInteractionEnabled = false
        rightCluster.setContentHuggingPriority(.required, for: .horizontal)
        rightCluster.setContentCompressionResistancePriority(.required, for: .horizontal)

        let topLine = UIStackView(arrangedSubviews: [leftStack, rightCluster])
        topLine.axis = .horizontal
        topLine.alignment = .center
        topLine.spacing = Tokens.Space.s3
        topLine.isUserInteractionEnabled = false

        let bar = BarView(value: rank.best != nil ? CGFloat(rank.progress) : 0, color: Tokens.Color.rank[rank.rank], height: Tokens.Size.thinBar)
        bar.isUserInteractionEnabled = false

        let content = UIStackView(arrangedSubviews: [topLine, bar])
        content.axis = .vertical
        content.spacing = Tokens.Space.s2
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(content)

        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: row.topAnchor, constant: Tokens.Space.s3),
            content.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -Tokens.Space.s3),
            content.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: Tokens.Space.s4),
            content.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -Tokens.Space.s4),
        ])
        return row
    }

    private func openMuscleSheet(_ rank: MuscleRank, counted: [CountedName], unit: WeightUnit) {
        let tierText = rank.best != nil ? MuscleRanks.ranks[rank.rank] : "Unranked"
        let subText = rank.best != nil ? "\(tierText)\(Format.dot)\(toGo(rank.rank, rank.progress))" : "Log a lift to get ranked"
        let sheet = TrackSheetController(title: rank.muscle, subtitle: subText)
        if rank.best != nil {
            sheet.subtitleLabel.textColor = Tokens.Color.rank[rank.rank]
        }

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(BarView(value: rank.best != nil ? CGFloat(rank.progress) : 0, color: Tokens.Color.rank[rank.rank], height: Tokens.Size.thinBar))

        if let best = rank.best {
            sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
            let bestTile = makeRankTile(
                title: "Best",
                titleColor: Tokens.Color.muted,
                value: "\(Format.liftWeight(best.kg, kind: best.kind, unit: unit))\(Format.times)\(best.reps)",
                detail: best.exercise
            )
            let tilesRow = UIStackView(arrangedSubviews: [bestTile])
            tilesRow.axis = .horizontal
            tilesRow.distribution = .fillEqually
            tilesRow.spacing = Tokens.Space.s3
            if let next = rank.next {
                let nextTile = makeRankTile(
                    title: "For \(MuscleRanks.ranks[rank.rank + 1])",
                    titleColor: Tokens.Color.rank[rank.rank + 1],
                    value: "\(Format.liftWeight(next.kg, kind: best.kind, unit: unit, target: true))\(Format.times)\(next.reps)",
                    detail: "Same lift, same reps"
                )
                tilesRow.addArrangedSubview(nextTile)
            }
            sheet.bodyStack.addArrangedSubview(tilesRow)
        } else if let hint = MuscleRanks.unrankedHint(rank) {
            sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
            sheet.bodyStack.addArrangedSubview(makeLabel(hint, font: Tokens.Font.t14, color: Tokens.Color.muted))
        }

        let names = counted.filter { $0.groups.contains(rank.muscle) }
        if !names.isEmpty {
            sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
            sheet.bodyStack.addArrangedSubview(makeLabel("Counts here", font: Tokens.Font.t14, color: Tokens.Color.muted))
            sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
            let card = CardGroupView(inSheet: true)
            for r in names {
                let btn = ListRowButton(title: r.name, trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.chevron, weight: .semibold), minHeight: Tokens.Size.row)
                btn.addAction(UIAction { [weak self, weak sheet] _ in
                    sheet?.dismissQuickly { self?.openCountsForSheet(r) }
                }, for: .touchUpInside)
                card.addRow(btn)
            }
            sheet.bodyStack.addArrangedSubview(card)
        }
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))

        if rank.best != nil {
            let shareBtn = PillButton(style: .primary, title: "Share \(rank.muscle)", icon: Tokens.symbol("square.and.arrow.up", size: Tokens.IconSize.small, weight: .bold), wide: true)
            shareBtn.addAction(UIAction { [weak self, weak sheet] _ in
                sheet?.dismissQuickly { self?.openShare(muscle: rank.muscle) }
            }, for: .touchUpInside)
            sheet.footContainer.addArrangedSubview(shareBtn)
        }

        present(sheet, animated: true)
    }

    private func makeRankTile(title: String, titleColor: UIColor, value: String, detail: String) -> UIView {
        let card = GradientSurfaceView(kind: .float, radius: Tokens.Radius.card)
        let titleLbl = makeLabel(title, font: Tokens.Font.t12, color: titleColor)
        let valLbl = makeLabel(value, font: Tokens.Font.t20Num)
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

    private func openNotCountedSheet(_ rows: [CountedName]) {
        let sheet = TrackSheetController(title: "Not counted", subtitle: "Tap a lift to assign a muscle")
        let card = CardGroupView(inSheet: true)
        for r in rows {
            let btn = ListRowButton(title: r.name, trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.chevron, weight: .semibold), minHeight: Tokens.Size.row)
            btn.addAction(UIAction { [weak self, weak sheet] _ in
                sheet?.dismissQuickly { self?.openCountsForSheet(r) }
            }, for: .touchUpInside)
            card.addRow(btn)
        }
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    static func makeBodyweightForm(
        onValidChange: ((Bool) -> Void)? = nil,
        onDone: (() -> Void)?
    ) -> UIView {
        let unit = TrackStore.shared.state.settings.unit
        let current = TrackStore.shared.state.settings.bodyweight
        let field = SunkField(placeholder: "Bodyweight in \(unit.rawValue)", keyboard: .decimalPad)
        field.text = Format.displayWeight(current, unit: unit)
        let errLbl = makeLabel("Enter \(Format.wholeRange(min: Limits.bodyweightMin, max: Limits.bodyweightMax, unit: unit)).", font: Tokens.Font.t14, color: Tokens.Color.red)
        errLbl.isHidden = true
        let saveBtn = PillButton(style: .primary, title: "Save", wide: true)

        func parse() -> (kg: Double?, valid: Bool, empty: Bool) {
            let trimmed = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return (nil, false, true) }
            guard let kg = Format.weightInKg(trimmed, unit: unit) else { return (nil, false, false) }
            return (kg, kg >= Limits.bodyweightMin && kg <= Limits.bodyweightMax, false)
        }
        let initial = parse()
        saveBtn.isEnabled = initial.valid

        field.addAction(UIAction { [weak errLbl, weak saveBtn] _ in
            let p = parse()
            let onlyTooLow = p.kg != nil && p.kg! < Limits.bodyweightMin
            errLbl?.isHidden = p.empty || p.valid || onlyTooLow
            saveBtn?.isEnabled = p.valid
            onValidChange?(p.valid)
        }, for: .editingChanged)

        field.addAction(UIAction { [weak errLbl] _ in
            let p = parse()
            errLbl?.isHidden = p.empty || p.valid
        }, for: .editingDidEnd)

        saveBtn.addAction(UIAction { _ in
            let p = parse()
            guard p.valid, let kg = p.kg else { return }
            TrackStore.shared.commit { s in var n = s; n.settings.bodyweight = kg; return n }
            onDone?()
        }, for: .touchUpInside)

        var items: [UIView] = [field, errLbl, saveBtn]
        if current != nil {
            let clearBtn = PillButton(style: .discard, title: "Remove bodyweight")
            clearBtn.addAction(UIAction { _ in
                TrackStore.shared.commit { s in var n = s; n.settings.bodyweight = nil; return n }
                onDone?()
            }, for: .touchUpInside)
            items.append(clearBtn)
        }

        let form = UIStackView(arrangedSubviews: items)
        form.axis = .vertical; form.spacing = Tokens.Space.s3
        return form
    }

    private func openBodyweightSheet() {
        let sheet = TrackSheetController(title: "Bodyweight")
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(Self.makeBodyweightForm { [weak sheet] in sheet?.dismiss(animated: true) })
        present(sheet, animated: true)
    }

    private func openCountsForSheet(_ row: CountedName) {
        let sheet = TrackSheetController(title: row.name, subtitle: "Counts toward")
        let card = CardGroupView(inSheet: true)
        let current = row.chosen ? (row.groups.first ?? LiftDetection.noneChoice) : ""
        let autoText = "Automatic: \(row.auto.isEmpty ? "not counted" : row.auto.joined(separator: ", "))"
        let opts: [(value: String, label: String)] = [("", autoText)] + LiftDetection.shared.groups.map { ($0, $0) } + [(LiftDetection.noneChoice, "Doesn\u{2019}t count")]

        for opt in opts {
            let check: UIView? = (current == opt.value) ? {
                let iv = UIImageView(image: Tokens.symbol("checkmark", size: Tokens.IconSize.medium, weight: .bold))
                iv.tintColor = Tokens.Color.green
                return iv
            }() : nil
            let btn = ListRowButton(title: opt.label, trailingView: check)
            btn.addAction(UIAction { [weak sheet] _ in
                let choice: String? = (opt.value.isEmpty || (row.auto.count == 1 && row.auto[0] == opt.value)) ? nil : opt.value
                TrackStore.shared.commit { s in
                    var n = s
                    var lifts = n.settings.lifts ?? [:]
                    if let choice { lifts[row.key] = choice } else { lifts.removeValue(forKey: row.key) }
                    n.settings.lifts = lifts.isEmpty ? nil : lifts
                    return n
                }
                sheet?.dismiss(animated: true)
            }, for: .touchUpInside)
            card.addRow(btn)
        }
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    private func openShare(muscle: String?) {
        let data = TrackStore.shared.state
        guard let bw = data.settings.bodyweight else { return }
        let unit = data.settings.unit
        let choices = data.settings.lifts ?? [:]
        let ranks = ranksFor(sessions: data.sessions, bw: bw, choices: choices)
        let ranked = ranks.filter { $0.best != nil }

        var showWeight = false
        let seg = SegControl(options: ["Hide", "Show"], selected: 0, compact: true)
        let bwRow = ListRowButton(title: "Bodyweight", trailingView: seg, minHeight: Tokens.Size.row)

        weak var shareSheet: ShareSheetController?
        seg.onChange = { idx in
            showWeight = idx == 1
            shareSheet?.refreshPreview()
        }

        let sheet = ShareSheetController(title: "Share rank", subtitle: muscle ?? "Overall", extraRow: bwRow, extraSeg: seg) { [weak self] shape in
            guard let self else { return ShareCardSpec(accent: Tokens.Color.green, blocks: []) }
            let story = shape == .story
            let foot: [ShareBlock] = showWeight ? [.foot("At \(Format.weight(bw, unit: unit)) bodyweight")] : []
            if let muscle, let one = ranked.first(where: { $0.muscle == muscle }), let best = one.best {
                let color = Tokens.Color.rank[one.rank]
                var stats = [ShareCardStat(label: "Best", color: Tokens.Color.muted, value: "\(Format.liftWeight(best.kg, kind: best.kind, unit: unit))\(Format.times)\(best.reps)", detail: best.exercise)]
                if let next = one.next {
                    stats.append(ShareCardStat(label: "For \(MuscleRanks.ranks[one.rank + 1])", color: Tokens.Color.rank[one.rank + 1], value: "\(Format.liftWeight(next.kg, kind: best.kind, unit: unit, target: true))\(Format.times)\(next.reps)", detail: "Same lift, same reps"))
                }
                return ShareCardSpec(accent: color, blocks: [
                    .hero(emblem: color, label: one.muscle, word: MuscleRanks.ranks[one.rank], color: color, detail: nil, plain: false, side: !story),
                    .progress(value: one.progress, color: color, line: self.toGo(one.rank, one.progress)),
                    .stats(stats),
                ] + foot)
            } else {
                let (overall, part) = MuscleRanks.overallRank(ranked)
                let color = Tokens.Color.rank[overall]
                var rows: [ShareCardRow] = ranked.sorted { Double($0.rank) + $0.progress > Double($1.rank) + $1.progress }.map { r in
                    ShareCardRow(name: r.muscle, detail: "\(r.best!.exercise) \(Format.liftWeight(r.best!.kg, kind: r.best!.kind, unit: unit))\(Format.times)\(r.best!.reps)", value: MuscleRanks.ranks[r.rank], color: Tokens.Color.rank[r.rank], from: nil)
                }
                for r in ranks where r.best == nil {
                    rows.append(ShareCardRow(name: r.muscle, detail: MuscleRanks.unrankedHint(r), value: "Unranked", color: Tokens.Color.muted, from: nil))
                }
                return ShareCardSpec(accent: color, blocks: [
                    .hero(emblem: color, label: "Overall rank", word: MuscleRanks.ranks[overall], color: color, detail: self.toGo(overall, part), plain: false, side: !story),
                    .ladder(names: MuscleRanks.ranks, colors: Tokens.Color.rank, rank: overall, part: part, labels: story),
                    .rows(rows),
                ] + foot)
            }
        }
        shareSheet = sheet
        present(sheet, animated: true)
    }
}

private final class MuscleRankRowButton: UIControl {
    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? Tokens.Color.wash : .clear }
    }
}
