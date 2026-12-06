import UIKit

/// Interactive one-time onboarding tutorial using spoofed demo data, spotlight dimming,
/// and guided tap-locks across Home, Workout, Complete, History, Progress, and Rank.
final class TutorialViewController: UIViewController {
    static let seenKey = "track.neon.tutorialSeen"

    private let stepCount = 6
    private let topBar = UIView()
    private var barFills: [UIView] = []
    private var barWidthConstraints: [NSLayoutConstraint] = []
    private let skipBtn = CloseButton()

    private let stageScroll = UIScrollView()
    private let stageStack = UIStackView()
    private let floatingHost = PassthroughHostView()
    private let spotlight = TutorialSpotlightOverlay()

    private var activeTarget: UIView?
    private var activeFocusRectProvider: (() -> CGRect)?
    private var activeTipAbove = false
    private var activeTipText = ""
    private var activeOnTap: (() -> Void)?
    private var activeSwipeView: UIView?
    private var activeSwipeGR: UISwipeGestureRecognizer?

    // Spoofed workout state (never touches TrackStore)
    private var demoSplits = ["Push", "Pull", "Legs"]
    private var demoDoneSets = 12
    private var demoPlannedSets = 15
    private var demoExerciseName = "Bench press"
    private var demoSetupNote: String? = nil

    private weak var workoutSetsLbl: UILabel?
    private weak var workoutProgress: BarView?
    private weak var workoutRowsStack: UIStackView?
    private weak var workoutExNameLbl: UILabel?
    private weak var workoutNoteLbl: UILabel?
    private weak var workoutAddSetBtn: UIButton?
    private weak var workoutMoreBtn: ControlButton?
    private weak var workoutFinishBtn: PillButton?
    private weak var restPillView: UIView?

    private let navPill = NavPillView(items: [
        NavPillView.Item(label: "Home", icon: Tokens.symbol("house", size: Tokens.IconSize.tab, weight: .semibold)),
        NavPillView.Item(label: "History", icon: Tokens.symbol("calendar", size: Tokens.IconSize.tab, weight: .semibold)),
        NavPillView.Item(label: "Progress", icon: Tokens.symbol("chart.bar", size: Tokens.IconSize.tab, weight: .semibold)),
        NavPillView.Item(label: "Rank", icon: Tokens.symbol("medal", size: Tokens.IconSize.tab, weight: .semibold)),
    ])
    private var navPillVisible = false

    init() {
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg

        setupTopBar()
        setupStage()
        setupFloatingAndSpotlight()
        startStep1HomeCreate()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        refreshSpotlightFrames()
    }

    // MARK: - Chrome

    private func setupTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)

        let barsStack = UIStackView()
        barsStack.axis = .horizontal
        barsStack.distribution = .fillEqually
        barsStack.spacing = Tokens.Space.s1
        barsStack.translatesAutoresizingMaskIntoConstraints = false

        for _ in 0..<stepCount {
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
            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Tokens.Space.s1),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Tokens.Space.s4),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Tokens.Space.s4),
            topBar.heightAnchor.constraint(equalToConstant: Tokens.Size.control),
            barsStack.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            barsStack.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            barsStack.trailingAnchor.constraint(equalTo: skipBtn.leadingAnchor, constant: -Tokens.Space.s3),
            skipBtn.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            skipBtn.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
        ])
    }

    private func setupStage() {
        stageScroll.translatesAutoresizingMaskIntoConstraints = false
        stageScroll.showsVerticalScrollIndicator = false
        stageScroll.isScrollEnabled = false
        view.addSubview(stageScroll)

        stageStack.axis = .vertical
        stageStack.spacing = 0
        stageStack.translatesAutoresizingMaskIntoConstraints = false
        stageScroll.addSubview(stageStack)

        NSLayoutConstraint.activate([
            stageScroll.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: Tokens.Space.s1),
            stageScroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stageScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stageScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stageStack.topAnchor.constraint(equalTo: stageScroll.contentLayoutGuide.topAnchor, constant: Tokens.Space.s2),
            stageStack.bottomAnchor.constraint(equalTo: stageScroll.contentLayoutGuide.bottomAnchor, constant: -(Tokens.Size.nav + 3 * Tokens.Space.s4)),
            stageStack.leadingAnchor.constraint(equalTo: stageScroll.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            stageStack.trailingAnchor.constraint(equalTo: stageScroll.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),
        ])
    }

    private func setupFloatingAndSpotlight() {
        floatingHost.translatesAutoresizingMaskIntoConstraints = false
        floatingHost.isUserInteractionEnabled = true
        floatingHost.backgroundColor = .clear
        view.addSubview(floatingHost)

        spotlight.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spotlight)

        // Keep topBar above spotlight so Skip is always tappable and un-dimmed
        view.bringSubviewToFront(topBar)

        NSLayoutConstraint.activate([
            floatingHost.topAnchor.constraint(equalTo: view.topAnchor),
            floatingHost.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            floatingHost.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            floatingHost.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            spotlight.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            spotlight.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            spotlight.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            spotlight.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    private func setProgress(step: Int, fraction: CGFloat) {
        for i in 0..<stepCount {
            let target: CGFloat = i < step ? 1.0 : (i == step ? max(0.0001, fraction) : 0.0001)
            guard let track = barFills[i].superview else { continue }
            barWidthConstraints[i].isActive = false
            let next = barFills[i].widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: target)
            next.isActive = true
            barWidthConstraints[i] = next
        }
        Motion.animate(Motion.fast) { self.topBar.layoutIfNeeded() }
    }

    // MARK: - Spotlight Targeting

    private func clearTarget() {
        if let gr = activeSwipeGR, let sv = activeSwipeView {
            sv.removeGestureRecognizer(gr)
        }
        activeSwipeGR = nil
        activeSwipeView = nil
        activeTarget = nil
        activeFocusRectProvider = nil
        activeOnTap = nil
        spotlight.clear()
    }

    private func aim(
        target: UIView,
        focusView: UIView? = nil,
        tip: String,
        tipAbove: Bool = false,
        onTap: (() -> Void)? = nil
    ) {
        clearTarget()
        activeTarget = target
        activeTipText = tip
        activeTipAbove = tipAbove
        activeOnTap = onTap
        let focus = focusView ?? target
        activeFocusRectProvider = { [weak self, weak focus] in
            guard let self, let focus else { return .zero }
            return focus.convert(focus.bounds, to: self.spotlight)
        }

        spotlight.passthroughProvider = { [weak self, weak target] point in
            guard let self, let target else { return false }
            let rect = target.convert(target.bounds, to: self.spotlight).insetBy(dx: -8, dy: -8)
            return rect.contains(point)
        }

        view.layoutIfNeeded()
        refreshSpotlightFrames()
    }

    private func refreshSpotlightFrames() {
        guard let target = activeTarget, let provider = activeFocusRectProvider else { return }
        let targetRect = target.convert(target.bounds, to: spotlight)
        let focusRect = provider()
        guard targetRect.width > 0, targetRect.height > 0 else { return }
        spotlight.update(
            focusRect: focusRect,
            targetRect: targetRect,
            tip: activeTipText,
            tipAbove: activeTipAbove
        )
    }

    private func swapStage(_ build: () -> Void) {
        stageStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        build()
        stageScroll.setContentOffset(.zero, animated: false)
        view.layoutIfNeeded()
        if !Motion.isReduced {
            stageStack.alpha = 0
            Motion.fade(Motion.fast) { self.stageStack.alpha = 1 }
        }
    }

    private func finishTutorial() {
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        Haptics.tap()
        dismiss(animated: true)
    }

    // MARK: - Step 1: Home -> Create Split

    private func startStep1HomeCreate() {
        setProgress(step: 0, fraction: 0.35)
        showNavPill(selected: 0)
        var plusBtnRef: ControlButton!
        var splitsCardRef: UIView!
        swapStage {
            let refs = buildDemoHome(highlightNewSplit: false)
            plusBtnRef = refs.plusBtn
            splitsCardRef = refs.splitsSection
        }
        plusBtnRef.addAction(UIAction { [weak self] _ in
            Haptics.tap()
            self?.presentDemoNewSplitSheet()
        }, for: .touchUpInside)
        aim(target: plusBtnRef, focusView: splitsCardRef, tip: "Tap + to create a split", tipAbove: true)
    }

    private func presentDemoNewSplitSheet() {
        setProgress(step: 0, fraction: 0.75)
        clearTarget()
        hideNavPill()

        let sheet = GradientSurfaceView(kind: .sheet, radius: Tokens.Radius.sheet)
        sheet.translatesAutoresizingMaskIntoConstraints = false
        let sStack = UIStackView()
        sStack.axis = .vertical
        sStack.spacing = Tokens.Space.s3
        sStack.translatesAutoresizingMaskIntoConstraints = false
        sheet.addSubview(sStack)

        let titleLbl = makeLabel("New split", font: Tokens.Font.t20)
        let field = SunkWellView(radius: Tokens.Radius.inner)
        field.heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
        let fieldLbl = makeLabel("Push A", font: Tokens.Font.t16, color: Tokens.Color.text)
        fieldLbl.translatesAutoresizingMaskIntoConstraints = false
        field.addSubview(fieldLbl)
        NSLayoutConstraint.activate([
            fieldLbl.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: Tokens.Size.padField),
            fieldLbl.centerYAnchor.constraint(equalTo: field.centerYAnchor),
        ])

        let createBtn = PillButton(style: .primary, title: "Create")
        sStack.addArrangedSubview(titleLbl)
        sStack.addArrangedSubview(field)
        sStack.addArrangedSubview(createBtn)

        floatingHost.addSubview(sheet)
        NSLayoutConstraint.activate([
            sheet.leadingAnchor.constraint(equalTo: floatingHost.leadingAnchor, constant: Tokens.Space.s2),
            sheet.trailingAnchor.constraint(equalTo: floatingHost.trailingAnchor, constant: -Tokens.Space.s2),
            sheet.bottomAnchor.constraint(equalTo: floatingHost.safeAreaLayoutGuide.bottomAnchor, constant: -Tokens.Space.s2),
            sStack.topAnchor.constraint(equalTo: sheet.topAnchor, constant: Tokens.Space.s4),
            sStack.bottomAnchor.constraint(equalTo: sheet.bottomAnchor, constant: -Tokens.Space.s4),
            sStack.leadingAnchor.constraint(equalTo: sheet.leadingAnchor, constant: Tokens.Space.s4),
            sStack.trailingAnchor.constraint(equalTo: sheet.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        sheet.transform = CGAffineTransform(translationX: 0, y: 120)
        sheet.alpha = 0
        view.layoutIfNeeded()
        Motion.animate(Motion.fast) {
            sheet.transform = .identity
            sheet.alpha = 1
        } completion: { [weak self, weak sheet, weak createBtn] in
            guard let self, let sheet, let createBtn else { return }
            self.aim(target: createBtn, focusView: sheet, tip: "Tap Create to add your split", tipAbove: true)
        }

        createBtn.addAction(UIAction { [weak self, weak sheet] _ in
            guard let self else { return }
            Haptics.tap()
            self.demoSplits.insert("Push A", at: 0)
            self.clearTarget()
            Motion.animate(Motion.fast) {
                sheet?.transform = CGAffineTransform(translationX: 0, y: 120)
                sheet?.alpha = 0
            } completion: {
                sheet?.removeFromSuperview()
                self.startStep2HomeStartWorkout()
            }
        }, for: .touchUpInside)
    }

    // MARK: - Step 2: Start Workout & Log a Set

    private func startStep2HomeStartWorkout() {
        setProgress(step: 1, fraction: 0.35)
        showNavPill(selected: 0)
        var startBtnRef: PillButton!
        var upNextCardRef: UIView!
        swapStage {
            let refs = buildDemoHome(highlightNewSplit: true)
            startBtnRef = refs.startBtn
            upNextCardRef = refs.upNextCard
        }
        startBtnRef.addAction(UIAction { [weak self] _ in
            Haptics.tap()
            self?.enterDemoWorkout()
        }, for: .touchUpInside)
        aim(target: startBtnRef, focusView: upNextCardRef, tip: "Tap Start workout to begin", tipAbove: false)
    }

    private func enterDemoWorkout() {
        setProgress(step: 1, fraction: 0.75)
        hideNavPill()
        var set2Check: UIButton!
        var set2Row: UIView!
        swapStage {
            let refs = buildDemoWorkout()
            set2Check = refs.set2Check
            set2Row = refs.set2Row
        }
        set2Check.addAction(UIAction { [weak self, weak set2Check, weak set2Row] _ in
            guard let self, let set2Check, let set2Row else { return }
            Haptics.tap()
            self.markDemoSetDone(button: set2Check, row: set2Row)
            self.demoDoneSets += 1
            self.updateWorkoutHeader()
            self.showDemoRestPill()
            self.setProgress(step: 1, fraction: 1.0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.startStep3AddSet()
            }
        }, for: .touchUpInside)
        aim(target: set2Check, focusView: set2Row, tip: "Tap ✓ to log a set & start rest", tipAbove: false)
    }

    // MARK: - Step 3: Add Set, Delete Set, Swap Exercise

    private func startStep3AddSet() {
        setProgress(step: 2, fraction: 0.3)
        guard let addBtn = workoutAddSetBtn else { startStep4Finish(); return }
        addBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.tap()
            self.demoPlannedSets += 1
            self.updateWorkoutHeader()
            let row4 = self.makeDemoSetRow(num: 4, kg: "75", reps: "9", rir: "2", done: false, current: false)
            self.workoutRowsStack?.addArrangedSubview(row4.row)
            self.view.layoutIfNeeded()
            Motion.popIn(row4.row)
            self.startStep3DeleteSet()
        }, for: .touchUpInside)
        aim(target: addBtn, focusView: addBtn, tip: "Tap + Add set to add another", tipAbove: true)
    }

    private func startStep3DeleteSet() {
        setProgress(step: 2, fraction: 0.65)
        guard let rows = workoutRowsStack, rows.arrangedSubviews.count >= 3 else {
            startStep3SwapExercise()
            return
        }
        let row3 = rows.arrangedSubviews[2]
        aim(target: row3, focusView: row3, tip: "Swipe left on set 3 to delete", tipAbove: true)

        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(handleDemoDeleteSwipe(_:)))
        swipe.direction = .left
        row3.addGestureRecognizer(swipe)
        activeSwipeView = row3
        activeSwipeGR = swipe
    }

    @objc private func handleDemoDeleteSwipe(_ gr: UISwipeGestureRecognizer) {
        guard let row3 = gr.view else { return }
        Haptics.tap()
        clearTarget()

        // Reveal red trash/X button in-place at trailing edge
        let delBtn = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.medium, weight: .bold), flat: false, color: Tokens.Color.red)
        delBtn.translatesAutoresizingMaskIntoConstraints = false
        row3.addSubview(delBtn)
        NSLayoutConstraint.activate([
            delBtn.trailingAnchor.constraint(equalTo: row3.trailingAnchor),
            delBtn.centerYAnchor.constraint(equalTo: row3.centerYAnchor),
        ])
        view.layoutIfNeeded()
        Motion.popIn(delBtn)

        delBtn.addAction(UIAction { [weak self, weak row3] _ in
            guard let self, let row3 else { return }
            Haptics.tap()
            self.demoPlannedSets -= 1
            self.updateWorkoutHeader()
            self.clearTarget()
            Motion.animate(Motion.fast) {
                row3.alpha = 0
                row3.isHidden = true
                self.view.layoutIfNeeded()
            } completion: {
                row3.removeFromSuperview()
                self.startStep3SwapExercise()
            }
        }, for: .touchUpInside)

        aim(target: delBtn, focusView: row3, tip: "Tap ✕ to delete the set", tipAbove: true)
    }

    private func startStep3SwapExercise() {
        setProgress(step: 2, fraction: 0.9)
        guard let moreBtn = workoutMoreBtn else { startStep4Finish(); return }
        moreBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.tap()
            self.demoExerciseName = "Incline bench press"
            self.demoSetupNote = "Seat 4 · 1s pause"
            UIView.transition(with: self.stageStack, duration: Motion.fast, options: [.transitionCrossDissolve]) {
                self.workoutExNameLbl?.text = self.demoExerciseName
                self.workoutNoteLbl?.text = "Seat 4 · 1s pause"
                self.workoutNoteLbl?.isHidden = false
            }
            self.setProgress(step: 2, fraction: 1.0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                self?.startStep4Finish()
            }
        }, for: .touchUpInside)
        aim(target: moreBtn, focusView: moreBtn, tip: "Tap ··· to swap or pin a setup note", tipAbove: false)
    }

    // MARK: - Step 4: Finish -> Complete

    private func startStep4Finish() {
        setProgress(step: 3, fraction: 0.4)
        guard let finishBtn = workoutFinishBtn else { startStep5TabsTour(); return }
        finishBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.tap()
            self.hideDemoRestPill()
            self.showDemoComplete()
        }, for: .touchUpInside)
        aim(target: finishBtn, focusView: finishBtn, tip: "Tap Finish to complete & earn XP", tipAbove: false)
    }

    private func showDemoComplete() {
        setProgress(step: 3, fraction: 0.85)
        var continueBtn: PillButton!
        var xpCard: UIView!
        swapStage {
            stageStack.addArrangedSubview(makeLabel("Workout complete", font: Tokens.Font.t14, color: Tokens.Color.muted))
            stageStack.addArrangedSubview(makeLabel("Nice workout!", font: Tokens.Font.t32))
            stageStack.addArrangedSubview(makeLabel("\(demoSplits.first ?? "Push")\(Format.dot)Today", font: Tokens.Font.t14, color: Tokens.Color.muted))
            stageStack.addArrangedSubview(spacer(Tokens.Space.s4))

            let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            let ring = RingView(size: Tokens.RingSpec.levelSize, stroke: Tokens.RingSpec.levelStroke, value: 0.72)
            let lvlStack = UIStackView(arrangedSubviews: [
                makeLabel("Level", font: Tokens.Font.t12, color: Tokens.Color.muted),
                makeLabel("4", font: Tokens.Font.t28),
            ])
            lvlStack.axis = .vertical; lvlStack.alignment = .center; lvlStack.translatesAutoresizingMaskIntoConstraints = false
            ring.addSubview(lvlStack)
            NSLayoutConstraint.activate([
                lvlStack.centerXAnchor.constraint(equalTo: ring.centerXAnchor),
                lvlStack.centerYAnchor.constraint(equalTo: ring.centerYAnchor),
            ])
            let xpTitle = UIStackView(arrangedSubviews: [
                makeLabel("+80 XP", font: Tokens.Font.t28, color: Tokens.Color.green),
                BadgeLabel(text: "Level up"),
                UIView(),
            ])
            xpTitle.axis = .horizontal; xpTitle.alignment = .center; xpTitle.spacing = Tokens.Space.s2
            let xpCol = UIStackView(arrangedSubviews: [xpTitle, makeLabel("70 XP to Level 5", font: Tokens.Font.t14, color: Tokens.Color.muted)])
            xpCol.axis = .vertical; xpCol.spacing = Tokens.Space.s1
            let xpRow = UIStackView(arrangedSubviews: [ring, xpCol])
            xpRow.axis = .horizontal; xpRow.alignment = .center; xpRow.spacing = Tokens.Space.s4
            xpRow.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(xpRow)
            NSLayoutConstraint.activate([
                xpRow.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s4),
                xpRow.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
                xpRow.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
                xpRow.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
            ])
            stageStack.addArrangedSubview(card)
            xpCard = card

            stageStack.addArrangedSubview(spacer(Tokens.Space.s3))
            stageStack.addArrangedSubview(makeStatGrid([("Duration", "42 min"), ("Volume", "8.4k kg"), ("Sets", "\(demoDoneSets)"), ("Streak", "4 wk")]))

            stageStack.addArrangedSubview(spacer(Tokens.Space.s4))
            let btn = PillButton(style: .primary, title: "Continue")
            stageStack.addArrangedSubview(btn)
            continueBtn = btn
        }
        continueBtn.addAction(UIAction { [weak self] _ in
            Haptics.tap()
            self?.startStep5TabsTour()
        }, for: .touchUpInside)
        aim(target: continueBtn, focusView: xpCard, tip: "Tap Continue to explore tabs", tipAbove: true)
    }

    // MARK: - Step 5 & 6: Tabs Tour (History -> Progress -> Rank -> Let's go)

    private func startStep5TabsTour() {
        setProgress(step: 4, fraction: 0.25)
        showNavPill(selected: 0)
        swapStage { _ = buildDemoHome(highlightNewSplit: true) }
        guideNavTab(index: 1, tip: "History · calendar & past workouts") { [weak self] in
            guard let self else { return }
            self.setProgress(step: 4, fraction: 0.6)
            self.navPill.setSelected(1, animated: true)
            self.swapStage { self.buildDemoHistory() }
            self.guideNavTab(index: 2, tip: "Progress · weekly volume & PRs") { [weak self] in
                guard let self else { return }
                self.setProgress(step: 4, fraction: 1.0)
                self.navPill.setSelected(2, animated: true)
                self.swapStage { self.buildDemoProgress() }
                self.guideNavTab(index: 3, tip: "Rank · muscle strength tiers") { [weak self] in
                    guard let self else { return }
                    self.setProgress(step: 5, fraction: 0.7)
                    self.navPill.setSelected(3, animated: true)
                    self.swapStage { self.buildDemoRank() }
                    self.startStep6LetsGo()
                }
            }
        }
    }

    private func guideNavTab(index: Int, tip: String, onSelect: @escaping () -> Void) {
        navPill.onSelect = { [weak self] picked in
            guard picked == index else { return }
            self?.navPill.onSelect = nil
            onSelect()
        }
        aim(target: navPill, focusView: navPill, tip: tip, tipAbove: true)
    }

    private func startStep6LetsGo() {
        hideNavPill()
        let dockBtn = PillButton(style: .primary, title: "Let’s go")
        dockBtn.translatesAutoresizingMaskIntoConstraints = false
        floatingHost.addSubview(dockBtn)
        NSLayoutConstraint.activate([
            dockBtn.leadingAnchor.constraint(equalTo: floatingHost.leadingAnchor, constant: Tokens.Space.s4),
            dockBtn.trailingAnchor.constraint(equalTo: floatingHost.trailingAnchor, constant: -Tokens.Space.s4),
            dockBtn.bottomAnchor.constraint(equalTo: floatingHost.safeAreaLayoutGuide.bottomAnchor, constant: -Tokens.Space.s4),
        ])
        dockBtn.addAction(UIAction { [weak self] _ in
            self?.setProgress(step: 5, fraction: 1.0)
            self?.finishTutorial()
        }, for: .touchUpInside)
        view.layoutIfNeeded()
        aim(target: dockBtn, focusView: dockBtn, tip: "You’re all set — tap Let’s go", tipAbove: true)
    }

    // MARK: - Demo Screen Builders

    private func buildDemoHome(highlightNewSplit: Bool) -> (plusBtn: ControlButton, splitsSection: UIView, startBtn: PillButton, upNextCard: UIView) {
        let settingsBtn = ControlButton(icon: Tokens.symbol("gearshape", size: Tokens.IconSize.regular))
        settingsBtn.isUserInteractionEnabled = false
        let brand = UIStackView(arrangedSubviews: [TrackMarkView(), makeLabel("track", font: Tokens.Font.t20), UIView(), settingsBtn])
        brand.axis = .horizontal; brand.alignment = .center; brand.spacing = Tokens.Space.s2
        stageStack.addArrangedSubview(brand)
        stageStack.addArrangedSubview(spacer(Tokens.Space.s2))
        stageStack.addArrangedSubview(makeLabel(Format.longDay(nowMs()), font: Tokens.Font.t14, color: Tokens.Color.muted))
        stageStack.addArrangedSubview(makeLabel("Ready to train", font: Tokens.Font.t32))
        stageStack.addArrangedSubview(spacer(Tokens.Space.s4))

        let upNext = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let uStack = UIStackView(); uStack.axis = .vertical; uStack.spacing = Tokens.Space.s4; uStack.translatesAutoresizingMaskIntoConstraints = false
        upNext.addSubview(uStack)
        NSLayoutConstraint.activate([
            uStack.topAnchor.constraint(equalTo: upNext.topAnchor, constant: Tokens.Space.s4),
            uStack.bottomAnchor.constraint(equalTo: upNext.bottomAnchor, constant: -Tokens.Space.s4),
            uStack.leadingAnchor.constraint(equalTo: upNext.leadingAnchor, constant: Tokens.Space.s4),
            uStack.trailingAnchor.constraint(equalTo: upNext.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        let ring = RingView(size: Tokens.RingSpec.weekSize, stroke: Tokens.RingSpec.weekStroke, value: 0.75)
        let countAttr = NSMutableAttributedString(string: "3", attributes: [.font: Tokens.Font.t28, .foregroundColor: Tokens.Color.text])
        countAttr.append(NSAttributedString(string: "/4", attributes: [.font: Tokens.Font.t14, .foregroundColor: Tokens.Color.muted]))
        let countLbl = UILabel()
        countLbl.attributedText = countAttr
        let ringStack = UIStackView(arrangedSubviews: [countLbl, makeLabel("week", font: Tokens.Font.t12, color: Tokens.Color.muted)])
        ringStack.axis = .vertical; ringStack.alignment = .center; ringStack.spacing = 0; ringStack.translatesAutoresizingMaskIntoConstraints = false
        ring.addSubview(ringStack)
        NSLayoutConstraint.activate([
            ringStack.centerXAnchor.constraint(equalTo: ring.centerXAnchor),
            ringStack.centerYAnchor.constraint(equalTo: ring.centerYAnchor),
        ])
        let nextName = demoSplits.first ?? "Push"
        let info = UIStackView(arrangedSubviews: [
            makeLabel("Up next", font: Tokens.Font.t14, color: Tokens.Color.muted),
            makeLabel(nextName, font: Tokens.Font.t20),
            makeLabel("5 exercises\(Format.dot)15 sets", font: Tokens.Font.t14, color: Tokens.Color.muted),
            makeLabel("2 days ago", font: Tokens.Font.t14, color: Tokens.Color.muted),
        ])
        info.axis = .vertical; info.spacing = Tokens.Space.s1
        let topRow = UIStackView(arrangedSubviews: [ring, info])
        topRow.axis = .horizontal; topRow.alignment = .center; topRow.spacing = Tokens.Space.s4
        uStack.addArrangedSubview(topRow)

        let startBtn = PillButton(style: .primary, title: "Start workout", icon: Tokens.symbol("play.fill", size: Tokens.IconSize.small))
        uStack.addArrangedSubview(startBtn)
        stageStack.addArrangedSubview(upNext)

        stageStack.addArrangedSubview(spacer(Tokens.Space.s6))
        let splitsSection = UIStackView(); splitsSection.axis = .vertical; splitsSection.spacing = Tokens.Space.s3
        let arrBtn = ControlButton(icon: Tokens.symbol("arrow.up.arrow.down", size: Tokens.IconSize.medium))
        arrBtn.isUserInteractionEnabled = false
        let plusBtn = ControlButton(icon: Tokens.symbol("plus", size: Tokens.IconSize.medium))
        let pair = UIStackView(arrangedSubviews: [arrBtn, plusBtn])
        pair.axis = .horizontal; pair.spacing = Tokens.Space.s1
        let sHead = UIStackView(arrangedSubviews: [makeLabel("Your splits", font: Tokens.Font.t20), UIView(), pair])
        sHead.axis = .horizontal; sHead.alignment = .center
        splitsSection.addArrangedSubview(sHead)

        for (i, name) in demoSplits.prefix(3).enumerated() {
            let c = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            let row = ListRowButton(title: name, subtitle: "5 exercises\(Format.dot)15 sets", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
            row.isUserInteractionEnabled = false
            row.translatesAutoresizingMaskIntoConstraints = false
            c.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: c.topAnchor), row.bottomAnchor.constraint(equalTo: c.bottomAnchor),
                row.leadingAnchor.constraint(equalTo: c.leadingAnchor), row.trailingAnchor.constraint(equalTo: c.trailingAnchor),
            ])
            if highlightNewSplit && i == 0 {
                c.layer.borderWidth = 1.5
                c.layer.borderColor = Tokens.Color.green.withAlphaComponent(0.45).cgColor
            }
            splitsSection.addArrangedSubview(c)
        }
        stageStack.addArrangedSubview(splitsSection)
        return (plusBtn, splitsSection, startBtn, upNext)
    }

    private func buildDemoWorkout() -> (set2Check: UIButton, set2Row: UIView) {
        let setsLbl = makeLabel("\(demoDoneSets)/\(demoPlannedSets) sets\(Format.dot)38:00", font: Tokens.Font.t14Num, color: Tokens.Color.muted)
        workoutSetsLbl = setsLbl
        let titleCol = UIStackView(arrangedSubviews: [makeLabel(demoSplits.first ?? "Push", font: Tokens.Font.t16), setsLbl])
        titleCol.axis = .vertical; titleCol.alignment = .center; titleCol.spacing = Tokens.Space.tight

        let finishBtn = PillButton(style: .primaryCompact, title: "Finish")
        workoutFinishBtn = finishBtn

        let head = UIStackView(arrangedSubviews: [
            ControlButton(icon: Tokens.symbol("chevron.left", size: Tokens.IconSize.medium)),
            UIView(),
            titleCol,
            UIView(),
            finishBtn,
        ])
        head.axis = .horizontal; head.alignment = .center
        stageStack.addArrangedSubview(head)

        stageStack.addArrangedSubview(spacer(Tokens.Space.s3))
        let prog = BarView(value: CGFloat(demoDoneSets) / CGFloat(demoPlannedSets))
        workoutProgress = prog
        stageStack.addArrangedSubview(prog)

        stageStack.addArrangedSubview(spacer(Tokens.Space.s4))
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let cStack = UIStackView(); cStack.axis = .vertical; cStack.spacing = Tokens.Space.s2; cStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(cStack)
        NSLayoutConstraint.activate([
            cStack.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s4),
            cStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
            cStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
            cStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        let exName = makeLabel(demoExerciseName, font: Tokens.Font.t20)
        workoutExNameLbl = exName
        let moreBtn = ControlButton(icon: Tokens.symbol("ellipsis", size: Tokens.IconSize.medium), flat: true)
        workoutMoreBtn = moreBtn
        let exHead = UIStackView(arrangedSubviews: [exName, UIView(), moreBtn])
        exHead.axis = .horizontal; exHead.alignment = .center
        cStack.addArrangedSubview(exHead)
        cStack.addArrangedSubview(makeLabel("Chest\(Format.dot)Rest 2:00", font: Tokens.Font.t14, color: Tokens.Color.muted))

        let noteLbl = makeLabel("", font: .systemFont(ofSize: 12, weight: .regular), color: UIColor.white.withAlphaComponent(0.62))
        noteLbl.isHidden = true
        workoutNoteLbl = noteLbl
        cStack.addArrangedSubview(noteLbl)

        cStack.addArrangedSubview(spacer(Tokens.Space.s2))
        let cols = UIStackView(arrangedSubviews: ["Set", "kg", "Reps", "RIR", "Done"].map {
            let l = makeLabel($0, font: Tokens.Font.t12, color: Tokens.Color.muted); l.textAlignment = .center; return l
        })
        cols.axis = .horizontal; cols.distribution = .fillEqually
        cStack.addArrangedSubview(cols)

        let rows = UIStackView(); rows.axis = .vertical; rows.spacing = Tokens.Space.s2
        workoutRowsStack = rows
        let r1 = makeDemoSetRow(num: 1, kg: "75", reps: "9", rir: "2", done: true, current: false)
        let r2 = makeDemoSetRow(num: 2, kg: "75", reps: "9", rir: "2", done: false, current: true)
        let r3 = makeDemoSetRow(num: 3, kg: "75", reps: "9", rir: "2", done: false, current: false)
        rows.addArrangedSubview(r1.row)
        rows.addArrangedSubview(r2.row)
        rows.addArrangedSubview(r3.row)
        cStack.addArrangedSubview(rows)

        let addBtn = UIButton(type: .system)
        addBtn.setImage(Tokens.symbol("plus", size: Tokens.IconSize.small, weight: .semibold), for: .normal)
        addBtn.setTitle(" Add set", for: .normal)
        addBtn.titleLabel?.font = Tokens.Font.t14Strong
        addBtn.tintColor = Tokens.Color.green
        addBtn.heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
        workoutAddSetBtn = addBtn
        cStack.addArrangedSubview(addBtn)

        stageStack.addArrangedSubview(card)
        return (r2.check, r2.row)
    }

    private func makeDemoSetRow(num: Int, kg: String, reps: String, rir: String, done: Bool, current: Bool) -> (row: UIView, check: UIButton) {
        let numLbl = makeLabel("\(num)", font: Tokens.Font.t16, color: current ? Tokens.Color.green : Tokens.Color.text)
        numLbl.textAlignment = .center
        func box(_ text: String) -> UIView {
            let w = SunkWellView(radius: Tokens.Radius.inner)
            w.heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
            let l = makeLabel(text, font: Tokens.Font.t16Num); l.textAlignment = .center; l.translatesAutoresizingMaskIntoConstraints = false
            w.addSubview(l)
            NSLayoutConstraint.activate([l.centerXAnchor.constraint(equalTo: w.centerXAnchor), l.centerYAnchor.constraint(equalTo: w.centerYAnchor)])
            return w
        }
        let checkWrap = UIView()
        let check = UIButton(type: .system)
        check.setImage(Tokens.symbol("checkmark", size: Tokens.IconSize.medium, weight: .bold), for: .normal)
        check.tintColor = done ? Tokens.Color.onGreen : Tokens.Color.muted
        check.backgroundColor = done ? Tokens.Color.green : Tokens.Color.controlBot
        check.layer.cornerRadius = Tokens.Size.control / 2
        check.layer.cornerCurve = .continuous
        check.translatesAutoresizingMaskIntoConstraints = false
        checkWrap.addSubview(check)
        NSLayoutConstraint.activate([
            check.widthAnchor.constraint(equalToConstant: Tokens.Size.control),
            check.heightAnchor.constraint(equalToConstant: Tokens.Size.control),
            check.centerXAnchor.constraint(equalTo: checkWrap.centerXAnchor),
            check.centerYAnchor.constraint(equalTo: checkWrap.centerYAnchor),
            checkWrap.heightAnchor.constraint(equalToConstant: Tokens.Size.control),
        ])
        let row = UIStackView(arrangedSubviews: [numLbl, box(kg), box(reps), box(rir), checkWrap])
        row.axis = .horizontal; row.alignment = .center; row.spacing = Tokens.Space.s2; row.distribution = .fillEqually
        return (row, check)
    }

    private func markDemoSetDone(button: UIButton, row: UIView) {
        button.backgroundColor = Tokens.Color.green
        button.tintColor = Tokens.Color.onGreen
        Motion.popIn(button)
    }

    private func updateWorkoutHeader() {
        workoutSetsLbl?.text = "\(demoDoneSets)/\(demoPlannedSets) sets\(Format.dot)38:00"
        workoutProgress?.setValue(CGFloat(demoDoneSets) / CGFloat(max(1, demoPlannedSets)), animated: true)
    }

    private func showDemoRestPill() {
        guard restPillView == nil else { return }
        let pill = GradientSurfaceView(kind: .float, circular: true)
        pill.translatesAutoresizingMaskIntoConstraints = false
        let ring = RingView(size: Tokens.RingSpec.restSize, stroke: Tokens.RingSpec.restStroke, value: 0.92)
        let row = UIStackView(arrangedSubviews: [
            ring,
            makeLabel("2:00", font: Tokens.Font.t20Num),
            UIView(),
            makeLabel("−15s", font: Tokens.Font.t14Strong, color: Tokens.Color.muted),
            makeLabel("+15s", font: Tokens.Font.t14Strong, color: Tokens.Color.muted),
            PillButton(style: .primaryCompact, title: "Skip"),
        ])
        row.axis = .horizontal; row.alignment = .center; row.spacing = Tokens.Space.s3; row.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(row)
        floatingHost.addSubview(pill)
        NSLayoutConstraint.activate([
            pill.leadingAnchor.constraint(equalTo: floatingHost.leadingAnchor, constant: Tokens.Space.s4),
            pill.trailingAnchor.constraint(equalTo: floatingHost.trailingAnchor, constant: -Tokens.Space.s4),
            pill.bottomAnchor.constraint(equalTo: floatingHost.safeAreaLayoutGuide.bottomAnchor, constant: -Tokens.Space.s3),
            pill.heightAnchor.constraint(equalToConstant: Tokens.Size.nav),
            row.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: Tokens.Space.s3),
            row.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -Tokens.Space.s3),
            row.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
        ])
        restPillView = pill
        pill.transform = CGAffineTransform(translationX: 0, y: 80)
        pill.alpha = 0
        view.layoutIfNeeded()
        Motion.animate(Motion.standard) {
            pill.transform = .identity
            pill.alpha = 1
        }
    }

    private func hideDemoRestPill() {
        guard let pill = restPillView else { return }
        restPillView = nil
        Motion.animate(Motion.fast) {
            pill.transform = CGAffineTransform(translationX: 0, y: 80)
            pill.alpha = 0
        } completion: { pill.removeFromSuperview() }
    }

    private func buildDemoHistory() {
        stageStack.addArrangedSubview(makeLabel("History", font: Tokens.Font.t32))
        stageStack.addArrangedSubview(spacer(Tokens.Space.s3))
        let calCard = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let calStack = UIStackView(); calStack.axis = .vertical; calStack.spacing = Tokens.Space.s2; calStack.translatesAutoresizingMaskIntoConstraints = false
        calCard.addSubview(calStack)
        NSLayoutConstraint.activate([
            calStack.topAnchor.constraint(equalTo: calCard.topAnchor, constant: Tokens.Space.s4),
            calStack.bottomAnchor.constraint(equalTo: calCard.bottomAnchor, constant: -Tokens.Space.s4),
            calStack.leadingAnchor.constraint(equalTo: calCard.leadingAnchor, constant: Tokens.Space.s4),
            calStack.trailingAnchor.constraint(equalTo: calCard.trailingAnchor, constant: -Tokens.Space.s4),
        ])
        calStack.addArrangedSubview(makeLabel(Format.monthYear(Date()), font: Tokens.Font.t16))
        let wd = UIStackView(arrangedSubviews: ["M", "T", "W", "T", "F", "S", "S"].map {
            let l = makeLabel($0, font: Tokens.Font.t12, color: Tokens.Color.muted); l.textAlignment = .center; return l
        })
        wd.axis = .horizontal; wd.distribution = .fillEqually
        calStack.addArrangedSubview(wd)
        let trained: Set<Int> = [2, 4, 6, 9, 11, 13, 16, 18]
        for w in 0..<3 {
            let r = UIStackView(); r.axis = .horizontal; r.distribution = .fillEqually
            for c in 1...7 {
                let d = w * 7 + c
                let col = UIStackView(); col.axis = .vertical; col.alignment = .center; col.spacing = 3
                col.addArrangedSubview(makeLabel("\(d)", font: Tokens.Font.t14Num, color: trained.contains(d) ? Tokens.Color.text : Tokens.Color.muted))
                let dot = UIView()
                dot.backgroundColor = trained.contains(d) ? Tokens.Color.green : .clear
                dot.layer.cornerRadius = 2.5
                dot.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([dot.widthAnchor.constraint(equalToConstant: 5), dot.heightAnchor.constraint(equalToConstant: 5)])
                col.addArrangedSubview(dot)
                r.addArrangedSubview(col)
            }
            calStack.addArrangedSubview(r)
        }
        stageStack.addArrangedSubview(calCard)
        stageStack.addArrangedSubview(spacer(Tokens.Space.s4))
        stageStack.addArrangedSubview(makeLabel("Recent", font: Tokens.Font.t20))
        stageStack.addArrangedSubview(spacer(Tokens.Space.s2))
        for (name, detail) in [("Push", "44 min · 15 sets · 8,420 kg"), ("Pull", "46 min · 15 sets · 5,940 kg")] {
            let c = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            let row = ListRowButton(title: name, subtitle: detail, trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
            row.isUserInteractionEnabled = false; row.translatesAutoresizingMaskIntoConstraints = false
            c.addSubview(row)
            NSLayoutConstraint.activate([row.topAnchor.constraint(equalTo: c.topAnchor), row.bottomAnchor.constraint(equalTo: c.bottomAnchor), row.leadingAnchor.constraint(equalTo: c.leadingAnchor), row.trailingAnchor.constraint(equalTo: c.trailingAnchor)])
            stageStack.addArrangedSubview(c)
            stageStack.addArrangedSubview(spacer(Tokens.Space.s2))
        }
    }

    private func buildDemoProgress() {
        stageStack.addArrangedSubview(makeLabel("Progress", font: Tokens.Font.t32))
        stageStack.addArrangedSubview(spacer(Tokens.Space.s3))
        let chart = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let cs = UIStackView(); cs.axis = .vertical; cs.spacing = Tokens.Space.s2; cs.translatesAutoresizingMaskIntoConstraints = false
        chart.addSubview(cs)
        NSLayoutConstraint.activate([
            cs.topAnchor.constraint(equalTo: chart.topAnchor, constant: Tokens.Space.s4),
            cs.bottomAnchor.constraint(equalTo: chart.bottomAnchor, constant: -Tokens.Space.s4),
            cs.leadingAnchor.constraint(equalTo: chart.leadingAnchor, constant: Tokens.Space.s4),
            cs.trailingAnchor.constraint(equalTo: chart.trailingAnchor, constant: -Tokens.Space.s4),
        ])
        cs.addArrangedSubview(makeLabel("Volume this week", font: Tokens.Font.t14, color: Tokens.Color.muted))
        cs.addArrangedSubview(makeLabel("24,080 kg", font: Tokens.Font.t28))
        cs.addArrangedSubview(makeLabel("+12% vs last week", font: Tokens.Font.t14Strong, color: Tokens.Color.green))
        let bars = UIStackView(); bars.axis = .horizontal; bars.distribution = .fillEqually; bars.alignment = .bottom; bars.spacing = Tokens.Space.s2
        bars.heightAnchor.constraint(equalToConstant: 80).isActive = true
        for h: CGFloat in [0.65, 0.2, 0.85, 0.15, 0.95, 0.4, 0.7] {
            let b = UIView()
            b.backgroundColor = h > 0.5 ? Tokens.Color.green : Tokens.Color.previous
            b.layer.cornerRadius = 4
            b.translatesAutoresizingMaskIntoConstraints = false
            b.heightAnchor.constraint(equalToConstant: 80 * h).isActive = true
            bars.addArrangedSubview(b)
        }
        cs.addArrangedSubview(bars)
        stageStack.addArrangedSubview(chart)
        stageStack.addArrangedSubview(spacer(Tokens.Space.s3))
        stageStack.addArrangedSubview(makeStatGrid([("Workouts", "14"), ("Streak", "4 wk"), ("Level", "4"), ("Badges", "6/24")]))
    }

    private func buildDemoRank() {
        stageStack.addArrangedSubview(makeLabel("Rank", font: Tokens.Font.t32))
        stageStack.addArrangedSubview(spacer(Tokens.Space.s3))
        let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
        let cs = UIStackView(); cs.axis = .vertical; cs.spacing = Tokens.Space.s2; cs.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(cs)
        NSLayoutConstraint.activate([
            cs.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s4),
            cs.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
            cs.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
            cs.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
        ])
        cs.addArrangedSubview(makeLabel("Overall", font: Tokens.Font.t14, color: Tokens.Color.muted))
        cs.addArrangedSubview(makeLabel("Solid", font: Tokens.Font.t28, color: Tokens.Color.rank[2]))
        cs.addArrangedSubview(makeLabel("40% left to Strong", font: Tokens.Font.t14, color: Tokens.Color.muted))
        cs.addArrangedSubview(spacer(Tokens.Space.s2))
        let ladder = UIStackView(); ladder.axis = .horizontal; ladder.distribution = .fillEqually; ladder.spacing = Tokens.Space.s1
        for i in 0..<5 {
            let pct: CGFloat = i < 2 ? 1.0 : (i == 2 ? 0.6 : 0)
            ladder.addArrangedSubview(BarView(value: pct, color: Tokens.Color.rank[i]))
        }
        cs.addArrangedSubview(ladder)
        stageStack.addArrangedSubview(card)
        stageStack.addArrangedSubview(spacer(Tokens.Space.s3))
        for (m, tier, idx) in [("Chest", "Solid", 2), ("Back", "Solid", 2), ("Legs", "Novice", 1)] {
            let mc = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            let row = ListRowButton(title: m, value: tier, valueColor: Tokens.Color.rank[idx])
            row.isUserInteractionEnabled = false; row.translatesAutoresizingMaskIntoConstraints = false
            mc.addSubview(row)
            NSLayoutConstraint.activate([row.topAnchor.constraint(equalTo: mc.topAnchor), row.bottomAnchor.constraint(equalTo: mc.bottomAnchor), row.leadingAnchor.constraint(equalTo: mc.leadingAnchor), row.trailingAnchor.constraint(equalTo: mc.trailingAnchor)])
            stageStack.addArrangedSubview(mc)
            stageStack.addArrangedSubview(spacer(Tokens.Space.s2))
        }
    }

    private func makeStatGrid(_ items: [(String, String)]) -> UIView {
        let grid = UIStackView(); grid.axis = .vertical; grid.spacing = Tokens.Space.s3
        for pair in stride(from: 0, to: items.count, by: 2) {
            let row = UIStackView(); row.axis = .horizontal; row.distribution = .fillEqually; row.spacing = Tokens.Space.s3
            for item in items[pair..<min(pair + 2, items.count)] {
                let c = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
                let s = UIStackView(arrangedSubviews: [makeLabel(item.0, font: Tokens.Font.t14, color: Tokens.Color.muted), makeLabel(item.1, font: Tokens.Font.t20)])
                s.axis = .vertical; s.spacing = Tokens.Space.s1; s.translatesAutoresizingMaskIntoConstraints = false
                c.addSubview(s)
                NSLayoutConstraint.activate([
                    s.topAnchor.constraint(equalTo: c.topAnchor, constant: Tokens.Space.s3),
                    s.bottomAnchor.constraint(equalTo: c.bottomAnchor, constant: -Tokens.Space.s3),
                    s.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: Tokens.Space.s4),
                    s.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -Tokens.Space.s4),
                ])
                row.addArrangedSubview(c)
            }
            grid.addArrangedSubview(row)
        }
        return grid
    }

    // MARK: - Floating Nav Pill

    private func showNavPill(selected: Int) {
        if navPill.superview == nil {
            navPill.translatesAutoresizingMaskIntoConstraints = false
            floatingHost.addSubview(navPill)
            let maxNavW = navPill.widthAnchor.constraint(lessThanOrEqualToConstant: Tokens.Size.navWidth)
            let idealNavW = navPill.widthAnchor.constraint(equalTo: floatingHost.widthAnchor, constant: -2 * Tokens.Space.s4)
            idealNavW.priority = .defaultHigh
            NSLayoutConstraint.activate([
                navPill.centerXAnchor.constraint(equalTo: floatingHost.centerXAnchor),
                maxNavW,
                idealNavW,
                navPill.bottomAnchor.constraint(equalTo: floatingHost.safeAreaLayoutGuide.bottomAnchor, constant: -Tokens.Space.s3),
                navPill.heightAnchor.constraint(equalToConstant: Tokens.Size.nav),
            ])
        }
        navPill.isHidden = false
        navPill.alpha = 1
        view.layoutIfNeeded()
        navPill.setSelected(selected, animated: navPillVisible)
        navPillVisible = true
    }

    private func hideNavPill() {
        navPill.isHidden = true
        navPillVisible = false
    }
}

/// Lets touches on empty space pass through to the stage below while keeping floating buttons interactive.
private final class PassthroughHostView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// Full-screen dark spotlight scrim with an even-odd rounded cutout, green focus ring,
/// floating white tooltip bubble, and hit-test lock that passes touches only to the active target.
private final class TutorialSpotlightOverlay: UIView {
    var passthroughProvider: ((CGPoint) -> Bool)?

    private let dimLayer = CAShapeLayer()
    private let ringLayer = CAShapeLayer()
    private let tipBubble = UIView()
    private let tipLabel = makeLabel("", font: Tokens.Font.t14Strong, color: Tokens.Color.bg, lines: 0)
    private let arrowLayer = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = UIColor.black.withAlphaComponent(0.68).cgColor
        layer.addSublayer(dimLayer)

        ringLayer.fillColor = UIColor.clear.cgColor
        ringLayer.strokeColor = Tokens.Color.green.cgColor
        ringLayer.lineWidth = 2.5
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
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // Let touches pass through ONLY to the active tutorial target; block all other taps.
        if passthroughProvider?(point) == true { return nil }
        return self
    }

    func clear() {
        passthroughProvider = nil
        dimLayer.path = nil
        ringLayer.path = nil
        tipBubble.alpha = 0
    }

    func update(focusRect: CGRect, targetRect: CGRect, tip: String, tipAbove: Bool) {
        guard bounds.width > 0, bounds.height > 0 else { return }

        let hole = focusRect.insetBy(dx: -8, dy: -8)
        let full = UIBezierPath(rect: bounds)
        full.append(UIBezierPath(roundedRect: hole, cornerRadius: Tokens.Radius.card + 4))
        dimLayer.path = full.cgPath

        let ringRect = targetRect.insetBy(dx: -4, dy: -4)
        let isCircular = abs(ringRect.width - ringRect.height) < 4
        let ringRadius = isCircular ? ringRect.height / 2 : min(ringRect.height / 2, Tokens.Radius.card + 2)
        ringLayer.path = UIBezierPath(roundedRect: ringRect, cornerRadius: ringRadius).cgPath

        tipLabel.text = tip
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
        let gap: CGFloat = 10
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
