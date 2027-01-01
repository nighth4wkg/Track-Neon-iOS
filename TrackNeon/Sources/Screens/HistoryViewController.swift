import UIKit

final class HistoryViewController: UIViewController {
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let contentStack = UIStackView()
    private let dateFilterHost = UIStackView()
    private let calendarHost = UIStackView()
    private let recapHost = UIStackView()
    private let listHost = UIStackView()
    private let filterBtn = ControlButton(icon: Tokens.symbol("line.3.horizontal.decrease", size: Tokens.IconSize.regular))
    private let searchField = SearchFieldView(accessibilityLabel: "Search workouts or exercises")
    nonisolated(unsafe) private var observerId: UUID?
    private var isDirty = false
    private var armedSessionId: String?
    private var sessionArmUpdaters: [String: (Bool) -> Void] = [:]
    private var swipeHandlers: [SwipeArmHandler] = []
    private var deleting = false
    private var monthAnimator: UIViewPropertyAnimator?
    private var monthToken = 0

    private static let pageSize = 20

    private var query = ""
    private var fromDate = ""
    private var toDate = ""
    private var showDateFilter = false
    private var shownCount = HistoryViewController.pageSize
    private var displayedMonth: Date = {
        let cal = Calendar.current
        let c = cal.dateComponents([.year, .month], from: Date())
        return cal.date(from: DateComponents(year: c.year, month: c.month, day: 1))!
    }()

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

        // Permanent header + searchField (never torn down when filtering or typing!)
        filterBtn.accessibilityLabel = "Filter by date"
        filterBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.showDateFilter.toggle()
            self.filterBtn.accessibilityLabel = self.showDateFilter ? "Hide date range" : "Filter by date"
            self.rebuildDateFilter()
            Motion.animate(Motion.standard) {
                self.dateFilterHost.isHidden = !self.showDateFilter
                self.dateFilterHost.alpha = self.showDateFilter ? 1 : 0
                self.scrollView.layoutIfNeeded()
            }
        }, for: .touchUpInside)
        let head = UIStackView(arrangedSubviews: [makeLabel("History", font: Tokens.Font.t32), UIView(), filterBtn])
        head.axis = .horizontal; head.alignment = .center
        stack.addArrangedSubview(head)
        stack.addArrangedSubview(spacer(Tokens.Space.s4))
        stack.addArrangedSubview(searchField)

        contentStack.axis = .vertical
        contentStack.spacing = 0
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        for host in [dateFilterHost, calendarHost, recapHost, listHost] {
            host.axis = .vertical
            host.spacing = 0
            contentStack.addArrangedSubview(host)
        }
        recapHost.accessibilityIdentifier = "historyRecap"
        listHost.accessibilityIdentifier = "historyList"
        dateFilterHost.isHidden = true
        dateFilterHost.alpha = 0
        stack.addArrangedSubview(contentStack)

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

        searchField.onInput = { [weak self] text in
            self?.query = text
            self?.shownCount = Self.pageSize
            self?.renderAnimated(animateList: false)
        }

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardShown(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)

        observerId = TrackStore.shared.observe([.sessions, .settings]) { [weak self] _ in
            guard let self, !self.deleting else { return }
            if self.view.window == nil { self.isDirty = true; return }
            self.renderAnimated()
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
        let searchTop = searchField.convert(searchField.bounds, to: scrollView).minY - Tokens.Space.s3
        let minY = -scrollView.adjustedContentInset.top
        let maxY = max(minY, scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height)
        let targetY = min(maxY, max(minY, searchTop - scrollView.adjustedContentInset.top))
        Motion.animate(Motion.fast) {
            self.scrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: false)
        }
    }

    private func stopMonthGlide() {
        monthToken += 1
        monthAnimator?.stopAnimation(true)
        monthAnimator = nil
        recapHost.layer.removeAllAnimations()
        listHost.layer.removeAllAnimations()
        recapHost.transform = .identity
        listHost.transform = .identity
        recapHost.alpha = recapHost.isHidden ? 0 : 1
    }

    private func renderAnimated(swapList: Bool = false, animateList: Bool = true) {
        stopMonthGlide()
        let hasQuery = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if showDateFilter { rebuildDateFilter() }
        if !hasQuery {
            rebuildCalendar(animated: !calendarHost.isHidden && !calendarHost.arrangedSubviews.isEmpty)
            rebuildRecap()
        }
        let showCal = !hasQuery
        let showRecap = !hasQuery && !recapHost.arrangedSubviews.isEmpty
        if calendarHost.isHidden != !showCal || recapHost.isHidden != !showRecap {
            Motion.animate(Motion.standard) {
                self.calendarHost.isHidden = !showCal
                self.calendarHost.alpha = showCal ? 1 : 0
                self.recapHost.isHidden = !showRecap
                self.recapHost.alpha = showRecap ? 1 : 0
                self.scrollView.layoutIfNeeded()
            }
        }
        rebuildList(animated: animateList, rise: swapList)
    }

    private func render() {
        stopMonthGlide()
        let hasQuery = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        rebuildDateFilter()
        dateFilterHost.isHidden = !showDateFilter
        dateFilterHost.alpha = showDateFilter ? 1 : 0
        rebuildCalendar(animated: false)
        rebuildRecap()
        calendarHost.isHidden = hasQuery
        calendarHost.alpha = hasQuery ? 0 : 1
        let hideRecap = hasQuery || recapHost.arrangedSubviews.isEmpty
        recapHost.isHidden = hideRecap
        recapHost.alpha = hideRecap ? 0 : 1
        rebuildList(animated: false, rise: false)
    }

    private func rebuildDateFilter() {
        dateFilterHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        dateFilterHost.addArrangedSubview(spacer(Tokens.Space.s3))
        let grid = UIStackView(arrangedSubviews: [
            makeDateFilterButton(label: "From", key: fromDate) { [weak self] picked in
                self?.fromDate = picked; self?.shownCount = Self.pageSize; self?.renderAnimated(swapList: true)
            },
            makeDateFilterButton(label: "To", key: toDate) { [weak self] picked in
                self?.toDate = picked; self?.shownCount = Self.pageSize; self?.renderAnimated(swapList: true)
            },
        ])
        grid.axis = .horizontal; grid.distribution = .fillEqually; grid.spacing = Tokens.Space.s3
        dateFilterHost.addArrangedSubview(grid)
    }

    /// Changes the displayed month in place: month name and days switch at once,
    /// the calendar height and list glide together, and a new recap fades in after the list clears it.
    private func showMonth(_ step: Int) {
        Haptics.tap()
        displayedMonth = Calendar.current.date(byAdding: .month, value: step, to: displayedMonth)!
        let animate = !Motion.isReduced && view.window != nil

        let oldCard = calendarHost.arrangedSubviews.last
        let oldCalHeight: CGFloat? = animate ? oldCard.map { ($0.layer.presentation() ?? $0.layer).bounds.height } : nil
        let recapOpacity = (recapHost.layer.presentation() ?? recapHost.layer).opacity
        let hadRecap = !recapHost.isHidden && recapOpacity > 0.05
        let oldRecapMinY: CGFloat? = (animate && hadRecap)
            ? recapHost.superview?.convert((recapHost.layer.presentation() ?? recapHost.layer).frame, to: scrollView).minY
            : nil
        let oldListMinY: CGFloat? = animate
            ? listHost.superview?.convert((listHost.layer.presentation() ?? listHost.layer).frame, to: scrollView).minY
            : nil

        stopMonthGlide()
        let token = monthToken

        rebuildCalendar(animated: false)
        rebuildRecap()
        let showRecap = !recapHost.arrangedSubviews.isEmpty
        recapHost.isHidden = !showRecap // leaves at once when the new month has no recap
        recapHost.alpha = showRecap ? 1 : 0
        scrollView.layoutIfNeeded()

        guard animate else { return }
        let newCard = calendarHost.arrangedSubviews.last
        let calDelta = (oldCalHeight != nil && newCard != nil) ? newCard!.bounds.height - oldCalHeight! : 0
        let recapDy = (hadRecap && showRecap && oldRecapMinY != nil)
            ? oldRecapMinY! - recapHost.convert(recapHost.bounds, to: scrollView).minY
            : 0
        let listDy = oldListMinY.map { $0 - listHost.convert(listHost.bounds, to: scrollView).minY } ?? 0
        let recapAppeared = !hadRecap && showRecap
        let maxDist = max(abs(calDelta), abs(recapDy), abs(listDy))
        guard maxDist >= 1 || recapAppeared else { return }

        let endCardBounds = newCard?.bounds ?? .zero
        let endCardCenter = newCard?.center ?? .zero
        let glideCal = newCard != nil && oldCalHeight != nil && abs(calDelta) >= 1
        if glideCal, let card = newCard, let oldH = oldCalHeight {
            card.bounds.size.height = oldH
            card.center.y -= (endCardBounds.height - oldH) / 2
        }
        if abs(recapDy) >= 1 { recapHost.transform = CGAffineTransform(translationX: 0, y: recapDy) }
        if abs(listDy) >= 1 { listHost.transform = CGAffineTransform(translationX: 0, y: listDy) }
        if recapAppeared { recapHost.alpha = 0 }

        let dur = Motion.paced(maxDist)
        monthAnimator = Motion.animate(dur, lateFrom: recapAppeared ? 0.45 : 0) {
            if glideCal, let card = newCard {
                card.bounds = endCardBounds
                card.center = endCardCenter
            }
            self.recapHost.transform = .identity
            self.listHost.transform = .identity
        } late: {
            if recapAppeared { self.recapHost.alpha = 1 }
        } completion: { [weak self] in
            guard let self, self.monthToken == token else { return }
            self.monthAnimator = nil
            self.recapHost.alpha = showRecap ? 1 : 0
        }
    }

    private func rebuildCalendar(animated: Bool) {
        let data = TrackStore.shared.state
        let todayKey = Metrics.localDateKey(nowMs())
        let build = {
            self.calendarHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
            self.calendarHost.addArrangedSubview(spacer(Tokens.Space.s3))
            self.calendarHost.addArrangedSubview(self.makeCalendarCard(sessions: data.sessions, todayKey: todayKey))
        }
        Motion.crossFade(calendarHost, animated: animated, build: build)
    }

    private func rebuildRecap() {
        let data = TrackStore.shared.state
        recapHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let comps = Calendar.current.dateComponents([.year, .month], from: displayedMonth)
        guard let y = comps.year, let m = comps.month, let recap = MonthRecap.compute(data.sessions, year: y, month: m) else { return }
        recapHost.addArrangedSubview(spacer(Tokens.Space.s3))
        let recapCard = CardGroupView()
        let sub = "\(Format.plural(recap.workouts, "workout"))\(Format.dot)\(Format.plural(recap.bests.count, "new best"))"
        let row = ListRowButton(title: "\(Format.fullMonth(displayedMonth)) recap", subtitle: sub, trailingIcon: Tokens.rowArrow)
        row.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(RecapViewController(year: y, month: m), animated: true)
        }, for: .touchUpInside)
        recapCard.addRow(row)
        recapHost.addArrangedSubview(recapCard)
    }

    private func rebuildList(animated: Bool, rise: Bool) {
        let data = TrackStore.shared.state
        let unit = data.settings.unit
        let filtered = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !fromDate.isEmpty || !toDate.isEmpty
        let results = Metrics.filterHistorySessions(data.sessions, query: query, from: fromDate, to: toDate)

        armedSessionId = nil
        let build = {
            self.listHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
            self.sessionArmUpdaters = [:]
            self.swipeHandlers = []
            self.listHost.addArrangedSubview(spacer(Tokens.Space.s6))
            let listHead = UIStackView(arrangedSubviews: [
                makeLabel(filtered ? Format.plural(results.count, "result") : "Recent", font: Tokens.Font.t20),
                UIView(),
            ])
            listHead.axis = .horizontal; listHead.alignment = .center
            if filtered {
                let clearBtn = PillButton(style: .secondary, title: "Clear")
                clearBtn.addAction(UIAction { [weak self] _ in
                    self?.query = ""
                    self?.searchField.text = ""
                    self?.fromDate = ""
                    self?.toDate = ""
                    self?.shownCount = Self.pageSize
                    self?.renderAnimated(swapList: true)
                }, for: .touchUpInside)
                listHead.addArrangedSubview(clearBtn)
            }
            self.listHost.addArrangedSubview(listHead)
            self.listHost.addArrangedSubview(spacer(Tokens.Space.s3))

            if results.isEmpty {
                let emptyText = data.sessions.isEmpty ? "No workouts yet" : "No matching workouts."
                self.listHost.addArrangedSubview(makeLabel(emptyText, font: Tokens.Font.t14, color: Tokens.Color.muted))
            } else {
                let list = UIStackView(); list.axis = .vertical; list.spacing = Tokens.Space.s3
                for session in results.prefix(self.shownCount) {
                    let card = self.makeSessionCard(session, unit: unit)
                    card.accessibilityIdentifier = "session.\(session.id)"
                    list.addArrangedSubview(card)
                }
                self.listHost.addArrangedSubview(list)
                if results.count > self.shownCount {
                    let moreGap = spacer(Tokens.Space.s3)
                    let more = PillButton(style: .secondary, title: "Show more", wide: true)
                    more.accessibilityIdentifier = "historyMore"
                    more.addAction(UIAction { [weak self, weak list, weak moreGap, weak more] _ in
                        guard let self, let list else { return }
                        let prev = self.shownCount
                        let latest = Metrics.filterHistorySessions(TrackStore.shared.state.sessions, query: self.query, from: self.fromDate, to: self.toDate)
                        let curUnit = TrackStore.shared.state.settings.unit
                        self.shownCount += Self.pageSize
                        let nextSlice = latest.dropFirst(prev).prefix(Self.pageSize)
                        Motion.glideList(in: self.scrollView, views: { self.listHost.arrangedSubviews }) {
                            for session in nextSlice {
                                let card = self.makeSessionCard(session, unit: curUnit)
                                card.accessibilityIdentifier = "session.\(session.id)"
                                list.addArrangedSubview(card)
                            }
                            if latest.count <= self.shownCount {
                                moreGap?.removeFromSuperview()
                                more?.removeFromSuperview()
                            }
                        }
                    }, for: .touchUpInside)
                    self.listHost.addArrangedSubview(moreGap)
                    self.listHost.addArrangedSubview(more)
                }
            }
        }

        if rise && !Motion.isReduced {
            UIView.performWithoutAnimation {
                build()
                self.listHost.layoutIfNeeded()
            }
            listHost.alpha = 0
            listHost.transform = CGAffineTransform(translationX: 0, y: Tokens.Space.s2)
            Motion.animate(Motion.standard) { self.listHost.transform = .identity }
            Motion.fade(Motion.standard) { self.listHost.alpha = 1 }
        } else {
            Motion.crossFade(listHost, animated: animated && !listHost.arrangedSubviews.isEmpty, build: build)
        }
    }

    private func makeDateFilterButton(label: String, key: String, onPick: @escaping (String) -> Void) -> UIView {
        let col = UIStackView()
        col.axis = .vertical; col.spacing = Tokens.Space.s2
        col.addArrangedSubview(makeLabel(label, font: Tokens.Font.t14, color: Tokens.Color.muted))

        let well = SunkWellView(radius: Tokens.Radius.inner)
        well.heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
        let display: String
        if !key.isEmpty, let d = dateFromKey(key) {
            display = Format.shortDayYear(d)
        } else {
            display = "Any day"
        }
        let lbl = makeLabel(display, font: Tokens.Font.t16, color: key.isEmpty ? Tokens.Color.muted : Tokens.Color.text, lines: 1)
        lbl.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(lbl)
        NSLayoutConstraint.activate([
            lbl.leadingAnchor.constraint(equalTo: well.leadingAnchor, constant: Tokens.Size.padField),
            lbl.trailingAnchor.constraint(equalTo: well.trailingAnchor, constant: -Tokens.Size.padField),
            lbl.centerYAnchor.constraint(equalTo: well.centerYAnchor),
        ])
        let tap = UIControl()
        tap.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(tap)
        NSLayoutConstraint.activate([
            tap.topAnchor.constraint(equalTo: well.topAnchor), tap.bottomAnchor.constraint(equalTo: well.bottomAnchor),
            tap.leadingAnchor.constraint(equalTo: well.leadingAnchor), tap.trailingAnchor.constraint(equalTo: well.trailingAnchor),
        ])
        tap.addAction(UIAction { [weak self] _ in
            self?.presentDatePicker(title: label, currentKey: key, onPick: onPick)
        }, for: .touchUpInside)
        col.addArrangedSubview(well)
        return col
    }

    private func presentDatePicker(title: String, currentKey: String, onPick: @escaping (String) -> Void) {
        let sheet = TrackSheetController(title: title)
        let picker = UIDatePicker()
        picker.datePickerMode = .date
        picker.preferredDatePickerStyle = .inline
        picker.tintColor = Tokens.Color.green
        picker.maximumDate = Date()
        if let d = dateFromKey(currentKey) { picker.date = d }

        let doneBtn = PillButton(style: .primary, title: "Done")
        doneBtn.addAction(UIAction { [weak sheet] _ in
            let ms = Int64(picker.date.timeIntervalSince1970 * 1000)
            sheet?.dismiss(animated: true) { onPick(Metrics.localDateKey(ms)) }
        }, for: .touchUpInside)

        sheet.bodyStack.addArrangedSubview(picker)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(doneBtn)
        if !currentKey.isEmpty {
            let clearBtn = PillButton(style: .secondary, title: "Any day", wide: true)
            clearBtn.addAction(UIAction { [weak sheet] _ in
                sheet?.dismiss(animated: true) { onPick("") }
            }, for: .touchUpInside)
            sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
            sheet.bodyStack.addArrangedSubview(clearBtn)
        }
        present(sheet, animated: true)
    }

    private func dateFromKey(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private func makeCalendarCard(sessions: [Session], todayKey: String) -> UIView {
        let card = CalendarCardView(kind: .card, radius: Tokens.Radius.card)
        let cStack = UIStackView(); cStack.axis = .vertical; cStack.spacing = Tokens.Space.s2
        card.addPadded(cStack)

        let cal = Calendar.current
        let nowMonthComps = cal.dateComponents([.year, .month], from: Date())
        let currentMonthStart = cal.date(from: DateComponents(year: nowMonthComps.year, month: nowMonthComps.month, day: 1))!

        let prevBtn = ControlButton(icon: Tokens.symbol("chevron.left", size: Tokens.IconSize.medium), flat: true)
        prevBtn.accessibilityLabel = "Previous month"
        prevBtn.addAction(UIAction { [weak self] _ in
            self?.showMonth(-1)
        }, for: .touchUpInside)

        let nextBtn = ControlButton(icon: Tokens.symbol("chevron.right", size: Tokens.IconSize.medium), flat: true)
        nextBtn.accessibilityLabel = "Next month"
        nextBtn.isEnabled = displayedMonth < currentMonthStart
        nextBtn.addAction(UIAction { [weak self] _ in
            self?.showMonth(1)
        }, for: .touchUpInside)

        let shareBtn = ControlButton(icon: Tokens.symbol("square.and.arrow.up", size: Tokens.IconSize.small), flat: true)
        shareBtn.accessibilityLabel = "Share calendar"
        shareBtn.addAction(UIAction { [weak self, weak card] _ in
            guard let self else { return }
            Haptics.tap()
            let state = TrackStore.shared.state
            let data = CalendarShareData.build(sessions: state.sessions, month: self.displayedMonth, unit: state.settings.unit)
            let barTop = self.view.bounds.maxY - Tokens.Size.navBottom - Tokens.Size.nav
            let inSight = card.map { $0.convert($0.bounds, to: self.view).maxY <= barTop } == true
            self.present(CalendarShareSheetController(data: data, from: inSight ? card : nil), animated: true)
        }, for: .touchUpInside)

        let header = UIStackView(arrangedSubviews: [makeLabel(Format.monthYear(displayedMonth), font: Tokens.Font.t16), UIView(), shareBtn, prevBtn, nextBtn])
        header.axis = .horizontal; header.alignment = .center; header.spacing = Tokens.Space.s1
        cStack.addArrangedSubview(header)

        // Weekday labels M T W T F S S
        let wdRow = UIStackView()
        wdRow.axis = .horizontal; wdRow.distribution = .fillEqually
        for letter in ["M", "T", "W", "T", "F", "S", "S"] {
            let l = makeLabel(letter, font: Tokens.Font.t12, color: Tokens.Color.muted)
            l.textAlignment = .center
            wdRow.addArrangedSubview(l)
            card.weekdayLabels.append(l)
        }
        cStack.addArrangedSubview(wdRow)

        let trained = Set(sessions.compactMap { $0.finishedAt.map(Metrics.localDateKey) })
        let weekday = cal.component(.weekday, from: displayedMonth) // 1=Sun, 2=Mon
        let leading = (weekday + 5) % 7
        let daysInMonth = cal.range(of: .day, in: .month, for: displayedMonth)?.count ?? 30
        let totalCells = Int(ceil(Double(leading + daysInMonth) / 7.0)) * 7
        let gridStart = cal.date(byAdding: .day, value: -leading, to: displayedMonth)!
        let targetMonth = cal.component(.month, from: displayedMonth)

        for weekIdx in 0..<(totalCells / 7) {
            let row = UIStackView(); row.axis = .horizontal; row.distribution = .fillEqually
            for col in 0..<7 {
                let d = cal.date(byAdding: .day, value: weekIdx * 7 + col, to: gridStart)!
                let key = Metrics.localDateKey(Int64(d.timeIntervalSince1970 * 1000))
                let inMonth = cal.component(.month, from: d) == targetMonth
                let isToday = key == todayKey
                let isFuture = key > todayKey
                let isPicked = fromDate == key && toDate == key
                let hasWorkout = trained.contains(key)

                let cell = UIControl()
                cell.heightAnchor.constraint(equalToConstant: Tokens.Size.tile).isActive = true
                let pill = UIView()
                pill.isUserInteractionEnabled = false
                pill.layer.cornerRadius = Tokens.Radius.inner
                pill.layer.cornerCurve = .continuous
                pill.backgroundColor = isPicked ? Tokens.Color.greenPick : (isToday ? Tokens.Color.wash : .clear)
                pill.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(pill)
                NSLayoutConstraint.activate([
                    pill.widthAnchor.constraint(equalToConstant: Tokens.Size.tile),
                    pill.heightAnchor.constraint(equalToConstant: Tokens.Size.tile),
                    pill.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                    pill.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                ])

                let num = makeLabel("\(cal.component(.day, from: d))", font: isToday ? Tokens.Font.t14Bold : Tokens.Font.t14Num, color: (!inMonth || isFuture) ? Tokens.Color.faint : (isToday ? Tokens.Color.green : Tokens.Color.text))
                num.translatesAutoresizingMaskIntoConstraints = false
                pill.addSubview(num)
                if inMonth { card.dayLabels.append(num) }
                NSLayoutConstraint.activate([
                    num.centerXAnchor.constraint(equalTo: pill.centerXAnchor),
                    num.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
                ])
                if hasWorkout {
                    let dot = UIView()
                    dot.backgroundColor = Tokens.Color.green
                    dot.layer.cornerRadius = Tokens.Size.dot / 2
                    dot.translatesAutoresizingMaskIntoConstraints = false
                    pill.addSubview(dot)
                    if inMonth { card.dots[card.dayLabels.count] = dot }
                    NSLayoutConstraint.activate([
                        dot.widthAnchor.constraint(equalToConstant: Tokens.Size.dot),
                        dot.heightAnchor.constraint(equalToConstant: Tokens.Size.dot),
                        dot.centerXAnchor.constraint(equalTo: pill.centerXAnchor),
                        dot.topAnchor.constraint(equalTo: num.bottomAnchor, constant: Tokens.Size.gapDot),
                    ])
                }

                if !isFuture {
                    cell.addAction(UIAction { [weak self] _ in
                        guard let self else { return }
                        Haptics.tap()
                        let same = self.fromDate == key && self.toDate == key
                        self.fromDate = same ? "" : key
                        self.toDate = same ? "" : key
                        self.shownCount = Self.pageSize
                        self.renderAnimated(swapList: true)
                    }, for: .touchUpInside)
                }
                row.addArrangedSubview(cell)
            }
            cStack.addArrangedSubview(row)
        }
        return card
    }

    private func makeSessionCard(_ session: Session, unit: WeightUnit) -> UIView {
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let fin = session.finishedAt ?? session.startedAt
        let dayNum = Calendar.current.component(.day, from: Date(timeIntervalSince1970: Double(fin) / 1000))

        let tile = GradientSurfaceView(kind: .control, radius: Tokens.Radius.inner)
        tile.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: Tokens.Size.tile),
            tile.heightAnchor.constraint(equalToConstant: Tokens.Size.tile),
        ])
        let tileStack = UIStackView(arrangedSubviews: [
            makeLabel(Format.shortMonth(fin), font: Tokens.Font.t12, color: Tokens.Color.muted),
            makeLabel("\(dayNum)", font: Tokens.Font.t16Num),
        ])
        tileStack.axis = .vertical; tileStack.alignment = .center; tileStack.spacing = -Tokens.Space.tight
        tileStack.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(tileStack)
        NSLayoutConstraint.activate([
            tileStack.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            tileStack.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
        ])

        let detail = "\(Format.hoursMinutes(Metrics.sessionMinutes(session)))\(Format.dot)\(Format.plural(Sets.loggedCount(session.exercises), "set"))\(Format.dot)\(Format.total(Metrics.volume(session), unit: unit)) \(unit.rawValue)"
        let titles = UIStackView(arrangedSubviews: [
            makeLabel(session.name, font: Tokens.Font.t16),
            makeLabel(detail, font: Tokens.Font.t14, color: Tokens.Color.muted, lines: 1),
        ])
        titles.axis = .vertical; titles.spacing = Tokens.Space.tight
        let chev = makeChevron()

        // Swipe left (or hold) turns the chevron into a delete button, identical to split cards on Home.
        let armed = armedSessionId == session.id
        let trash = ControlButton(icon: Tokens.symbol("trash", size: Tokens.IconSize.medium), flat: true, color: Tokens.Color.red)
        trash.accessibilityLabel = "Delete \(session.name)"
        trash.addAction(UIAction { [weak self, weak card] _ in self?.confirmDelete(session, card: card) }, for: .touchUpInside)
        chev.alpha = armed ? 0 : 1
        trash.isHidden = !armed

        let btn = UIControl()
        btn.translatesAutoresizingMaskIntoConstraints = false
        let row = UIStackView(arrangedSubviews: [tile, titles, chev])
        row.axis = .horizontal; row.alignment = .center; row.spacing = Tokens.Space.s3
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        btn.addSubview(row)
        trash.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(btn)
        card.addSubview(trash)
        NSLayoutConstraint.activate([
            btn.topAnchor.constraint(equalTo: card.topAnchor), btn.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            btn.leadingAnchor.constraint(equalTo: card.leadingAnchor), btn.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            row.topAnchor.constraint(equalTo: btn.topAnchor, constant: Tokens.Space.s3),
            row.bottomAnchor.constraint(equalTo: btn.bottomAnchor, constant: -Tokens.Space.s3),
            row.leadingAnchor.constraint(equalTo: btn.leadingAnchor, constant: Tokens.Space.s4),
            row.trailingAnchor.constraint(equalTo: btn.trailingAnchor, constant: -Tokens.Space.s4),
            trash.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            trash.centerXAnchor.constraint(equalTo: chev.centerXAnchor),
        ])
        btn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            if self.armedSessionId != nil { self.setArmedSession(nil); return }
            self.navigationController?.pushViewController(SessionViewController(sessionId: session.id), animated: true)
        }, for: .touchUpInside)

        sessionArmUpdaters[session.id] = { [weak btn, weak chev, weak trash] on in
            if on {
                btn?.cancelTracking(with: nil)
                btn?.isHighlighted = false
            }
            Motion.swap(chev, for: trash, on: on)
        }
        swipeHandlers.append(SwipeArmHandler(view: card, armed: { [weak self] in self?.armedSessionId == session.id }, setArmed: { [weak self] on in
            self?.setArmedSession(on ? session.id : nil)
        }))
        return card
    }

    private func setArmedSession(_ id: String?) {
        let prev = armedSessionId
        guard prev != id else { return }
        armedSessionId = id
        if let prev { sessionArmUpdaters[prev]?(false) }
        if let id { sessionArmUpdaters[id]?(true) }
    }

    /// Fades the card out, then the cards below glide up into its place.
    private func confirmDelete(_ session: Session, card: UIView?) {
        presentAsk(from: self, title: "Delete this workout?", message: "Its XP goes too.", action: "Delete workout", danger: true, immediateConfirm: true) { [weak self] yes in
            guard let self else { return }
            guard yes else { self.setArmedSession(nil); return }
            let remove = {
                Motion.glideList(in: self.scrollView, views: { self.listHost.arrangedSubviews }) {
                    self.deleting = true
                    SessionViewController.deleteWithUndo(session.id)
                    self.deleting = false
                    self.render()
                }
            }
            guard let card, !Motion.isReduced else { remove(); return }
            Motion.fade(Motion.fast) {
                card.alpha = 0
                card.transform = CGAffineTransform(scaleX: Tokens.Size.exitScale, y: Tokens.Size.exitScale)
            } completion: { remove() }
        }
    }
}
