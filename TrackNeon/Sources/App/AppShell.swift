import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        RestIntent.change = { seconds in
            await MainActor.run {
                let state = TrackStore.shared.state
                let now = nowMs()
                let workoutName = state.active?.name ?? "Workout"
                if seconds == 0 {
                    RestAlert.cancel()
                    if state.active != nil { RestLive.idle() } else { RestLive.end() }
                    TrackStore.shared.commit { s in var n = s; n.restUntil = nil; return n }
                    return
                }
                let base = max(now, state.restUntil ?? now)
                let nextUntil = base + Int64(seconds) * 1000
                if nextUntil <= now {
                    RestAlert.cancel()
                    if state.active != nil { RestLive.idle() } else { RestLive.end() }
                    TrackStore.shared.commit { s in var n = s; n.restUntil = nil; return n }
                } else {
                    let fromMs = min(now, nextUntil - Int64(state.settings.restSeconds) * 1000)
                    RestAlert.schedule(untilMs: nextUntil, workout: workoutName)
                    RestLive.show(fromMs: fromMs, untilMs: nextUntil, workout: workoutName)
                    TrackStore.shared.commit { s in var n = s; n.restUntil = nextUntil; return n }
                }
            }
        }
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    static weak var navController: TrackNavigationController?
    static weak var rootTabs: RootTabController?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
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

        // Pre-warm lift detection on background queue so first Picker open is instant
        DispatchQueue.global(qos: .utility).async {
            for name in LiftDetection.shared.exerciseNames {
                _ = LiftDetection.shared.detectLift(name)
            }
        }
    }

    func sceneWillResignActive(_ scene: UIScene) {
        TrackStore.shared.flushSync()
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
        NavPillView.Item(label: "Home", icon: Tokens.symbol("house", size: Tokens.IconSize.logo)),
        NavPillView.Item(label: "History", icon: Tokens.symbol("calendar", size: Tokens.IconSize.logo)),
        NavPillView.Item(label: "Progress", icon: Tokens.symbol("chart.bar", size: Tokens.IconSize.logo)),
        NavPillView.Item(label: "Rank", icon: Tokens.symbol("medal", size: Tokens.IconSize.logo)),
    ])

    private(set) var selectedIndex = 0
    private var currentVC: UIViewController?
    private var transitionToken = 0
    private var activeFade: UIViewPropertyAnimator?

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
            fadeOverlay.heightAnchor.constraint(equalToConstant: Tokens.Size.nav + 2 * Tokens.Space.s4 + 20),

            navPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            maxNavW,
            idealNavW,
            navPill.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Tokens.Space.s4),
        ])

        selectTab(0, animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        ToastManager.shared.setBottomBarHeight(Tokens.Size.nav)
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
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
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
                    prev.willMove(toParent: nil)
                    prev.view.removeFromSuperview()
                    prev.removeFromParent()
                }
            }
        } else {
            next.view.alpha = 1
            if let prev, prev !== next {
                prev.willMove(toParent: nil)
                prev.view.removeFromSuperview()
                prev.removeFromParent()
            }
        }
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

/// Helper for presenting AskSheet above any active screen or sheet.
@MainActor
func presentAsk(from vc: UIViewController, title: String, message: String, action: String, danger: Bool = false, immediateConfirm: Bool = false, completion: @escaping (Bool) -> Void) {
    let ask = AskSheetController(title: title, message: message, action: action, danger: danger, immediateConfirm: immediateConfirm, onAnswer: completion)
    var presenter = vc
    while let p = presenter.presentedViewController { presenter = p }
    presenter.present(ask, animated: true)
}
