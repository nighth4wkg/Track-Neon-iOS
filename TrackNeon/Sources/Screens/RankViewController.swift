import UIKit

final class RankViewController: UIViewController {
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    nonisolated(unsafe) private var observerId: UUID?
    private var openedMuscle: String?
    private var muscleTogglers: [String: (Bool) -> Void] = [:]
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

    private func render() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let data = TrackStore.shared.state
        let unit = data.settings.unit
        let bw = data.settings.bodyweight
        let choices = data.settings.lifts ?? [:]
        let ranks = bw.map { MuscleRanks.compute(data.sessions, bodyweightKg: $0, choices: choices) } ?? []
        let ranked = ranks.filter { $0.best != nil }

        // Header
        let head = UIStackView(arrangedSubviews: [makeLabel("Rank", font: Tokens.Font.t32), UIView()])
        head.axis = .horizontal; head.alignment = .center; head.spacing = Tokens.Space.s2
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
            return
        }

        // Overall rank card
        let topIdx = MuscleRanks.ranks.count - 1
        let score: Double = ranked.isEmpty ? 0 : ranked.reduce(0.0) { $0 + min(Double(topIdx), Double($1.rank) + $1.progress) } / Double(ranked.count)
        let overall = min(topIdx, Int(floor(score)))
        let part = overall == topIdx ? 1.0 : (score - Double(overall))
        let closest = ranked.filter { $0.next != nil }.sorted { $0.progress > $1.progress }.first

        stack.addArrangedSubview(spacer(Tokens.Space.s4))
        let overallCard = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let oStack = UIStackView(); oStack.axis = .vertical; oStack.spacing = 0
        oStack.translatesAutoresizingMaskIntoConstraints = false
        overallCard.addSubview(oStack)
        NSLayoutConstraint.activate([
            oStack.topAnchor.constraint(equalTo: overallCard.topAnchor, constant: Tokens.Space.s4),
            oStack.bottomAnchor.constraint(equalTo: overallCard.bottomAnchor, constant: -Tokens.Space.s4),
            oStack.leadingAnchor.constraint(equalTo: overallCard.leadingAnchor, constant: Tokens.Space.s4),
            oStack.trailingAnchor.constraint(equalTo: overallCard.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        oStack.addArrangedSubview(makeLabel("Overall", font: Tokens.Font.t14, color: Tokens.Color.muted))
        if ranked.isEmpty {
            oStack.addArrangedSubview(makeLabel("Unranked", font: Tokens.Font.t20))
            oStack.addArrangedSubview(makeLabel("Log a lift to get ranked", font: Tokens.Font.t14, color: Tokens.Color.muted))
        } else {
            oStack.addArrangedSubview(makeLabel(MuscleRanks.ranks[overall], font: Tokens.Font.t28, color: Tokens.Color.rank[overall]))
            oStack.addArrangedSubview(makeLabel(toGo(overall, part), font: Tokens.Font.t14, color: Tokens.Color.muted))
        }

        // 5-tier ladder
        oStack.addArrangedSubview(spacer(Tokens.Space.s4))
        let barRow = UIStackView(); barRow.axis = .horizontal; barRow.distribution = .fillEqually; barRow.spacing = Tokens.Space.s1
        let nameRow = UIStackView(); nameRow.axis = .horizontal; nameRow.distribution = .fillEqually; nameRow.spacing = Tokens.Space.s1
        for (i, tierName) in MuscleRanks.ranks.enumerated() {
            let val: CGFloat = ranked.isEmpty || i > overall ? 0 : (i < overall ? 1 : CGFloat(floor(part * 100) / 100))
            barRow.addArrangedSubview(BarView(value: val, color: Tokens.Color.rank[i]))
            let l = makeLabel(tierName, font: Tokens.Font.t12, color: (!ranked.isEmpty && i == overall) ? Tokens.Color.rank[i] : Tokens.Color.muted)
            l.textAlignment = .center
            nameRow.addArrangedSubview(l)
        }
        oStack.addArrangedSubview(barRow)
        oStack.addArrangedSubview(spacer(Tokens.Space.s2))
        oStack.addArrangedSubview(nameRow)

        if let win = closest, let next = win.next, let best = win.best {
            oStack.addArrangedSubview(spacer(Tokens.Space.s3))
            oStack.addArrangedSubview(HairlineView())
            oStack.addArrangedSubview(spacer(Tokens.Space.s3))
            oStack.addArrangedSubview(makeLabel("Closest win: \(win.muscle) to \(MuscleRanks.ranks[win.rank + 1])", font: Tokens.Font.t14, color: Tokens.Color.muted))
            oStack.addArrangedSubview(makeLabel("\(Format.liftWeight(next.kg, kind: best.kind, unit: unit, target: true))\(Format.times)\(next.reps) on \(best.exercise)", font: Tokens.Font.t16))
        }
        stack.addArrangedSubview(overallCard)

        // Muscles section
        stack.addArrangedSubview(spacer(Tokens.Space.s6))
        stack.addArrangedSubview(makeLabel("Muscles", font: Tokens.Font.t20))
        stack.addArrangedSubview(spacer(Tokens.Space.s3))

        let counted = MuscleRanks.countedNames(data.sessions, choices: choices)
        muscleTogglers = [:]
        let musclesStack = UIStackView(); musclesStack.axis = .vertical; musclesStack.spacing = Tokens.Space.s3
        musclesStack.accessibilityIdentifier = "musclesStack"
        for rank in ranks {
            let isOpen = openedMuscle == rank.muscle
            let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            card.accessibilityIdentifier = "muscle.\(rank.muscle)"
            let cStack = UIStackView(); cStack.axis = .vertical; cStack.spacing = 0
            cStack.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(cStack)
            NSLayoutConstraint.activate([
                cStack.topAnchor.constraint(equalTo: card.topAnchor), cStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                cStack.leadingAnchor.constraint(equalTo: card.leadingAnchor), cStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            ])

            // Header button
            let headBtn = UIControl()
            headBtn.isAccessibilityElement = true
            headBtn.accessibilityTraits = .button
            headBtn.accessibilityLabel = rank.muscle
            let chev = UIImageView(image: Tokens.symbol("chevron.down", size: Tokens.IconSize.small, weight: .semibold))
            chev.tintColor = Tokens.Color.muted
            chev.transform = isOpen ? CGAffineTransform(rotationAngle: .pi) : .identity
            let topLine = UIStackView(arrangedSubviews: [
                makeLabel(rank.muscle, font: Tokens.Font.t16),
                UIView(),
                makeLabel(rank.best != nil ? MuscleRanks.ranks[rank.rank] : "Unranked", font: Tokens.Font.t14Strong, color: rank.best != nil ? Tokens.Color.rank[rank.rank] : Tokens.Color.muted),
                chev,
            ])
            topLine.axis = .horizontal; topLine.alignment = .center; topLine.spacing = Tokens.Space.s2; topLine.isUserInteractionEnabled = false
            let bar = BarView(value: rank.best != nil ? CGFloat(rank.progress) : 0, color: Tokens.Color.rank[rank.rank])
            bar.isUserInteractionEnabled = false
            let hCol = UIStackView(arrangedSubviews: [topLine, bar])
            hCol.axis = .vertical; hCol.spacing = Tokens.Space.s2; hCol.isUserInteractionEnabled = false; hCol.translatesAutoresizingMaskIntoConstraints = false
            headBtn.addSubview(hCol)
            NSLayoutConstraint.activate([
                hCol.topAnchor.constraint(equalTo: headBtn.topAnchor, constant: Tokens.Space.s3),
                hCol.bottomAnchor.constraint(equalTo: headBtn.bottomAnchor, constant: -Tokens.Space.s3),
                hCol.leadingAnchor.constraint(equalTo: headBtn.leadingAnchor, constant: Tokens.Space.s4),
                hCol.trailingAnchor.constraint(equalTo: headBtn.trailingAnchor, constant: -Tokens.Space.s4),
            ])
            cStack.addArrangedSubview(headBtn)

            let detailWrap = UIStackView(); detailWrap.axis = .vertical; detailWrap.spacing = 0
            detailWrap.addArrangedSubview(HairlineView())
            let more = UIStackView(); more.axis = .vertical; more.spacing = Tokens.Space.s4
            more.isLayoutMarginsRelativeArrangement = true
            more.layoutMargins = UIEdgeInsets(top: Tokens.Space.s4, left: Tokens.Space.s4, bottom: Tokens.Space.s4, right: Tokens.Space.s4)

            if let best = rank.best {
                let infoBox = UIStackView(); infoBox.axis = .vertical; infoBox.spacing = Tokens.Space.s3
                infoBox.addArrangedSubview(makeSplitLine(title: "Best", subtitle: best.exercise, value: "\(Format.liftWeight(best.kg, kind: best.kind, unit: unit))\(Format.times)\(best.reps)"))
                if let next = rank.next {
                    infoBox.addArrangedSubview(HairlineView())
                    infoBox.addArrangedSubview(makeSplitLine(title: "For \(MuscleRanks.ranks[rank.rank + 1])", titleColor: Tokens.Color.rank[rank.rank + 1], subtitle: "Same lift, same reps", value: "\(Format.liftWeight(next.kg, kind: best.kind, unit: unit, target: true))\(Format.times)\(next.reps)"))
                }
                more.addArrangedSubview(infoBox)
            } else if let hint = MuscleRanks.unrankedHint(rank) {
                more.addArrangedSubview(makeLabel(hint, font: Tokens.Font.t14, color: Tokens.Color.muted))
            }

            let names = counted.filter { $0.groups.contains(rank.muscle) }
            if !names.isEmpty {
                more.addArrangedSubview(makeChipsSection(label: "Counts here", rows: names))
            }

            if rank.best != nil {
                let shareLink = UIButton(type: .system)
                shareLink.setImage(Tokens.symbol("square.and.arrow.up", size: Tokens.IconSize.small, weight: .semibold), for: .normal)
                shareLink.setTitle(" Share \(rank.muscle)", for: .normal)
                shareLink.titleLabel?.font = Tokens.Font.t14Strong
                shareLink.tintColor = Tokens.Color.green
                shareLink.contentHorizontalAlignment = .leading
                shareLink.addAction(UIAction { [weak self] _ in self?.openShare(muscle: rank.muscle) }, for: .touchUpInside)
                more.addArrangedSubview(shareLink)
            }
            detailWrap.addArrangedSubview(more)
            detailWrap.isHidden = !isOpen
            detailWrap.alpha = isOpen ? 1 : 0
            cStack.addArrangedSubview(detailWrap)

            muscleTogglers[rank.muscle] = { [weak detailWrap, weak chev] open in
                detailWrap?.isHidden = !open
                detailWrap?.alpha = open ? 1 : 0
                chev?.transform = open ? CGAffineTransform(rotationAngle: .pi) : .identity
            }

            headBtn.addAction(UIAction { [weak self] _ in
                self?.toggleMuscle(rank.muscle)
            }, for: .touchUpInside)

            musclesStack.addArrangedSubview(card)
        }
        stack.addArrangedSubview(musclesStack)

        let uncounted = counted.filter { $0.groups.isEmpty && (!$0.known || $0.chosen) }
        if !uncounted.isEmpty {
            stack.addArrangedSubview(spacer(Tokens.Space.s3))
            let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            let chips = makeChipsSection(label: "Not counted", rows: uncounted, insetHeader: true)
            chips.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(chips)
            NSLayoutConstraint.activate([
                chips.topAnchor.constraint(equalTo: card.topAnchor),
                chips.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                chips.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                chips.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            ])
            stack.addArrangedSubview(card)
        }
    }

    private func toggleMuscle(_ muscle: String) {
        let prev = openedMuscle
        let next = (prev == muscle) ? nil : muscle
        openedMuscle = next
        Motion.animate(Motion.standard) {
            if let prev { self.muscleTogglers[prev]?(false) }
            if let next { self.muscleTogglers[next]?(true) }
            self.scrollView.layoutIfNeeded()
        }
    }

    private func makeSplitLine(title: String, titleColor: UIColor = Tokens.Color.text, subtitle: String, value: String) -> UIView {
        let left = UIStackView(arrangedSubviews: [makeLabel(title, font: Tokens.Font.t16, color: titleColor), makeLabel(subtitle, font: Tokens.Font.t14, color: Tokens.Color.muted)])
        left.axis = .vertical; left.spacing = Tokens.Space.tight
        let val = makeLabel(value, font: Tokens.Font.t16Num)
        val.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [left, val])
        row.axis = .horizontal; row.alignment = .center; row.spacing = Tokens.Space.s3
        return row
    }

    private func makeChipsSection(label: String, rows: [CountedName], insetHeader: Bool = false) -> UIView {
        let s = UIStackView(); s.axis = .vertical; s.spacing = 0
        let lbl = makeLabel(label, font: Tokens.Font.t12, color: Tokens.Color.muted)
        if insetHeader {
            let wrap = UIView()
            lbl.translatesAutoresizingMaskIntoConstraints = false
            wrap.addSubview(lbl)
            NSLayoutConstraint.activate([
                lbl.topAnchor.constraint(equalTo: wrap.topAnchor, constant: Tokens.Space.s3),
                lbl.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -Tokens.Space.tight),
                lbl.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: Tokens.Space.s4),
                lbl.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -Tokens.Space.s4),
            ])
            s.addArrangedSubview(wrap)
        } else {
            s.addArrangedSubview(lbl)
        }
        for (i, r) in rows.enumerated() {
            if i > 0 { s.addArrangedSubview(HairlineView()) }
            let btn = ListRowButton(title: r.name, trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
            btn.addAction(UIAction { [weak self] _ in self?.openCountsForSheet(r) }, for: .touchUpInside)
            s.addArrangedSubview(btn)
        }
        return s
    }

    static func makeBodyweightForm(onDone: (() -> Void)?) -> UIView {
        let unit = TrackStore.shared.state.settings.unit
        let current = TrackStore.shared.state.settings.bodyweight
        let field = SunkField(placeholder: "Bodyweight in \(unit.rawValue)", keyboard: .decimalPad)
        field.text = Format.displayWeight(current, unit: unit)
        let errLbl = makeLabel("Enter \(Format.wholeRange(min: Limits.bodyweightMin, max: Limits.bodyweightMax, unit: unit)).", font: Tokens.Font.t14, color: Tokens.Color.red)
        errLbl.isHidden = true
        let saveBtn = PillButton(style: .primary, title: "Save")

        func validate() -> Double? {
            guard let kg = Format.weightInKg(field.text ?? "", unit: unit),
                  kg >= Limits.bodyweightMin && kg <= Limits.bodyweightMax else { return nil }
            return kg
        }
        saveBtn.isEnabled = validate() != nil

        field.addAction(UIAction { [weak field, weak errLbl, weak saveBtn] _ in
            let kg = validate()
            let empty = (field?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            errLbl?.isHidden = empty || kg != nil
            saveBtn?.isEnabled = kg != nil
        }, for: .editingChanged)

        saveBtn.addAction(UIAction { _ in
            guard let kg = validate() else { return }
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
        let ranks = MuscleRanks.compute(data.sessions, bodyweightKg: bw, choices: choices)
        let ranked = ranks.filter { $0.best != nil }

        var showWeight = false
        let bwCard = CardGroupView(inSheet: true)
        let seg = SegControl(options: ["Hide", "Show"], selected: 0, compact: true)
        bwCard.addRow(ListRowButton(title: "Bodyweight", trailingView: seg, minHeight: Tokens.Size.rowControl))

        weak var shareSheet: ShareSheetController?
        seg.onChange = { idx in
            showWeight = idx == 1
            shareSheet?.refreshPreview()
        }

        let sheet = ShareSheetController(title: "Share rank", subtitle: muscle ?? "Overall", extraView: bwCard) { [weak self] shape in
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
                let topIdx = MuscleRanks.ranks.count - 1
                let score = ranked.isEmpty ? 0 : ranked.reduce(0.0) { $0 + min(Double(topIdx), Double($1.rank) + $1.progress) } / Double(ranked.count)
                let overall = min(topIdx, Int(floor(score)))
                let part = overall == topIdx ? 1.0 : (score - Double(overall))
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
