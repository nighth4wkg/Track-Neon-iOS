import UIKit

/// Interactive one-time tutorial. The REAL Track Neon screens run inside an in-memory `TrackStore`
/// demo sandbox (no disk saves, Live Activities or notifications; the user's data comes back on exit).
/// Every tap reaches the real control: the tutorial only dims what isn't this step's job, rings the
/// control to use, and says what it does in a few words. It moves on when the app's state shows the step done.
final class TutorialViewController: UIViewController {
    static let seenKey = "track.neon.tutorialSeen"

    private enum Step: Int {
        case newSplit       // Home: + opens New split
        case pickTemplate   // New split: the tutorial's own small template
        case startWorkout   // Split: Start workout
        case logSet         // Workout: tick set 1
        case addSet         // Workout: Add set
        case swipeSet       // Workout: swipe set 2 left
        case tapDelete      // Workout: tap the bin
        case openOptions    // Workout: ··· on the exercise
        case tapNote        // Options sheet: Setup note
        case saveNote       // Setup note sheet: type, Save
        case finish         // Workout: tick the rest, then Finish
        case complete       // Complete: Continue
        case tourHistory    // Nav: History
        case tourProgress   // Nav: Progress
        case tourRank       // Nav: Rank
        case done           // Let's go
    }

    /// How long a step's target may be missing (a push, a sheet swap) before the tutorial steps aside.
    private static let grace: CFTimeInterval = 0.6
    private static let barCount = 6

    private let topBar = UIView()
    private let barsStack = UIStackView()
    private var barFills: [UIView] = []
    private var barWidthConstraints: [NSLayoutConstraint] = []
    private let skipBtn = CloseButton(accessibilityLabel: "Skip tutorial")

    private let demoTabs = RootTabController()
    private lazy var demoNav = TrackNavigationController(rootViewController: demoTabs)
    private let stageContainer = UIView()
    private let letsGoBtn = PillButton(style: .primary, title: "Let’s go")

    private let overlay = TutorialOverlayController()
    private var overlayWindow: TutorialOverlayWindow?
    private var spotlight: TutorialSpotlightView { overlay.spotlight }

    private var step: Step = .newSplit
    private var missingSince: CFTimeInterval?
    private var displayLink: CADisplayLink?
    private var isFinishing = false

    // What the demo held when the tutorial began, so each step can see its own change.
    private var splitBase = 0
    private var sessionBase = 0
    private var noteBase = 0
    private var setBase = 0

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
        let s = TrackStore.shared.state
        splitBase = s.splits.count
        sessionBase = s.sessions.count
        noteBase = s.settings.notes?.count ?? 0

        setupTopBar()
        setupEmbeddedApp()
        setupLetsGo()
        updateBars(for: step, animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The guide lives in its own window so it stays above the app's sheets (below the keyboard and toasts).
        if overlayWindow == nil, !isFinishing, let scene = view.window?.windowScene {
            let w = TutorialOverlayWindow(windowScene: scene)
            w.windowLevel = .normal + 1
            w.overrideUserInterfaceStyle = .dark
            w.backgroundColor = .clear
            w.rootViewController = overlay
            w.isHidden = false
            overlayWindow = w
        }
        if displayLink == nil, !isFinishing {
            let dl = CADisplayLink(target: self, selector: #selector(tick))
            dl.add(to: .main, forMode: .common)
            displayLink = dl
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || isFinishing { tearDown() }
    }

    deinit {
        Task { @MainActor in
            TrackStore.shared.endDemo()
        }
    }

    // MARK: - Setup

    private func setupTopBar() {
        topBar.backgroundColor = Tokens.Color.bg
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)

        barsStack.axis = .horizontal
        barsStack.distribution = .fillEqually
        barsStack.spacing = Tokens.Space.s1
        barsStack.isAccessibilityElement = true
        barsStack.accessibilityTraits = .updatesFrequently
        barsStack.translatesAutoresizingMaskIntoConstraints = false

        // A step bar is half the app's bar, so six read as one quiet line.
        let barHeight = Tokens.Size.bar / 2
        for _ in 0..<Self.barCount {
            let track = UIView()
            track.backgroundColor = Tokens.Color.line
            track.layer.cornerRadius = barHeight / 2
            track.clipsToBounds = true
            track.translatesAutoresizingMaskIntoConstraints = false
            track.heightAnchor.constraint(equalToConstant: barHeight).isActive = true

            let fill = UIView()
            fill.backgroundColor = Tokens.Color.text
            fill.layer.cornerRadius = barHeight / 2
            fill.translatesAutoresizingMaskIntoConstraints = false
            track.addSubview(fill)
            let w = fill.widthAnchor.constraint(equalToConstant: 0)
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

        skipBtn.addAction(UIAction { [weak self] _ in self?.finishTutorial() }, for: .touchUpInside)

        topBar.addSubview(barsStack)
        topBar.addSubview(skipBtn)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            skipBtn.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Tokens.Space.s2),
            skipBtn.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -Tokens.Space.s4),
            topBar.bottomAnchor.constraint(equalTo: skipBtn.bottomAnchor, constant: Tokens.Space.s2),

            barsStack.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: Tokens.Space.s4),
            barsStack.trailingAnchor.constraint(equalTo: skipBtn.leadingAnchor, constant: -Tokens.Space.s3),
            barsStack.centerYAnchor.constraint(equalTo: skipBtn.centerYAnchor),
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

    private func setupLetsGo() {
        letsGoBtn.isHidden = true
        letsGoBtn.translatesAutoresizingMaskIntoConstraints = false
        letsGoBtn.addAction(UIAction { [weak self] _ in self?.finishTutorial() }, for: .touchUpInside)
        view.addSubview(letsGoBtn)
        NSLayoutConstraint.activate([
            letsGoBtn.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Tokens.Space.s4),
            letsGoBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Tokens.Space.s4),
            letsGoBtn.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Tokens.Space.s4),
        ])
    }

    // MARK: - Steps

    private func enter(_ next: Step) {
        guard next != step else { return }
        let prev = step
        step = next
        missingSince = nil
        updateBars(for: next, animated: true)
        if next == .complete {
            // Pre-build History, Progress, and Rank off-peak so the NavPill tab tour glides at 120fps with zero first-load stall.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                self?.demoTabs.prewarmTabs()
            }
        }
        if next == .done {
            // Let the Rank tab finish fading in before the last button rises.
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.standard) { [weak self] in
                guard let self, self.step == .done, !self.isFinishing else { return }
                self.showLetsGo()
            }
        }
        // Only glide the ring between steps on the same screen; across pushes/sheets, fade cleanly in place.
        let glideSteps: Set<Step> = [.addSet, .swipeSet, .tapDelete, .openOptions]
        let sameWorkout = glideSteps.contains(next) && (prev == .logSet || glideSteps.contains(prev))
        let sameNav = (next == .tourProgress && prev == .tourHistory) || (next == .tourRank && prev == .tourProgress)
        spotlight.allowNextGlide = sameWorkout || sameNav
    }

    /// Reads the real app (store + screens) and moves to the step it shows. Never fakes a result.
    private func advance() {
        let s = TrackStore.shared.state
        let sheet = topSheetView()
        let sets = s.active?.exercises.first?.sets.count ?? 0
        let notes = s.settings.notes?.count ?? 0
        let waited = missingSince.map { CACurrentMediaTime() - $0 > Self.grace } ?? false

        // A discarded workout goes back to starting one.
        if step.rawValue >= Step.logSet.rawValue, step.rawValue <= Step.finish.rawValue,
           s.active == nil, s.sessions.count == sessionBase {
            enter(.startWorkout)
            return
        }

        switch step {
        case .newSplit:
            if s.splits.count > splitBase { enter(.startWorkout) }
            else if labeled(in: sheet, SplitTemplates.tutorial.name) != nil { enter(.pickTemplate) }
        case .pickTemplate:
            if s.splits.count > splitBase {
                // Pre-fill demo weight/reps/RIR on the freshly created template split so Set 1 logs in one tap.
                if let created = s.splits.last, created.exercises.first?.sets.first?.kg == nil {
                    TrackStore.shared.commit { state in
                        var n = state
                        guard !n.splits.isEmpty else { return state }
                        let idx = n.splits.count - 1
                        for ei in n.splits[idx].exercises.indices {
                            for si in n.splits[idx].exercises[ei].sets.indices {
                                n.splits[idx].exercises[ei].sets[si].kg = 80
                                n.splits[idx].exercises[ei].sets[si].reps = 8
                                n.splits[idx].exercises[ei].sets[si].rir = 2
                            }
                        }
                        return n
                    }
                }
                enter(.startWorkout)
            }
            else if sheet == nil, waited { enter(.newSplit) }
        case .startWorkout:
            if s.active != nil { setBase = sets; enter(.logSet) }
        case .logSet:
            let done = s.active?.exercises.reduce(0) { $0 + Sets.doneCount($1.sets) } ?? 0
            if done > 0 { setBase = sets; enter(.addSet) }
        case .addSet:
            if sets > setBase { setBase = sets; enter(.swipeSet) }
        case .swipeSet:
            if sets < setBase { enter(.openOptions) }
            else if deleteButton() != nil { enter(.tapDelete) }
        case .tapDelete:
            if sets < setBase { enter(.openOptions) }
            else if deleteButton() == nil, waited { enter(.swipeSet) }
        case .openOptions:
            if labeled(in: sheet, "Setup note") != nil { enter(.tapNote) }
        case .tapNote:
            if notes > noteBase { enter(.finish) }
            else if find(in: sheet, { $0 is SunkField }) != nil { enter(.saveNote) }
            else if sheet == nil, waited { enter(.openOptions) }
        case .saveNote:
            if notes > noteBase { enter(.finish) }
            else if sheet == nil, waited { enter(.openOptions) }
        case .finish:
            if s.active == nil, s.sessions.count > sessionBase { enter(.complete) }
        case .complete:
            if demoNav.topViewController === demoTabs { enter(.tourHistory) }
        case .tourHistory:
            if demoTabs.selectedIndex == 1 { enter(.tourProgress) }
        case .tourProgress:
            if demoTabs.selectedIndex == 2 { enter(.tourRank) }
        case .tourRank:
            if demoTabs.selectedIndex == 3 { enter(.done) }
        case .done:
            break
        }
    }

    @objc private func tick() {
        guard !isFinishing, overlayWindow != nil else { return }
        advance()
        let now = CACurrentMediaTime()
        let transitioning = demoNav.transitionCoordinator != nil || presentedViewController?.transitionCoordinator != nil
        let focus = transitioning ? nil : resolve(step)
        if focus == nil {
            if missingSince == nil { missingSince = now }
        } else {
            missingSince = nil
        }
        let lost = !transitioning && (missingSince.map { now - $0 > Self.grace } ?? false)
        spotlight.band = spotlight.convert(topBar.convert(topBar.bounds, to: nil), from: nil)
        spotlight.bandLit = topSheetView() == nil
        spotlight.aim(focus, token: step.rawValue, lost: lost, transitioning: transitioning, now: now)
    }

    // MARK: - What each step points at

    private func resolve(_ step: Step) -> TutorialFocus? {
        let sheet = topSheetView()
        let stage = demoNav.view!
        let sheetStep = step == .pickTemplate || step == .tapNote || step == .saveNote
        // A sheet the step doesn't expect (a confirm, a picker) is the user's: step aside until it closes.
        if sheetStep != (sheet != nil) { return nil }

        switch step {
        case .newSplit:
            guard let v = labeled(in: stage, "New split") else { return nil }
            return TutorialFocus(target: rect(v), radius: rect(v).height / 2, tip: "Tap + to make a split", tipAbove: false)

        case .pickTemplate:
            guard let row = labeled(in: sheet, SplitTemplates.tutorial.name) else { return nil }
            return TutorialFocus(target: rect(row), radius: Tokens.Radius.card, tip: "Pick this template", tipAnchor: sheetSurface().map(rect), tipAbove: true)

        case .startWorkout:
            guard let v = find(in: stage, { $0 is PillButton && $0.accessibilityLabel == "Start workout" }) else { return nil }
            return TutorialFocus(target: rect(v), radius: rect(v).height / 2, tip: "Start the workout", tipAbove: true)

        case .logSet:
            guard let card = exerciseCard(), let v = labeled(in: card, "Mark set 1 done") else { return nil }
            return TutorialFocus(target: rect(v), radius: Tokens.Radius.inner, lit: [rect(card)], open: [rect(card)], tip: "Tick a set when it’s done", tipAbove: false)

        case .addSet:
            guard let card = exerciseCard(),
                  let v = find(in: card, { ($0 as? UIButton)?.title(for: .normal)?.contains("Add set") == true }) else { return nil }
            return TutorialFocus(target: rect(v), radius: Tokens.Radius.inner, lit: [rect(card)], tip: "Add a set", tipAbove: false)

        case .swipeSet:
            guard let card = exerciseCard() else { return nil }
            let rows = findAll(in: card, { $0.accessibilityIdentifier?.hasPrefix("setRow.") == true })
            guard rows.count >= 2 else { return nil }
            return TutorialFocus(target: rect(rows[1]), radius: Tokens.Radius.inner, lit: [rect(card)], tip: "Swipe left to delete a set", tipAbove: false)

        case .tapDelete:
            guard let card = exerciseCard(), let v = deleteButton() else { return nil }
            return TutorialFocus(target: rect(v), radius: Tokens.Radius.inner, lit: [rect(card)], tip: "Tap to delete it", tipAbove: false)

        case .openOptions:
            guard let card = exerciseCard(),
                  let v = find(in: card, { $0.accessibilityLabel?.hasSuffix(" options") == true }) else { return nil }
            return TutorialFocus(target: rect(v), radius: rect(v).height / 2, lit: [rect(card)], tip: "Tap ··· for more", tipAbove: false)

        case .tapNote:
            guard let v = labeled(in: sheet, "Setup note") else { return nil }
            return TutorialFocus(target: rect(v), radius: Tokens.Radius.inner, tip: "Pin a note, like your seat height", tipAnchor: sheetSurface().map(rect), tipAbove: true)

        case .saveNote:
            guard let field = find(in: sheet, { $0 is SunkField }),
                  let save = find(in: sheet, { $0 is PillButton && $0.accessibilityLabel == "Save" }) else { return nil }
            let fieldRect = rect(field)
            return TutorialFocus(
                target: rect(save), radius: rect(save).height / 2,
                lit: [fieldRect], open: [fieldRect],
                tip: "Type a note, then Save", tipAnchor: sheetSurface().map(rect), tipAbove: true
            )

        case .finish:
            guard let card = exerciseCard() else { return nil }
            let ticks = findAll(in: card, { ($0.accessibilityLabel ?? "").hasPrefix("Mark set ") })
            if let next = ticks.min(by: { rect($0).minY < rect($1).minY }) {
                return TutorialFocus(target: rect(next), radius: Tokens.Radius.inner, lit: [rect(card)], open: [rect(card)], tip: "Tick the rest", tipAbove: false)
            }
            guard let v = find(in: stage, { $0 is PillButton && $0.accessibilityLabel == "Finish" }) else { return nil }
            return TutorialFocus(target: rect(v), radius: rect(v).height / 2, tip: "Finish to save it", tipAbove: true)

        case .complete:
            guard let v = find(in: stage, { $0 is PillButton && $0.accessibilityLabel == "Continue" }) else { return nil }
            return TutorialFocus(target: rect(v), radius: rect(v).height / 2, tip: "Tap Continue", tipAbove: true, dim: false)

        case .tourHistory:
            return tabFocus("History", tip: "Tap History to see past workouts")
        case .tourProgress:
            return tabFocus("Progress", tip: "Tap Progress to see your gains")
        case .tourRank:
            return tabFocus("Rank", tip: "Tap Rank to see your muscle ranks")

        case .done:
            guard !letsGoBtn.isHidden, letsGoBtn.bounds.width > 0 else { return nil }
            let r = rect(letsGoBtn)
            return TutorialFocus(target: r, radius: r.height / 2, tip: "You’re ready. Tap Let’s go", tipAbove: true, dim: false)
        }
    }

    /// Nav tabs: the page above stays lit (it's what the tap just opened); only the tab answers.
    private func tabFocus(_ label: String, tip: String) -> TutorialFocus? {
        let nav = demoTabs.navPill
        guard !nav.isHidden, let v = labeled(in: nav, label) else { return nil }
        let r = rect(v)
        return TutorialFocus(target: r, radius: r.height / 2, tip: tip, tipAbove: true, dim: false)
    }

    private func exerciseCard() -> UIView? {
        find(in: demoNav.view, { $0 is ExerciseCardView })
    }

    private func deleteButton() -> UIView? {
        guard let card = exerciseCard() else { return nil }
        return find(in: card, { ($0.accessibilityLabel ?? "").hasPrefix("Delete set ") })
    }

    /// The top sheet's view, when the app has one up (sheets present over this controller).
    private func topSheetView() -> UIView? {
        var vc: UIViewController = self
        while let next = vc.presentedViewController, !next.isBeingDismissed { vc = next }
        return vc === self ? nil : vc.view
    }

    /// The top sheet's card: sheet tips sit just above it, so they never cover its title or rows.
    private func sheetSurface() -> UIView? {
        var vc: UIViewController = self
        while let next = vc.presentedViewController, !next.isBeingDismissed { vc = next }
        return (vc as? TrackSheetController)?.surface
    }

    /// A view's live on-screen frame in the spotlight's space (uses presentation layer so expanding cards
    /// and sliding buttons track smoothly frame-by-frame instead of jumping ahead to the model layer).
    private func rect(_ v: UIView) -> CGRect {
        if let pres = v.layer.presentation(), let winLayer = v.window?.layer.presentation() ?? v.window?.layer {
            let r = pres.convert(pres.bounds, to: winLayer)
            if r.width > 0, r.height > 0 { return spotlight.convert(r, from: nil) }
        }
        return spotlight.convert(v.convert(v.bounds, to: nil), from: nil)
    }

    private func labeled(in root: UIView?, _ label: String) -> UIView? {
        find(in: root, { $0.accessibilityLabel == label })
    }

    private func find(in root: UIView?, _ match: (UIView) -> Bool) -> UIView? {
        guard let root, !root.isHidden, root.alpha > 0.05 else { return nil }
        if root.bounds.width > 0, root.bounds.height > 0, match(root) { return root }
        for sub in root.subviews {
            if let found = find(in: sub, match) { return found }
        }
        return nil
    }

    private func findAll(in root: UIView, _ match: (UIView) -> Bool) -> [UIView] {
        var out: [UIView] = []
        func walk(_ v: UIView) {
            guard !v.isHidden, v.alpha > 0.05 else { return }
            if v.bounds.width > 0, v.bounds.height > 0, match(v) { out.append(v) }
            for sub in v.subviews { walk(sub) }
        }
        walk(root)
        return out
    }

    // MARK: - Bars, Let's go, exit

    private func updateBars(for step: Step, animated: Bool) {
        let (bar, frac): (Int, CGFloat) = switch step {
        case .newSplit:      (0, 0.5)
        case .pickTemplate:  (0, 1.0)
        case .startWorkout:  (1, 1.0)
        case .logSet:        (2, 0.25)
        case .addSet:        (2, 0.5)
        case .swipeSet:      (2, 0.75)
        case .tapDelete:     (2, 1.0)
        case .openOptions:   (3, 0.33)
        case .tapNote:       (3, 0.66)
        case .saveNote:      (3, 1.0)
        case .finish:        (4, 0.5)
        case .complete:      (4, 1.0)
        case .tourHistory:   (5, 0.25)
        case .tourProgress:  (5, 0.5)
        case .tourRank:      (5, 0.75)
        case .done:          (5, 1.0)
        }
        for i in 0..<Self.barCount {
            guard let track = barFills[i].superview else { continue }
            // A zero multiplier is invalid in Auto Layout, so an empty bar keeps a sliver too thin to see.
            let mult: CGFloat = i < bar ? 1 : (i == bar ? frac : 0.0001)
            barWidthConstraints[i].isActive = false
            let c = barFills[i].widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: mult)
            c.isActive = true
            barWidthConstraints[i] = c
        }
        barsStack.accessibilityLabel = "Tutorial, part \(bar + 1) of \(Self.barCount)"
        if animated {
            Motion.animate(Motion.standard) { self.topBar.layoutIfNeeded() }
        } else {
            topBar.layoutIfNeeded()
        }
    }

    private func showLetsGo() {
        let nav = demoTabs.navPill
        Motion.fade(Motion.fast, animations: { nav.alpha = 0 }, completion: { nav.isHidden = true })
        letsGoBtn.isHidden = false
        view.bringSubviewToFront(letsGoBtn)
        letsGoBtn.alpha = 0
        letsGoBtn.transform = CGAffineTransform(translationX: 0, y: Tokens.Space.s4)
        Motion.animate(Motion.fast) {
            self.letsGoBtn.alpha = 1
            self.letsGoBtn.transform = .identity
        }
    }

    private func finishTutorial() {
        guard !isFinishing else { return }
        isFinishing = true
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        Haptics.tap()
        tearDown()
        dismiss(animated: true) {
            TrackStore.shared.endDemo()
        }
    }

    private func tearDown() {
        displayLink?.invalidate()
        displayLink = nil
        overlayWindow?.isHidden = true
        overlayWindow?.rootViewController = nil
        overlayWindow = nil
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

        // Bench press history gives the tutorial's template its weight suggestions, so ticking a set just works.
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

// MARK: - Overlay

/// One step's focus, in the spotlight's space.
private struct TutorialFocus {
    var target: CGRect          // ringed control; taps pass through to it
    var radius: CGFloat
    var lit: [CGRect] = []      // undimmed context (its card); looks live, answers only if also `open`
    var open: [CGRect] = []     // more places that answer (a field to type in)
    var tip: String
    var tipAnchor: CGRect? = nil
    var tipAbove: Bool
    var dim = true              // false: the page stays lit (tab tour, last beat)
}

/// Passes every touch the spotlight doesn't keep down to the app's window.
private final class TutorialOverlayWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === rootViewController?.view ? nil : hit
    }
}

private final class TutorialOverlayController: UIViewController {
    let spotlight = TutorialSpotlightView()

    override func loadView() {
        let root = UIView()
        root.backgroundColor = .clear
        spotlight.frame = root.bounds
        spotlight.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        root.addSubview(spotlight)
        view = root
    }
}

/// Dims everything but the step's control and its card, rings the control, and shows the step's words.
/// Moves like the app: on one screen the shapes glide on the app's curve (`Motion.standard`) and follow
/// scrolling exactly. Across a push or sheet the lit holes close in place, then open on the next target
/// once it's still. A tapped target lets go at once (ring and tip fade); the tip only returns after settling.
private final class TutorialSpotlightView: UIView {
    private struct Shape: Equatable {
        var rect: CGRect
        var radius: CGFloat
    }

    /// Ring: `Tokens.Space.tight` wide, one width off the control. Hole: the control plus its ring.
    private static let ringWidth = Tokens.Space.tight
    private static let ringOffset = Tokens.Space.tight * 1.5
    private static let holeOutset = Tokens.Space.tight * 2
    private static let litSlots = 3
    /// A revealed ring starts this share inside its final size on each side, then grows into place.
    private static let ringGrow: CGFloat = 0.06
    /// After the target is tapped, how long the ring and tip stay away before pointing again (the tap did nothing).
    private static let releaseHold: CFTimeInterval = 1.5

    /// The tutorial's top bar: lit unless a sheet's own scrim covers it.
    var band: CGRect = .zero
    var bandLit = true
    var allowNextGlide = false

    private let scrim = TutorialScrimView()
    private let ringView = UIView()
    private let ringLayer = CAShapeLayer()
    private let tip = UIView()
    private let tipLabel = makeLabel("", font: Tokens.Font.t16, color: Tokens.Color.bg, lines: 0)
    private let arrowLayer = CAShapeLayer()

    private var token = -1
    private var isFree = true
    private var isDimmed = true
    private var shownRing = Shape(rect: .zero, radius: 0)
    private var lastRenderedRing = Shape(rect: .zero, radius: 0)
    private var shownHoles: [Shape] = []
    private var fromRing = Shape(rect: .zero, radius: 0)
    private var fromHoles: [Shape] = []
    private var glideStart: CFTimeInterval = 0
    private var needsGlide = false
    private var bandShare: CGFloat = 1
    private var lastFrame: CFTimeInterval = 0
    private var lastTarget: CGRect = .zero
    private var lastPlacedTipTarget: CGRect = .zero
    private var lastPlacedTipAnchor: CGRect = .zero
    private var stillFrames = 0
    private var tipShown = false
    private var tipLeaving = false
    private var tipAnimToken = 0
    private var shownTipText = ""
    private var waitingForSettle = false
    private var passRects: [CGRect] = []
    private var releasedAt: CFTimeInterval?
    private var releasedRect: CGRect = .null
    private var releasedTip = ""
    private var lastTip = ""
    private var ringReleased = false
    /// How much of the bottom the keyboard covers: this window sits below it, so the tip must stay above it.
    private var keyboardOverlap: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)

        scrim.frame = bounds
        scrim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrim.alpha = 0
        addSubview(scrim)

        ringView.frame = bounds
        ringView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        ringView.isUserInteractionEnabled = false
        ringView.alpha = 0
        ringLayer.fillColor = UIColor.clear.cgColor
        ringLayer.strokeColor = Tokens.Color.green.cgColor
        ringLayer.lineWidth = Self.ringWidth
        ringView.layer.addSublayer(ringLayer)
        addSubview(ringView)

        tip.backgroundColor = Tokens.Color.text
        tip.layer.cornerRadius = Tokens.Radius.inner
        tip.layer.cornerCurve = .continuous
        tip.isUserInteractionEnabled = false
        tip.alpha = 0
        addSubview(tip)
        tipLabel.translatesAutoresizingMaskIntoConstraints = false
        tip.addSubview(tipLabel)
        NSLayoutConstraint.activate([
            tipLabel.topAnchor.constraint(equalTo: tip.topAnchor, constant: Tokens.Space.s2),
            tipLabel.bottomAnchor.constraint(equalTo: tip.bottomAnchor, constant: -Tokens.Space.s2),
            tipLabel.leadingAnchor.constraint(equalTo: tip.leadingAnchor, constant: Tokens.Space.s3),
            tipLabel.trailingAnchor.constraint(equalTo: tip.trailingAnchor, constant: -Tokens.Space.s3),
        ])
        arrowLayer.fillColor = Tokens.Color.text.cgColor
        tip.layer.addSublayer(arrowLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func keyboardChanged(_ note: Notification) {
        guard let endFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        keyboardOverlap = max(0, bounds.maxY - convert(endFrame, from: nil).minY)
    }

    // MARK: Touch

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isFree, bounds.contains(point) else { return nil }
        if let target = passRects.first, target.contains(point) {
            releasedAt = CACurrentMediaTime()
            releasedRect = target
            releasedTip = lastTip
            return nil
        }
        if band.contains(point) || passRects.contains(where: { $0.contains(point) }) { return nil }
        return self
    }

    /// A tap somewhere else nudges the ring, so the eye finds what to tap.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !Motion.isReduced else { return }
        let pulse = CABasicAnimation(keyPath: "lineWidth")
        pulse.fromValue = Self.ringWidth
        pulse.toValue = Self.ringWidth * 2
        pulse.duration = Motion.fast / 2
        pulse.autoreverses = true
        pulse.timingFunction = Motion.caTiming
        ringLayer.add(pulse, forKey: "tutorial.pulse")
    }

    // MARK: Frame

    func aim(_ focus: TutorialFocus?, token: Int, lost: Bool, transitioning: Bool, now: CFTimeInterval) {
        let dt = lastFrame > 0 ? now - lastFrame : 0
        lastFrame = now

        if token != self.token {
            self.token = token
            needsGlide = allowNextGlide
            waitingForSettle = !allowNextGlide
            stillFrames = 0
            hideTip()
            if waitingForSettle {
                ringView.layer.removeAllAnimations()
                ringView.alpha = 0
            } else if ringReleased {
                Motion.fade(Motion.fast) { self.ringView.alpha = 1 }
            }
            releasedAt = nil
            ringReleased = false
        }

        if transitioning {
            hideTip()
            ringView.layer.removeAllAnimations()
            ringView.alpha = 0
            waitingForSettle = true
            stillFrames = 0
            closeHoles(dt)
            return
        }

        guard let focus else {
            if lost { stepAside() } else { closeHoles(dt) }
            return
        }

        // Same step token can change sub-target/tip (e.g. "Tick the rest" -> "Finish to save it").
        if tipShown, focus.tip != shownTipText {
            needsGlide = true
            waitingForSettle = false
            stillFrames = 0
            hideTip()
        }
        // A new tip or a different control (the next tick) means the tap worked: point at it straight away.
        if releasedAt != nil, focus.tip != releasedTip || !focus.target.intersects(releasedRect) { releasedAt = nil }
        lastTip = focus.tip
        // The target was just tapped: let go of it (like the reference) until the step moves on, or point again.
        let released = releasedAt.map { now - $0 < Self.releaseHold } ?? false
        if released {
            hideTip()
            if !ringReleased {
                ringReleased = true
                Motion.fade(Motion.fast) { self.ringView.alpha = 0 }
            }
        } else if ringReleased {
            ringReleased = false
            releasedAt = nil
            Motion.fade(Motion.fast) { self.ringView.alpha = 1 }
        }

        // Live shapes for this frame.
        let ring = Shape(rect: focus.target.insetBy(dx: -Self.ringOffset, dy: -Self.ringOffset), radius: focus.radius + Self.ringOffset)
        let hole = Shape(rect: focus.target.insetBy(dx: -Self.holeOutset, dy: -Self.holeOutset), radius: focus.radius + Self.holeOutset)
        let seed = Shape(rect: CGRect(x: focus.target.midX, y: focus.target.midY, width: 0, height: 0), radius: 0)
        var holes = [hole]
        for i in 0..<Self.litSlots {
            holes.append(i < focus.lit.count ? Shape(rect: focus.lit[i], radius: Tokens.Radius.card) : seed)
        }
        passRects = [focus.target.insetBy(dx: -Self.holeOutset, dy: -Self.holeOutset)] + focus.open

        let moved = abs(focus.target.minX - lastTarget.minX) + abs(focus.target.minY - lastTarget.minY)
        lastTarget = focus.target
        stillFrames = moved < 0.5 ? stillFrames + 1 : 0

        // On cross-screen / sheet changes, wait until the target stops moving (e.g. keyboard settled),
        // then snap the ring cleanly in place and fade it in instead of dragging it across empty space.
        if waitingForSettle {
            guard stillFrames >= 2 else {
                closeHoles(dt)
                return
            }
            waitingForSettle = false
            isFree = false
            needsGlide = false
            reveal(ring: ring, holes: holes, now: now)
            isDimmed = focus.dim
            Motion.fade(Motion.fast) {
                self.scrim.alpha = focus.dim ? 1 : 0
                self.ringView.alpha = 1
            }
        } else if isFree {
            // Back from stepping aside (or the first frame): appear in place, no glide from stale shapes.
            isFree = false
            needsGlide = false
            reveal(ring: ring, holes: holes, now: now)
            isDimmed = focus.dim
            Motion.fade(Motion.standard) {
                self.scrim.alpha = focus.dim ? 1 : 0
                self.ringView.alpha = 1
            }
        } else {
            if needsGlide {
                // The glide starts when the next target shows up, not when the step changed.
                needsGlide = false
                fromRing = shownRing
                fromHoles = shownHoles
                glideStart = now
            }
            if focus.dim != isDimmed {
                isDimmed = focus.dim
                Motion.fade(Motion.standard) { self.scrim.alpha = focus.dim ? 1 : 0 }
            }
        }

        // Glide from where the last step left the shapes to this step's live shapes.
        let span = Motion.standard
        let p = span > 0 ? min(1, CGFloat((now - glideStart) / span)) : 1
        let e = Self.ease(p)
        shownRing = Self.mix(fromRing, ring, e)
        if fromHoles.count != holes.count { fromHoles = holes }
        shownHoles = zip(fromHoles, holes).map { Self.mix($0, $1, e) }

        if shownRing != lastRenderedRing {
            lastRenderedRing = shownRing
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ringLayer.path = UIBezierPath(roundedRect: shownRing.rect, cornerRadius: min(shownRing.radius, shownRing.rect.height / 2)).cgPath
            CATransaction.commit()
        }
        drawScrim(dt)

        // The tip waits for the glide and a still target, then fades in; once shown it rides along.
        if tipShown {
            let curAnchor = focus.tipAnchor ?? focus.lit.first ?? focus.target
            if focus.target != lastPlacedTipTarget || curAnchor != lastPlacedTipAnchor {
                placeTip(focus)
            }
        } else if !tipLeaving, !released, p >= 1, stillFrames >= 2 {
            shownTipText = focus.tip
            tipLabel.text = focus.tip
            placeTip(focus)
            tipShown = true
            tipAnimToken += 1
            let animToken = tipAnimToken
            tip.layer.removeAllAnimations()
            Motion.fade(Motion.fast) {
                guard self.tipAnimToken == animToken else { return }
                self.tip.alpha = 1
            }
            UIAccessibility.post(notification: .announcement, argument: focus.tip)
        }
    }

    /// Opens the next target's holes from their centres and grows its ring into place (no glide from the old screen).
    private func reveal(ring: Shape, holes: [Shape], now: CFTimeInterval) {
        fromHoles = holes.map { Self.collapsed($0) }
        fromRing = Shape(rect: ring.rect.insetBy(dx: ring.rect.width * Self.ringGrow, dy: ring.rect.height * Self.ringGrow), radius: ring.radius)
        glideStart = now
        shownRing = fromRing
        shownHoles = fromHoles
    }

    /// While there's no target (a push, a sheet, a screen's own entrance) the lit holes close in place,
    /// so content moving underneath never shows through a stale hole.
    private func closeHoles(_ dt: CFTimeInterval) {
        guard !shownHoles.isEmpty else { return }
        let k = Motion.fast > 0 ? CGFloat(min(1, dt / (Motion.fast / 3))) : 1
        shownHoles = shownHoles.map { Self.mix($0, Self.collapsed($0), k) }
        fromHoles = shownHoles
        needsGlide = true  // if the target comes back on this screen, glide open from here instead of snapping
        drawScrim(dt)
    }

    /// The top bar's hole closes while a sheet covers it, so its dim matches the sheet's.
    private func drawScrim(_ dt: CFTimeInterval) {
        let bandTarget: CGFloat = bandLit ? 1 : 0
        if abs(bandTarget - bandShare) < 0.002 {
            bandShare = bandTarget
        } else {
            let k = Motion.standard > 0 ? CGFloat(min(1, dt / (Motion.standard / 3))) : 1
            bandShare += (bandTarget - bandShare) * k
            if abs(bandTarget - bandShare) < 0.002 { bandShare = bandTarget }
        }
        let bandShape = Shape(rect: CGRect(x: band.minX, y: band.minY, width: band.width, height: band.height * bandShare), radius: 0)
        scrim.holes = shownHoles.map { ($0.rect, $0.radius) } + [(bandShape.rect, bandShape.radius)]
    }

    private func stepAside() {
        guard !isFree else { return }
        isFree = true
        passRects = []
        hideTip()
        Motion.fade(Motion.standard) {
            self.scrim.alpha = 0
            self.ringView.alpha = 0
        }
    }

    private func hideTip() {
        guard tipShown || tip.alpha > 0.01 else { return }
        tipShown = false
        shownTipText = ""
        tipLeaving = true
        tipAnimToken += 1
        let animToken = tipAnimToken
        tip.layer.removeAllAnimations()
        Motion.fade(0.09, animations: {
            self.tip.alpha = 0
        }, completion: { [weak self] in
            guard let self, self.tipAnimToken == animToken else { return }
            self.tipLeaving = false
        })
    }

    /// Sits just outside the step's sheet or card (never over what the step is about), on the side nearer the
    /// target, centred on it within the gutters; the arrow points at the target's x. Falls back to the target's edge.
    private func placeTip(_ focus: TutorialFocus) {
        lastPlacedTipTarget = focus.target
        lastPlacedTipAnchor = focus.tipAnchor ?? focus.lit.first ?? focus.target
        let card = focus.tipAnchor == nil ? focus.lit.first : nil
        let anchor = (focus.tipAnchor ?? card ?? focus.target).insetBy(dx: -Self.holeOutset, dy: -Self.holeOutset)
        let control = focus.target.insetBy(dx: -Self.holeOutset, dy: -Self.holeOutset)
        let gutter = Tokens.Space.s4
        let arrow = Tokens.Space.s2
        let gap = Tokens.Space.s1
        let padX = Tokens.Space.s3
        let padY = Tokens.Space.s2
        let maxW = bounds.width - 2 * gutter
        let maxTextW = max(1, maxW - 2 * padX)
        let textSize = tipLabel.sizeThatFits(CGSize(width: maxTextW, height: .greatestFiniteMagnitude))
        let w = min(maxW, ceil(textSize.width) + 2 * padX)
        let h = ceil(textSize.height) + 2 * padY
        let cx = focus.target.midX
        let x = min(max(gutter, cx - w / 2), bounds.width - gutter - w)

        let floor = bounds.height - max(gutter, keyboardOverlap + gap)
        func fits(_ y: CGFloat) -> Bool { y >= band.maxY + gap && y + h <= floor }
        var edge = anchor
        var above = card.map { focus.target.midY < $0.midY } ?? focus.tipAbove
        var y = above ? edge.minY - gap - arrow - h : edge.maxY + gap + arrow
        if !fits(y) {
            above.toggle()
            y = above ? edge.minY - gap - arrow - h : edge.maxY + gap + arrow
        }
        if !fits(y) {
            edge = control
            above = focus.tipAbove
            y = above ? edge.minY - gap - arrow - h : edge.maxY + gap + arrow
            if !fits(y) {
                above.toggle()
                y = above ? edge.minY - gap - arrow - h : edge.maxY + gap + arrow
            }
        }
        tip.frame = CGRect(x: x, y: y, width: w, height: h)

        let inset = Tokens.Radius.inner + arrow
        let ax = min(max(inset, cx - x), w - inset)
        let path = UIBezierPath()
        if above {
            path.move(to: CGPoint(x: ax - arrow, y: h))
            path.addLine(to: CGPoint(x: ax + arrow, y: h))
            path.addLine(to: CGPoint(x: ax, y: h + arrow))
        } else {
            path.move(to: CGPoint(x: ax - arrow, y: 0))
            path.addLine(to: CGPoint(x: ax + arrow, y: 0))
            path.addLine(to: CGPoint(x: ax, y: -arrow))
        }
        path.close()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arrowLayer.path = path.cgPath
        CATransaction.commit()
    }

    // MARK: Math

    private static func collapsed(_ s: Shape) -> Shape {
        Shape(rect: CGRect(x: s.rect.midX, y: s.rect.midY, width: 0, height: 0), radius: 0)
    }

    private static func mix(_ a: Shape, _ b: Shape, _ t: CGFloat) -> Shape {
        func m(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * t }
        return Shape(
            rect: CGRect(x: m(a.rect.minX, b.rect.minX), y: m(a.rect.minY, b.rect.minY), width: m(a.rect.width, b.rect.width), height: m(a.rect.height, b.rect.height)),
            radius: m(a.radius, b.radius)
        )
    }

    /// The app's motion curve (`Motion.controlPoint1/2`) at progress `t`, solved for x by bisection.
    private static func ease(_ t: CGFloat) -> CGFloat {
        guard t > 0 else { return 0 }
        guard t < 1 else { return 1 }
        let p1 = Motion.controlPoint1
        let p2 = Motion.controlPoint2
        func bezier(_ s: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
            let u = 1 - s
            return 3 * u * u * s * a + 3 * u * s * s * b + s * s * s
        }
        var lo: CGFloat = 0
        var hi: CGFloat = 1
        var s = t
        for _ in 0..<24 {
            s = (lo + hi) / 2
            if bezier(s, p1.x, p2.x) < t { lo = s } else { hi = s }
        }
        return bezier(s, p1.y, p2.y)
    }
}

/// The app's scrim with clear holes, drawn by the GPU. Holes may overlap (a control inside its card),
/// so they're merged into one outline first; even-odd then never re-dims an overlap.
private final class TutorialScrimView: UIView {
    override class var layerClass: AnyClass { CAShapeLayer.self }
    private var shape: CAShapeLayer { layer as! CAShapeLayer }

    var holes: [(CGRect, CGFloat)] = [] {
        didSet {
            let same = holes.count == oldValue.count && zip(holes, oldValue).allSatisfy { a, b in
                abs(a.0.minX - b.0.minX) < 0.25 && abs(a.0.minY - b.0.minY) < 0.25 &&
                abs(a.0.width - b.0.width) < 0.25 && abs(a.0.height - b.0.height) < 0.25 &&
                abs(a.1 - b.1) < 0.25
            }
            if !same { rebuild() }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        shape.fillColor = Tokens.Color.scrim.cgColor
        shape.fillRule = .evenOdd
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        rebuild()
    }

    private func rebuild() {
        // Drop empty holes and any hole fully contained inside a larger hole (e.g. a button inside its lit card)
        // so we avoid expensive per-frame CPU CGPath.union() tessellation whenever holes are nested or disjoint.
        let valid = holes.filter { $0.0.width >= 1 && $0.0.height >= 1 }
        var kept: [(CGRect, CGFloat)] = []
        for (i, item) in valid.enumerated() {
            let contained = valid.enumerated().contains { j, other in
                guard i != j else { return false }
                let bigger = other.0.width * other.0.height > item.0.width * item.0.height || (other.0 == item.0 && j < i)
                return bigger && other.0.insetBy(dx: -0.5, dy: -0.5).contains(item.0)
            }
            if !contained { kept.append(item) }
        }

        // Fast path: if all kept holes are pairwise disjoint, add them straight to CGMutablePath (zero CPU union).
        var hasOverlap = false
        for i in 0..<kept.count where !hasOverlap {
            for j in (i + 1)..<kept.count {
                if kept[i].0.intersects(kept[j].0) { hasOverlap = true; break }
            }
        }

        let path = CGMutablePath()
        path.addRect(bounds)
        if !hasOverlap {
            for (r, radius) in kept {
                let hole = UIBezierPath(roundedRect: r, cornerRadius: min(radius, r.height / 2, r.width / 2)).cgPath
                path.addPath(hole)
            }
        } else {
            var cut: CGPath?
            for (r, radius) in kept {
                let hole = UIBezierPath(roundedRect: r, cornerRadius: min(radius, r.height / 2, r.width / 2)).cgPath
                cut = cut.map { $0.union(hole) } ?? hole
            }
            if let cut { path.addPath(cut) }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = path
        CATransaction.commit()
    }
}

// MARK: - Automated Promo Walkthrough (Hidden: long-press Version in Settings › About)

/// Runs a choreographed, zero-touch walkthrough of the real Track Neon screens inside an in-memory
/// demo sandbox for clean 120fps screen recording. Double-tap anywhere to exit early.
final class PromoDemoController: UIViewController {
    private let demoTabs = RootTabController()
    private lazy var demoNav = TrackNavigationController(rootViewController: demoTabs)
    private var runnerTask: Task<Void, Never>?
    private var finished = false

    override var modalPresentationStyle: UIModalPresentationStyle {
        get { .fullScreen }
        set {}
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg
        TrackStore.shared.beginDemo(Self.makePromoTraining())

        addChild(demoNav)
        demoNav.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(demoNav.view)
        demoNav.didMove(toParent: self)
        NSLayoutConstraint.activate([
            demoNav.view.topAnchor.constraint(equalTo: view.topAnchor),
            demoNav.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            demoNav.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            demoNav.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        let exitTap = UITapGestureRecognizer(target: self, action: #selector(exitEarly))
        exitTap.numberOfTapsRequired = 2
        exitTap.cancelsTouchesInView = false
        view.addGestureRecognizer(exitTap)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard runnerTask == nil, !finished else { return }
        demoTabs.prewarmTabs()
        runnerTask = Task { @MainActor [weak self] in
            await self?.runScript()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || finished { tearDown() }
    }

    deinit {
        Task { @MainActor in TrackStore.shared.endDemo() }
    }

    @objc private func exitEarly() {
        finishPromo()
    }

    private func finishPromo() {
        guard !finished else { return }
        finished = true
        tearDown()
        dismiss(animated: true)
    }

    private func tearDown() {
        runnerTask?.cancel()
        runnerTask = nil
        TrackStore.shared.endDemo()
    }

    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        return !Task.isCancelled && !finished
    }

    private func activeRoot() -> UIView {
        var top: UIViewController = demoNav
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top.view ?? view
    }

    private func find(in root: UIView, _ match: (UIView) -> Bool) -> UIView? {
        guard !root.isHidden, root.alpha > 0.01 else { return nil }
        if match(root) { return root }
        for sub in root.subviews {
            if let hit = find(in: sub, match) { return hit }
        }
        return nil
    }

    private func showRipple(for target: UIView) {
        guard let win = view.window else { return }
        let pt = target.convert(CGPoint(x: target.bounds.midX, y: target.bounds.midY), to: win)
        let r: CGFloat = 22
        let dot = UIView(frame: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
        dot.backgroundColor = Tokens.Color.text.withAlphaComponent(0.28)
        dot.layer.borderWidth = Tokens.Size.border
        dot.layer.borderColor = Tokens.Color.text.withAlphaComponent(0.7).cgColor
        dot.layer.cornerRadius = r
        dot.isUserInteractionEnabled = false
        dot.transform = CGAffineTransform(scaleX: 0.55, y: 0.55)
        win.addSubview(dot)
        UIView.animate(withDuration: 0.36, delay: 0, options: [.curveEaseOut]) {
            dot.transform = CGAffineTransform(scaleX: 1.55, y: 1.55)
            dot.alpha = 0
        } completion: { _ in
            dot.removeFromSuperview()
        }
    }

    @discardableResult
    private func tapControl(labeled label: String, in root: UIView? = nil) -> Bool {
        let base = root ?? activeRoot()
        guard let ctrl = find(in: base, { ($0 is UIControl) && $0.accessibilityLabel == label }) as? UIControl else { return false }
        showRipple(for: ctrl)
        ctrl.sendActions(for: .touchUpInside)
        return true
    }

    @discardableResult
    private func tapButton(titleContains text: String, in root: UIView? = nil) -> Bool {
        let base = root ?? activeRoot()
        guard let btn = find(in: base, {
            if let b = $0 as? UIButton { return b.title(for: .normal)?.contains(text) == true }
            if let p = $0 as? PillButton { return p.title?.contains(text) == true }
            return false
        }) as? UIControl else { return false }
        showRipple(for: btn)
        btn.sendActions(for: .touchUpInside)
        return true
    }

    private func tapSegment(title: String, in root: UIView? = nil) {
        let base = root ?? activeRoot()
        if let btn = find(in: base, { ($0 as? UIButton)?.title(for: .normal) == title }) as? UIButton {
            showRipple(for: btn)
            btn.sendActions(for: .touchUpInside)
        }
    }

    private func dismissTopSheet() {
        var top: UIViewController = demoNav
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        if top !== demoNav { top.dismiss(animated: true) }
    }

    private func runScript() async {
        // 1. Home: brief beat, then Add split (New -> Paste -> AI)
        guard await pause(1.0) else { return }
        tapControl(labeled: "New split")
        guard await pause(1.0) else { return }
        tapSegment(title: "Paste")
        guard await pause(1.0) else { return }
        tapSegment(title: "AI")
        guard await pause(1.2) else { return }
        dismissTopSheet()
        guard await pause(0.8) else { return }

        // 2. Start workout -> Add set -> Auto-increase weight -> Auto back-off
        tapButton(titleContains: "Start workout")
        guard await pause(1.1) else { return }

        tapButton(titleContains: "Add set")
        guard await pause(0.9) else { return }

        // Remove the extra 4th set cleanly so 3 working sets remain
        TrackStore.shared.commit { s in
            var n = s
            if var active = n.active, !active.exercises.isEmpty, active.exercises[0].sets.count > 3 {
                active.exercises[0].sets.removeLast()
                n.active = active
            }
            return n
        }
        guard await pause(0.8) else { return }

        // Tick Set 1 (100 kg x 8, RIR 2 -> hits rep goal 8 -> Auto-increase +2.5 kg!)
        tapControl(labeled: "Mark set 1 done")
        guard await pause(2.1) else { return }

        // Set 2: tough set (RIR 0) -> triggers Auto back-off!
        TrackStore.shared.commit { s in
            var n = s
            if var active = n.active, !active.exercises.isEmpty, active.exercises[0].sets.count > 1 {
                active.exercises[0].sets[1].reps = 5
                active.exercises[0].sets[1].rir = 0
                n.active = active
            }
            return n
        }
        guard await pause(0.4) else { return }
        tapControl(labeled: "Mark set 2 done")
        guard await pause(2.1) else { return }

        // Complete Set 3 & remaining demo exercise sets, then Finish -> Level-up + PR Confetti
        tapControl(labeled: "Mark set 3 done")
        guard await pause(0.9) else { return }

        TrackStore.shared.commit { s in
            var n = s
            if var active = n.active {
                for ei in active.exercises.indices where ei > 0 {
                    for si in active.exercises[ei].sets.indices {
                        active.exercises[ei].sets[si].done = true
                    }
                }
                n.active = active
            }
            return n
        }
        guard await pause(0.7) else { return }
        tapButton(titleContains: "Finish")
        guard await pause(2.8) else { return }

        // 3. Share Workout: Summary -> Top lifts -> Sticker -> Copy
        tapControl(labeled: "Share workout")
        guard await pause(1.1) else { return }
        tapSegment(title: "Top lifts")
        guard await pause(1.1) else { return }
        tapSegment(title: "Sticker")
        guard await pause(1.1) else { return }
        tapControl(labeled: "Copy image")
        guard await pause(1.2) else { return }
        dismissTopSheet()
        guard await pause(0.7) else { return }
        tapButton(titleContains: "Continue")
        guard await pause(0.9) else { return }

        // 4. History & Calendar Share (Dark -> Clear)
        demoTabs.selectTab(1, animated: true)
        guard await pause(1.0) else { return }
        tapControl(labeled: "Share calendar")
        guard await pause(1.0) else { return }
        tapSegment(title: "Clear")
        guard await pause(1.2) else { return }
        dismissTopSheet()
        guard await pause(0.7) else { return }

        // 5. Progress & Estimated 1RM
        demoTabs.selectTab(2, animated: true)
        guard await pause(1.1) else { return }
        tapControl(labeled: "Bench press")
        guard await pause(1.8) else { return }
        demoNav.popViewController(animated: true)
        guard await pause(0.8) else { return }

        // 6. Rank Reveal & Muscle Detail Sheet
        demoTabs.selectTab(3, animated: true)
        guard await pause(1.5) else { return }
        tapControl(labeled: "Back")
        guard await pause(2.0) else { return }
        dismissTopSheet()
        guard await pause(0.8) else { return }

        finishPromo()
    }

    private static func makePromoTraining() -> Training {
        let push = Split(name: "Push A", exercises: [
            Exercise(name: "Bench press", sets: [
                TrainingSet(kg: 100, reps: 8, rir: 2),
                TrainingSet(kg: 100, reps: 8, rir: 2),
                TrainingSet(kg: 100, reps: 8, rir: 2),
            ]),
            Exercise(name: "Incline DB press", sets: [
                TrainingSet(kg: 34, reps: 10, rir: 2),
                TrainingSet(kg: 34, reps: 10, rir: 2),
            ]),
        ])
        let pull = Split(name: "Pull A", exercises: [
            Exercise(name: "Barbell row", sets: [
                TrainingSet(kg: 95, reps: 8, rir: 2),
                TrainingSet(kg: 95, reps: 8, rir: 2),
            ]),
            Exercise(name: "Barbell curl", sets: [
                TrainingSet(kg: 42.5, reps: 8, rir: 2),
                TrainingSet(kg: 42.5, reps: 8, rir: 2),
            ]),
        ])
        let legs = Split(name: "Legs A", exercises: [
            Exercise(name: "Back squat", sets: [
                TrainingSet(kg: 130, reps: 6, rir: 2),
                TrainingSet(kg: 130, reps: 6, rir: 2),
            ]),
            Exercise(name: "Overhead press", sets: [
                TrainingSet(kg: 62.5, reps: 6, rir: 2),
                TrainingSet(kg: 62.5, reps: 6, rir: 2),
            ]),
        ])

        let now = nowMs()
        let day: Int64 = 86_400_000
        func pastSession(daysAgo: Int64, split: Split, deltaKg: Double = 0) -> Session {
            let fin = now - daysAgo * day
            let exs = split.exercises.map { ex in
                Exercise(name: ex.name, sets: ex.sets.map { s in
                    TrainingSet(kg: max(10, (s.kg ?? 60) + deltaKg), reps: s.reps ?? 8, rir: s.rir ?? 2, done: true)
                })
            }
            return Session(id: newId(), splitId: split.id, name: split.name, exercises: exs, startedAt: fin - 50 * 60_000, finishedAt: fin)
        }

        let sessions = [
            pastSession(daysAgo: 2, split: legs),
            pastSession(daysAgo: 4, split: pull),
            pastSession(daysAgo: 6, split: push, deltaKg: -2.5),
            pastSession(daysAgo: 9, split: legs, deltaKg: -5),
            pastSession(daysAgo: 11, split: pull, deltaKg: -2.5),
            pastSession(daysAgo: 13, split: push, deltaKg: -5),
            pastSession(daysAgo: 16, split: legs, deltaKg: -7.5),
            pastSession(daysAgo: 19, split: push, deltaKg: -7.5),
        ]

        var settings = Settings.default
        settings.bodyweight = 75
        settings.weeklyGoal = 4
        settings.restSeconds = 120
        settings.suggest = true
        settings.adapt = true
        settings.repGoal = 8
        settings.logSets = .manual
        settings.notes = ["bench press": "Pin 4 · Wrist cuffs"]
        return Training(version: 1, splits: [push, pull, legs], sessions: sessions, questVersion: 1, active: nil, settings: settings, restUntil: nil)
    }
}
