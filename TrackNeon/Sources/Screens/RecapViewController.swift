import UIKit

final class RecapViewController: UIViewController, UIScrollViewDelegate {
    private let year: Int
    private let month: Int // 1...12
    private let titleBar: TitleBarView
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var pinBehavior: PinHeaderBehavior!
    private var hasCelebrated = false

    init(year: Int, month: Int) {
        self.year = year
        self.month = month
        let first = Calendar.current.date(from: DateComponents(year: year, month: month, day: 1))!
        let lastDay = Calendar.current.range(of: .day, in: .month, for: first)?.count ?? 30
        let monthName = Format.fullMonth(first)
        let firstMs = Int64(first.timeIntervalSince1970 * 1000)
        let shortStart = Format.shortDay(firstMs)
        self.titleBar = TitleBarView(title: "\(monthName) recap", subtitle: "\(shortStart) – \(lastDay), \(Format.year(firstMs))", backLabel: "Back to History")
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
            if let nav = self?.navigationController {
                nav.popViewController(animated: true)
            } else {
                self?.dismiss(animated: true)
            }
        }, for: .touchUpInside)
        let shareBtn = ControlButton(icon: Tokens.symbol("square.and.arrow.up", size: Tokens.IconSize.regular))
        shareBtn.accessibilityLabel = "Share recap"
        shareBtn.addAction(UIAction { [weak self] _ in self?.openShare() }, for: .touchUpInside)
        titleBar.addTrailing(shareBtn)
        view.addSubview(titleBar)
        pinBehavior = PinHeaderBehavior(header: titleBar)

        NSLayoutConstraint.activate([
            titleBar.topAnchor.constraint(equalTo: view.topAnchor),
            titleBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            titleBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -Tokens.Space.s6),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        buildContent()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        pinBehavior.syncTopInset(for: scrollView)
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
        if !hasCelebrated {
            hasCelebrated = true
            if !Motion.isReduced {
                let sections = stack.arrangedSubviews.filter { type(of: $0) != UIView.self }
                Motion.celebrate(sections, stepDelay: Motion.fast)
            }
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidScroll(scrollView) }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { pinBehavior.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate) }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidEndDecelerating(scrollView) }

    private func rankChanges() -> [(muscle: String, from: Int, to: Int)] {
        let data = TrackStore.shared.state
        guard let bw = data.settings.bodyweight else { return [] }
        let cal = Calendar.current
        let first = cal.date(from: DateComponents(year: year, month: month, day: 1))!
        let next = cal.date(byAdding: .month, value: 1, to: first)!
        let t0 = Int64(first.timeIntervalSince1970 * 1000)
        let t1 = Int64(next.timeIntervalSince1970 * 1000)
        let lifts = data.settings.lifts ?? [:]
        let was = MuscleRanks.compute(data.sessions.filter { ($0.finishedAt ?? Int64.max) < t0 }, bodyweightKg: bw, choices: lifts)
        let isNow = MuscleRanks.compute(data.sessions.filter { ($0.finishedAt ?? Int64.max) < t1 }, bodyweightKg: bw, choices: lifts)
        return zip(was, isNow).compactMap { a, b in
            (b.best != nil && a.best != nil && b.rank > a.rank) ? (b.muscle, a.rank, b.rank) : nil
        }
    }

    private func buildContent() {
        let data = TrackStore.shared.state
        guard let recap = MonthRecap.compute(data.sessions, year: year, month: month) else { return }
        let unit = data.settings.unit
        let goal = MonthRecap.monthGoal(weekly: data.settings.weeklyGoal, year: year, month: month)
        let first = Calendar.current.date(from: DateComponents(year: year, month: month, day: 1))!
        let prevMonth = Calendar.current.date(byAdding: .month, value: -1, to: first)!
        let monthName = Format.fullMonth(first)

        // Days ring card
        let ringCard = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let ring = RingView(size: Tokens.RingSpec.levelSize, stroke: Tokens.RingSpec.levelStroke, value: CGFloat(min(1.0, Double(recap.days.count) / Double(max(1, goal)))))
        let rc = UIStackView(arrangedSubviews: [
            makeLabel("Days", font: Tokens.Font.t12, color: Tokens.Color.muted),
            makeLabel("\(recap.days.count)", font: Tokens.Font.t28),
        ])
        rc.axis = .vertical; rc.alignment = .center; rc.translatesAutoresizingMaskIntoConstraints = false
        ring.addSubview(rc)
        NSLayoutConstraint.activate([rc.centerXAnchor.constraint(equalTo: ring.centerXAnchor), rc.centerYAnchor.constraint(equalTo: ring.centerYAnchor)])

        let info = UIStackView()
        info.axis = .vertical; info.alignment = .leading; info.spacing = Tokens.Space.s1
        if recap.before > 0 {
            let pct = Int(((recap.volume - recap.before) / recap.before * 100).rounded())
            info.addArrangedSubview(makeLabel("\(pct < 0 ? "−" : "+")\(abs(pct))%", font: Tokens.Font.t28, color: pct < 0 ? Tokens.Color.red : Tokens.Color.green))
            info.addArrangedSubview(makeLabel("volume vs \(Format.fullMonth(prevMonth))", font: Tokens.Font.t14, color: Tokens.Color.muted))
        } else {
            let attr = NSMutableAttributedString(string: Format.total(recap.volume, unit: unit), attributes: [.font: Tokens.Font.t28, .foregroundColor: Tokens.Color.text])
            attr.append(NSAttributedString(string: " \(unit.rawValue)", attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.muted]))
            let l = UILabel(); l.attributedText = attr
            info.addArrangedSubview(l)
            info.addArrangedSubview(makeLabel("volume in \(monthName)", font: Tokens.Font.t14, color: Tokens.Color.muted))
        }
        info.addArrangedSubview(spacer(Tokens.Space.s1))
        info.addArrangedSubview(recap.days.count >= goal ? BadgeLabel(text: "Goal met") : BadgeLabel(text: "\(recap.days.count) of \(goal) days", plain: true))

        let topRow = UIStackView(arrangedSubviews: [ring, info])
        topRow.axis = .horizontal; topRow.alignment = .center; topRow.spacing = Tokens.Space.s4
        ringCard.addPadded(topRow)
        stack.addArrangedSubview(ringCard)

        // Totals grid
        stack.addArrangedSubview(spacer(Tokens.Space.s3))
        let r1 = UIStackView(arrangedSubviews: [
            makeStatTile(title: "Time", value: Format.hoursMinutes(recap.minutes), unit: nil),
            makeStatTile(title: "Volume", value: Format.total(recap.volume, unit: unit), unit: unit.rawValue),
        ])
        r1.axis = .horizontal; r1.distribution = .fillEqually; r1.spacing = Tokens.Space.s3
        let r2 = UIStackView(arrangedSubviews: [
            makeStatTile(title: "Sets", value: "\(recap.sets)", unit: nil),
            makeStatTile(title: "Streak", value: "\(recap.streak)", unit: "wk"),
        ])
        r2.axis = .horizontal; r2.distribution = .fillEqually; r2.spacing = Tokens.Space.s3
        stack.addArrangedSubview(r1)
        stack.addArrangedSubview(spacer(Tokens.Space.s3))
        stack.addArrangedSubview(r2)

        // Best lift
        if let lift = recap.lift {
            stack.addArrangedSubview(spacer(Tokens.Space.s6))
            stack.addArrangedSubview(makeLabel("Best lift", font: Tokens.Font.t20))
            stack.addArrangedSubview(spacer(Tokens.Space.s3))
            let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            let line1 = UIStackView(arrangedSubviews: [makeLabel(Format.setText(kg: lift.kg, reps: lift.reps, unit: unit), font: Tokens.Font.t20Num)])
            line1.axis = .horizontal; line1.alignment = .center; line1.spacing = Tokens.Space.s2
            if lift.fresh { line1.addArrangedSubview(BadgeLabel.makeTrophyIcon(size: Tokens.IconSize.badge)) }
            line1.addArrangedSubview(UIView())
            let col = UIStackView(arrangedSubviews: [
                line1,
                makeLabel("\(lift.exercise)\(Format.dot)\(Format.shortDay(lift.time))", font: Tokens.Font.t14, color: Tokens.Color.muted),
            ])
            col.axis = .vertical; col.spacing = Tokens.Space.s1
            card.addPadded(col)
            stack.addArrangedSubview(card)
        }

        // New bests
        if !recap.bests.isEmpty {
            stack.addArrangedSubview(spacer(Tokens.Space.s6))
            stack.addArrangedSubview(makeLabel("New bests", font: Tokens.Font.t20))
            stack.addArrangedSubview(spacer(Tokens.Space.s3))
            let list = UIStackView(); list.axis = .vertical; list.spacing = Tokens.Space.s3
            for best in recap.bests {
                let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
                let attr = NSMutableAttributedString(string: Format.setText(kg: best.now.kg, reps: best.now.reps, unit: unit), attributes: [.font: Tokens.Font.t14NumStr, .foregroundColor: Tokens.Color.text])
                attr.append(NSAttributedString(string: "\(Format.dot)was \(Format.setText(kg: best.was.kg, reps: best.was.reps, unit: unit))", attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.muted]))
                let sub = UILabel(); sub.attributedText = attr; sub.numberOfLines = 0
                let col = UIStackView(arrangedSubviews: [makeLabel(best.now.exercise, font: Tokens.Font.t16), sub])
                col.axis = .vertical; col.spacing = Tokens.Space.tight; col.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(col)
                NSLayoutConstraint.activate([
                    col.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s3),
                    col.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s3),
                    col.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
                    col.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
                ])
                list.addArrangedSubview(card)
            }
            stack.addArrangedSubview(list)
        }

        // Rank changes
        let changes = rankChanges()
        if !changes.isEmpty {
            stack.addArrangedSubview(spacer(Tokens.Space.s6))
            stack.addArrangedSubview(makeLabel("Rank changes", font: Tokens.Font.t20))
            stack.addArrangedSubview(spacer(Tokens.Space.s3))
            let list = UIStackView(); list.axis = .vertical; list.spacing = Tokens.Space.s3
            for rc in changes {
                let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
                let chev = UIImageView(image: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
                chev.tintColor = Tokens.Color.muted
                let row = UIStackView(arrangedSubviews: [
                    makeLabel(rc.muscle, font: Tokens.Font.t16),
                    UIView(),
                    makeLabel(MuscleRanks.ranks[rc.from], font: Tokens.Font.t14Strong, color: Tokens.Color.rank[rc.from]),
                    chev,
                    makeLabel(MuscleRanks.ranks[rc.to], font: Tokens.Font.t14Strong, color: Tokens.Color.rank[rc.to]),
                ])
                row.axis = .horizontal; row.alignment = .center; row.spacing = Tokens.Space.s2
                row.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(row)
                NSLayoutConstraint.activate([
                    card.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.row),
                    row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
                    row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
                    row.centerYAnchor.constraint(equalTo: card.centerYAnchor),
                ])
                list.addArrangedSubview(card)
            }
            stack.addArrangedSubview(list)
        }
    }

    private func openShare() {
        let data = TrackStore.shared.state
        guard let recap = MonthRecap.compute(data.sessions, year: year, month: month) else { return }
        let unit = data.settings.unit
        let first = Calendar.current.date(from: DateComponents(year: year, month: month, day: 1))!
        let name = Format.monthYear(first)
        let card = ShareCard.month(MonthShare.lines(recap, month: name, changes: rankChanges(), unit: unit))
        let sheet = ShareSheetController(title: "Share recap", subtitle: name) { card }
        present(sheet, animated: true)
    }
}
