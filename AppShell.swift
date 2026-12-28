import UIKit
import UserNotifications

@main
final class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        RestIntent.change = { seconds in
            await MainActor.run {
                _ = RestTimer.shift(deltaSeconds: seconds)
                TrackStore.shared.flushSync()
            }
            await RestLive.awaitPending()
        }
        LogNextSetIntent.performLog = { exercise in
            await MainActor.run {
                _ = RestTimer.logNextSet(exercise: exercise)
                TrackStore.shared.flushSync()
            }
            await RestLive.awaitPending()
        }
        return true
    }

    // Test copy only: Appwright's import drops the Info.plist line that names SceneDelegate.
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        Task { @MainActor in RestLive.syncOnActive() }
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in RestLive.syncOnActive() }
        completionHandler()
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    static weak var navController: TrackNavigationController?
    static weak var rootTabs: RootTabController?
    private var hasStarted = false

    static var isAutomatedLaunch: Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-ui-testing") || args.contains("-seed") || args.contains("--seed")
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        start(in: ws, url: connectionOptions.urlContexts.first?.url)
        // Test copy only
        if ProcessInfo.processInfo.arguments.contains("-phone-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { PhoneTest.start(in: ws) }
        }
    }

    /// Apart from `scene`, so the phone test can start the app again.
    func start(in ws: UIWindowScene, url: URL?) {
        let win = UIWindow(windowScene: ws)
        win.overrideUserInterfaceStyle = .dark
        win.backgroundColor = Tokens.Color.bg

        let tabs = RootTabController()
        let nav = TrackNavigationController(rootViewController: tabs)
        Self.rootTabs = tabs
        Self.navController = nav

        win.rootViewController = nav
        win.makeKeyAndVisible()
        self.window = win

        ToastManager.shared.attach(to: ws)

        let finishStartup = { [weak self, weak tabs] in
            self?.hasStarted = true
            if let err = TrackStore.shared.storageError {
                ToastManager.shared.error(err)
            }
            Self.saveForgottenWorkout()
            tabs?.presentTutorialIfNeeded()
            if let url { Self.follow(url, in: nav) }
        }

        // A new user meets the tutorial first, never Home behind the intro.
        if Self.isAutomatedLaunch || TutorialViewController.isNew {
            finishStartup()
        } else {
            LaunchIntroView.play(in: win, onFinished: finishStartup)
        }

        // Pre-warm lift detection on background task so first Picker open is instant
        Task.detached(priority: .utility) {
            for name in LiftDetection.shared.exerciseNames {
                _ = LiftDetection.shared.detectLift(name)
            }
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let url = URLContexts.first?.url, let nav = Self.navController else { return }
        Self.follow(url, in: nav)
    }

    /// Opens the workout from the Live Activity. An open pop-up stays, so nothing typed in it is lost.
    static func follow(_ url: URL, in nav: UINavigationController) {
        guard url == WorkoutLink.open || url == WorkoutLink.finish, nav.presentedViewController == nil,
              TrackStore.shared.state.active != nil, !TrackStore.shared.isDemoMode else { return }
        let page = nav.topViewController as? WorkoutViewController ?? WorkoutViewController()
        if nav.topViewController !== page {
            nav.setViewControllers([nav.viewControllers[0], page], animated: false)
            nav.view.layoutIfNeeded()
        }
        if url == WorkoutLink.finish { page.finishTapped(alwaysAsk: true) }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        if TrackStore.shared.reloadIfWaiting(), let err = TrackStore.shared.storageError {
            ToastManager.shared.error(err)
        }
        WorkoutAlert.cancel()
        if hasStarted { Self.saveForgottenWorkout() } // the launch does it after the intro, so its message is seen
        RestLive.syncOnActive()
    }

    /// Saves a workout left open for hours. iOS never wakes the app for this, so it happens on the way back in.
    static func saveForgottenWorkout() {
        let store = TrackStore.shared
        guard !store.isDemoMode, let left = store.state.active,
              let saved = TrainingEngine.finishForgotten(store.state) else { return }
        if let nav = navController, let page = nav.viewControllers.compactMap({ $0 as? WorkoutViewController }).first {
            page.isExiting = true
            nav.dismiss(animated: false)
            nav.popToRootViewController(animated: false)
            ToastManager.shared.updateSheetTop(nil)
            ToastManager.shared.setBottomBarHeight(Tokens.Size.nav)
        }
        RestAlert.cancel()
        RestLive.end()
        // Nobody is there to ask about the split: its list stays.
        if TrainingEngine.splitListChanged(store.state) { store.commit(TrainingEngine.keepSplitList) }
        store.commit { s in
            var n = Metrics.awardLatestQuests(saved)
            n.splits = s.splits
            return n
        }
        ToastManager.shared.offerUndo("Workout saved.") {
            guard store.state.active == nil else { return false }
            store.commit { s in
                var n = s
                n.sessions.removeAll { $0.id == left.id }
                n.active = left
                n.active?.lastLoggedAt = nowMs() // back to training: the hour without sets starts again
                return n
            }
            return true
        }
    }

    func sceneWillResignActive(_ scene: UIScene) {
        NotificationCenter.default.post(name: .trackKeepTyping, object: nil)
        TrackStore.shared.flushSync()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        RestLive.onEnterBackground()
        WorkoutAlert.schedule()
    }
}

/// Hosts the 4 root tabs (Home, History, Progress, Rank) and the floating NavPillView.
final class RootTabController: UIViewController {
    private lazy var homeVC = TodayViewController()
    private lazy var historyVC = HistoryViewController()
    private lazy var progressVC = ProgressViewController()
    private lazy var rankVC = RankViewController()
    private var tabVCs: [UIViewController] { [homeVC, historyVC, progressVC, rankVC] }

    private let contentContainer = UIView()
    private let fadeOverlay = BottomFadeView()
    let navPill = NavPillView(items: [
        NavPillView.Item(label: "Home", icon: Tokens.symbol("house", size: Tokens.IconSize.tab, weight: .semibold)),
        NavPillView.Item(label: "History", icon: Tokens.symbol("calendar", size: Tokens.IconSize.tab, weight: .semibold)),
        NavPillView.Item(label: "Progress", icon: Tokens.symbol("chart.bar", size: Tokens.IconSize.tab, weight: .semibold)),
        NavPillView.Item(label: "Rank", icon: Tokens.symbol("medal", size: Tokens.IconSize.tab, weight: .semibold)),
    ])

    private(set) var selectedIndex = 0
    /// Home's big card, while Home is the open tab.
    var workoutCard: UIView? { selectedIndex == 0 ? homeVC.workoutCard : nil }
    private var currentVC: UIViewController?
    private var transitionToken = 0
    private var activeFade: UIViewPropertyAnimator?
    private var checkedTutorial = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentContainer)

        fadeOverlay.translatesAutoresizingMaskIntoConstraints = false
        fadeOverlay.isUserInteractionEnabled = false
        view.addSubview(fadeOverlay)

        navPill.onSelect = { [weak self] idx in
            self?.selectTab(idx, animated: true)
        }
        view.addSubview(navPill)

        let maxNavW = navPill.widthAnchor.constraint(lessThanOrEqualToConstant: Tokens.Size.navWidth)
        let idealNavW = navPill.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -2 * Tokens.Space.s4)
        idealNavW.priority = .defaultHigh

        NSLayoutConstraint.activate([
            contentContainer.topAnchor.constraint(equalTo: view.topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            fadeOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            fadeOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            fadeOverlay.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            fadeOverlay.heightAnchor.constraint(equalToConstant: Tokens.Size.nav + 2 * Tokens.Space.s4 + Tokens.Size.navFadeTail),

            navPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            maxNavW,
            idealNavW,
            navPill.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Tokens.Size.navBottom),
        ])

        selectTab(0, animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        ToastManager.shared.setBottomBarHeight(Tokens.Size.nav)
        #if DEBUG
        presentDebugShotIfRequested()
        #endif
    }

    #if DEBUG
    private var didPresentDebugShot = false
    private func presentDebugShotIfRequested() {
        guard !didPresentDebugShot, presentedViewController == nil else { return }
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-shotImportDone") {
            didPresentDebugShot = true
            TrackStore.shared.commit { s in var n = s; n.settings.bodyweight = nil; return n }
            let sessions = TrackStore.shared.state.sessions
            let lo = sessions.map(\.startedAt).min() ?? nowMs()
            let hi = sessions.map(\.startedAt).max() ?? nowMs()
            let totalSets = sessions.reduce(0) { $0 + Sets.loggedCount($1.exercises) }
            let found = CsvImportResult(app: .strong, sessions: sessions, skipped: 0, capped: 0, bad: 0, sets: totalSets, unit: .kg, range: (lo, hi), names: [])
            let sheet = CsvImportSheetController()
            present(sheet, animated: false) {
                sheet.showDone(fileName: "strong-export.csv", found: found, added: sessions.count)
            }
        } else if args.contains("-shotCompleteShare") || args.contains("-shotCompleteSharePhoto") {
            didPresentDebugShot = true
            guard let first = TrackStore.shared.state.sessions.first else { return }
            let withPhoto = args.contains("-shotCompleteSharePhoto")
            let sheet = WorkoutShareSheetController(sessionId: first.id, showPhotoRowOnDark: true)
            present(sheet, animated: false) {
                if withPhoto {
                    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1600))
                    let img = renderer.image { ctx in
                        let colors = [UIColor(red: 0.14, green: 0.18, blue: 0.24, alpha: 1).cgColor, UIColor(red: 0.06, green: 0.08, blue: 0.11, alpha: 1).cgColor] as CFArray
                        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                            ctx.cgContext.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 900, y: 1600), options: [])
                        }
                    }
                    sheet.setPickedPhoto(img)
                }
            }
        } else if args.contains("-shotAddExercise20") {
            didPresentDebugShot = true
            let names = [
                "Bench Press", "Overhead Press", "Incline dumbbell press", "Dumbbell lateral raise",
                "Triceps pushdown", "Barbell row", "Lat pulldown", "Seated cable row",
                "Face pull", "Barbell curl", "Hammer curl", "Back squat",
                "Romanian deadlift", "Leg press", "Leg extension", "Leg curl",
                "Calf raise", "Hip thrust", "Pull-up", "Dip"
            ]
            let exercises = names.map { Sets.withSets(Sets.newExercise($0)) }
            let session = Session(id: "shot_20", splitId: "sp_20", name: "Full Body", exercises: exercises, startedAt: nowMs() - 60_000, finishedAt: nil)
            TrackStore.shared.commit { s in var n = s; n.active = session; return n }
            let vc = WorkoutViewController()
            navigationController?.pushViewController(vc, animated: false)
            DispatchQueue.main.async {
                vc.addExercise(named: "Cable fly")
            }
        } else if args.contains("-shotShare3Bests") {
            didPresentDebugShot = true
            let now = nowMs()
            let names = ["Bench Press", "Overhead Press", "Incline dumbbell press", "Dumbbell lateral raise", "Triceps pushdown", "Barbell row", "Lat pulldown", "Back squat"]
            let prev = Session(
                id: "s_3b_prev", splitId: "sp_3b", name: "Push",
                exercises: names.map { Exercise(name: $0, sets: [
                    TrainingSet(kg: 60, reps: 8, rir: 1, done: true),
                    TrainingSet(kg: 60, reps: 8, rir: 1, done: true),
                    TrainingSet(kg: 60, reps: 8, rir: 1, done: true),
                ]) },
                startedAt: now - 3 * 86_400_000, finishedAt: now - 3 * 86_400_000 + 3_000_000
            )
            let latest = Session(
                id: "s_3b_now", splitId: "sp_3b", name: "Push",
                exercises: names.enumerated().map { idx, n in
                    let kg: Double = idx < 3 ? 70 : 60
                    return Exercise(name: n, sets: [
                        TrainingSet(kg: kg, reps: 8, rir: 1, done: true),
                        TrainingSet(kg: kg, reps: 8, rir: 1, done: true),
                        TrainingSet(kg: kg, reps: 8, rir: 1, done: true),
                    ])
                },
                startedAt: now - 3_600_000, finishedAt: now
            )
            TrackStore.shared.commit { s in var n = s; n.sessions = [latest, prev]; return n }
            let sheet = WorkoutShareSheetController(sessionId: latest.id, showPhotoRowOnDark: true)
            present(sheet, animated: false)
        } else if let flag = args.firstIndex(of: "-shotNewBadges"), flag + 1 < args.count {
            // History ends at the workout whose id starts with this, so its badges are the new ones; "all" gives the latest one every badge.
            didPresentDebugShot = true
            let start = args[flag + 1]
            TrackStore.shared.commit { s in
                var n = s
                if start == "all" {
                    n.sessions = s.sessions.map { var bare = $0; bare.questAwards = nil; return bare }
                    return Metrics.awardLatestQuests(n)
                }
                let cut = s.sessions.first { $0.id.hasPrefix(start) }?.finishedAt ?? 0
                n.sessions = s.sessions.filter { ($0.finishedAt ?? 0) <= cut }
                return n
            }
            guard let latest = TrackStore.shared.state.sessions.max(by: { ($0.finishedAt ?? 0) < ($1.finishedAt ?? 0) }) else { return }
            navigationController?.pushViewController(CompleteViewController(sessionId: latest.id), animated: false)
        }
    }
    #endif

    func presentTutorialIfNeeded() {
        guard !checkedTutorial else { return }
        checkedTutorial = true
        if !SceneDelegate.isAutomatedLaunch && !TrackStore.shared.isDemoMode && TutorialViewController.isNew && presentedViewController == nil {
            present(TutorialViewController(), animated: false)
        }
    }

    func prewarmTabs() {
        for vc in tabVCs {
            vc.loadViewIfNeeded()
        }
    }

    func selectTab(_ index: Int, animated: Bool) {
        guard index >= 0 && index < tabVCs.count else { return }
        if index == selectedIndex, let cur = currentVC {
            // Tapping active tab scrolls to top
            if let sv = cur.view.subviews.compactMap({ $0 as? UIScrollView }).first {
                sv.setContentOffset(CGPoint(x: 0, y: -sv.adjustedContentInset.top), animated: true)
            }
            return
        }

        // Cancel any in-flight tab fade so spamming tabs never leaves blank or orphaned views
        transitionToken += 1
        let token = transitionToken
        activeFade?.stopAnimation(true)
        activeFade = nil

        let next = tabVCs[index]
        let prev = currentVC
        selectedIndex = index
        navPill.setSelected(index, animated: animated)
        ToastManager.shared.onScreenChanged()

        // Clean up any stale child VCs left from interrupted transitions
        for child in children where child !== prev && child !== next {
            remove(child)
        }

        if next.parent !== self {
            addChild(next)
            next.view.frame = contentContainer.bounds
            next.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            contentContainer.addSubview(next.view)
            next.didMove(toParent: self)
        } else {
            next.view.frame = contentContainer.bounds
            contentContainer.bringSubviewToFront(next.view)
        }
        if prev !== next, let sv = next.view.subviews.compactMap({ $0 as? UIScrollView }).first {
            sv.setContentOffset(CGPoint(x: 0, y: -sv.adjustedContentInset.top), animated: false)
        }
        currentVC = next

        if animated, let prev, prev !== next {
            prev.view.alpha = 1
            next.view.alpha = 0
            activeFade = Motion.fade(Motion.fast) {
                next.view.alpha = 1
            } completion: { [weak self] in
                guard let self, self.transitionToken == token else { return }
                self.activeFade = nil
                if prev !== self.currentVC {
                    self.remove(prev)
                }
            }
        } else {
            next.view.alpha = 1
            if let prev, prev !== next { remove(prev) }
        }
    }

    private func remove(_ child: UIViewController) {
        child.willMove(toParent: nil)
        child.view.removeFromSuperview()
        child.removeFromParent()
    }
}

final class TopFadeView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    init(color: UIColor = Tokens.Color.bg) {
        super.init(frame: .zero)
        let g = layer as! CAGradientLayer
        g.colors = [color.cgColor, color.cgColor, color.withAlphaComponent(0).cgColor]
        g.locations = [0, 0.7, 1]
        g.startPoint = CGPoint(x: 0.5, y: 0)
        g.endPoint = CGPoint(x: 0.5, y: 1)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let g = layer as! CAGradientLayer
        let h = bounds.height
        let stop: Double = h > 0 ? max(0, min(1, Double((h - Tokens.Space.s4) / h))) : 0.7
        g.locations = [0, NSNumber(value: stop), 1]
    }
}

final class BottomFadeView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    override init(frame: CGRect) {
        super.init(frame: frame)
        let g = layer as! CAGradientLayer
        g.colors = [Tokens.Color.bg.withAlphaComponent(0).cgColor, Tokens.Color.bg.cgColor]
        g.startPoint = CGPoint(x: 0.5, y: 0)
        g.endPoint = CGPoint(x: 0.5, y: 1)
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Behind a floating bar: the page fades out down to the edge under it, and softly round the bar itself.
/// A view of its own because the bar clips. It keeps the bar's frame; hide, fade and move it with the bar.
final class BarFadeView: UIView {
    /// `toEdge`: the bar sits higher than the dock, so plain page colour fills the rest down to the edge.
    init(behind bar: UIView, in host: UIView, toEdge: Bool = false) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isHidden = bar.isHidden
        layer.shadowColor = Tokens.Color.bg.cgColor
        layer.shadowOpacity = 1
        layer.shadowRadius = Tokens.Shadow.barRadius
        layer.shadowOffset = .zero

        let fade = BottomFadeView()
        fade.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fade)
        translatesAutoresizingMaskIntoConstraints = false
        host.insertSubview(self, belowSubview: bar)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: bar.topAnchor),
            bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            fade.topAnchor.constraint(equalTo: topAnchor, constant: -Tokens.Size.navFadeTail),
            fade.bottomAnchor.constraint(equalTo: bottomAnchor, constant: Tokens.Size.dockBottom),
            fade.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            fade.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        ])
        guard toEdge else { return }
        let floor = UIView()
        floor.backgroundColor = Tokens.Color.bg
        floor.translatesAutoresizingMaskIntoConstraints = false
        addSubview(floor)
        NSLayoutConstraint.activate([
            floor.topAnchor.constraint(equalTo: fade.bottomAnchor),
            floor.heightAnchor.constraint(equalTo: host.heightAnchor),
            floor.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            floor.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let around = bounds.insetBy(dx: -Tokens.Shadow.barSpread, dy: -Tokens.Shadow.barSpread)
        layer.shadowPath = UIBezierPath(roundedRect: around, cornerRadius: around.height / 2).cgPath
    }
}

/// Lightweight GPU-only cold-start intro: crisp Track mark with a quick double-beat pulse
/// followed by a subtle 3D perspective zoom-out into the live app (~0.84s total, zero assets).
/// Never mutates the root view controller's transform so UIKit safeAreaInsets stay untouched.
@MainActor
final class LaunchIntroView: UIView {
    static func play(in window: UIWindow, onFinished: @escaping () -> Void) {
        let intro = LaunchIntroView(frame: window.bounds)
        intro.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.addSubview(intro)
        intro.run(onFinished: onFinished)
    }

    private let markLayer = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Tokens.Color.bg
        isUserInteractionEnabled = true

        let side = Tokens.LaunchIntro.markSize
        let path = TrackMarkView.markPath(side: side)
        markLayer.path = path.cgPath
        markLayer.fillRule = .evenOdd
        markLayer.fillColor = Tokens.Color.text.cgColor
        markLayer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        markLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        layer.addSublayer(markLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        markLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    private func run(onFinished: @escaping () -> Void) {
        if Motion.isReduced {
            Motion.fade(Motion.fast, animations: { self.alpha = 0 }) {
                self.removeFromSuperview()
                onFinished()
            }
            return
        }

        let beatDur = Tokens.LaunchIntro.beatDuration * Motion.scale
        let zoomDur = Tokens.LaunchIntro.zoomDuration * Motion.scale

        // Crisp double-beat heartbeat on the Track mark
        Motion.keyframes(markLayer, "transform.scale", values: Tokens.LaunchIntro.beatScales, keyTimes: Tokens.LaunchIntro.beatKeyTimes, duration: beatDur, timings: [
            Motion.caTiming,
            CAMediaTimingFunction(name: .easeInEaseOut),
            Motion.caTiming,
            CAMediaTimingFunction(name: .easeOut),
        ])

        // 3D perspective zoom-out into the live app
        DispatchQueue.main.asyncAfter(deadline: .now() + beatDur + Tokens.LaunchIntro.pauseDuration * Motion.scale) { [weak self] in
            guard let self else { onFinished(); return }
            var markEnd = CATransform3DIdentity
            markEnd.m34 = Tokens.LaunchIntro.perspective
            markEnd = CATransform3DScale(markEnd, Tokens.LaunchIntro.zoomScale, Tokens.LaunchIntro.zoomScale, 1)
            markEnd = CATransform3DRotate(markEnd, Tokens.LaunchIntro.tiltRadians, 1, 0, 0)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.markLayer.transform = markEnd
            CATransaction.commit()
            Motion.tween(self.markLayer, "transform", from: NSValue(caTransform3D: CATransform3DIdentity), duration: zoomDur)
            Motion.animate(zoomDur) { self.alpha = 0 } completion: {
                self.removeFromSuperview()
                onFinished()
            }
        }
    }
}

/// Helper for presenting AskSheet above any active screen or sheet.
@MainActor
func presentAsk(from vc: UIViewController, title: String, message: String, action: String, cancel: String = "Cancel", danger: Bool = false, immediateConfirm: Bool = false, completion: @escaping (Bool) -> Void) {
    let ask = AskSheetController(title: title, message: message, action: action, cancel: cancel, danger: danger, immediateConfirm: immediateConfirm, onAnswer: completion)
    var presenter = vc
    while let p = presenter.presentedViewController { presenter = p }
    presenter.present(ask, animated: true)
}
