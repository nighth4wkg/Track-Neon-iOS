import UIKit

final class SessionViewController: UIViewController, UIScrollViewDelegate, UITextViewDelegate {
    private let sessionId: String
    private let titleBar: TitleBarView
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let repeatBtn = PillButton(style: .primary, title: "Repeat workout", icon: Tokens.symbol("play.fill", size: Tokens.IconSize.small))
    private let fadeOverlay = BottomFadeView()
    private var pinBehavior: PinHeaderBehavior!
    nonisolated(unsafe) private var observerId: UUID?
    private struct ExSlot {
        let detailWrap: UIView
        let chev: UIView
        func detailHeight(width: CGFloat) -> CGFloat {
            ceil(detailWrap.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height)
        }
    }

    private var openedExId: String?
    private var exSlots: [String: ExSlot] = [:]
    private var cardAnimator: UIViewPropertyAnimator?
    private weak var noteCardView: UIView?
    private weak var noteDoneBtn: UIButton?
    private weak var noteView: UITextView?
    /// Drawing the page again would close the note being typed.
    private var isKeepingNote = false

    init(sessionId: String, backLabel: String = "Back to History") {
        self.sessionId = sessionId
        self.titleBar = TitleBarView(title: "Workout", backLabel: backLabel)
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
        scrollView.keyboardDismissMode = .interactive
        scrollView.delegate = self
        view.addSubview(scrollView)

        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        titleBar.backButton.addAction(UIAction { [weak self] _ in
            self?.navigationController?.popViewController(animated: true)
        }, for: .touchUpInside)
        let moreBtn = ControlButton(icon: Tokens.symbol("ellipsis", size: Tokens.IconSize.regular))
        moreBtn.accessibilityLabel = "Workout options"
        moreBtn.addAction(UIAction { [weak self] _ in self?.openOptions() }, for: .touchUpInside)
        titleBar.addTrailing(moreBtn)
        view.addSubview(titleBar)
        pinBehavior = PinHeaderBehavior(header: titleBar)

        fadeOverlay.translatesAutoresizingMaskIntoConstraints = false
        fadeOverlay.isUserInteractionEnabled = false
        view.addSubview(fadeOverlay)

        repeatBtn.addAction(UIAction { [weak self] _ in self?.repeatWorkout() }, for: .touchUpInside)
        view.addSubview(repeatBtn)

        NSLayoutConstraint.activate([
            titleBar.topAnchor.constraint(equalTo: view.topAnchor),
            titleBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            titleBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -(Tokens.Size.primary + 3 * Tokens.Space.s4 + Tokens.Size.scrollTail)),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),

            fadeOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            fadeOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            fadeOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            fadeOverlay.heightAnchor.constraint(equalToConstant: Tokens.Size.primary + 2 * Tokens.Space.s4 + Tokens.Size.navFadeTail),

            repeatBtn.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Tokens.Space.s4),
            repeatBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Tokens.Space.s4),
            repeatBtn.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Tokens.Size.dockBottom),
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardShown(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keepTyping), name: .trackKeepTyping, object: nil)
        observerId = TrackStore.shared.observe([.sessions, .settings]) { [weak self] _ in
            guard let self, !self.isKeepingNote else { return }
            self.render()
        }
        render()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        pinBehavior.syncTopInset(for: scrollView)
    }

    @objc private func keyboardChanged(_ note: Notification) {
        applyKeyboardInset(from: note, to: scrollView)
    }

    @objc private func keyboardShown(_ note: Notification) {
        guard let card = noteCardView else { return }
        let rect = card.convert(card.bounds, to: scrollView).insetBy(dx: 0, dy: -Tokens.Space.s3)
        Motion.animate(Motion.fast) {
            self.scrollView.scrollRectToVisible(rect, animated: false)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        ToastManager.shared.setBottomBarHeight(Tokens.Size.primary)
    }

    deinit {
        if let id = observerId { TrackStore.detachObserver(id) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidScroll(scrollView) }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { pinBehavior.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate) }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidEndDecelerating(scrollView) }

    private func toggleExercise(_ exId: String) {
        cardAnimator?.stopAnimation(true)
        cardAnimator = nil
        let prev = openedExId
        let next = (prev == exId) ? nil : exId
        openedExId = next

        let w = max(200, scrollView.bounds.width - 2 * Tokens.Space.s4)
        let prevSlot = prev.flatMap { exSlots[$0] }
        let nextSlot = next.flatMap { exSlots[$0] }
        let maxDist = max(prevSlot?.detailHeight(width: w) ?? 0, nextSlot?.detailHeight(width: w) ?? 0)

        let apply = {
            if let prevSlot {
                prevSlot.detailWrap.isHidden = true
                prevSlot.detailWrap.alpha = 0
                prevSlot.chev.transform = .identity
            }
            if let nextSlot {
                nextSlot.detailWrap.isHidden = false
                nextSlot.detailWrap.alpha = 1
                nextSlot.chev.transform = CGAffineTransform(rotationAngle: .pi)
            }
            self.scrollView.layoutIfNeeded()
        }
        if Motion.isReduced || maxDist < 1 {
            apply()
        } else {
            UIView.performWithoutAnimation {
                nextSlot?.detailWrap.layoutIfNeeded()
            }
            cardAnimator = Motion.animate(Motion.paced(maxDist), animations: apply) { [weak self] in
                self?.cardAnimator = nil
            }
        }
    }

    private func render() {
        cardAnimator?.stopAnimation(true)
        cardAnimator = nil
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let data = TrackStore.shared.state
        guard let session = data.sessions.first(where: { $0.id == sessionId }), let fin = session.finishedAt else {
            titleBar.setTitle("Workout", subtitle: "This workout was deleted.")
            repeatBtn.isHidden = true; fadeOverlay.isHidden = true
            return
        }
        let unit = data.settings.unit
        titleBar.setTitle(session.name, subtitle: Format.longDay(fin))

        // 2x2 Totals
        let sets = Sets.completedSets(session)
        let avgRir = sets.isEmpty ? "0" : String(format: "%.1f", Double(sets.reduce(0) { $0 + ($1.rir ?? 0) }) / Double(sets.count))
        let r1 = UIStackView(arrangedSubviews: [
            makeStatTile(title: "Duration", value: Format.hoursMinutes(Metrics.sessionMinutes(session)), unit: nil),
            makeStatTile(title: "Volume", value: Format.total(Metrics.volume(session), unit: unit, compact: true), unit: unit.rawValue),
        ])
        r1.axis = .horizontal; r1.distribution = .fillEqually; r1.spacing = Tokens.Space.s3
        let r2 = UIStackView(arrangedSubviews: [
            makeStatTile(title: "Sets", value: "\(Sets.loggedCount(session.exercises))", unit: nil),
            makeStatTile(title: "Avg RIR", value: avgRir, unit: nil),
        ])
        r2.axis = .horizontal; r2.distribution = .fillEqually; r2.spacing = Tokens.Space.s3
        stack.addArrangedSubview(r1)
        stack.addArrangedSubview(spacer(Tokens.Space.s3))
        stack.addArrangedSubview(r2)

        // Exercises
        stack.addArrangedSubview(spacer(Tokens.Space.s6))
        stack.addArrangedSubview(makeLabel("Exercises", font: Tokens.Font.t20))
        stack.addArrangedSubview(spacer(Tokens.Space.s3))

        exSlots = [:]
        let exList = UIStackView(); exList.axis = .vertical; exList.spacing = Tokens.Space.s3
        for ex in session.exercises {
            let isOpen = openedExId == ex.id
            let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            card.clipsToBounds = true
            let cStack = UIStackView(); cStack.axis = .vertical; cStack.spacing = 0
            cStack.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(cStack)
            NSLayoutConstraint.activate([
                cStack.topAnchor.constraint(equalTo: card.topAnchor), cStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
                cStack.leadingAnchor.constraint(equalTo: card.leadingAnchor), cStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            ])

            var sub = Format.plural(Sets.setCount(ex.sets), "set")
            if let best = Sets.bestSet(ex.sets, of: ex.name) { sub += "\(Format.dot)\(Format.setText(kg: best.kg, reps: best.reps, unit: unit))" }
            let chev = UIImageView(image: Tokens.symbol("chevron.down", size: Tokens.IconSize.medium))
            chev.tintColor = Tokens.Color.muted
            chev.transform = isOpen ? CGAffineTransform(rotationAngle: .pi) : .identity
            let header = ListRowButton(title: ex.name, subtitle: sub, trailingView: chev)
            header.suppressHighlight = true
            card.accessibilityIdentifier = "sessEx.\(ex.id)"
            cStack.addArrangedSubview(header)

            let detailWrap = UIStackView(); detailWrap.axis = .vertical; detailWrap.spacing = 0
            detailWrap.addArrangedSubview(HairlineView())
            let more = UIStackView(); more.axis = .vertical; more.spacing = Tokens.Space.s2
            more.isLayoutMarginsRelativeArrangement = true
            more.layoutMargins = UIEdgeInsets(top: Tokens.Space.s4, left: Tokens.Space.s4, bottom: Tokens.Space.s4, right: Tokens.Space.s4)
            let labels = Sets.setLabels(ex.sets)
            for (i, s) in ex.sets.enumerated() {
                let num = makeLabel(i < labels.count ? labels[i] : "\(i + 1)", font: Tokens.Font.t14Num, color: Tokens.Color.muted)
                num.textAlignment = .center
                num.widthAnchor.constraint(equalToConstant: Tokens.Space.s6).isActive = true
                let main = makeLabel(Format.setText(kg: s.kg, reps: s.reps, unit: unit), font: Tokens.Font.t14Num)
                let rir = makeLabel("RIR \(s.rir ?? 0)", font: Tokens.Font.t14Num, color: Tokens.Color.muted)
                rir.setContentHuggingPriority(.required, for: .horizontal)
                let line = UIStackView(arrangedSubviews: [num, main, rir])
                line.axis = .horizontal; line.alignment = .center; line.spacing = Tokens.Space.s3
                more.addArrangedSubview(line)
            }
            detailWrap.addArrangedSubview(more)
            detailWrap.isHidden = !isOpen
            detailWrap.alpha = isOpen ? 1 : 0
            cStack.addArrangedSubview(detailWrap)

            exSlots[ex.id] = ExSlot(detailWrap: detailWrap, chev: chev)

            header.addAction(UIAction { [weak self] _ in
                self?.toggleExercise(ex.id)
            }, for: .touchUpInside)

            exList.addArrangedSubview(card)
        }
        exList.accessibilityIdentifier = "sessExList"
        stack.addArrangedSubview(exList)

        // Note card
        stack.addArrangedSubview(spacer(Tokens.Space.s6))
        let noteCard = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        self.noteCardView = noteCard
        let doneBtn = UIButton(type: .system)
        doneBtn.setTitle("Done", for: .normal)
        doneBtn.setTitleColor(Tokens.Color.green, for: .normal)
        doneBtn.titleLabel?.font = Tokens.Font.t14Strong
        doneBtn.isHidden = true
        doneBtn.addAction(UIAction { [weak self] _ in self?.view.endEditing(true) }, for: .touchUpInside)
        self.noteDoneBtn = doneBtn

        let noteHead = UIStackView(arrangedSubviews: [makeLabel("Note", font: Tokens.Font.t14, color: Tokens.Color.muted), UIView(), doneBtn])
        noteHead.axis = .horizontal; noteHead.alignment = .center

        let tv = UITextView()
        tv.backgroundColor = .clear
        tv.font = Tokens.Font.t14
        tv.textColor = (session.notes ?? "").isEmpty ? Tokens.Color.placeholder : Tokens.Color.text
        tv.tintColor = Tokens.Color.green
        tv.text = (session.notes ?? "").isEmpty ? "How did it go?" : session.notes
        tv.isScrollEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.keyboardAppearance = .dark
        tv.autocorrectionType = .no
        tv.delegate = self
        tv.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.control).isActive = true
        self.noteView = tv

        let nStack = UIStackView(arrangedSubviews: [noteHead, tv])
        nStack.axis = .vertical; nStack.spacing = Tokens.Space.s2
        noteCard.addPadded(nStack)
        stack.addArrangedSubview(noteCard)
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        if textView.textColor == Tokens.Color.placeholder {
            textView.text = ""
            textView.textColor = Tokens.Color.text
        }
        Motion.animate(Motion.fast) {
            self.noteDoneBtn?.isHidden = false
            self.scrollView.layoutIfNeeded()
        }
        repeatBtn.isHidden = true
        fadeOverlay.isHidden = true
        NotificationCenter.default.post(name: .trackTypingChanged, object: nil, userInfo: ["typing": true])
    }

    func textViewDidChange(_ textView: UITextView) {
        if textView.markedTextRange != nil { return }
        if textView.text.count > Limits.notes {
            textView.text = String(textView.text.prefix(Limits.notes))
        }
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        Motion.animate(Motion.fast) {
            self.noteDoneBtn?.isHidden = true
            self.scrollView.layoutIfNeeded()
        }
        repeatBtn.isHidden = false
        fadeOverlay.isHidden = false
        NotificationCenter.default.post(name: .trackTypingChanged, object: nil, userInfo: ["typing": false])
        let saved = saveNote(textView.text)
        if textView.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            textView.text = "How did it go?"
            textView.textColor = Tokens.Color.placeholder
        }
        if saved { ToastManager.shared.toast("Session note saved.") }
    }

    @objc private func keepTyping() {
        guard let noteView, noteView.isFirstResponder else { return }
        isKeepingNote = true
        saveNote(noteView.text)
        isKeepingNote = false
    }

    /// True when the note is another one than before.
    @discardableResult
    private func saveNote(_ text: String) -> Bool {
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Limits.notes))
        let nextNote: String? = trimmed.isEmpty ? nil : trimmed
        let prevNote = TrackStore.shared.state.sessions.first(where: { $0.id == sessionId })?.notes
        if nextNote != prevNote {
            TrackStore.shared.commit { s in
                var n = s
                n.sessions = s.sessions.map { item in
                    guard item.id == self.sessionId else { return item }
                    var c = item; c.notes = nextNote; return c
                }
                return n
            }
        }
        return nextNote != prevNote
    }

    private func openOptions() {
        guard let session = TrackStore.shared.state.sessions.first(where: { $0.id == sessionId }) else { return }
        let sheet = TrackSheetController(title: session.name)
        let card = CardGroupView(inSheet: true)
        let edit = ListRowButton(title: "Edit workout", trailingIcon: Tokens.symbol("pencil", size: Tokens.IconSize.small))
        edit.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismissQuickly {
                guard let self, let live = TrackStore.shared.state.sessions.first(where: { $0.id == self.sessionId }) else { return }
                self.navigationController?.pushViewController(EditSessionSheetController(session: live), animated: true)
            }
        }, for: .touchUpInside)
        card.addRow(edit)
        let share = ListRowButton(title: "Share workout", trailingIcon: Tokens.symbol("square.and.arrow.up", size: Tokens.IconSize.small))
        share.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.turnInto {
                guard let self else { return }
                self.topMostPresenter.present(WorkoutShareSheetController(sessionId: self.sessionId), animated: true)
            }
        }, for: .touchUpInside)
        card.addRow(share)
        let del = ListRowButton(title: "Delete workout", danger: true, trailingIcon: Tokens.symbol("trash", size: Tokens.IconSize.small))
        del.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.turnInto { self?.confirmDelete() }
        }, for: .touchUpInside)
        card.addRow(del)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    private func confirmDelete() {
        presentAsk(from: self, title: "Delete this workout?", message: "Its XP goes too.", action: "Delete workout", danger: true) { [weak self] yes in
            guard let self, yes else { return }
            Self.deleteWithUndo(self.sessionId)
            self.navigationController?.popViewController(animated: true)
        }
    }

    /// Shared with History's swipe-to-delete: removes the workout and offers Undo.
    static func deleteWithUndo(_ id: String) {
        let result = Metrics.removeHistorySession(TrackStore.shared.state.sessions, id: id)
        TrackStore.shared.commit { s in var n = s; n.sessions = result.sessions; return n }
        guard let removed = result.removed else { return }
        ToastManager.shared.offerUndo("Workout deleted.") {
            TrackStore.shared.commit { s in
                var n = s; n.sessions = Metrics.restoreHistorySession(s.sessions, session: removed, at: result.index, minted: result.minted); return n
            }
            return true
        }
    }

    private func repeatWorkout() {
        guard let session = TrackStore.shared.state.sessions.first(where: { $0.id == sessionId }) else { return }
        let asSplit = Split(id: session.splitId, name: session.name, exercises: session.exercises)
        do {
            let next = try TrainingEngine.startSession(TrackStore.shared.state, split: asSplit, carryOverProvided: true)
            TrackStore.shared.commit { _ in next }
            if let nav = navigationController, let root = nav.viewControllers.first {
                nav.setViewControllers([root, WorkoutViewController()], animated: true)
            } else {
                navigationController?.pushViewController(WorkoutViewController(), animated: true)
            }
        } catch {
            ToastManager.shared.error(error.localizedDescription)
        }
    }
}
