import UIKit

final class LiftViewController: UIViewController, UIScrollViewDelegate {
    private let exerciseName: String
    private let titleBar: TitleBarView
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let chartHost = UIStackView()
    private let detailsHost = UIStackView()
    private lazy var periodSeg = SegControl(options: ["D", "W", "M"], selected: ActivityPeriod.allCases.firstIndex(of: period) ?? 1)
    private var pinBehavior: PinHeaderBehavior!
    private var period: ActivityPeriod = .week
    private var hasSetInitialInset = false
    private var cachedEntries: [(session: Session, sets: [TrainingSet])] = []

    init(exerciseName: String) {
        self.exerciseName = exerciseName
        self.titleBar = TitleBarView(title: exerciseName)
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

        periodSeg.onChange = { [weak self] idx in
            self?.period = ActivityPeriod.allCases[idx]
            self?.refreshChart(animated: true)
        }
        stack.addArrangedSubview(periodSeg)

        chartHost.axis = .vertical
        chartHost.spacing = 0
        detailsHost.axis = .vertical
        detailsHost.spacing = 0
        stack.addArrangedSubview(chartHost)
        stack.addArrangedSubview(detailsHost)

        titleBar.backButton.addAction(UIAction { [weak self] _ in
            self?.navigationController?.popViewController(animated: true)
        }, for: .touchUpInside)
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

        render()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let topInset = titleBar.bounds.height
        let oldTop = scrollView.contentInset.top
        let delta = topInset - oldTop
        if abs(delta) > 0.5 {
            let wasAtTop = !hasSetInitialInset || scrollView.contentOffset.y <= -oldTop + 1
            scrollView.contentInset.top = topInset
            hasSetInitialInset = true
            scrollView.contentOffset.y = wasAtTop ? -topInset : max(-topInset, scrollView.contentOffset.y - delta)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidScroll(scrollView) }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { pinBehavior.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate) }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidEndDecelerating(scrollView) }

    private func render() {
        chartHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        detailsHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let data = TrackStore.shared.state
        let unit = data.settings.unit
        let targetKey = LiftDetection.shared.exerciseKey(exerciseName)

        let entries: [(session: Session, sets: [TrainingSet])] = data.sessions.compactMap { s in
            guard s.finishedAt != nil else { return nil }
            let sets = s.exercises
                .filter { LiftDetection.shared.exerciseKey($0.name) == targetKey }
                .flatMap { $0.sets.filter { $0.done && TrainingEngine.validSet($0) } }
            return sets.isEmpty ? nil : (s, sets)
        }.sorted { $0.session.finishedAt! > $1.session.finishedAt! }
        cachedEntries = entries

        let muscle = LiftDetection.shared.musclesFor(exerciseName, choices: data.settings.lifts ?? [:]).first ?? "Exercise"
        titleBar.setTitle(exerciseName, subtitle: "\(muscle)\(Format.dot)\(Format.plural(entries.count, "workout"))")

        if entries.isEmpty {
            detailsHost.addArrangedSubview(spacer(Tokens.Space.s4))
            detailsHost.addArrangedSubview(makeLabel("Log this exercise in a workout to see its progress.", font: Tokens.Font.t14, color: Tokens.Color.muted))
            return
        }

        refreshChart(animated: false)

        // Best set + Last session
        let best = Sets.bestSet(entries.flatMap(\.sets))
        let lastVol = entries.first?.sets.reduce(0.0) { $0 + ($1.kg ?? 0) * Double($1.reps ?? 0) } ?? 0
        detailsHost.addArrangedSubview(spacer(Tokens.Space.s3))
        let grid = UIStackView(arrangedSubviews: [
            makeStatTile(title: "Best set", value: best.map { Format.setText(kg: $0.kg, reps: $0.reps, unit: unit) } ?? "–", unit: nil),
            makeStatTile(title: "Last session", value: Format.total(lastVol, unit: unit), unit: unit.rawValue),
        ])
        grid.axis = .horizontal; grid.distribution = .fillEqually; grid.spacing = Tokens.Space.s3
        detailsHost.addArrangedSubview(grid)

        // Recent sessions (top 3)
        detailsHost.addArrangedSubview(spacer(Tokens.Space.s6))
        detailsHost.addArrangedSubview(makeLabel("Recent sessions", font: Tokens.Font.t20))
        detailsHost.addArrangedSubview(spacer(Tokens.Space.s3))
        let recList = UIStackView(); recList.axis = .vertical; recList.spacing = Tokens.Space.s3
        for entry in entries.prefix(3) {
            guard let top = Sets.bestSet(entry.sets) else { continue }
            let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            let row = ListRowButton(
                title: Format.longDay(entry.session.finishedAt!),
                subtitle: Format.plural(Sets.setCount(entry.sets), "set"),
                value: Format.setText(kg: top.kg, reps: top.reps, unit: unit),
                valueColor: Tokens.Color.text
            )
            row.suppressHighlight = true
            row.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: card.topAnchor), row.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                row.leadingAnchor.constraint(equalTo: card.leadingAnchor), row.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            ])
            recList.addArrangedSubview(card)
        }
        detailsHost.addArrangedSubview(recList)
    }

    private func refreshChart(animated: Bool) {
        guard !cachedEntries.isEmpty else { return }
        let unit = TrackStore.shared.state.settings.unit
        let entries = cachedEntries
        let cal = Calendar.current
        var bucketBest: [String: (at: Int64, value: Double)] = [:]
        for entry in entries {
            let at = entry.session.finishedAt!
            let bKey: String
            switch period {
            case .day: bKey = Metrics.dayKey(at)
            case .week: bKey = "\(Metrics.weekStart(at))"
            case .month:
                let c = cal.dateComponents([.year, .month], from: Date(timeIntervalSince1970: Double(at) / 1000))
                bKey = "\(c.year ?? 0)-\(c.month ?? 0)"
            }
            let val = entry.sets.map(Sets.estimate).max() ?? 0
            if let existing = bucketBest[bKey] {
                if val > existing.value { bucketBest[bKey] = (at, val) }
            } else {
                bucketBest[bKey] = (at, val)
            }
        }
        let points = Array(bucketBest.values.sorted { $0.at < $1.at }.suffix(8))
        let latest = points.last?.value ?? 0
        let gain: Double? = points.count > 1 ? (latest - points.first!.value) : nil

        let build = {
            self.chartHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
            self.chartHost.addArrangedSubview(spacer(Tokens.Space.s4))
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

            let factor: Double = unit == .lb ? Limits.lbPerKg : 1.0
            let dispLatest = Int((latest * factor).rounded())
            cStack.addArrangedSubview(makeLabel("Estimated 1RM", font: Tokens.Font.t14, color: Tokens.Color.muted))
            cStack.addArrangedSubview(spacer(Tokens.Space.s2))
            cStack.addArrangedSubview(makeLabel("\(Format.number(dispLatest)) \(unit.rawValue)", font: Tokens.Font.t28))

            let gainText: String
            let gainColor: UIColor
            if let g = gain, let firstPt = points.first, let lastPt = points.last {
                let dispGain = Int((g * factor).rounded())
                let spanCount = self.spanBetween(firstPt.at, lastPt.at, period: self.period)
                let word = self.period == .day ? "day" : (self.period == .week ? "week" : "month")
                gainText = "\(dispGain >= 0 ? "+" : "")\(Format.number(dispGain)) \(unit.rawValue) over \(Format.plural(spanCount, word))"
                gainColor = dispGain >= 0 ? Tokens.Color.green : Tokens.Color.red
            } else {
                gainText = "One point so far"
                gainColor = Tokens.Color.muted
            }
            cStack.addArrangedSubview(makeLabel(gainText, font: Tokens.Font.t14Strong, color: gainColor))
            cStack.addArrangedSubview(spacer(Tokens.Space.s4))

            let chartView = LineChartView(values: points.map(\.value))
            chartView.heightAnchor.constraint(equalToConstant: Tokens.Size.chart).isActive = true
            cStack.addArrangedSubview(chartView)

            if let firstAt = points.first?.at, let lastAt = points.last?.at {
                let fmt: (Int64) -> String = { self.period == .month ? Format.monthTwoYear($0) : Format.shortDay($0) }
                let datesRow = UIStackView(arrangedSubviews: [
                    makeLabel(fmt(firstAt), font: Tokens.Font.t12, color: Tokens.Color.muted),
                    UIView(),
                    makeLabel(fmt(lastAt), font: Tokens.Font.t12, color: Tokens.Color.text),
                ])
                datesRow.axis = .horizontal
                cStack.addArrangedSubview(spacer(Tokens.Space.s2))
                cStack.addArrangedSubview(datesRow)
            }
            self.chartHost.addArrangedSubview(card)
        }

        if animated && !Motion.isReduced && !chartHost.arrangedSubviews.isEmpty {
            UIView.transition(with: chartHost, duration: Motion.fast, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                UIView.performWithoutAnimation {
                    build()
                    self.chartHost.layoutIfNeeded()
                }
            }
        } else {
            build()
        }
    }

    private func spanBetween(_ from: Int64, _ to: Int64, period: ActivityPeriod) -> Int {
        let cal = Calendar.current
        let a = Date(timeIntervalSince1970: Double(period == .week ? Metrics.weekStart(from) : from) / 1000)
        let b = Date(timeIntervalSince1970: Double(period == .week ? Metrics.weekStart(to) : to) / 1000)
        if period == .month {
            let ca = cal.dateComponents([.year, .month], from: a)
            let cb = cal.dateComponents([.year, .month], from: b)
            return ((cb.year ?? 0) - (ca.year ?? 0)) * 12 + (cb.month ?? 0) - (ca.month ?? 0)
        }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: b)).day ?? 0
        return period == .week ? days / 7 : days
    }
}

private final class LineChartView: UIView {
    private let values: [Double]
    private let guidesLayer = CAShapeLayer()
    private let lineLayer = CAShapeLayer()

    init(values: [Double]) {
        self.values = values
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        guidesLayer.strokeColor = Tokens.Color.line.cgColor
        guidesLayer.lineWidth = 1
        layer.addSublayer(guidesLayer)

        lineLayer.fillColor = UIColor.clear.cgColor
        lineLayer.strokeColor = Tokens.Color.green.cgColor
        lineLayer.lineWidth = 3
        lineLayer.lineCap = .round
        lineLayer.lineJoin = .round
        layer.addSublayer(lineLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        guard w > 0 && h > 0 else { return }

        let gPath = UIBezierPath()
        for frac in [0.17, 0.5, 0.83] as [CGFloat] {
            gPath.move(to: CGPoint(x: 0, y: h * frac))
            gPath.addLine(to: CGPoint(x: w, y: h * frac))
        }
        guidesLayer.path = gPath.cgPath

        guard !values.isEmpty else { return }
        let lo = (values.min() ?? 0) - 2
        let hi = (values.max() ?? 0) + 2
        let span = max(1.0, hi - lo)
        let padY: CGFloat = 8
        let room = h - 2 * padY

        let path = UIBezierPath()
        for (i, v) in values.enumerated() {
            let x: CGFloat = values.count == 1 ? w / 2 : CGFloat(i) / CGFloat(values.count - 1) * w
            let y: CGFloat = padY + room - CGFloat((v - lo) / span) * room
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        lineLayer.path = path.cgPath
    }
}
