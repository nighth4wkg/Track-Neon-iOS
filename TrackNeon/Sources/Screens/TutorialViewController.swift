import UIKit

/// Interactive one-time tutorial. The REAL Track screens run inside an in-memory `TrackStore` demo sandbox
/// that starts empty, like a new user's (no disk saves, Live Activities or notifications; the user's data
/// comes back on exit). Every tap reaches the real control: the tutorial only dims what isn't this step's job
/// and says what to do in a few words. It moves on when the app's state shows the step done.
final class TutorialViewController: UIViewController {
    static let seenKey = "track.neon.tutorialSeen"

    private enum Step: Int {
        case welcome        // First page: what Track does
        case addSplit       // Home: tap Push
        case startWorkout   // Split: Start workout
        case weight         // Workout: type set 1
        case reps
        case effort
        case rest           // Rest bar: Skip, or let it end
        case finish         // Workout: Finish, then the app's own question
        case complete       // Workout complete: Continue
        case openRank       // Progress: tap Rank
        case done           // Rank: Let's go

        /// Which of the six bars this step is on, and how full it is.
        var progress: (bar: Int, share: CGFloat) {
            switch self {
            case .welcome:      (0, 1)
            case .addSplit:     (1, 0.5)
            case .startWorkout: (1, 1)
            case .weight:       (2, 1.0 / 3)
            case .reps:         (2, 2.0 / 3)
            case .effort:       (2, 1)
            case .rest:         (3, 0.5)
            case .finish:       (3, 1)
            case .complete:     (4, 0.5)
            case .openRank:     (4, 1)
            case .done:         (5, 1)
            }
        }

        /// Where the back button goes. A rest that is over can't be shown again, so Finish goes back to the last box.
        var previous: Step? {
            self == .finish ? .effort : Step(rawValue: rawValue - 1)
        }
    }

    /// How long a step's target may be missing before the tutorial steps aside.
    private static let grace: CFTimeInterval = 0.6
    /// How long a tip that explains stays before the next one says what to tap.
    private static let readTime: CFTimeInterval = 3
    private static let barCount = 6
    /// The bars' row; the app starts below it.
    private static let barsHeight = Tokens.Size.control + 2 * Tokens.Space.s2

    private let topBar = TopFadeView()
    private let barsStack = UIStackView()
    private var barFills: [UIView] = []
    private var barWidthConstraints: [NSLayoutConstraint] = []
    private let backBtn = CloseButton(accessibilityLabel: "Previous step", icon: "chevron.left")
    private let skipBtn = CloseButton(accessibilityLabel: "Skip tutorial")
    private lazy var barsFromEdge = barsStack.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: Tokens.Space.s4)
    private lazy var barsFromBack = barsStack.leadingAnchor.constraint(equalTo: backBtn.trailingAnchor, constant: Tokens.Space.s3)

    private let demoTabs = RootTabController()
    private lazy var demoNav = TrackNavigationController(rootViewController: makeWelcome())
    private let letsGoBtn = PillButton(style: .primary, title: "Let’s go")

    private let overlay = TutorialOverlayController()
    private var overlayWindow: TutorialOverlayWindow?
    private var spotlight: TutorialSpotlightView { overlay.spotlight }

    private var step: Step = .welcome
    private var stepStart: CFTimeInterval = 0
    private var hasScrolled = false
    private var sawSheet = false
    /// The practice data as each step began, so going back undoes what came after.
    private var began: [Step: Training] = [:]
    private var missingSince: CFTimeInterval?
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

        TrackStore.shared.beginDemo(Self.makeDemoTraining(unit: TrackStore.shared.state.settings.unit))

        setupEmbeddedApp()
        setupLetsGo()
        setupTopBar()
        updateBars(animated: false)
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
            placeTopBar(in: overlay.view)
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
        topBar.translatesAutoresizingMaskIntoConstraints = false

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

        backBtn.addAction(UIAction { [weak self] _ in self?.goBack() }, for: .touchUpInside)
        skipBtn.addAction(UIAction { [weak self] _ in self?.finishTutorial() }, for: .touchUpInside)

        topBar.addSubview(barsStack)
        topBar.addSubview(backBtn)
        topBar.addSubview(skipBtn)
        NSLayoutConstraint.activate([
            backBtn.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: Tokens.Space.s4),
            backBtn.centerYAnchor.constraint(equalTo: skipBtn.centerYAnchor),
            skipBtn.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -Tokens.Space.s4),
            // Its last stretch fades, so the page slides under it without a hard edge.
            topBar.bottomAnchor.constraint(equalTo: skipBtn.bottomAnchor, constant: Tokens.Space.s2 + Tokens.Space.s4),

            barsStack.trailingAnchor.constraint(equalTo: skipBtn.leadingAnchor, constant: -Tokens.Space.s3),
            barsStack.centerYAnchor.constraint(equalTo: skipBtn.centerYAnchor),
        ])
        placeTopBar(in: view)
    }

    /// Above the dimming while the guide's window is up, on this page while it opens and closes.
    private func placeTopBar(in host: UIView) {
        host.addSubview(topBar)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: host.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            skipBtn.topAnchor.constraint(equalTo: host.safeAreaLayoutGuide.topAnchor, constant: Tokens.Space.s2),
        ])
    }

    private func makeWelcome() -> UIViewController {
        TutorialWelcomeViewController { [weak self] in
            guard let self else { return }
            self.demoNav.setViewControllers([self.demoTabs], animated: true)
        }
    }

    private func setupEmbeddedApp() {
        addChild(demoNav)
        demoNav.additionalSafeAreaInsets.top = Self.barsHeight
        demoNav.view.frame = view.bounds
        demoNav.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(demoNav.view)
        demoNav.didMove(toParent: self)
    }

    private func setupLetsGo() {
        letsGoBtn.isHidden = true
        letsGoBtn.translatesAutoresizingMaskIntoConstraints = false
        letsGoBtn.addAction(UIAction { [weak self] _ in self?.finishTutorial() }, for: .touchUpInside)
        view.addSubview(letsGoBtn)
        NSLayoutConstraint.activate([
            letsGoBtn.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Tokens.Space.s4),
            letsGoBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Tokens.Space.s4),
            letsGoBtn.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Tokens.Size.dockBottom),
        ])
    }

    // MARK: - Steps

    private func enter(_ next: Step) {
        guard next != step else { return }
        step = next
        began[next] = TrackStore.shared.state
        stepStart = CACurrentMediaTime()
        missingSince = nil
        hasScrolled = false
        sawSheet = false
        updateBars(animated: true)
        if next == .complete {
            // Continue slides back to Progress, and Rank is built before it's opened.
            TrackStore.shared.commit(Self.withRankedChest)
            demoTabs.selectTab(2, animated: false)
            demoTabs.prewarmTabs()
        }
        if next == .done {
            // Let the Rank tab finish fading in before the last button rises.
            DispatchQueue.main.asyncAfter(deadline: .now() + Motion.standard) { [weak self] in
                guard let self, self.step == .done, !self.isFinishing else { return }
                self.showLetsGo()
            }
        }
    }

    /// One step back, with the practice data as it was then.
    private func goBack() {
        if let sheet = presentedViewController {
            sheet.dismiss(animated: true)
            return
        }
        guard let target = step.previous, demoNav.transitionCoordinator == nil else { return }
        Haptics.tap()
        if step == .reps || step == .effort {
            // Same set: the box before it, still filled in. `advanceTyping` sees which box is open.
            let fields = setOneFields()
            let box = target.rawValue - Step.weight.rawValue
            if fields.indices.contains(box) { fields[box].becomeFirstResponder() }
            return
        }
        view.endEditing(true)
        // The page that slides away must not redraw itself with the older data.
        if let page = demoNav.topViewController, page !== demoTabs, target != .effort,
           let still = page.view.snapshotView(afterScreenUpdates: false) {
            page.view.addSubview(still)
        }
        if [.addSplit, .startWorkout, .effort, .finish].contains(target), let then = began[target] {
            TrackStore.shared.beginDemo(then)
        }
        let s = TrackStore.shared.state
        switch target {
        case .welcome:
            demoNav.slideBack(to: [makeWelcome()])
        case .addSplit:
            demoTabs.selectTab(0, animated: false)
            demoNav.slideBack(to: [demoTabs])
        case .startWorkout:
            guard let split = s.splits.first else { return }
            demoNav.slideBack(to: [demoTabs, SplitViewController(splitId: split.id)])
        case .finish:
            demoNav.slideBack(to: [demoTabs, WorkoutViewController()])
        case .complete:
            guard let session = s.sessions.first else { return }
            demoNav.slideBack(to: [demoTabs, CompleteViewController(sessionId: session.id)])
        case .openRank:
            hideLetsGo()
            demoTabs.selectTab(2, animated: true)
        case .weight, .reps, .effort, .rest, .done:
            break // the workout is still on screen
        }
        enter(target)
    }

    /// Reads the real app (store + screens) and moves to the step it shows.
    private func advance() {
        let s = TrackStore.shared.state
        // A discarded workout goes back to starting one.
        if (Step.weight.rawValue...Step.finish.rawValue).contains(step.rawValue), s.active == nil, s.sessions.isEmpty {
            enter(.startWorkout)
            return
        }

        switch step {
        case .welcome:
            if demoNav.topViewController === demoTabs { enter(.addSplit) }
        case .addSplit:
            if !s.splits.isEmpty { enter(.startWorkout) }
        case .startWorkout:
            if s.active != nil { enter(.weight) }
        case .weight, .reps, .effort:
            advanceTyping(s.active?.exercises.first?.sets.first)
        case .rest:
            if s.restUntil == nil { enter(.finish) }
        case .finish:
            if s.active == nil { enter(.complete) }
        case .complete:
            if demoNav.topViewController === demoTabs { enter(.openRank) }
        case .openRank:
            if demoTabs.selectedIndex == 3 { enter(.done) }
        case .done:
            break
        }
    }

    /// Set 1's own boxes say which one is next, so a skipped or closed box is asked for again.
    private func advanceTyping(_ set: TrainingSet?) {
        let fields = setOneFields()
        guard let set, fields.count == 3 else { return }
        let typing = fields.firstIndex { $0.isFirstResponder }
        if set.done {
            if typing == 2 { return }
            // Next on the last box moves on to set 2, which is not part of the tutorial.
            if SunkField.activeField != nil { view.endEditing(true) }
            enter(.rest)
            return
        }
        let missing = set.kg == nil ? 0 : set.reps == nil ? 1 : 2
        if let typing, typing > missing {
            fields[missing].cueInvalid()
            Haptics.alert()
        }
        if typing == nil || typing! > missing { fields[missing].becomeFirstResponder() }
        enter([Step.weight, .reps, .effort][min(typing ?? missing, missing)])
    }

    @objc private func tick() {
        guard !isFinishing, overlayWindow != nil else { return }
        let moving = demoNav.transitionCoordinator != nil || presentedViewController?.transitionCoordinator != nil
        // A sheet (the app's Finish question, a badge) is the user's: step aside until it closes.
        let sheetUp = presentedViewController.map { !$0.isBeingDismissed } ?? false
        if sheetUp { sawSheet = true }
        if !moving, !sheetUp { advance() }
        let now = CACurrentMediaTime()
        let focus = moving || sheetUp ? nil : resolve(now)
        missingSince = focus == nil && !moving ? missingSince ?? now : nil
        spotlight.isFree = step == .welcome || sheetUp || (missingSince.map { now - $0 > Self.grace } ?? false)
        spotlight.aim(focus)
    }

    // MARK: - What each step points at

    private func resolve(_ now: CFTimeInterval) -> TutorialFocus? {
        let stage = demoNav.view!
        switch step {
        case .welcome:
            return nil

        case .addSplit:
            guard let row = find(in: stage, { $0 is ListRowButton && $0.accessibilityLabel == SplitTemplates.all[0].name }) else { return nil }
            bringIntoView(row)
            return TutorialFocus(lit: [part(row, Tokens.Radius.card)], tip: "Tap Push to add it", tipAbove: false)

        case .startWorkout:
            guard let button = pill("Start workout") else { return nil }
            return TutorialFocus(lit: [part(button)], tip: "Start the workout", tipAbove: true)

        case .weight:
            return typingFocus(0, tip: "Type your weight, then Next", button: "Next")
        case .reps:
            return typingFocus(1, tip: "Your reps, then Next", button: "Next")
        case .effort:
            return typingFocus(2, tip: "Reps you had left, then Done", button: "Done")

        case .rest:
            guard let skip = pill("Skip"), let bar = surface(around: skip) else { return nil }
            return TutorialFocus(lit: [part(bar)], x: rect(skip).midX, tip: "Done resting? Tap Skip", tipAbove: true)

        case .finish:
            guard let button = pill("Finish") else { return nil }
            return TutorialFocus(lit: [part(button)], tip: "Tap Finish to stop any time", tipAbove: false)

        case .complete:
            // The badge and its gold dots play first.
            let shown = now - stepStart - Motion.travel * 4
            guard shown > 0, let next = pill("Continue"),
                  let badge = find(in: stage, { $0.accessibilityIdentifier == "newBadges" }) else { return nil }
            bringIntoView(badge)
            // Opening the badge says more than the tip does, so then only the way on is left to say.
            if sawSheet || shown > Self.readTime {
                return TutorialFocus(lit: [part(next), part(badge, Tokens.Radius.card)], tip: "Tap Continue", tipAbove: true)
            }
            return TutorialFocus(lit: [part(badge, Tokens.Radius.card), part(next)], tip: "Your first real workout earns this", tipAbove: false)

        case .openRank:
            guard let tab = find(in: demoTabs.navPill, { $0.accessibilityLabel == "Rank" }),
                  let chart = find(in: stage, { $0.accessibilityIdentifier == "progressChart" }) else { return nil }
            bringIntoView(chart)
            return TutorialFocus(lit: [part(tab), part(chart, Tokens.Radius.card)], tip: "Tap Rank to see your muscles", tipAbove: true)

        case .done:
            guard !letsGoBtn.isHidden, let body = find(in: stage, { $0 is BodyView }), let card = surface(around: body) else { return nil }
            if now - stepStart > Self.readTime + Motion.travel {
                return TutorialFocus(lit: [part(letsGoBtn), part(card, Tokens.Radius.card)], tip: "Tap Let’s go", tipAbove: true)
            }
            return TutorialFocus(lit: [part(card, Tokens.Radius.card), part(letsGoBtn)], x: rect(body).midX, tip: "Every muscle earns a rank", tipAbove: false)
        }
    }

    /// One box of set 1 with its column heading, and the bar whose button comes next.
    private func typingFocus(_ i: Int, tip: String, button: String) -> TutorialFocus? {
        let fields = setOneFields()
        guard fields.count == 3, let key = pill(button), let bar = surface(around: key) else { return nil }
        var box = part(fields[i], Tokens.Radius.inner)
        // A phone too short for both lights the box alone, never half a heading.
        if let heading = heading(over: fields[i]) {
            box = TutorialFocus.Part(rect: box.rect.union(heading).insetBy(dx: -Tokens.Space.s1, dy: -Tokens.Space.s1), radius: box.radius + Tokens.Space.s1)
        }
        return TutorialFocus(lit: [box, part(bar)], tip: tip, tipAbove: false, glides: true)
    }

    private func setOneFields() -> [SunkField] {
        guard let card = exerciseCard() else { return [] }
        return findAll(in: card) { $0 is SunkField && $0.accessibilityLabel?.hasSuffix(", set 1") == true }.compactMap { $0 as? SunkField }
    }

    private func heading(over field: UIView) -> CGRect? {
        guard let card = exerciseCard(), let scroll = scrollView(around: card),
              let row = find(in: card, { $0 is SetColumnHeaderView }) else { return nil }
        let x = rect(field).midX
        let label = findAll(in: row) { $0 is UILabel }.map { rect($0) }.first { $0.minX <= x && x <= $0.maxX }
        let pageTop = rect(scroll).minY + scroll.contentInset.top - Tokens.Space.s4
        return label.flatMap { $0.minY >= pageTop ? $0 : nil }
    }

    /// Scrolls a step's part clear of the bars, with room for its tip. Once per step.
    private func bringIntoView(_ v: UIView) {
        guard !hasScrolled, let scroll = scrollView(around: v) else { return }
        hasScrolled = true
        let room = 2 * Tokens.Size.nav + Tokens.Space.s6
        var r = v.convert(v.bounds, to: scroll)
        r.size.height += room
        scroll.scrollRectToVisible(r, animated: !Motion.isReduced)
    }

    private func exerciseCard() -> UIView? {
        find(in: demoNav.view, { $0 is ExerciseCardView })
    }

    private func pill(_ title: String) -> UIView? {
        find(in: demoNav.view, { $0 is PillButton && $0.accessibilityLabel == title })
    }

    private func surface(around v: UIView) -> UIView? {
        sequence(first: v, next: \.superview).first { $0 is GradientSurfaceView }
    }

    private func scrollView(around v: UIView) -> UIScrollView? {
        sequence(first: v, next: \.superview).first { $0 is UIScrollView } as? UIScrollView
    }

    /// A part to light; without a radius it is a capsule.
    private func part(_ v: UIView, _ radius: CGFloat? = nil) -> TutorialFocus.Part {
        let r = rect(v)
        return TutorialFocus.Part(rect: r, radius: radius ?? r.height / 2)
    }

    /// A view's live on-screen frame in the spotlight's space, on whole pixels so nothing drawn from it shivers.
    private func rect(_ v: UIView) -> CGRect {
        var r = v.convert(v.bounds, to: nil)
        if let pres = v.layer.presentation(), let winLayer = v.window?.layer.presentation() ?? v.window?.layer {
            let live = pres.convert(pres.bounds, to: winLayer)
            if live.width > 0, live.height > 0 { r = live }
        }
        r = spotlight.convert(r, from: nil)
        let scale = max(1, traitCollection.displayScale)
        func snap(_ x: CGFloat) -> CGFloat { (x * scale).rounded() / scale }
        return CGRect(x: snap(r.minX), y: snap(r.minY), width: snap(r.width), height: snap(r.height))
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

    private func updateBars(animated: Bool) {
        let (bar, share) = step.progress
        for i in 0..<Self.barCount {
            guard let track = barFills[i].superview else { continue }
            // A zero multiplier is invalid in Auto Layout, so an empty bar keeps a sliver too thin to see.
            let mult: CGFloat = i < bar ? 1 : (i == bar ? share : 0.0001)
            barWidthConstraints[i].isActive = false
            let c = barFills[i].widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: mult)
            c.isActive = true
            barWidthConstraints[i] = c
        }
        let canGoBack = step.previous != nil
        (canGoBack ? barsFromEdge : barsFromBack).isActive = false
        (canGoBack ? barsFromBack : barsFromEdge).isActive = true
        barsStack.accessibilityLabel = "Tutorial, part \(bar + 1) of \(Self.barCount)"
        if animated {
            Motion.animate(Motion.standard) {
                self.backBtn.alpha = canGoBack ? 1 : 0
                self.topBar.layoutIfNeeded()
            }
        } else {
            backBtn.alpha = canGoBack ? 1 : 0
            topBar.layoutIfNeeded()
        }
    }

    private func showLetsGo() {
        let nav = demoTabs.navPill
        Motion.fade(Motion.fast, animations: { nav.alpha = 0 }, completion: { nav.isHidden = self.step == .done })
        letsGoBtn.isHidden = false
        letsGoBtn.alpha = 0
        letsGoBtn.transform = CGAffineTransform(translationX: 0, y: Tokens.Space.s4)
        Motion.animate(Motion.fast) {
            self.letsGoBtn.alpha = 1
            self.letsGoBtn.transform = .identity
        }
    }

    private func hideLetsGo() {
        let nav = demoTabs.navPill
        nav.isHidden = false
        Motion.fade(Motion.fast, animations: {
            nav.alpha = 1
            self.letsGoBtn.alpha = 0
        }, completion: { self.letsGoBtn.isHidden = self.step != .done })
    }

    private func finishTutorial() {
        guard !isFinishing else { return }
        isFinishing = true
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        Haptics.tap()
        view.endEditing(true)
        tearDown()
        // From the page underneath, so a sheet left open closes too instead of closing alone.
        (presentingViewController ?? self).dismiss(animated: true) {
            TrackStore.shared.endDemo()
        }
    }

    private func tearDown() {
        displayLink?.invalidate()
        displayLink = nil
        guard overlayWindow != nil else { return }
        placeTopBar(in: view)
        overlayWindow?.isHidden = true
        overlayWindow?.rootViewController = nil
        overlayWindow = nil
    }

    // MARK: - Demo Sandbox Data

    /// A new user's empty app. Only the bodyweight is filled in, because ranks need one.
    static func makeDemoTraining(unit: WeightUnit) -> Training {
        var demo = Training.initial
        demo.settings.unit = unit
        demo.settings.bodyweight = 78
        return demo
    }

    /// A bench press without weight never ranks, and the last page must show a rank: then the practice set becomes 60 kg × 8.
    nonisolated static func withRankedChest(_ state: Training) -> Training {
        guard let bodyweight = state.settings.bodyweight, state.sessions.first?.exercises.first?.sets.isEmpty == false,
              !MuscleRanks.compute(state.sessions, bodyweightKg: bodyweight).contains(where: { $0.best != nil }) else { return state }
        var next = state
        next.sessions[0].exercises[0].sets[0].kg = 60
        next.sessions[0].exercises[0].sets[0].reps = 8
        return next
    }
}

// MARK: - Overlay

/// One step's focus, in the spotlight's space.
private struct TutorialFocus: Equatable {
    struct Part: Equatable {
        var rect: CGRect
        var radius: CGFloat
    }

    var lit: [Part]             // undimmed and answering to taps; the tip points at the first
    var x: CGFloat              // where the tip's arrow points
    var tip: String
    var tipAbove: Bool
    var glides: Bool            // slides over from another gliding step instead of fading

    init(lit: [Part], x: CGFloat? = nil, tip: String, tipAbove: Bool, glides: Bool = false) {
        self.lit = lit
        self.x = x ?? lit[0].rect.midX
        self.tip = tip
        self.tipAbove = tipAbove
        self.glides = glides
    }
}

/// Passes every touch the guide doesn't keep down to the app's window.
private final class TutorialOverlayWindow: UIWindow {
    /// A tap on the back button must not take the keyboard away from the app's own boxes.
    override var canBecomeKey: Bool { false }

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

/// Dims everything but the step's parts and shows the step's words. Fades in once those parts hold still,
/// follows them if the page moves, slides between the boxes of one set, and fades out when the step is over.
private final class TutorialSpotlightView: UIView {
    /// The app answers everywhere: a sheet is up, or the step's part is nowhere to be found.
    var isFree = true

    private let dark = UIView()        // the app's scrim, cut open over the lit parts
    private let cut = CAShapeLayer()
    private let shade = UIView()       // extra dark around the tip, so it reads over busy rows
    private let tip = UIView()
    private let tipLabel = makeLabel("", font: Tokens.Font.t16, color: Tokens.Color.bg)
    private let arrowLayer = CAShapeLayer()

    private var shown: TutorialFocus?
    private var waiting: TutorialFocus?
    private var stillFrames = 0
    private var isLeaving = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        dark.frame = bounds
        dark.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dark.backgroundColor = Tokens.Color.scrim
        dark.alpha = 0
        cut.fillRule = .evenOdd
        dark.layer.mask = cut
        addSubview(dark)

        shade.layer.shadowColor = UIColor.black.cgColor
        shade.layer.shadowOpacity = Tokens.Shadow.liftOpacity
        shade.layer.shadowRadius = Tokens.Shadow.liftRadius
        shade.layer.shadowOffset = .zero
        dark.addSubview(shade)

        tip.backgroundColor = Tokens.Color.text
        tip.layer.cornerRadius = Tokens.Radius.inner
        tip.layer.cornerCurve = .continuous
        tip.isUserInteractionEnabled = false
        tip.alpha = 0
        addSubview(tip)
        tip.addSubview(tipLabel)
        NSLayoutConstraint.activate([
            tipLabel.topAnchor.constraint(equalTo: tip.topAnchor, constant: Tokens.Space.s2),
            tipLabel.leadingAnchor.constraint(equalTo: tip.leadingAnchor, constant: Tokens.Space.s3),
            tipLabel.trailingAnchor.constraint(equalTo: tip.trailingAnchor, constant: -Tokens.Space.s3),
        ])
        arrowLayer.fillColor = Tokens.Color.text.cgColor
        tip.layer.addSublayer(arrowLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if isFree || shown?.lit.contains(where: { $0.rect.contains(point) }) == true { return nil }
        return bounds.contains(point) ? self : nil
    }

    // MARK: Frame

    func aim(_ focus: TutorialFocus?) {
        guard let focus else { hide(); return }
        if let old = shown {
            guard focus != old else { return }
            if focus.tip == old.tip {
                shown = focus
                place(focus)
            } else if focus.glides, old.glides {
                glide(to: focus)
            } else {
                hide()
            }
            return
        }
        guard !isLeaving else { return }
        stillFrames = focus == waiting ? stillFrames + 1 : 0
        waiting = focus
        if stillFrames >= 2 { show(focus) }
    }

    private func show(_ focus: TutorialFocus) {
        shown = focus
        waiting = nil
        tip.transform = .identity
        tipLabel.text = focus.tip
        place(focus)
        if !Motion.isReduced { tip.transform = CGAffineTransform(scaleX: Tokens.Size.exitScale, y: Tokens.Size.exitScale) }
        Motion.animate(Motion.fast) { self.tip.transform = .identity }
        Motion.fade(Motion.fast) {
            self.dark.alpha = 1
            self.tip.alpha = 1
        }
        UIAccessibility.post(notification: .announcement, argument: focus.tip)
    }

    private func hide() {
        waiting = nil
        guard shown != nil else { return }
        shown = nil
        isLeaving = true
        Motion.fade(Motion.fast, animations: {
            self.dark.alpha = 0
            self.tip.alpha = 0
        }, completion: { [weak self] in self?.isLeaving = false })
    }

    private func glide(to focus: TutorialFocus) {
        shown = focus
        let before = cut.presentation()?.path ?? cut.path
        tipLabel.text = focus.tip
        Motion.animate(Motion.standard) { self.place(focus) }
        if !Motion.isReduced {
            let slide = CABasicAnimation(keyPath: "path")
            slide.fromValue = before
            slide.duration = Motion.standard
            slide.timingFunction = Motion.caTiming
            cut.add(slide, forKey: "tutorial.glide")
        }
        UIAccessibility.post(notification: .announcement, argument: focus.tip)
    }

    /// Cuts the lit parts out of the scrim and sets the tip beside the first one, never over a lit part.
    private func place(_ focus: TutorialFocus) {
        let gutter = Tokens.Space.s4
        let arrow = Tokens.Space.s2
        let gap = Tokens.Space.s1 + arrow
        let maxW = bounds.width - 2 * gutter
        let text = tipLabel.sizeThatFits(CGSize(width: maxW - 2 * Tokens.Space.s3, height: .greatestFiniteMagnitude))
        let size = CGSize(width: min(maxW, ceil(text.width) + 2 * Tokens.Space.s3), height: ceil(text.height) + 2 * Tokens.Space.s2)
        let x = min(max(gutter, focus.x - size.width / 2), bounds.width - gutter - size.width).rounded()
        let edge = focus.lit[0].rect
        func frame(above: Bool) -> CGRect {
            CGRect(origin: CGPoint(x: x, y: (above ? edge.minY - gap - size.height : edge.maxY + gap).rounded()), size: size)
        }
        func fits(_ r: CGRect) -> Bool {
            r.minY >= safeAreaInsets.top && r.maxY <= bounds.height - gutter && !focus.lit.contains { $0.rect.intersects(r) }
        }
        let above = fits(frame(above: focus.tipAbove)) || !fits(frame(above: !focus.tipAbove)) ? focus.tipAbove : !focus.tipAbove
        tip.frame = frame(above: above)
        shade.frame = tip.frame
        tip.layoutIfNeeded()

        let inset = Tokens.Radius.inner + arrow
        let ax = min(max(inset, focus.x - x), size.width - inset)
        let base = above ? size.height : 0
        let point = UIBezierPath()
        point.move(to: CGPoint(x: ax - arrow, y: base))
        point.addLine(to: CGPoint(x: ax + arrow, y: base))
        point.addLine(to: CGPoint(x: ax, y: above ? base + arrow : -arrow))
        point.close()

        let hole = CGMutablePath()
        hole.addRect(bounds)
        for part in focus.lit {
            hole.addPath(UIBezierPath(roundedRect: part.rect, cornerRadius: min(part.radius, part.rect.height / 2, part.rect.width / 2)).cgPath)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.layer.shadowPath = UIBezierPath(roundedRect: shade.bounds.insetBy(dx: -Tokens.Space.s3, dy: -Tokens.Space.s3), cornerRadius: inset).cgPath
        arrowLayer.path = point.cgPath
        cut.path = hole
        CATransaction.commit()
    }
}
