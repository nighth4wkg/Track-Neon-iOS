import UIKit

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
