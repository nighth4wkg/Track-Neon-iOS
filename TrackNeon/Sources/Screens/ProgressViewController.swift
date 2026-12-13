import UIKit

final class ProgressViewController: UIViewController {
    enum Measure: Int, CaseIterable {
        case volume, sets, workouts, time
        var label: String {
            switch self { case .volume: return "Volume"; case .sets: return "Sets"; case .workouts: return "Workouts"; case .time: return "Time" }
        }
    }
    enum Order: Int, CaseIterable {
        case recent, best, gained
        var label: String {
            switch self { case .recent: return "Recent"; case .best: return "Best"; case .gained: return "Gained" }
        }
    }

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let chartHost = UIStackView()
    private let highlightsHost = UIStackView()
    private let exercisesSection = UIStackView()
    private let exercisesCountLabel = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.muted)
    private let exerciseSearch = SearchFieldView(accessibilityLabel: "Search exercises")
    private let exerciseSearchGap = spacer(Tokens.Space.s3)
    private lazy var orderSeg = SegControl(options: Order.allCases.map(\.label), selected: order.rawValue)
    private let exercisesListHost = UIStackView()
    private lazy var periodSeg = SegControl(options: ["D", "W", "M"], selected: ActivityPeriod.allCases.firstIndex(of: period) ?? 1)
    private lazy var measureSeg = SegControl(options: Measure.allCases.map(\.label), selected: measure.rawValue)
    nonisolated(unsafe) private var observerId: UUID?
    private var isDirty = false
    private var cachedLifts: [LiftSummary] = []

    private var period: ActivityPeriod = .week
    private var measure: Measure = .volume
    private var order: Order = .recent
    private var showAllExercises = false
    private var exerciseQuery = ""

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.keyboardDismissMode = .interactive
        view.addSubview(scrollView)

        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        stack.addArrangedSubview(makeLabel("Progress", font: Tokens.Font.t32))
        stack.addArrangedSubview(spacer(Tokens.Space.s4))
        periodSeg.onChange = { [weak self] idx in
            self?.period = ActivityPeriod.allCases[idx]
            self?.refreshChart(animated: true)
        }
        measureSeg.onChange = { [weak self] idx in
            self?.measure = Measure(rawValue: idx) ?? .volume
            self?.refreshChart(animated: true)
        }
        stack.addArrangedSubview(periodSeg)
        stack.addArrangedSubview(spacer(Tokens.Space.s3))
        stack.addArrangedSubview(measureSeg)

        chartHost.axis = .vertical
        chartHost.spacing = 0
        stack.addArrangedSubview(spacer(Tokens.Space.s3))
        stack.addArrangedSubview(chartHost)

        highlightsHost.axis = .vertical
        highlightsHost.spacing = 0
        stack.addArrangedSubview(spacer(Tokens.Space.s3))
        stack.addArrangedSubview(highlightsHost)

        exercisesSection.axis = .vertical
        exercisesSection.spacing = 0
        let exHead = UIStackView(arrangedSubviews: [
            makeLabel("Exercises", font: Tokens.Font.t20),
            UIView(),
            exercisesCountLabel,
        ])
        exHead.axis = .horizontal; exHead.alignment = .center
        exerciseSearch.onInput = { [weak self] text in
            self?.exerciseQuery = text
            self?.refreshExercisesList(animated: false)
        }
        orderSeg.onChange = { [weak self] idx in
            self?.order = Order(rawValue: idx) ?? .recent
            self?.refreshExercisesList(animated: true)
        }
        exercisesListHost.axis = .vertical
        exercisesListHost.spacing = 0
        exercisesSection.addArrangedSubview(spacer(Tokens.Space.s6))
        exercisesSection.addArrangedSubview(exHead)
        exercisesSection.addArrangedSubview(spacer(Tokens.Space.s3))
        exercisesSection.addArrangedSubview(exerciseSearch)
        exercisesSection.addArrangedSubview(exerciseSearchGap)
        exercisesSection.addArrangedSubview(orderSeg)
        exercisesSection.addArrangedSubview(spacer(Tokens.Space.s2))
        exercisesSection.addArrangedSubview(exercisesListHost)
        stack.addArrangedSubview(exercisesSection)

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

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardShown(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)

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

    @objc private func keyboardChanged(_ note: Notification) {
        guard let endFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let frameInView = view.convert(endFrame, from: nil)
        let overlap = max(0, view.bounds.maxY - frameInView.minY)
        scrollView.contentInset.bottom = overlap
        scrollView.verticalScrollIndicatorInsets.bottom = overlap
    }

    @objc private func keyboardShown(_ note: Notification) {
        guard view.window != nil, presentedViewController == nil,
              let endFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let overlap = max(0, view.bounds.maxY - view.convert(endFrame, from: nil).minY)
        scrollView.contentInset.bottom = overlap
        scrollView.verticalScrollIndicatorInsets.bottom = overlap
        // Scroll the Exercises header + search bar cleanly to the top so results sit right above the keyboard.
        let sectionTop = exercisesSection.convert(exercisesSection.bounds, to: scrollView).minY + Tokens.Space.s4
        let minY = -scrollView.adjustedContentInset.top
        let maxY = max(minY, scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height)
        let targetY = min(maxY, max(minY, sectionTop - scrollView.adjustedContentInset.top))
        Motion.animate(Motion.fast) {
            self.scrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: false)
        }
    }

    private func amount(_ sessions: [Session]) -> Double {
        switch measure {
        case .workouts: return Double(sessions.count)
        case .volume:   return sessions.reduce(0) { $0 + Metrics.volume($1) }
        case .sets:     return Double(sessions.reduce(0) { $0 + Sets.loggedCount($1.exercises) })
        case .time:     return Double(sessions.reduce(0) { $0 + Metrics.sessionMinutes($1) })
        }
    }

    private func inPeriod(_ session: Session, at time: Int64) -> Bool {
        guard let fin = session.finishedAt else { return false }
        switch period {
        case .day:   return Metrics.dayKey(fin) == Metrics.dayKey(time)
        case .week:  return Metrics.weekStart(fin) == Metrics.weekStart(time)
        case .month:
            let cal = Calendar.current
            let a = cal.dateComponents([.year, .month], from: Date(timeIntervalSince1970: Double(fin) / 1000))
            let b = cal.dateComponents([.year, .month], from: Date(timeIntervalSince1970: Double(time) / 1000))
            return a.year == b.year && a.month == b.month
        }
    }

    private func refreshChart(animated: Bool) {
        let data = TrackStore.shared.state
        let card = makeChartCard(sessions: data.sessions, unit: data.settings.unit, now: nowMs())
        let swap = {
            self.chartHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
            self.chartHost.addArrangedSubview(card)
        }
        if animated && !Motion.isReduced && !chartHost.arrangedSubviews.isEmpty {
            UIView.transition(with: chartHost, duration: Motion.fast, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                UIView.performWithoutAnimation {
                    swap()
                    self.chartHost.layoutIfNeeded()
                }
            }
        } else {
            swap()
        }
    }

    private func refreshExercisesList(animated: Bool = false, glide: Bool = false) {
        let unit = TrackStore.shared.state.settings.unit
        let now = nowMs()
        let lifts = cachedLifts
        exercisesSection.isHidden = lifts.isEmpty
        guard !lifts.isEmpty else { return }

        let showSearch = lifts.count > 5
        if !showSearch && !exerciseQuery.isEmpty {
            exerciseQuery = ""
            exerciseSearch.text = ""
        }
        exerciseSearch.isHidden = !showSearch
        exerciseSearchGap.isHidden = !showSearch

        let q = exerciseQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = q.isEmpty ? lifts : lifts.filter { $0.name.lowercased().contains(q) }
        exercisesCountLabel.text = q.isEmpty ? "\(lifts.count) trained" : "\(filtered.count) of \(lifts.count)"

        let sorted: [LiftSummary]
        switch order {
        case .recent: sorted = filtered.sorted { $0.last > $1.last }
        case .best:   sorted = filtered.sorted { $0.kg > $1.kg }
        case .gained: sorted = filtered.sorted { $0.gained > $1.gained }
        }

        let build = {
            self.exercisesListHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
            if sorted.isEmpty {
                self.exercisesListHost.addArrangedSubview(spacer(Tokens.Space.s3))
                self.exercisesListHost.addArrangedSubview(makeLabel("No matching exercises.", font: Tokens.Font.t14, color: Tokens.Color.muted))
                return
            }
            let list = UIStackView(); list.axis = .vertical; list.spacing = Tokens.Space.s3
            let visible = (!q.isEmpty || self.showAllExercises) ? sorted : Array(sorted.prefix(5))
            for item in visible {
                let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
                card.accessibilityIdentifier = "progLift.\(item.name)"
                let subAttr = NSMutableAttributedString(string: Format.ago(item.last, now: now), attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.muted])
                let bestStr = item.kg > 0 ? Format.weight(item.kg, unit: unit) : "Bodyweight"
                let valStr: String
                let valColor: UIColor
                if self.order == .gained && item.gained >= 1 {
                    valStr = "+\(Format.total(item.gained, unit: unit)) \(unit.rawValue)"
                    valColor = Tokens.Color.green
                    subAttr.append(NSAttributedString(string: "\(Format.dot)\(bestStr)", attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.muted]))
                } else {
                    valStr = bestStr
                    valColor = Tokens.Color.text
                    if item.record && self.order != .gained {
                        subAttr.append(NSAttributedString(string: Format.dot, attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.muted]))
                        subAttr.append(NSAttributedString(string: "New best", attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.green]))
                    }
                }
                let row = ListRowButton(title: item.name, subtitle: " ", value: valStr, valueColor: valColor, trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
                row.subtitleLabel.attributedText = subAttr
                row.addAction(UIAction { [weak self] _ in
                    self?.navigationController?.pushViewController(LiftViewController(exerciseName: item.name), animated: true)
                }, for: .touchUpInside)
                row.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(row)
                NSLayoutConstraint.activate([
                    row.topAnchor.constraint(equalTo: card.topAnchor), row.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                    row.leadingAnchor.constraint(equalTo: card.leadingAnchor), row.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                ])
                list.addArrangedSubview(card)
            }
            self.exercisesListHost.addArrangedSubview(list)

            if q.isEmpty && !self.showAllExercises && sorted.count > 5 {
                self.exercisesListHost.addArrangedSubview(spacer(Tokens.Space.s3))
                let allBtn = PillButton(style: .secondary, title: "Show all \(sorted.count)", wide: true)
                allBtn.addAction(UIAction { [weak self] _ in
                    self?.showAllExercises = true
                    self?.refreshExercisesList(glide: true)
                }, for: .touchUpInside)
                self.exercisesListHost.addArrangedSubview(allBtn)
            }
        }

        if glide && !Motion.isReduced {
            Motion.glideList(in: scrollView, views: { self.exercisesListHost.arrangedSubviews }, changes: build)
        } else if animated && !Motion.isReduced && !exercisesListHost.arrangedSubviews.isEmpty {
            UIView.transition(with: exercisesListHost, duration: Motion.fast, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                UIView.performWithoutAnimation {
                    build()
                    self.exercisesListHost.layoutIfNeeded()
                }
            }
        } else {
            build()
        }
    }

    private func render() {
        let data = TrackStore.shared.state
        let now = nowMs()
        refreshChart(animated: false)

        // 2x2 Highlights
        highlightsHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let prog = Metrics.progression(data.sessions)
        let badges = Metrics.questProgress(data.sessions)
        let doneBadges = badges.filter { $0.completed != nil }.count

        let r1 = UIStackView(arrangedSubviews: [
            makeStatTile(title: "Workouts", value: "\(data.sessions.count)", unit: nil),
            makeStatTile(title: "Streak", value: "\(Metrics.weeklyStreak(data.sessions, at: now))", unit: "wk"),
        ])
        r1.axis = .horizontal; r1.distribution = .fillEqually; r1.spacing = Tokens.Space.s3

        let levelTile = makeTappableTile(title: "Level", value: "\(prog.level)", suffix: nil) { [weak self] in
            self?.present(XpHelpSheetController(), animated: true)
        }
        let badgesTile = makeTappableTile(title: "Badges", value: "\(doneBadges)", suffix: "/\(badges.count)") { [weak self] in
            self?.present(AchievementsSheetController(), animated: true)
        }
        let r2 = UIStackView(arrangedSubviews: [levelTile, badgesTile])
        r2.axis = .horizontal; r2.distribution = .fillEqually; r2.spacing = Tokens.Space.s3
        highlightsHost.addArrangedSubview(r1)
        highlightsHost.addArrangedSubview(spacer(Tokens.Space.s3))
        highlightsHost.addArrangedSubview(r2)

        cachedLifts = computeLifts(data.sessions)
        refreshExercisesList(animated: false)
    }

    private func makeChartCard(sessions: [Session], unit: WeightUnit, now: Int64) -> UIView {
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let cStack = UIStackView(); cStack.axis = .vertical; cStack.spacing = 0
        cStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(cStack)
        NSLayoutConstraint.activate([
            cStack.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s4),
            cStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
            cStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
            cStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        let periodWord: String = period == .day ? "today" : (period == .week ? "this week" : "this month")
        let lastWord: String = period == .day ? "yesterday" : (period == .week ? "last week" : "last month")
        let unitLabel: String = measure == .volume ? unit.rawValue : (measure == .sets ? "sets" : (measure == .workouts ? "workouts" : "min"))

        let curSessions = sessions.filter { inPeriod($0, at: now) }
        let curVal = amount(curSessions)
        let then = Metrics.previousPeriodTime(now, period: period)
        let prevVal = amount(sessions.filter { ($0.finishedAt ?? Int64.max) <= then && inPeriod($0, at: then) })
        let pct: Int? = prevVal > 0 ? Int(((curVal - prevVal) / prevVal * 100).rounded()) : nil

        let formattedCur = measure == .volume ? Format.total(curVal, unit: unit) : Format.number(Int(curVal.rounded()))
        let valAttr = NSMutableAttributedString(string: formattedCur, attributes: [.font: Tokens.Font.t28, .foregroundColor: Tokens.Color.text])
        valAttr.append(NSAttributedString(string: " \(unitLabel)", attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.muted]))
        let valLbl = UILabel(); valLbl.attributedText = valAttr

        let deltaText: String
        let deltaColor: UIColor
        if curSessions.isEmpty {
            deltaText = "Nothing logged \(periodWord) yet"
            deltaColor = Tokens.Color.muted
        } else if curVal == 0 {
            deltaText = "Bodyweight only \(periodWord)"
            deltaColor = Tokens.Color.muted
        } else if let pct {
            deltaText = "\(pct < 0 ? "−" : "+")\(abs(pct))% vs \(lastWord)"
            deltaColor = pct >= 0 ? Tokens.Color.green : Tokens.Color.red
        } else {
            deltaText = "Nothing \(lastWord) to compare"
            deltaColor = Tokens.Color.muted
        }

        cStack.addArrangedSubview(makeLabel("\(measure.label) \(periodWord)", font: Tokens.Font.t14, color: Tokens.Color.muted))
        cStack.addArrangedSubview(spacer(Tokens.Space.s2))
        cStack.addArrangedSubview(valLbl)
        cStack.addArrangedSubview(makeLabel(deltaText, font: Tokens.Font.t14Strong, color: deltaColor))

        // Bars
        let cal = Calendar.current
        struct BarItem { let label: String; let now: Double; let last: Double; let today: Bool }
        var bars: [BarItem] = []
        let nowDate = Date(timeIntervalSince1970: Double(now) / 1000)

        func sumRange(_ a: Int64, _ b: Int64) -> Double {
            amount(sessions.filter { guard let f = $0.finishedAt else { return false }; return f >= a && f < b })
        }

        if period == .month {
            let comps = cal.dateComponents([.year, .month], from: nowDate)
            let first = cal.date(from: DateComponents(year: comps.year, month: comps.month, day: 1))!
            let lastMonth = cal.date(byAdding: .month, value: -1, to: first)!
            let nextMonth = cal.date(byAdding: .month, value: 1, to: first)!
            let firstMs = Int64(first.timeIntervalSince1970 * 1000)
            let nextMs = Int64(nextMonth.timeIntervalSince1970 * 1000)
            for w in 0..<5 {
                let from = Int64(cal.date(byAdding: .day, value: w * 7, to: first)!.timeIntervalSince1970 * 1000)
                let to = min(Int64(cal.date(byAdding: .day, value: w * 7 + 7, to: first)!.timeIntervalSince1970 * 1000), nextMs)
                let pFrom = Int64(cal.date(byAdding: .day, value: w * 7, to: lastMonth)!.timeIntervalSince1970 * 1000)
                let pTo = min(Int64(cal.date(byAdding: .day, value: w * 7 + 7, to: lastMonth)!.timeIntervalSince1970 * 1000), firstMs)
                bars.append(BarItem(label: "\(w * 7 + 1)", now: from > now ? 0 : sumRange(from, to), last: sumRange(pFrom, pTo), today: now >= from && now < to))
            }
        } else {
            let startDate: Date = period == .week
                ? Date(timeIntervalSince1970: Double(Metrics.weekStart(now)) / 1000)
                : cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: nowDate))!
            let letters = ["M", "T", "W", "T", "F", "S", "S"]
            for d in 0..<7 {
                let dayDate = cal.date(byAdding: .day, value: d, to: startDate)!
                let from = Int64(dayDate.timeIntervalSince1970 * 1000)
                let to = Int64(cal.date(byAdding: .day, value: 1, to: dayDate)!.timeIntervalSince1970 * 1000)
                let pFrom = Int64(cal.date(byAdding: .day, value: -7, to: dayDate)!.timeIntervalSince1970 * 1000)
                let pTo = Int64(cal.date(byAdding: .day, value: -6, to: dayDate)!.timeIntervalSince1970 * 1000)
                let wd = (cal.component(.weekday, from: dayDate) + 5) % 7
                bars.append(BarItem(label: letters[wd], now: from > now ? 0 : sumRange(from, to), last: sumRange(pFrom, pTo), today: now >= from && now < to))
            }
        }

        let topVal = max(1.0, bars.flatMap { [$0.now, $0.last] }.max() ?? 1.0)
        let chartRow = UIStackView(); chartRow.axis = .horizontal; chartRow.distribution = .fillEqually
        chartRow.heightAnchor.constraint(equalToConstant: Tokens.Size.chart).isActive = true
        let labelRow = UIStackView(); labelRow.axis = .horizontal; labelRow.distribution = .fillEqually

        for b in bars {
            let col = UIView()
            let pair = UIStackView(); pair.axis = .horizontal; pair.alignment = .bottom; pair.spacing = Tokens.Space.s1
            pair.translatesAutoresizingMaskIntoConstraints = false
            col.addSubview(pair)
            NSLayoutConstraint.activate([
                pair.centerXAnchor.constraint(equalTo: col.centerXAnchor),
                pair.bottomAnchor.constraint(equalTo: col.bottomAnchor),
            ])

            let prevBar = UIView()
            prevBar.backgroundColor = Tokens.Color.previous
            prevBar.layer.cornerRadius = Tokens.Radius.small
            prevBar.layer.cornerCurve = .continuous
            let prevH = max(Tokens.Space.s1, CGFloat(b.last / topVal) * Tokens.Size.chart)
            NSLayoutConstraint.activate([prevBar.widthAnchor.constraint(equalToConstant: Tokens.Size.chartBar), prevBar.heightAnchor.constraint(equalToConstant: prevH)])

            let nowBar = GradientSurfaceView(kind: .green, radius: Tokens.Radius.small)
            let nowH: CGFloat = b.now > 0 ? max(Tokens.Space.s1, CGFloat(b.now / topVal) * Tokens.Size.chart) : 0
            NSLayoutConstraint.activate([nowBar.widthAnchor.constraint(equalToConstant: Tokens.Size.chartBar), nowBar.heightAnchor.constraint(equalToConstant: nowH)])
            nowBar.isHidden = nowH == 0

            pair.addArrangedSubview(prevBar)
            pair.addArrangedSubview(nowBar)
            chartRow.addArrangedSubview(col)

            let lbl = makeLabel(b.label, font: Tokens.Font.t12, color: b.today ? Tokens.Color.text : Tokens.Color.muted)
            lbl.textAlignment = .center
            labelRow.addArrangedSubview(lbl)
        }

        cStack.addArrangedSubview(spacer(Tokens.Space.s4))
        cStack.addArrangedSubview(chartRow)
        cStack.addArrangedSubview(spacer(Tokens.Space.s2))
        cStack.addArrangedSubview(labelRow)

        // Legend
        let currentLegend = period == .day ? "Last 7 days" : (periodWord.prefix(1).uppercased() + periodWord.dropFirst())
        let previousLegend = period == .day ? "Week before" : (lastWord.prefix(1).uppercased() + lastWord.dropFirst())
        let keyRow = UIStackView(arrangedSubviews: [
            makeKeyItem(color: Tokens.Color.green, text: currentLegend),
            makeKeyItem(color: Tokens.Color.previous, text: previousLegend),
            UIView(),
        ])
        keyRow.axis = .horizontal; keyRow.spacing = Tokens.Space.s4
        cStack.addArrangedSubview(spacer(Tokens.Space.s3))
        cStack.addArrangedSubview(keyRow)

        return card
    }

    private func makeKeyItem(color: UIColor, text: String) -> UIView {
        let dot = UIView()
        dot.backgroundColor = color
        dot.layer.cornerRadius = Tokens.Radius.key
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: Tokens.Size.keyDot), dot.heightAnchor.constraint(equalToConstant: Tokens.Size.keyDot)])
        let s = UIStackView(arrangedSubviews: [dot, makeLabel(text, font: Tokens.Font.t12, color: Tokens.Color.muted)])
        s.axis = .horizontal; s.alignment = .center; s.spacing = Tokens.Size.gapKey
        return s
    }

    private func makeTappableTile(title: String, value: String, suffix: String?, onTap: @escaping () -> Void) -> UIView {
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let btn = UIControl()
        btn.isAccessibilityElement = true
        btn.accessibilityTraits = .button
        btn.accessibilityLabel = title
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.addAction(UIAction { _ in onTap() }, for: .touchUpInside)
        let attr = NSMutableAttributedString(string: value, attributes: [.font: Tokens.Font.t20Num, .foregroundColor: Tokens.Color.text])
        if let suffix { attr.append(NSAttributedString(string: suffix, attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.muted])) }
        let valLbl = UILabel(); valLbl.attributedText = attr
        let s = UIStackView(arrangedSubviews: [makeLabel(title, font: Tokens.Font.t14, color: Tokens.Color.muted), valLbl])
        s.axis = .vertical; s.spacing = Tokens.Space.s2; s.isUserInteractionEnabled = false; s.translatesAutoresizingMaskIntoConstraints = false
        btn.addSubview(s)
        card.addSubview(btn)
        NSLayoutConstraint.activate([
            btn.topAnchor.constraint(equalTo: card.topAnchor), btn.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            btn.leadingAnchor.constraint(equalTo: card.leadingAnchor), btn.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            s.topAnchor.constraint(equalTo: btn.topAnchor, constant: Tokens.Space.s3),
            s.bottomAnchor.constraint(equalTo: btn.bottomAnchor, constant: -Tokens.Space.s3),
            s.leadingAnchor.constraint(equalTo: btn.leadingAnchor, constant: Tokens.Space.s3),
            s.trailingAnchor.constraint(equalTo: btn.trailingAnchor, constant: -Tokens.Space.s3),
        ])
        return card
    }

    private struct LiftSummary {
        let name: String
        let kg: Double
        let last: Int64
        let record: Bool
        let first: Double
        let gained: Double
    }

    private func computeLifts(_ sessions: [Session]) -> [LiftSummary] {
        var map: [String: LiftSummary] = [:]
        let ordered = sessions.filter { $0.finishedAt != nil }.sorted { $0.finishedAt! < $1.finishedAt! }
        for s in ordered {
            var perSession: [String: (name: String, kg: Double, top: Double)] = [:]
            for ex in s.exercises {
                let sets = ex.sets.filter { $0.done && TrainingEngine.validSet($0) }
                if sets.isEmpty { continue }
                let kg = sets.compactMap(\.kg).max() ?? 0
                let top = sets.map(Sets.estimate).max() ?? 0
                let k = LiftDetection.shared.exerciseKey(ex.name)
                if let existing = perSession[k] {
                    perSession[k] = (ex.name, max(existing.kg, kg), max(existing.top, top))
                } else {
                    perSession[k] = (ex.name, kg, top)
                }
            }
            for (k, entry) in perSession {
                let was = map[k]
                let first = was?.first ?? entry.top
                map[k] = LiftSummary(
                    name: entry.name,
                    kg: max(entry.kg, was?.kg ?? 0),
                    last: s.finishedAt!,
                    record: was != nil && entry.kg > was!.kg + 1e-3,
                    first: first,
                    gained: entry.top - first
                )
            }
        }
        return Array(map.values)
    }
}

final class XpHelpSheetController: TrackSheetController {
    init() { super.init(title: "How XP works") }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let prog = Metrics.progression(TrackStore.shared.state.sessions)
        let lvl = Metrics.experienceProgress(prog.total)

        let card = GradientSurfaceView(kind: .float, radius: Tokens.Radius.card)
        let head = UIStackView(arrangedSubviews: [
            makeLabel("Level \(lvl.level)", font: Tokens.Font.t16),
            UIView(),
            makeLabel("\(lvl.current)/\(lvl.required) XP", font: Tokens.Font.t14Num, color: Tokens.Color.muted),
        ])
        head.axis = .horizontal; head.alignment = .center
        let bar = BarView(value: CGFloat(lvl.current) / CGFloat(max(1, lvl.required)))
        let s = UIStackView(arrangedSubviews: [head, bar])
        s.axis = .vertical; s.spacing = Tokens.Space.s2; s.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(s)
        NSLayoutConstraint.activate([
            s.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s4),
            s.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
            s.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
            s.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        let rules = CardGroupView(inSheet: true)
        let items: [(String, String)] = [
            ("First set of the day", "+\(Metrics.dailyStartXP) XP"),
            ("Each extra set", "+\(Metrics.xpPerSet) XP"),
            ("Daily limit", "\(Metrics.dailyXPCap) XP"),
            ("Achievements", "Bonus XP"),
            ("Each level needs", "\(Metrics.levelRequirement(1))–\(Metrics.levelRequirement(999)) XP"),
            ("Rest days", "No loss"),
        ]
        for (title, val) in items {
            rules.addRow(ListRowButton(title: title, value: val, valueColor: Tokens.Color.green))
        }
        if let latest = prog.rewards.last {
            rules.addRow(ListRowButton(title: "Latest workout", value: "+\(latest.earned) XP", valueColor: Tokens.Color.green))
        }

        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(card)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(rules)
    }
}

final class AchievementsSheetController: TrackSheetController {
    init() { super.init(title: "Achievements", tall: true) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let items = Metrics.questProgress(TrackStore.shared.state.sessions)
        let done = items.filter { $0.completed != nil }.count
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
        bodyStack.addArrangedSubview(makeLabel("\(done) of \(items.count) completed", font: Tokens.Font.t14, color: Tokens.Color.muted))
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))

        let list = UIStackView(); list.axis = .vertical; list.spacing = Tokens.Space.s3
        for item in items {
            let card = GradientSurfaceView(kind: .float, radius: Tokens.Radius.card)
            let xpStr = item.completed.map { "+\($0.xp) XP" } ?? "\(item.quest.xp) XP"
            let row = ListRowButton(title: item.quest.title, subtitle: item.quest.description, value: xpStr, valueColor: item.completed != nil ? Tokens.Color.green : Tokens.Color.muted)
            row.suppressHighlight = true
            row.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: card.topAnchor), row.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                row.leadingAnchor.constraint(equalTo: card.leadingAnchor), row.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            ])
            list.addArrangedSubview(card)
        }
        bodyStack.addArrangedSubview(list)
    }
}
