import UIKit

/// Interactive one-time tutorial driving the REAL Track Neon screens inside an isolated
/// in-memory `TrackStore` demo sandbox (never touches disk, Live Activities, or user data).
final class TutorialViewController: UIViewController {
    static let seenKey = "track.neon.tutorialSeen"

    private enum Step: Int, CaseIterable {
        case createSplit      // 0: Home -> tap +
        case startWorkout     // 1: Home -> tap Start workout
        case logSet           // 2: Workout -> tap Set 1 ✓
        case addSet           // 3: Workout -> tap + Add set
        case swipeDeleteSet   // 4: Workout -> swipe left on Set 2
        case tapDeleteSet     // 5: Workout -> tap red ✕
        case optionsSwapNote  // 6: Workout -> tap ··· (swap + pin setup note)
        case finishWorkout    // 7: Workout -> tap Finish
        case completeContinue // 8: Complete -> tap Continue
        case tourHistory      // 9: Nav -> tap History tab
        case tourProgress     // 10: Nav -> tap Progress tab
        case tourRank         // 11: Nav -> tap Rank tab
        case done             // 12: Dock -> tap Let's go
    }

    private let barCount = 6
    private let topBar = UIView()
    private var barFills: [UIView] = []
    private var barWidthConstraints: [NSLayoutConstraint] = []
    private let skipBtn = CloseButton()

    private let demoTabs = RootTabController()
    private lazy var demoNav = TrackNavigationController(rootViewController: demoTabs)
    private let stageContainer = UIView()
    private let spotlight = TutorialSpotlightOverlay()
    private let letsGoBtn = PillButton(style: .primary, title: "Let’s go")

    private var step: Step = .createSplit
    private var initialSetCount = 0
    nonisolated(unsafe) private var observerId: UUID?
    private var displayLink: CADisplayLink?
    private var isFinishing = false

    init() {
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg

        TrackStore.shared.beginDemo(Self.makeDemoTraining())

        setupTopBar()
        setupEmbeddedApp()
        setupOverlay()

        observerId = TrackStore.shared.observe(.all) { [weak self] _ in
            self?.handleStoreChanged()
        }

        let dl = CADisplayLink(target: self, selector: #selector(syncSpotlight))
        dl.add(to: .main, forMode: .common)
        displayLink = dl

        enter(.createSplit)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        displayLink?.invalidate()
        displayLink = nil
    }

    deinit {
        if let id = observerId { TrackStore.detachObserver(id) }
        Task { @MainActor in
            TrackStore.shared.endDemo()
        }
    }

    // MARK: - Setup

    private func setupTopBar() {
        topBar.backgroundColor = Tokens.Color.bg
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)

        let barsStack = UIStackView()
        barsStack.axis = .horizontal
        barsStack.distribution = .fillEqually
        barsStack.spacing = Tokens.Space.s1
        barsStack.translatesAutoresizingMaskIntoConstraints = false

        for _ in 0..<barCount {
            let track = UIView()
            track.backgroundColor = Tokens.Color.line
            track.layer.cornerRadius = 2
            track.clipsToBounds = true
            track.translatesAutoresizingMaskIntoConstraints = false
            track.heightAnchor.constraint(equalToConstant: 4).isActive = true

            let fill = UIView()
            fill.backgroundColor = Tokens.Color.text
            fill.layer.cornerRadius = 2
            fill.translatesAutoresizingMaskIntoConstraints = false
            track.addSubview(fill)
            let w = fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: 0.0001)
            NSLayoutConstraint.activate([
                fill.topAnchor.constraint(equalTo: track.topAnchor),
                fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
                fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
                w,
            ])
            barFills.append(fill)
            barWidthConstraints.append(w)
            barsStack.addArrangedSubview(track)
        }

        skipBtn.accessibilityLabel = "Skip tutorial"
        skipBtn.addAction(UIAction { [weak self] _ in self?.finishTutorial() }, for: .touchUpInside)

        topBar.addSubview(barsStack)
        topBar.addSubview(skipBtn)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Tokens.Size.control + Tokens.Space.s2),

            barsStack.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: Tokens.Space.s4),
            barsStack.bottomAnchor.constraint(equalTo: topBar.bottomAnchor, constant: -(Tokens.Size.control / 2 + Tokens.Space.s1 - 2)),
            barsStack.trailingAnchor.constraint(equalTo: skipBtn.leadingAnchor, constant: -Tokens.Space.s3),

            skipBtn.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -Tokens.Space.s4),
            skipBtn.centerYAnchor.constraint(equalTo: barsStack.centerYAnchor),
        ])
    }

    private func setupEmbeddedApp() {
        stageContainer.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.clipsToBounds = true
        view.addSubview(stageContainer)

        addChild(demoNav)
        demoNav.view.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(demoNav.view)
        demoNav.didMove(toParent: self)

        NSLayoutConstraint.activate([
            stageContainer.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            stageContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stageContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stageContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            demoNav.view.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            demoNav.view.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),
            demoNav.view.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            demoNav.view.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
        ])
    }

    private func setupOverlay() {
        spotlight.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spotlight)

        letsGoBtn.isHidden = true
        letsGoBtn.translatesAutoresizingMaskIntoConstraints = false
        letsGoBtn.addAction(UIAction { [weak self] _ in self?.finishTutorial() }, for: .touchUpInside)
        view.addSubview(letsGoBtn)

        view.bringSubviewToFront(topBar)

        NSLayoutConstraint.activate([
            spotlight.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            spotlight.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            spotlight.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            spotlight.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            letsGoBtn.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Tokens.Space.s4),
            letsGoBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Tokens.Space.s4),
            letsGoBtn.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Tokens.Space.s4),
        ])
    }

    // MARK: - Step Machine

    private func enter(_ next: Step) {
        step = next
        updateBars(for: next)
        letsGoBtn.isHidden = (next != .done)
        spotlight.interceptAction = nil

        switch next {
        case .createSplit:
            spotlight.interceptAction = { [weak self] in
                guard let self else { return }
                Haptics.tap()
                let pushA = Self.makeDemoSplit(name: "Push A")
                TrackStore.shared.commit { s in
                    var n = s
                    n.splits.insert(pushA, at: 0)
                    return n
                }
                self.enter(.startWorkout)
            }
        case .optionsSwapNote:
            spotlight.interceptAction = { [weak self] in
                guard let self else { return }
                Haptics.tap()
                TrackStore.shared.commit { s in
                    var n = s
                    guard var active = n.active, !active.exercises.isEmpty else { return s }
                    active.exercises[0].name = "Incline dumbbell press"
                    // Mark remaining sets done with valid demo numbers so real Finish completes cleanly with XP
                    for ei in active.exercises.indices {
                        for si in active.exercises[ei].sets.indices {
                            if active.exercises[ei].sets[si].kg == nil { active.exercises[ei].sets[si].kg = 60 }
                            if active.exercises[ei].sets[si].reps == nil { active.exercises[ei].sets[si].reps = 8 }
                            if active.exercises[ei].sets[si].rir == nil { active.exercises[ei].sets[si].rir = 2 }
                            active.exercises[ei].sets[si].done = true
                        }
                    }
                    n.active = active
                    var notes = n.settings.notes ?? [:]
                    notes[LiftDetection.shared.nameKey("Incline dumbbell press")] = "Seat 4 · 1s pause"
                    n.settings.notes = notes
                    return n
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.enter(.finishWorkout)
                }
            }
        case .tourHistory:
            spotlight.interceptAction = { [weak self] in
                Haptics.tap()
                self?.demoTabs.selectTab(1, animated: true)
                self?.enter(.tourProgress)
            }
        case .tourProgress:
            spotlight.interceptAction = { [weak self] in
                Haptics.tap()
                self?.demoTabs.selectTab(2, animated: true)
                self?.enter(.tourRank)
            }
        case .tourRank:
            spotlight.interceptAction = { [weak self] in
                Haptics.tap()
                self?.demoTabs.selectTab(3, animated: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    self?.enter(.done)
                }
            }
        case .done:
            demoTabs.navPill.isHidden = true
            view.bringSubviewToFront(letsGoBtn)
        default:
            break
        }

        syncSpotlight()
    }

    private func handleStoreChanged() {
        let state = TrackStore.shared.state
        switch step {
        case .startWorkout:
            if let active = state.active {
                initialSetCount = active.exercises.first?.sets.count ?? 0
                enter(.logSet)
            }
        case .logSet:
            if let firstDone = state.active?.exercises.first?.sets.first?.done, firstDone {
                initialSetCount = state.active?.exercises.first?.sets.count ?? 0
                enter(.addSet)
            }
        case .addSet:
            let count = state.active?.exercises.first?.sets.count ?? 0
            if count > initialSetCount {
                initialSetCount = count
                enter(.swipeDeleteSet)
            }
        case .swipeDeleteSet, .tapDeleteSet:
            let count = state.active?.exercises.first?.sets.count ?? 0
            if count < initialSetCount {
                enter(.optionsSwapNote)
            }
        case .finishWorkout:
            if state.active == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.enter(.completeContinue)
                }
            }
        default:
            break
        }
    }

    // MARK: - Live Target Resolution (120Hz)

    @objc private func syncSpotlight() {
        guard !isFinishing else { return }

        // Detect completion Continue -> popped back to RootTabController
        if step == .completeContinue, demoNav.topViewController === demoTabs {
            enter(.tourHistory)
            return
        }

        // Detect real swipe-to-arm on Set 2 row revealing Delete set 2 button
        if step == .swipeDeleteSet, let del = findVisibleView(in: demoNav.view, where: { $0.accessibilityLabel == "Delete set 2" }) {
            enter(.tapDeleteSet)
            _ = del
            return
        }

        guard let spec = resolveSpec(for: step) else {
            spotlight.clear()
            return
        }
        spotlight.update(
            targetRect: spec.rect,
            cornerRadius: spec.radius,
            tip: spec.tip,
            tipAbove: spec.tipAbove
        )
    }

    private struct TargetSpec {
        let rect: CGRect
        let radius: CGFloat
        let tip: String
        let tipAbove: Bool
    }

    private func resolveSpec(for step: Step) -> TargetSpec? {
        let root = demoNav.view!
        func rectOf(_ v: UIView) -> CGRect { v.convert(v.bounds, to: spotlight) }
        func pillRadius(_ r: CGRect) -> CGFloat { r.height / 2 }

        switch step {
        case .createSplit:
            guard let v = findVisibleView(in: root, where: { $0.accessibilityLabel == "New split" }) else { return nil }
            let r = rectOf(v)
            return TargetSpec(rect: r, radius: pillRadius(r), tip: "Tap + to create a split", tipAbove: true)

        case .startWorkout:
            guard let v = findVisibleView(in: root, where: { $0 is PillButton && $0.accessibilityLabel == "Start workout" }) else { return nil }
            let r = rectOf(v)
            return TargetSpec(rect: r, radius: pillRadius(r), tip: "Tap Start workout to begin", tipAbove: false)

        case .logSet:
            guard let v = findVisibleView(in: root, where: { $0.accessibilityLabel == "Mark set 1 done" }) else { return nil }
            let r = rectOf(v)
            return TargetSpec(rect: r, radius: Tokens.Radius.inner, tip: "Tap ✓ to log a set & start rest", tipAbove: false)

        case .addSet:
            guard let v = findVisibleView(in: root, where: { ($0 as? UIButton)?.title(for: .normal)?.contains("Add set") == true }) else { return nil }
            let r = rectOf(v)
            return TargetSpec(rect: r, radius: Tokens.Radius.inner, tip: "Tap + Add set to add another", tipAbove: true)

        case .swipeDeleteSet:
            let rows = findVisibleViews(in: root, where: { $0.accessibilityIdentifier?.hasPrefix("setRow.") == true })
            guard rows.count >= 2 else { return nil }
            let r = rectOf(rows[1])
            return TargetSpec(rect: r, radius: Tokens.Radius.inner, tip: "Swipe left on set 2 to delete", tipAbove: true)

        case .tapDeleteSet:
            guard let v = findVisibleView(in: root, where: { $0.accessibilityLabel == "Delete set 2" }) else { return nil }
            let r = rectOf(v)
            return TargetSpec(rect: r, radius: Tokens.Radius.inner, tip: "Tap ✕ to delete the set", tipAbove: true)

        case .optionsSwapNote:
            guard let v = findVisibleView(in: root, where: { $0.accessibilityLabel?.hasSuffix(" options") == true }) else { return nil }
            let r = rectOf(v)
            return TargetSpec(rect: r, radius: pillRadius(r), tip: "Tap ··· to swap or pin a setup note", tipAbove: false)

        case .finishWorkout:
            guard let v = findVisibleView(in: root, where: { $0 is PillButton && $0.accessibilityLabel == "Finish" }) else { return nil }
            let r = rectOf(v)
            return TargetSpec(rect: r, radius: pillRadius(r), tip: "Tap Finish to complete & earn XP", tipAbove: false)

        case .completeContinue:
            guard let v = findVisibleView(in: root, where: { $0 is PillButton && $0.accessibilityLabel == "Continue" }) else { return nil }
            let r = rectOf(v)
            return TargetSpec(rect: r, radius: pillRadius(r), tip: "Tap Continue to explore tabs", tipAbove: true)

        case .tourHistory:
            return navTabSpec(index: 1, tip: "History · calendar & past workouts")

        case .tourProgress:
            return navTabSpec(index: 2, tip: "Progress · weekly volume & PRs")

        case .tourRank:
            return navTabSpec(index: 3, tip: "Rank · muscle strength tiers")

        case .done:
            let r = letsGoBtn.convert(letsGoBtn.bounds, to: spotlight)
            guard r.width > 0 else { return nil }
            return TargetSpec(rect: r, radius: pillRadius(r), tip: "You’re ready — tap Let’s go", tipAbove: true)
        }
    }

    private func navTabSpec(index: Int, tip: String) -> TargetSpec? {
        let nav = demoTabs.navPill
        guard !nav.isHidden, nav.bounds.width > 0 else { return nil }
        let navRect = nav.convert(nav.bounds, to: spotlight)
        let pad: CGFloat = Tokens.Space.s1
        let tabW = (navRect.width - 2 * pad) / 4.0
        let tabRect = CGRect(
            x: navRect.minX + pad + CGFloat(index) * tabW,
            y: navRect.minY + pad,
            width: tabW,
            height: navRect.height - 2 * pad
        )
        return TargetSpec(rect: tabRect, radius: tabRect.height / 2, tip: tip, tipAbove: true)
    }

    private func findVisibleView(in root: UIView, where match: (UIView) -> Bool) -> UIView? {
        if !root.isHidden, root.alpha > 0.05, root.bounds.width > 0, root.bounds.height > 0, match(root) {
            return root
        }
        for sub in root.subviews {
            if !sub.isHidden, sub.alpha > 0.05, let found = findVisibleView(in: sub, where: match) {
                return found
            }
        }
        return nil
    }

    private func findVisibleViews(in root: UIView, where match: (UIView) -> Bool) -> [UIView] {
        var out: [UIView] = []
        func walk(_ v: UIView) {
            guard !v.isHidden, v.alpha > 0.05 else { return }
            if v.bounds.width > 0, v.bounds.height > 0, match(v) { out.append(v) }
            for sub in v.subviews { walk(sub) }
        }
        walk(root)
        return out
    }

    private func updateBars(for step: Step) {
        let (bar, frac): (Int, CGFloat) = switch step {
        case .createSplit:      (0, 0.5)
        case .startWorkout:     (1, 0.5)
        case .logSet:           (2, 0.25)
        case .addSet:           (2, 0.50)
        case .swipeDeleteSet:   (2, 0.70)
        case .tapDeleteSet:     (2, 0.85)
        case .optionsSwapNote:  (2, 1.0)
        case .finishWorkout:    (3, 0.5)
        case .completeContinue: (3, 1.0)
        case .tourHistory:      (4, 0.33)
        case .tourProgress:     (4, 0.66)
        case .tourRank:         (4, 1.0)
        case .done:             (5, 1.0)
        }
        for i in 0..<barCount {
            let mult: CGFloat = i < bar ? 1.0 : (i == bar ? max(0.0001, frac) : 0.0001)
            guard let track = barFills[i].superview else { continue }
            barWidthConstraints[i].isActive = false
            let c = barFills[i].widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: mult)
            c.isActive = true
            barWidthConstraints[i] = c
        }
        Motion.animate(Motion.fast) { self.topBar.layoutIfNeeded() }
    }

    private func finishTutorial() {
        guard !isFinishing else { return }
        isFinishing = true
        displayLink?.invalidate()
        displayLink = nil
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        Haptics.tap()
        TrackStore.shared.endDemo()
        dismiss(animated: true)
    }

    // MARK: - Demo Sandbox Data

    private static func makeDemoSplit(name: String) -> Split {
        Split(name: name, exercises: [
            Exercise(name: "Bench press", sets: [
                TrainingSet(kg: 80, reps: 8, rir: 2),
                TrainingSet(kg: 80, reps: 8, rir: 2),
                TrainingSet(kg: 80, reps: 8, rir: 2),
            ]),
            Exercise(name: "Overhead press", sets: [
                TrainingSet(kg: 50, reps: 8, rir: 2),
                TrainingSet(kg: 50, reps: 8, rir: 2),
            ]),
            Exercise(name: "Lateral raise", sets: [
                TrainingSet(kg: 12, reps: 12, rir: 1),
                TrainingSet(kg: 12, reps: 12, rir: 1),
            ]),
        ])
    }

    private static func makeDemoTraining() -> Training {
        let push = makeDemoSplit(name: "Push")
        let pull = Split(name: "Pull", exercises: [
            Exercise(name: "Pull-up", sets: [TrainingSet(kg: 80, reps: 8, rir: 2), TrainingSet(kg: 80, reps: 8, rir: 2)]),
            Exercise(name: "Barbell row", sets: [TrainingSet(kg: 75, reps: 8, rir: 2), TrainingSet(kg: 75, reps: 8, rir: 2)]),
        ])
        let legs = Split(name: "Legs", exercises: [
            Exercise(name: "Back squat", sets: [TrainingSet(kg: 110, reps: 6, rir: 2), TrainingSet(kg: 110, reps: 6, rir: 2)]),
            Exercise(name: "Romanian deadlift", sets: [TrainingSet(kg: 95, reps: 8, rir: 2), TrainingSet(kg: 95, reps: 8, rir: 2)]),
        ])

        let now = nowMs()
        let day: Int64 = 86_400_000
        func pastSession(daysAgo: Int64, split: Split, bonusKg: Double = 0) -> Session {
            let fin = now - daysAgo * day
            let exs = split.exercises.map { ex in
                Exercise(name: ex.name, sets: ex.sets.map { s in
                    TrainingSet(kg: (s.kg ?? 60) + bonusKg, reps: s.reps ?? 8, rir: s.rir ?? 2, done: true)
                })
            }
            return Session(id: newId(), splitId: split.id, name: split.name, exercises: exs, startedAt: fin - 45 * 60_000, finishedAt: fin)
        }

        let sessions = [
            pastSession(daysAgo: 2, split: legs),
            pastSession(daysAgo: 4, split: pull),
            pastSession(daysAgo: 6, split: push, bonusKg: -2.5),
            pastSession(daysAgo: 9, split: legs, bonusKg: -5),
            pastSession(daysAgo: 11, split: pull, bonusKg: -2.5),
            pastSession(daysAgo: 13, split: push, bonusKg: -5),
        ]

        var settings = Settings.default
        settings.bodyweight = 78
        settings.weeklyGoal = 4
        return Training(version: 1, splits: [push, pull, legs], sessions: sessions, questVersion: 1, active: nil, settings: settings, restUntil: nil)
    }
}

/// Tight spotlight scrim: cuts out ONLY the exact target button/row with a crisp 2pt green focus ring,
/// floating white tooltip bubble, and passes touches through (or intercepts) exclusively inside the target.
private final class TutorialSpotlightOverlay: UIView {
    var interceptAction: (() -> Void)?

    private let dimLayer = CAShapeLayer()
    private let ringLayer = CAShapeLayer()
    private let tipBubble = UIView()
    private let tipLabel = makeLabel("", font: Tokens.Font.t14Strong, color: Tokens.Color.bg, lines: 0)
    private let arrowLayer = CAShapeLayer()
    private var currentTargetRect: CGRect = .zero
    private var lastTip: String = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = UIColor.black.withAlphaComponent(0.68).cgColor
        layer.addSublayer(dimLayer)

        ringLayer.fillColor = UIColor.clear.cgColor
        ringLayer.strokeColor = Tokens.Color.green.cgColor
        ringLayer.lineWidth = 2.0
        layer.addSublayer(ringLayer)

        tipBubble.backgroundColor = Tokens.Color.text
        tipBubble.layer.cornerRadius = Tokens.Radius.inner
        tipBubble.layer.cornerCurve = .continuous
        tipBubble.isUserInteractionEnabled = false
        tipBubble.alpha = 0
        addSubview(tipBubble)

        tipLabel.translatesAutoresizingMaskIntoConstraints = false
        tipBubble.addSubview(tipLabel)
        NSLayoutConstraint.activate([
            tipLabel.topAnchor.constraint(equalTo: tipBubble.topAnchor, constant: Tokens.Space.s2),
            tipLabel.bottomAnchor.constraint(equalTo: tipBubble.bottomAnchor, constant: -Tokens.Space.s2),
            tipLabel.leadingAnchor.constraint(equalTo: tipBubble.leadingAnchor, constant: Tokens.Space.s3),
            tipLabel.trailingAnchor.constraint(equalTo: tipBubble.trailingAnchor, constant: -Tokens.Space.s3),
        ])

        arrowLayer.fillColor = Tokens.Color.text.cgColor
        tipBubble.layer.addSublayer(arrowLayer)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleInterceptTap(_:)))
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !currentTargetRect.isEmpty else { return self }
        if currentTargetRect.insetBy(dx: -4, dy: -4).contains(point) {
            // If this step intercepts (e.g. + or ··· or nav tab), capture here; otherwise pass through to real button!
            return interceptAction != nil ? self : nil
        }
        return self
    }

    @objc private func handleInterceptTap(_ gr: UITapGestureRecognizer) {
        guard let action = interceptAction else { return }
        let pt = gr.location(in: self)
        if currentTargetRect.insetBy(dx: -6, dy: -6).contains(pt) {
            action()
        }
    }

    func clear() {
        currentTargetRect = .zero
        dimLayer.path = nil
        ringLayer.path = nil
        tipBubble.alpha = 0
        lastTip = ""
    }

    func update(targetRect: CGRect, cornerRadius: CGFloat, tip: String, tipAbove: Bool) {
        guard bounds.width > 0, bounds.height > 0, targetRect.width > 0, targetRect.height > 0 else { return }
        currentTargetRect = targetRect

        // Tight 2pt green ring hugging the exact button boundary (zero excess padding)
        let ringRect = targetRect.insetBy(dx: -2, dy: -2)
        let r = min(ringRect.height / 2, cornerRadius + 2)
        let holePath = UIBezierPath(roundedRect: ringRect, cornerRadius: r)

        let full = UIBezierPath(rect: bounds)
        full.append(holePath)
        dimLayer.path = full.cgPath
        ringLayer.path = holePath.cgPath

        if lastTip != tip {
            lastTip = tip
            tipLabel.text = tip
        }
        let maxW = bounds.width - 2 * Tokens.Space.s4
        let size = tipBubble.systemLayoutSizeFitting(
            CGSize(width: maxW, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .fittingSizeLevel,
            verticalFittingPriority: .fittingSizeLevel
        )
        let w = min(maxW, ceil(size.width))
        let h = ceil(size.height)
        let cx = targetRect.midX
        let x = min(max(Tokens.Space.s4, cx - w / 2), bounds.width - Tokens.Space.s4 - w)
        let arrowH: CGFloat = 7
        let gap: CGFloat = 8
        var y = tipAbove ? (ringRect.minY - gap - arrowH - h) : (ringRect.maxY + gap + arrowH)
        var placedAbove = tipAbove
        if y < Tokens.Space.s2 {
            y = ringRect.maxY + gap + arrowH
            placedAbove = false
        } else if y + h > bounds.height - Tokens.Space.s4 {
            y = ringRect.minY - gap - arrowH - h
            placedAbove = true
        }
        tipBubble.frame = CGRect(x: x, y: y, width: w, height: h)

        let ax = min(max(16, cx - x), w - 16)
        let arrow = UIBezierPath()
        if placedAbove {
            arrow.move(to: CGPoint(x: ax - 7, y: h))
            arrow.addLine(to: CGPoint(x: ax + 7, y: h))
            arrow.addLine(to: CGPoint(x: ax, y: h + arrowH))
        } else {
            arrow.move(to: CGPoint(x: ax - 7, y: 0))
            arrow.addLine(to: CGPoint(x: ax + 7, y: 0))
            arrow.addLine(to: CGPoint(x: ax, y: -arrowH))
        }
        arrow.close()
        arrowLayer.path = arrow.cgPath

        if tipBubble.alpha < 0.99 {
            Motion.fade(Motion.fast) { self.tipBubble.alpha = 1 }
        }
    }
}
