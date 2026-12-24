import UIKit

final class ProgressViewController: UIViewController {
    enum Measure: Int, CaseIterable {
        case volume, sets, workouts, time
        var label: String {
            switch self { case .volume: return "Volume"; case .sets: return "Sets"; case .workouts: return "Workouts"; case .time: return "Time" }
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
    private let exercisesListHost = UIStackView()
    private lazy var measureSeg = SegControl(options: Measure.allCases.map(\.label), selected: measure.rawValue)
    private let measureSegGap = spacer(Tokens.Space.s3)
    nonisolated(unsafe) private var observerId: UUID?
    private var isDirty = false
    private var cachedLifts: [LiftSummary] = []
    private var cachedLiftsRevision = -1

    private var period: ActivityPeriod = .week
    private var measure: Measure = .volume
    private var selectedBarIndex: Int?
    /// The chart's bars by column, and its words and dashes, for the next measure to take over from.
    private var chartBars: [Int: (view: UIView, height: NSLayoutConstraint, tip: UIView)] = [:]
    private var chartWords: [UIView] = []
    private var chartBarAnimator: UIViewPropertyAnimator?
    private var chartFadeAnimator: UIViewPropertyAnimator?
    private var chartLeavingViews: [UIView] = []
    private var endChartProbe: (() -> Void)?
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

        let titleLbl = makeLabel("Progress", font: Tokens.Font.t32)
        titleLbl.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.control).isActive = true
        stack.addArrangedSubview(titleLbl)
        stack.addArrangedSubview(spacer(Tokens.Space.s4))
        measureSeg.onChange = { [weak self] idx in
            self?.measure = Measure(rawValue: idx) ?? .volume
            self?.selectedBarIndex = nil
            self?.morphChart()
        }

        chartHost.axis = .vertical
        chartHost.spacing = 0
        chartHost.accessibilityIdentifier = "progressChart"
        stack.addArrangedSubview(measureSeg)
        stack.addArrangedSubview(measureSegGap)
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
        exercisesListHost.axis = .vertical
        exercisesListHost.spacing = 0
        exercisesSection.addArrangedSubview(spacer(Tokens.Space.s6))
        exercisesSection.addArrangedSubview(exHead)
        exercisesSection.addArrangedSubview(spacer(Tokens.Space.s3))
        exercisesSection.addArrangedSubview(exerciseSearch)
        exercisesSection.addArrangedSubview(exerciseSearchGap)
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
        applyKeyboardInset(from: note, to: scrollView)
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

    private func refreshChart(animated: Bool) {
        let data = TrackStore.shared.state
        chartBars = [:]
        chartWords = []
        let content: UIView = data.sessions.isEmpty
            ? makeFirstChartCard()
            : makeChartCard(sessions: data.sessions, unit: data.settings.unit, now: nowMs())
        let swap = {
            self.chartHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
            self.chartHost.addArrangedSubview(content)
        }
        Motion.crossFade(chartHost, animated: animated && !chartHost.arrangedSubviews.isEmpty, build: swap)
    }

    /// Same days, another measure: each bar grows or shrinks on the GPU (transform only, zero Auto Layout
    /// inside the animation) while words fade over. Interruptible mid-flight on rapid taps.
    private func morphChart() {
        MorphProbe.markTap("progress-bars")
        guard !Motion.isReduced, !chartBars.isEmpty else { refreshChart(animated: true); return }

        // Interrupt any in-flight morph cleanly so rapid tab taps never stack animations or drop frames.
        endChartProbe?() // a stopped animation never reports its end
        endChartProbe = nil
        chartBarAnimator?.stopAnimation(true)
        chartBarAnimator = nil
        chartFadeAnimator?.stopAnimation(true)
        chartFadeAnimator = nil
        chartLeavingViews.forEach { $0.removeFromSuperview() }
        chartLeavingViews.removeAll()

        let old = chartBars
        let oldHeights = old.mapValues { ($0.view.layer.presentation() ?? $0.view.layer).frame.height }
        let places = (chartWords + old.values.map(\.view)).map {
            let layer = $0.layer.presentation() ?? $0.layer
            let rect = $0.superview?.convert(layer.frame, to: chartHost) ?? $0.convert($0.bounds, to: chartHost)
            return (view: $0, frame: rect, alpha: CGFloat(layer.opacity))
        }

        refreshChart(animated: false)
        let bars = chartBars, words = chartWords
        let endHeights = bars.mapValues { $0.height.constant }
        chartHost.layoutIfNeeded()

        // Start each bar at its previous height using a bottom-anchored GPU scaleY + translateY transform
        // (zero constraint mutation or layoutIfNeeded inside the animation block).
        for (i, bar) in bars {
            let endH = max(1, endHeights[i] ?? bar.view.bounds.height)
            let startH = oldHeights[i] ?? 0
            let scaleY = max(0.001, startH / endH)
            let dy = (endH - startH) / 2
            bar.view.transform = CGAffineTransform(translationX: 0, y: dy).scaledBy(x: 1, y: scaleY)
            bar.tip.transform = CGAffineTransform(translationX: 0, y: endH - startH)
        }
        words.forEach { $0.alpha = 0 }

        // An old bar leaves with the words only when no new one takes over from it.
        let leaving = places.filter { place in !old.contains { $0.value.view === place.view && bars[$0.key] != nil } }
        for (view, frame, alpha) in leaving {
            view.removeFromSuperview()
            view.translatesAutoresizingMaskIntoConstraints = true
            view.transform = .identity
            view.frame = frame
            view.alpha = alpha
            chartHost.addSubview(view)
        }
        chartLeavingViews = leaving.map(\.view)

        endChartProbe = MorphProbe.begin("progress-bars", in: chartHost)
        chartFadeAnimator = Motion.fade(Motion.fast) {
            leaving.forEach { $0.view.alpha = 0 }
        } completion: { [weak self] in
            leaving.forEach { $0.view.removeFromSuperview() }
            self?.chartLeavingViews.removeAll { v in leaving.contains { $0.view === v } }
        }
        chartBarAnimator = Motion.animate(Motion.travel, lateFrom: 0.35) {
            for (i, bar) in bars {
                bar.view.transform = .identity
                bar.tip.transform = .identity
                if let oldBar = old[i] {
                    let startH = oldHeights[i] ?? oldBar.height.constant
                    let endH = endHeights[i] ?? startH
                    oldBar.tip.transform = CGAffineTransform(translationX: 0, y: startH - endH)
                }
            }
        } late: {
            words.forEach { $0.alpha = 1 }
        } completion: { [weak self] in
            self?.endChartProbe?()
            self?.endChartProbe = nil
            self?.chartBarAnimator = nil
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

        let sorted = filtered.sorted { ($1.last, $0.name) < ($0.last, $1.name) }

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
                if item.record {
                    subAttr.append(NSAttributedString(string: Format.dot, attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.muted]))
                    subAttr.append(NSAttributedString(string: "New best", attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.green]))
                }
                let row = ListRowButton(title: item.name, subtitle: " ", value: bestStr, valueColor: Tokens.Color.text, trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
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
        } else {
            Motion.crossFade(exercisesListHost, animated: animated && !exercisesListHost.arrangedSubviews.isEmpty, build: build)
        }
    }

    private func render() {
        let data = TrackStore.shared.state
        let now = nowMs()
        let isEmpty = data.sessions.isEmpty
        measureSeg.isHidden = isEmpty
        measureSegGap.isHidden = isEmpty
        refreshChart(animated: false)

        // 2x2 Highlights
        highlightsHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let prog = Metrics.progression(data.sessions)
        let badges = Metrics.questProgress(data.sessions)
        let doneBadges = badges.filter { $0.completed != nil }.count

        if !isEmpty {
            let r1 = UIStackView(arrangedSubviews: [
                makeStatTile(title: "Workouts", value: "\(data.sessions.count)", unit: nil),
                makeStatTile(title: "Streak", value: "\(Metrics.weeklyStreak(data.sessions, at: now))", unit: "wk"),
            ])
            r1.axis = .horizontal; r1.distribution = .fillEqually; r1.spacing = Tokens.Space.s3
            highlightsHost.addArrangedSubview(r1)
            highlightsHost.addArrangedSubview(spacer(Tokens.Space.s3))
        }

        let levelTile = makeTappableTile(title: "Level", value: "\(prog.level)", suffix: nil) { [weak self] in
            self?.present(XpHelpSheetController(), animated: true)
        }
        let badgesTile = makeTappableTile(title: "Badges", value: "\(doneBadges)", suffix: "/\(badges.count)") { [weak self] in
            self?.present(AchievementsSheetController(), animated: true)
        }
        let r2 = UIStackView(arrangedSubviews: [levelTile, badgesTile])
        r2.axis = .horizontal; r2.distribution = .fillEqually; r2.spacing = Tokens.Space.s3
        highlightsHost.addArrangedSubview(r2)

        if isEmpty {
            highlightsHost.addArrangedSubview(spacer(Tokens.Space.s6))
            highlightsHost.addArrangedSubview(makeLabel("First badges", font: Tokens.Font.t20))
            highlightsHost.addArrangedSubview(spacer(Tokens.Space.s3))
            let firstBadges = CardGroupView()
            let counts = Metrics.questCounts(data.sessions, at: now)
            let next = Metrics.nextQuest(badges, counts: counts)
            for item in badges.prefix(3) {
                let quest = item.quest
                let isNext = quest.id == next?.id
                let reward = "\(quest.xp) XP"
                let medal = MedalView(quest: quest, earned: false, size: Tokens.Size.medalSmall)
                let row = ListRowButton(
                    title: quest.title, eyebrow: isNext ? "Next" : nil, subtitle: quest.description,
                    leadingView: medal, value: reward
                )
                row.accessibilityLabel = isNext ? "Next badge, \(quest.title)" : quest.title
                row.accessibilityValue = "\(quest.description), \(reward)"
                row.addAction(UIAction { [weak self] _ in
                    self?.present(BadgeSheetController(item, count: quest.count(in: counts), from: medal), animated: true)
                }, for: .touchUpInside)
                firstBadges.addRow(row)
            }
            highlightsHost.addArrangedSubview(firstBadges)
        }

        let rev = TrackStore.shared.currentSessionsRevision
        if cachedLiftsRevision != rev {
            cachedLifts = computeLifts(data.sessions)
            cachedLiftsRevision = rev
        }
        refreshExercisesList(animated: false)
    }

    private func shortBarValue(_ value: Double, unit: WeightUnit) -> String {
        switch measure {
        case .volume:
            let shown = unit == .lb ? value * Limits.lbPerKg : value
            if shown >= 1000 {
                let k = shown / 1000
                let str = k >= 10 ? String(format: "%.0f", k) : String(format: "%.1f", k).replacingOccurrences(of: ".0", with: "")
                return "\(str)k"
            }
            return Format.number(Int(shown.rounded()))
        case .time:
            let mins = Int(value.rounded())
            if mins >= 60 {
                let h = mins / 60, r = mins % 60
                return r > 0 ? "\(h)h\(r)m" : "\(h)h"
            }
            return "\(mins)m"
        case .sets, .workouts:
            return Format.number(Int(value.rounded()))
        }
    }

    private func makeBar(_ color: UIColor) -> UIView {
        let bar = UIView()
        bar.backgroundColor = color
        bar.layer.cornerRadius = Tokens.Radius.small
        bar.layer.cornerCurve = .continuous
        bar.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        bar.translatesAutoresizingMaskIntoConstraints = false
        return bar
    }

    /// New user's chart: grey sample bars without numbers, then the dashed bar their first workout fills.
    private func makeFirstChartCard() -> UIView {
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let cStack = UIStackView(); cStack.axis = .vertical; cStack.spacing = 0
        card.addPadded(cStack)

        let chartRow = UIStackView(); chartRow.axis = .horizontal; chartRow.distribution = .fillEqually
        chartRow.heightAnchor.constraint(equalToConstant: Tokens.Size.chart).isActive = true
        for (i, share) in Tokens.Size.sampleBars.enumerated() {
            let bar: UIView = i == Tokens.Size.sampleBars.count - 1 ? FirstBarView() : makeBar(Tokens.Color.previous)
            let col = UIView()
            col.addSubview(bar)
            NSLayoutConstraint.activate([
                bar.widthAnchor.constraint(equalToConstant: Tokens.Size.chartBar * 2.4),
                bar.heightAnchor.constraint(equalToConstant: Tokens.Size.chart * share),
                bar.centerXAnchor.constraint(equalTo: col.centerXAnchor),
                bar.bottomAnchor.constraint(equalTo: col.bottomAnchor),
            ])
            chartRow.addArrangedSubview(col)
        }

        cStack.addArrangedSubview(makeLabel("Your progress starts here", font: Tokens.Font.t20))
        cStack.addArrangedSubview(spacer(Tokens.Space.s1))
        cStack.addArrangedSubview(makeLabel("Finish a workout to fill in your first bar.", font: Tokens.Font.t14, color: Tokens.Color.muted))
        cStack.addArrangedSubview(spacer(Tokens.Space.s4))
        cStack.addArrangedSubview(chartRow)
        cStack.addArrangedSubview(HairlineView())
        return card
    }

    private func makeChartCard(sessions: [Session], unit: WeightUnit, now: Int64) -> UIView {
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let cStack = UIStackView(); cStack.axis = .vertical; cStack.spacing = 0
        card.addPadded(cStack)

        let cal = Calendar.current
        let nowDate = Date(timeIntervalSince1970: Double(now) / 1000)
        struct BarBucket { let label: String; let full: String; let from: Int64; let to: Int64 }
        struct BarItem { let label: String; let full: String; let value: Double; let hasSessions: Bool }
        var buckets: [BarBucket] = []

        switch period {
        case .day:
            let start = cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: nowDate))!
            let shortDays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
            let fullDays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
            for d in 0..<7 {
                let dayDate = cal.date(byAdding: .day, value: d, to: start)!
                let from = Int64(dayDate.timeIntervalSince1970 * 1000)
                let to = Int64(cal.date(byAdding: .day, value: 1, to: dayDate)!.timeIntervalSince1970 * 1000)
                let wd = (cal.component(.weekday, from: dayDate) + 5) % 7
                let isToday = (d == 6)
                buckets.append(BarBucket(label: shortDays[wd], full: isToday ? "Today" : fullDays[wd], from: from, to: to))
            }
        case .week:
            let thisWeekStart = Date(timeIntervalSince1970: Double(Metrics.weekStart(now)) / 1000)
            let shortWks = ["5w", "4w", "3w", "2w", "Last", "This"]
            let fullWks = ["5 wks ago", "4 wks ago", "3 wks ago", "2 wks ago", "Last week", "This week"]
            for idx in 0..<6 {
                let offset = idx - 5
                let wkDate = cal.date(byAdding: .day, value: offset * 7, to: thisWeekStart)!
                let from = Int64(wkDate.timeIntervalSince1970 * 1000)
                let to = Int64(cal.date(byAdding: .day, value: 7, to: wkDate)!.timeIntervalSince1970 * 1000)
                buckets.append(BarBucket(label: shortWks[idx], full: fullWks[idx], from: from, to: to))
            }
        case .month:
            let comps = cal.dateComponents([.year, .month], from: nowDate)
            let thisMonth = cal.date(from: DateComponents(year: comps.year, month: comps.month, day: 1))!
            let shortMonths = cal.shortMonthSymbols
            let fullMonths = cal.monthSymbols
            for idx in 0..<6 {
                let offset = idx - 5
                let mDate = cal.date(byAdding: .month, value: offset, to: thisMonth)!
                let nextM = cal.date(byAdding: .month, value: 1, to: mDate)!
                let from = Int64(mDate.timeIntervalSince1970 * 1000)
                let to = Int64(nextM.timeIntervalSince1970 * 1000)
                let mIdx = max(0, min(11, cal.component(.month, from: mDate) - 1))
                buckets.append(BarBucket(label: shortMonths[mIdx], full: fullMonths[mIdx], from: from, to: to))
            }
        }

        // Single-pass bucketing over sessions (O(sessions) instead of O(bars * sessions))
        var totals = Array(repeating: 0.0, count: buckets.count)
        var hasSession = Array(repeating: false, count: buckets.count)
        if let minFrom = buckets.first?.from, let maxTo = buckets.last?.to {
            for s in sessions {
                guard let f = s.finishedAt, f >= minFrom && f < maxTo else { continue }
                for (i, b) in buckets.enumerated() where f >= b.from && f < b.to {
                    totals[i] += amount([s])
                    hasSession[i] = true
                    break
                }
            }
        }
        let bars: [BarItem] = buckets.enumerated().map { BarItem(label: $1.label, full: $1.full, value: totals[$0], hasSessions: hasSession[$0]) }

        let lastIdx = max(0, bars.count - 1)
        let activeIdx = (selectedBarIndex != nil && selectedBarIndex! < bars.count) ? selectedBarIndex! : lastIdx
        let activeBar = bars[activeIdx]
        let unfinished = activeIdx == lastIdx
        let prevBarVal: Double = {
            guard activeIdx > 0 else { return 0 }
            guard unfinished else { return bars[activeIdx - 1].value }
            let unit: Calendar.Component = switch period { case .day: .day; case .week: .weekOfYear; case .month: .month }
            let from = buckets[activeIdx - 1].from, until = Metrics.samePoint(before: now, unit)
            return amount(sessions.filter { s in s.finishedAt.map { $0 >= from && $0 <= until } ?? false })
        }()
        let pct: Int? = prevBarVal > 0 ? Int(((activeBar.value - prevBarVal) / prevBarVal * 100).rounded()) : nil

        let unitLabel: String = measure == .volume ? unit.rawValue : (measure == .sets ? "sets" : (measure == .workouts ? "workouts" : "min"))
        let formattedVal: String = {
            if measure == .volume { return Format.total(activeBar.value, unit: unit) }
            if measure == .time { return Format.hoursMinutes(Int(activeBar.value.rounded())) }
            return Format.number(Int(activeBar.value.rounded()))
        }()
        let valAttr = NSMutableAttributedString(string: formattedVal, attributes: [.font: Tokens.Font.t28, .foregroundColor: Tokens.Color.text])
        if measure != .time {
            valAttr.append(NSAttributedString(string: " \(unitLabel)", attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.muted]))
        }
        let valLbl = UILabel(); valLbl.attributedText = valAttr

        let deltaText: String
        let deltaColor: UIColor
        if activeBar.value == 0 {
            deltaText = activeBar.hasSessions ? "Bodyweight only" : "Nothing logged"
            deltaColor = Tokens.Color.muted
        } else if let pct {
            let prevName: String
            if activeIdx > 0 {
                if period == .week {
                    let f = bars[activeIdx - 1].full
                    prevName = f.isEmpty ? "prev" : f.prefix(1).lowercased() + f.dropFirst()
                } else {
                    prevName = bars[activeIdx - 1].label
                }
            } else {
                prevName = "prev"
            }
            deltaText = "\(pct < 0 ? "−" : "+")\(abs(pct))% vs \(prevName)\(unfinished ? " by now" : "")"
            deltaColor = pct >= 0 ? Tokens.Color.green : Tokens.Color.red
        } else {
            deltaText = ""
            deltaColor = Tokens.Color.muted
        }

        // Top row: Subtitle on left, quiet boxless D W M tabs on right
        let subLbl = makeLabel("\(measure.label)\(Format.dot)\(activeBar.full)", font: Tokens.Font.t14, color: Tokens.Color.muted, lines: 1)
        let periodTabs = UIStackView()
        periodTabs.axis = .horizontal
        periodTabs.spacing = Tokens.Space.s3
        periodTabs.setContentHuggingPriority(.required, for: .horizontal)
        for (idx, title) in ["D", "W", "M"].enumerated() {
            let p = ActivityPeriod.allCases[idx]
            let btn = UIButton(type: .system)
            btn.setTitle(title, for: .normal)
            btn.titleLabel?.font = Tokens.Font.t14Strong
            btn.setTitleColor(p == period ? Tokens.Color.text : Tokens.Color.placeholder, for: .normal)
            btn.addAction(UIAction { [weak self] _ in
                guard let self, self.period != p else { return }
                Haptics.tap()
                self.period = p
                self.selectedBarIndex = nil
                self.refreshChart(animated: true)
            }, for: .touchUpInside)
            periodTabs.addArrangedSubview(btn)
        }
        let topRow = UIStackView(arrangedSubviews: [subLbl, UIView(), periodTabs])
        topRow.axis = .horizontal
        topRow.alignment = .center

        let deltaLbl = makeLabel(deltaText, font: Tokens.Font.t12, color: deltaColor, lines: 2)
        deltaLbl.textAlignment = .right
        valLbl.setContentCompressionResistancePriority(.required, for: .horizontal)
        deltaLbl.setContentHuggingPriority(.required, for: .horizontal)
        let valRow = UIStackView(arrangedSubviews: [valLbl, UIView(), deltaLbl])
        valRow.axis = .horizontal
        valRow.alignment = .lastBaseline

        cStack.addArrangedSubview(topRow)
        cStack.addArrangedSubview(spacer(Tokens.Space.s1))
        cStack.addArrangedSubview(valRow)
        chartWords += [subLbl, valLbl, deltaLbl]

        // Grounded flat-bottom single bars with direct value labels above each bar
        let topVal = max(1.0, bars.map(\.value).max() ?? 1.0)
        let maxBarH: CGFloat = Tokens.Size.chart - Tokens.Space.s4
        let barW: CGFloat = period == .day ? Tokens.Size.chartBar * 2 : Tokens.Size.chartBar * 2.4
        let chartRow = UIStackView(); chartRow.axis = .horizontal; chartRow.distribution = .fillEqually
        chartRow.heightAnchor.constraint(equalToConstant: Tokens.Size.chart + Tokens.Space.s2).isActive = true
        let labelRow = UIStackView(); labelRow.axis = .horizontal; labelRow.distribution = .fillEqually

        for (i, b) in bars.enumerated() {
            let isHi = (i == activeIdx)
            let col = UIControl()
            if b.value > 0 {
                col.addAction(UIAction { [weak self] _ in
                    guard let self else { return }
                    Haptics.tap()
                    self.selectedBarIndex = (self.selectedBarIndex == i) ? nil : i
                    self.refreshChart(animated: false)
                }, for: .touchUpInside)
            }

            let colStack = UIStackView()
            colStack.axis = .vertical
            colStack.alignment = .center
            colStack.spacing = Tokens.Space.s1
            colStack.isUserInteractionEnabled = false
            colStack.translatesAutoresizingMaskIntoConstraints = false
            col.addSubview(colStack)
            NSLayoutConstraint.activate([
                colStack.leadingAnchor.constraint(equalTo: col.leadingAnchor),
                colStack.trailingAnchor.constraint(equalTo: col.trailingAnchor),
                colStack.bottomAnchor.constraint(equalTo: col.bottomAnchor),
            ])

            if b.value > 0 {
                let tip = makeLabel(shortBarValue(b.value, unit: unit), font: Tokens.Font.t12, color: isHi ? Tokens.Color.text : Tokens.Color.placeholder, lines: 1)
                tip.textAlignment = .center
                colStack.addArrangedSubview(tip)

                let bar = makeBar(isHi ? Tokens.Color.green : Tokens.Color.previous)
                let height = bar.heightAnchor.constraint(equalToConstant: max(Tokens.Space.s2, CGFloat(b.value / topVal) * maxBarH))
                NSLayoutConstraint.activate([bar.widthAnchor.constraint(equalToConstant: barW), height])
                colStack.addArrangedSubview(bar)
                chartBars[i] = (bar, height, tip)
                chartWords.append(tip)
            } else {
                let dash = UIView()
                dash.backgroundColor = Tokens.Color.line
                dash.layer.cornerRadius = Tokens.Size.hairline
                dash.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    dash.widthAnchor.constraint(equalToConstant: Tokens.Space.s2),
                    dash.heightAnchor.constraint(equalToConstant: Tokens.Space.tight),
                ])
                colStack.addArrangedSubview(dash)
                chartWords.append(dash)
            }
            chartRow.addArrangedSubview(col)

            let lbl = makeLabel(b.label, font: Tokens.Font.t12, color: isHi ? Tokens.Color.text : Tokens.Color.muted, lines: 1)
            lbl.textAlignment = .center
            labelRow.addArrangedSubview(lbl)
        }

        cStack.addArrangedSubview(spacer(Tokens.Space.s4))
        cStack.addArrangedSubview(chartRow)
        cStack.addArrangedSubview(HairlineView())
        cStack.addArrangedSubview(spacer(Tokens.Space.s2))
        cStack.addArrangedSubview(labelRow)

        return card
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

/// A chart bar still to be earned: dashed green outline, open where it stands on the base line.
private final class FirstBarView: UIView {
    private let outline = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        outline.fillColor = Tokens.Color.greenPick.cgColor
        outline.strokeColor = Tokens.Color.green.cgColor
        outline.lineWidth = Tokens.Size.border
        outline.lineDashPattern = [Tokens.Space.s1 as NSNumber, Tokens.Size.gapDot as NSNumber]
        layer.addSublayer(outline)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let edge = bounds.insetBy(dx: Tokens.Size.border / 2, dy: Tokens.Size.border / 2)
        let r = Tokens.Radius.small
        let path = UIBezierPath()
        path.move(to: CGPoint(x: edge.minX, y: bounds.maxY))
        path.addLine(to: CGPoint(x: edge.minX, y: edge.minY + r))
        path.addArc(withCenter: CGPoint(x: edge.minX + r, y: edge.minY + r), radius: r, startAngle: .pi, endAngle: -.pi / 2, clockwise: true)
        path.addLine(to: CGPoint(x: edge.maxX - r, y: edge.minY))
        path.addArc(withCenter: CGPoint(x: edge.maxX - r, y: edge.minY + r), radius: r, startAngle: -.pi / 2, endAngle: 0, clockwise: true)
        path.addLine(to: CGPoint(x: edge.maxX, y: bounds.maxY))
        outline.path = path.cgPath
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
        s.axis = .vertical; s.spacing = Tokens.Space.s2
        card.addPadded(s)

        let rules = CardGroupView(inSheet: true)
        let items: [(String, String)] = [
            ("First set of the day", "+\(Metrics.dailyStartXP) XP"),
            ("Each extra set", "+\(Metrics.xpPerSet) XP"),
            ("Daily limit", "\(Metrics.dailyXPCap) XP"),
            ("Badges", "Bonus XP"),
            ("Each level needs", "\(Metrics.levelRequirement(1))–\(Metrics.levelRequirement(999)) XP"),
            ("Rest days", "No loss"),
        ]
        for (title, val) in items {
            rules.addRow(ListRowButton(title: title, value: val, valueColor: Tokens.Color.green))
        }
        if let latest = prog.rewards.last {
            rules.addRow(ListRowButton(title: "Latest workout", value: "+\(Format.number(latest.earned)) XP", valueColor: Tokens.Color.green))
        }

        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(card)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(rules)
    }
}
