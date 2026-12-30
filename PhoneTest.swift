import UIKit

/// Test copy only: taps through the real app by itself and measures every frame of what moves.
/// Start it in Settings > About > "Run phone test", or launch with `-phone-test`.
/// It presses the app's own buttons and types in its own boxes. shortcut: no real finger, so swipes and drags are not covered.
@MainActor
final class PhoneTest: NSObject {
    private static var running: PhoneTest?

    static func start(in scene: UIWindowScene) {
        guard running == nil, let delegate = scene.delegate as? SceneDelegate else { return }
        let test = PhoneTest(scene: scene, delegate: delegate)
        running = test
        Task {
            await test.runAll()
            running = nil
        }
    }

    private struct Failure: Error { let why: String }
    private struct Result {
        let name: String
        let problem: String?
        let notes: [String]
        let picture: UIImage?
    }

    private let scene: UIWindowScene
    private let delegate: SceneDelegate
    private let guardWindow: PhoneTestWindow
    private var results: [Result] = []
    private var notes: [String] = []
    private var keyboardHides = 0

    private init(scene: UIWindowScene, delegate: SceneDelegate) {
        self.scene = scene
        self.delegate = delegate
        guardWindow = PhoneTestWindow(windowScene: scene)
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func keyboardWillHide() { keyboardHides += 1 }

    // MARK: - The tests

    private func runAll() async {
        // First, or a tutorial that is open would hand over its practice data as the real one.
        await closeEverything()
        let store = TrackStore.shared
        let before = store.state
        let seen = UserDefaults.standard.bool(forKey: TutorialViewController.seenKey)
        UIApplication.shared.isIdleTimerDisabled = true
        guardWindow.isHidden = false

        await check("New user: the tutorial comes first", newUserStart)
        await check("Tutorial, from the first page to Let’s go", tutorial)
        await check("Not new: the intro, then Home", returningStart)
        await check("Tabs", tabs)
        await check("Add split: New and Paste", addSplit)
        await check("Workout opens and closes", workout)
        await check("Badges and a medal", badges)
        await check("Rank and a muscle", rank)
        await check("Settings and its pop-ups", settings)

        await restart(asNew: false)
        store.commit { _ in before }
        UserDefaults.standard.set(seen, forKey: TutorialViewController.seenKey)
        UIApplication.shared.isIdleTimerDisabled = false
        guardWindow.isHidden = true
        report()
    }

    private func newUserStart() async throws {
        await closeEverything()
        UserDefaults.standard.set(false, forKey: TutorialViewController.seenKey)
        let seen = await watchStart(for: 1.5)
        notes.append("saw: \(seen.joined(separator: ", then "))")
        try expect(seen == ["tutorial"], "Something showed before the tutorial")
    }

    private func returningStart() async throws {
        await closeEverything()
        UserDefaults.standard.set(true, forKey: TutorialViewController.seenKey)
        let seen = await watchStart(for: 2.5)
        notes.append("saw: \(seen.joined(separator: ", then "))")
        try expect(seen == ["intro", "home"], "The start is not the intro and then Home")
    }

    private func tutorial() async throws {
        let store = TrackStore.shared
        try expect(store.isDemoMode && SceneDelegate.rootTabs?.presentedViewController is TutorialViewController, "The tutorial is not open")
        try await tap("Next")
        try await tap("Push")
        try await tap("Start workout")

        try await type("60", in: "\(store.state.settings.unit.rawValue), set 1")
        let hides = keyboardHides
        try await tap("Next")
        try await type("8", in: "Reps, set 1")
        try await tap("Next")
        try await type("2", in: "Reps in reserve, set 1")
        try expect(keyboardHides == hides, "Next closed the keyboard between two boxes")
        try await tap("Done")
        try expect(store.state.active?.exercises.first?.sets.first?.done == true, "The set was not logged")

        try await tap("Skip")
        try await tap("Finish")
        _ = try await reach("Keep going")
        try await tap("Finish")
        try await tap("Done")
        try await tap("Rank")
        try await tap("Let’s go")
        try await until("The tutorial did not close") { SceneDelegate.rootTabs?.presentedViewController == nil && !store.isDemoMode }
        try expect(UserDefaults.standard.bool(forKey: TutorialViewController.seenKey), "The tutorial would open again")
    }

    private func tabs() async throws {
        await restart(asNew: false)
        for (index, name) in [(1, "History"), (2, "Progress"), (3, "Rank"), (0, "Home")] {
            let button = try await reach(name)
            try await smooth(name) { self.press(button) }
            try expect(SceneDelegate.rootTabs?.selectedIndex == index, "\(name) did not open")
        }
    }

    private func addSplit() async throws {
        await restart(asNew: false)
        try await open("New split")
        guard let surface = topSheet?.surface else { throw Failure(why: "No pop-up") }
        let short = try await reach("Paste")
        let tall = try await reach("New")
        let top: @MainActor () -> CGFloat? = { surface.layer.presentation()?.frame.minY }

        try await glide("New to Paste", top) { self.press(short) }
        let pasteTop = surface.frame.minY
        try await glide("Paste to New", top) { self.press(tall) }
        // Two taps in a row must still end in the right place.
        press(short)
        await pause(0.1)
        press(tall)
        await pause(0.1)
        press(short)
        await pause(1)
        try expect(abs(surface.frame.minY - pasteTop) < 1, "Quick taps left the pop-up at the wrong height")
        try await close()
    }

    private func workout() async throws {
        await restart(asNew: false)
        try await smooth("open") { self.press(try await self.reach("Start workout")) }
        notes.append("open, step by step: \(OpenClock.text)")
        notes.append("\(TrackStore.shared.state.sessions.count) past workouts, \(TrackStore.shared.state.active?.exercises.count ?? 0) exercises")
        _ = try await reach("Finish")
        try expect(TrackStore.shared.state.active != nil, "No workout started")
        try await smooth("back") { self.press(try await self.reach("Keep for later")) }
        _ = try await reach("Continue workout")

        guard !Motion.isReduced else { return } // the page then slides away, and nothing shrinks
        press(try await reach("Continue workout"))
        guard let nav = delegate.window?.rootViewController as? TrackNavigationController, let page = nav.topViewController as? WorkoutViewController else {
            throw Failure(why: "The workout did not open again")
        }
        for _ in 0..<60 where !(page.view.superview is GradientSurfaceView) { await pause(1.0 / 60) }
        try expect(page.view.superview is GradientSurfaceView && page.view.bounds.size == nav.view.bounds.size, "The workout was stretched while its card grew")
        _ = try await reach("Finish")
        await pause(0.7)
        let full = page.view.frame
        // Held still on the way, so a film shows every stage; then nearly back, and let go.
        nav.dragBack(.began, x: 0, speed: 0)
        for share in [0.15, 0.3, 0.45, 0.6, 0.7, 0.8, 0.9, 0.2] as [CGFloat] {
            await pause(0.35)
            nav.dragBack(.changed, x: nav.view.bounds.width * share, speed: 0)
            try expect(greenButtons(beside: page) == 1, "\(greenButtons(beside: page)) green buttons on the card, there must be one")
        }
        await pause(0.35)
        nav.dragBack(.ended, x: nav.view.bounds.width * 0.2, speed: 0)
        await pause(0.7)
        try expect(nav.topViewController === page && page.view.window != nil && page.view.frame == full, "A short swipe did not put the workout back")
        _ = try await reach("Finish")
        try await glide("Swipe back into the card", { page.view.superview?.subviews.compactMap { $0 as? GradientSurfaceView }.last?.layer.presentation()?.frame.height }) {
            await self.swipeBack(nav, to: 0.5)
        }
        // Quick flicks: with 0 frames the finger is up before iOS has even started the way back.
        for frames in [0, 1, 3] {
            try await tap("Continue workout")
            _ = try await reach("Finish")
            guard let page = nav.topViewController as? WorkoutViewController else { throw Failure(why: "The workout did not open again") }
            let tape = FrameTape { page.view.superview?.subviews.compactMap { $0 as? GradientSurfaceView }.last?.layer.presentation()?.frame.height }
            nav.dragBack(.began, x: 0, speed: 1500)
            for step in 0..<max(1, frames) {
                if frames > 0 { await pause(1.0 / 60) }
                nav.dragBack(.changed, x: 25 * CGFloat(step + 1), speed: 1500)
            }
            nav.dragBack(.ended, x: 25 * CGFloat(max(1, frames)), speed: 1500)
            await pause(1)
            tape.stop()
            guard let card = tape.places.last, let least = tape.places.min(), let most = tape.places.max() else { throw Failure(why: "Quick flick: nothing to measure") }
            notes.append("Quick flick, \(frames) frames: from \(Int(most)) to \(Int(card)) pt, smallest \(Int(least)), \(tape.pace)")
            try expect(least >= card - 1, "Quick flick: the card grew out of nothing instead of shrinking")
        }
        _ = try await reach("Continue workout")
    }

    /// How many green buttons travel in the card that `page` turns into.
    private func greenButtons(beside page: UIViewController) -> Int {
        let shell = page.view.superview?.subviews.compactMap { $0 as? GradientSurfaceView }.last
        return shell?.subviews.filter { ($0 as? GradientSurfaceView)?.surfaceKind == .green }.count ?? 0
    }

    /// Moves the page like a finger would, over that share of the screen, and lets go without a flick.
    private func swipeBack(_ nav: TrackNavigationController, to share: CGFloat) async {
        let steps = 15
        nav.dragBack(.began, x: 0, speed: 0)
        for step in 1...steps {
            await pause(1.0 / 60)
            nav.dragBack(.changed, x: nav.view.bounds.width * share * CGFloat(step) / CGFloat(steps), speed: 0)
        }
        nav.dragBack(.ended, x: nav.view.bounds.width * share, speed: 0)
    }

    private func badges() async throws {
        await restart(asNew: false)
        try await tap("Progress")
        try await open("Badges")
        try await tap("Twelve Weeks Strong")
        await pause(0.7)
        try await close()
        try await close()
        try expect(topSheet == nil, "A pop-up stayed open")
    }

    private func rank() async throws {
        await restart(asNew: false)
        try await tap("Rank")
        try await open("Chest")
        try await close()
    }

    private func settings() async throws {
        await restart(asNew: false)
        try await tap("Settings")
        await pause(0.7)
        try await open("Rest timer")
        try await close()
        try await tap("About")
        try await open("Motion")
        try await close()
        try await tap("Back")
        _ = try await reach("Start workout")
    }

    // MARK: - Steps

    private func check(_ name: String, _ body: () async throws -> Void) async {
        guardWindow.say(name)
        notes = []
        var problem: String?
        var picture: UIImage?
        do { try await body() } catch {
            problem = (error as? Failure)?.why ?? "\(error)"
            picture = photograph()
        }
        results.append(Result(name: name, problem: problem, notes: notes, picture: picture))
    }

    private func expect(_ isTrue: Bool, _ why: String) throws {
        if !isTrue { throw Failure(why: why) }
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    private func until(_ why: String, _ isDone: () -> Bool) async throws {
        let end = CACurrentMediaTime() + 10
        while !isDone() {
            guard CACurrentMediaTime() < end else { throw Failure(why: why) }
            await pause(0.05)
        }
    }

    private func tap(_ name: String) async throws {
        press(try await reach(name))
        await pause(0.7)
    }

    private func press(_ control: UIControl) {
        control.sendActions(for: .touchDown)
        control.sendActions(for: .touchUpInside)
    }

    private func type(_ text: String, in name: String) async throws {
        try await until("The box “\(name)” is not ready to type in") {
            SunkField.activeField?.accessibilityLabel == name && SunkField.activeField?.isFirstResponder == true
        }
        await pause(0.7)
        SunkField.activeField?.insertText(text)
        await pause(0.3)
        try expect(SunkField.activeField?.text == text, "“\(name)” did not take \(text)")
    }

    private func open(_ name: String) async throws {
        let button = try await reach(name)
        try await glide("\(name) opens", { [weak self] in self?.topSheet?.surface.layer.presentation()?.frame.minY }) {
            self.press(button)
            try await self.until("\(name) did not open") { self.dim(of: self.topSheet) != nil }
            await self.pause(0.05)
            try self.expect(self.darkness(self.dim(of: self.topSheet)) > 0.99, "\(name): the page behind darkens late")
        }
        try expect(topSheet != nil, "\(name) did not open")
    }

    private func close() async throws {
        guard let sheet = topSheet else { throw Failure(why: "No pop-up to close") }
        let button = try await reach("Close")
        try await glide("\(sheet.sheetTitle) closes", { sheet.surface.window == nil ? nil : sheet.surface.layer.presentation()?.frame.minY }) {
            let dim = self.dim(of: sheet)
            self.press(button)
            await self.pause(0.05)
            try self.expect(self.darkness(dim) < 0.01, "\(sheet.sheetTitle): the page behind clears late")
        }
        try expect(topSheet !== sheet, "\(sheet.sheetTitle) did not close")
    }

    /// The dark layer behind a pop-up, and how dark it is on screen right now.
    private func dim(of sheet: TrackSheetController?) -> UIView? {
        sheet?.presentationController?.containerView?.subviews.first
    }

    private func darkness(_ dim: UIView?) -> Float {
        guard let dim, dim.window != nil else { return 0 }
        return (dim.layer.presentation() ?? dim.layer).opacity
    }

    // MARK: - Finding buttons

    /// The button of that name once a finger could press it: on, on screen, and with nothing in front.
    private func reach(_ name: String) async throws -> UIControl {
        let end = CACurrentMediaTime() + 10
        var last = "No button “\(name)”"
        while CACurrentMediaTime() < end {
            for control in controls(named: name) {
                if isReachable(control) { return control }
                last = "“\(name)” is there but something is in front of it, or it is off"
                scrollIntoView(control)
                if isReachable(control) { return control }
            }
            await pause(0.05)
        }
        throw Failure(why: last)
    }

    /// Front to back, without this test's own window and the keyboard's.
    private var windows: [UIWindow] {
        scene.windows
            .filter { !$0.isHidden && $0 !== guardWindow && !NSStringFromClass(Swift.type(of: $0)).contains("TextEffects") && !NSStringFromClass(Swift.type(of: $0)).contains("Keyboard") }
            .enumerated()
            .sorted { ($0.element.windowLevel.rawValue, $0.offset) > ($1.element.windowLevel.rawValue, $1.offset) }
            .map(\.element)
    }

    private func controls(named name: String) -> [UIControl] {
        var found: [UIControl] = []
        func walk(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            for child in view.subviews.reversed() { walk(child) }
            if let control = view as? UIControl, (control.accessibilityLabel ?? (control as? UIButton)?.title(for: .normal)) == name { found.append(control) }
        }
        windows.forEach(walk)
        return found
    }

    private func isReachable(_ control: UIControl) -> Bool {
        guard control.isEnabled, let window = control.window else { return false }
        let point = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: nil)
        guard window.bounds.contains(point) else { return false }
        for front in windows {
            if let hit = front.hitTest(front.convert(point, from: window), with: nil) {
                return hit === control || hit.isDescendant(of: control)
            }
        }
        return false
    }

    private func scrollIntoView(_ control: UIControl) {
        var parent = control.superview
        while let view = parent, !(view is UIScrollView) { parent = view.superview }
        guard let scroll = parent as? UIScrollView, !scroll.isDragging, !scroll.isDecelerating else { return }
        let box = control.convert(control.bounds, to: scroll)
        let highest = -scroll.adjustedContentInset.top
        let lowest = max(highest, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
        scroll.contentOffset.y = min(max(box.midY - scroll.bounds.height / 2, highest), lowest)
        scroll.layoutIfNeeded()
    }

    private var topSheet: TrackSheetController? {
        var top = delegate.window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top as? TrackSheetController
    }

    // MARK: - Measuring

    /// GitHub's Macs are too slow to judge speed on: there the numbers are only written down.
    private static let isSimulator: Bool = {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }()

    /// Asserts only run in a build made without speed optimization.
    private static let isFastBuild: Bool = {
        var isFast = true
        assert({ isFast = false; return true }())
        return isFast
    }()

    /// Records one place on every frame while `act` moves it. A jump has no places between start and end.
    private func glide(_ name: String, _ place: @escaping @MainActor () -> CGFloat?, _ act: () async throws -> Void) async throws {
        let tape = FrameTape(place)
        await pause(0.1)
        try await act()
        await pause(1)
        tape.stop()
        guard let from = tape.places.first, let to = tape.places.last else { throw Failure(why: "\(name): nothing to measure") }
        let way = abs(to - from)
        let between = Set(tape.places.filter { abs($0 - from) > way * 0.02 && abs($0 - to) > way * 0.02 }.map { ($0 * 2).rounded() }).count
        let step = zip(tape.places, tape.places.dropFirst()).map { abs($1 - $0) }.max() ?? 0
        let share = way > 0 ? Int((step / way * 100).rounded()) : 0
        notes.append("\(name): \(Int(way)) pt, \(between) places between, biggest step \(share)%, \(tape.pace)")
        try expect(way >= 20, "\(name): nothing moved")
        try expect(Motion.isReduced || (between >= 3 && (share <= 60 || Self.isSimulator)), "\(name): it jumped instead of gliding")
    }

    /// For what fades or slides as a whole page: only the time between frames.
    private func smooth(_ name: String, _ act: () async throws -> Void) async throws {
        let tape = FrameTape { nil }
        await pause(0.1)
        try await act()
        await pause(0.8)
        tape.stop()
        notes.append("\(name): \(tape.pace)")
        try expect(tape.longest < 0.25 || Self.isSimulator, "\(name): the app froze for \(Int(tape.longest * 1000)) ms")
    }

    // MARK: - Starting the app again

    private func closeEverything() async {
        if let root = delegate.window?.rootViewController, root.presentedViewController != nil { root.dismiss(animated: false) }
        await pause(0.5)
        TrackStore.shared.endDemo()
        await pause(0.2)
    }

    /// The app's own start, as after a tap on its icon.
    private func openApp() {
        // An open workout would hide "Start workout". The real one comes back at the end.
        TrackStore.shared.commit { var state = $0; state.active = nil; state.restUntil = nil; return state }
        let old = delegate.window
        delegate.start(in: scene, url: nil)
        old?.isHidden = true
    }

    private func restart(asNew: Bool) async {
        await closeEverything()
        UserDefaults.standard.set(!asNew, forKey: TutorialViewController.seenKey)
        openApp()
        await pause(2)
    }

    /// Starts the app and says, frame by frame, what the user sees.
    private func watchStart(for seconds: Double) async -> [String] {
        var seen: [String] = []
        openApp()
        let tape = FrameTape { [weak self] in
            guard let now = self?.front, seen.last != now else { return nil }
            seen.append(now)
            return nil
        }
        await pause(seconds)
        tape.stop()
        return seen
    }

    /// What covers the screen. Home counts as soon as any of it shines through.
    private var front: String {
        func covers(_ view: UIView) -> Bool { (view.layer.presentation() ?? view.layer).opacity > 0.99 }
        if let page = SceneDelegate.rootTabs?.presentedViewController as? TutorialViewController, page.view.window != nil, covers(page.view) { return "tutorial" }
        if let intro = delegate.window?.subviews.last(where: { $0 is LaunchIntroView }), covers(intro) { return "intro" }
        return "home"
    }

    // MARK: - The report

    private func photograph() -> UIImage {
        UIGraphicsImageRenderer(bounds: scene.coordinateSpace.bounds).image { _ in
            for window in windows.reversed() { window.drawHierarchy(in: window.frame, afterScreenUpdates: false) }
        }
    }

    private func report() {
        let failed = results.filter { $0.problem != nil }.count
        let title = failed == 0 ? "All \(results.count) passed" : "\(failed) of \(results.count) failed"
        let device = UIDevice.current
        var lines = ["Track phone test: \(title)", "\(device.systemName) \(device.systemVersion), \(UIScreen.main.maximumFramesPerSecond) Hz, motion \(Motion.scale), reduced \(Motion.isReduced), \(Self.isFastBuild ? "Release" : "Debug") build"]
        for result in results {
            lines.append("\(result.problem == nil ? "PASS" : "FAIL") \(result.name)")
            if let problem = result.problem { lines.append("  why: \(problem)") }
            lines += result.notes.map { "  \($0)" }
        }
        let text = lines.joined(separator: "\n")
        try? text.write(to: URL.documentsDirectory.appending(path: "phone-test.txt"), atomically: true, encoding: .utf8)

        let sheet = TrackSheetController(title: title, subtitle: "Copy the report and send it to Claude.")
        sheet.loadViewIfNeeded()
        for result in results {
            sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
            sheet.bodyStack.addArrangedSubview(makeLabel(result.name, font: Tokens.Font.t16, color: result.problem == nil ? Tokens.Color.text : Tokens.Color.red))
            sheet.bodyStack.addArrangedSubview(makeLabel(result.problem ?? "Passed", font: Tokens.Font.t14, color: Tokens.Color.muted))
            if let picture = result.picture {
                let view = UIImageView(image: picture)
                view.contentMode = .scaleAspectFit
                view.heightAnchor.constraint(equalTo: view.widthAnchor, multiplier: picture.size.height / picture.size.width).isActive = true
                sheet.bodyStack.addArrangedSubview(view)
            }
        }
        let copy = PillButton(style: .primary, title: "Copy report", wide: true)
        copy.addAction(UIAction { [weak copy] _ in
            UIPasteboard.general.string = text
            copy?.title = "Copied"
        }, for: .touchUpInside)
        sheet.footContainer.addArrangedSubview(copy)
        delegate.window?.rootViewController?.present(sheet, animated: true)
    }
}

/// Keeps one number per frame, and how long the frames took.
/// shortcut: counts frames the app was late for; a frame iOS itself drops while drawing only shows in a recording.
@MainActor
private final class FrameTape: NSObject {
    private(set) var places: [CGFloat] = []
    private(set) var longest: CFTimeInterval = 0
    private var late = 0
    private var frames = 0
    private var last: CFTimeInterval?
    private var link: CADisplayLink?
    private let place: @MainActor () -> CGFloat?

    init(_ place: @escaping @MainActor () -> CGFloat?) {
        self.place = place
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    var pace: String { "\(late) late of \(frames) frames, longest \(Int(longest * 1000)) ms" }

    @objc private func tick(_ link: CADisplayLink) {
        if let last {
            let gap = link.timestamp - last
            frames += 1
            longest = max(longest, gap)
            if gap > link.duration * 1.5 { late += 1 }
        }
        last = link.timestamp
        if let now = place() { places.append(now) }
    }

    func stop() {
        link?.invalidate()
        link = nil
    }
}

/// Says when each step of opening a workout ended, counted from the tap. Only in this test copy.
@MainActor
enum OpenClock {
    private static var from: CFTimeInterval = 0
    private static var marks: [String] = []

    static var text: String { marks.joined(separator: ", ") }

    static func start() {
        from = CACurrentMediaTime()
        marks = []
    }

    static func mark(_ step: String) {
        marks.append("\(step) \(Int(((CACurrentMediaTime() - from) * 1000).rounded())) ms")
    }
}

/// Keeps fingers off the app while the test runs, and says which part is on.
private final class PhoneTestWindow: UIWindow {
    private let label = makeLabel("", font: Tokens.Font.t12, lines: 1)

    override var canBecomeKey: Bool { false }

    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        windowLevel = .alert + 2
        backgroundColor = .clear
        let page = PhoneTestPage()
        page.view.backgroundColor = .clear
        label.backgroundColor = Tokens.Color.bg
        page.view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: page.view.centerXAnchor),
            label.bottomAnchor.constraint(equalTo: page.view.bottomAnchor),
        ])
        rootViewController = page
    }

    required init?(coder: NSCoder) { fatalError() }

    func say(_ words: String) { label.text = "Testing, hands off: \(words)" }
}

private final class PhoneTestPage: UIViewController {
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
}
