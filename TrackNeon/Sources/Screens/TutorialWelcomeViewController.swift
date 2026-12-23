import UIKit

/// The tutorial's first page: what Track does, shown by a body that climbs from Novice to Elite.
/// Every word is there from the first moment; the motion only plays on top, so Next works at once.
final class TutorialWelcomeViewController: UIViewController {
    private static let start = 1                       // Novice
    private static let top = MuscleRanks.ranks.count - 1
    /// The camera starts this close, then steps back with every rank.
    private static let closeUp: CGFloat = 1.5
    private static let stepBack: [CGFloat] = [1.3, 1.16, 0.97]
    private static let hits: [CGFloat] = [1.02, 1.025, 1.03]
    /// Soft edges of the climbing light, as shares of the body's height.
    private static let edge: CGFloat = 0.12
    private static let bandHeight: CGFloat = 0.26
    private static let sheen: CGFloat = 0.45

    private let onNext: () -> Void
    private let stage = UIView()
    private let camera = UIView()
    private let figure = UIView()
    private let light = BodyView(side: .front, colors: TutorialWelcomeViewController.colors(Tokens.Color.text))
    private var bodies: [BodyView] = []                // one per rank, Novice first
    private var words: [UILabel] = []
    private var bars: [BarView] = []
    private let floorFade = BottomFadeView()
    private var hasPlayed = false

    init(onNext: @escaping () -> Void) {
        self.onNext = onNext
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func colors(_ color: UIColor) -> [String: UIColor] {
        Dictionary(uniqueKeysWithValues: MuscleRanks.muscles.map { ($0, color) })
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg

        let title = makeLabel("Welcome to Track", font: Tokens.Font.t32)
        title.accessibilityTraits = .header
        let head = UIStackView(arrangedSubviews: [
            title,
            makeLabel("Log your sets. See your muscles rank up.", font: Tokens.Font.t14, color: Tokens.Color.muted),
        ])
        head.axis = .vertical
        head.spacing = Tokens.Space.tight

        setupStage()

        let wordHost = UIView()
        let barRow = UIStackView()
        barRow.distribution = .fillEqually
        barRow.spacing = Tokens.Space.s1
        for (i, name) in MuscleRanks.ranks.enumerated() {
            let bar = BarView(value: i <= Self.start ? 1 : 0, color: Tokens.Color.rank[i], height: Tokens.Size.thinBar)
            bars.append(bar)
            barRow.addArrangedSubview(bar)
            let word = makeLabel(name, font: Tokens.Font.t36, color: Tokens.Color.rank[i], lines: 1)
            word.alpha = i == Self.start ? 1 : 0
            words.append(word)
            wordHost.addSubview(word)
            NSLayoutConstraint.activate([
                word.topAnchor.constraint(equalTo: wordHost.topAnchor),
                word.bottomAnchor.constraint(equalTo: wordHost.bottomAnchor),
                word.leadingAnchor.constraint(equalTo: wordHost.leadingAnchor),
            ])
        }

        let next = PillButton(style: .primary, title: "Next")
        next.addAction(UIAction { [weak self] _ in self?.onNext() }, for: .touchUpInside)

        let foot = UIStackView(arrangedSubviews: [
            wordHost,
            barRow,
            makeLabel("Just practice. Nothing here is saved.", font: Tokens.Font.t14, color: Tokens.Color.muted),
            next,
        ])
        foot.axis = .vertical
        foot.setCustomSpacing(Tokens.Space.s2, after: wordHost)
        foot.setCustomSpacing(Tokens.Space.s4, after: barRow)
        foot.setCustomSpacing(Tokens.Space.s3, after: foot.arrangedSubviews[2])

        for v in [stage, head, foot] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Tokens.Space.s4),
            head.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Tokens.Space.s4),
            head.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Tokens.Space.s4),

            stage.topAnchor.constraint(equalTo: head.bottomAnchor, constant: Tokens.Space.s4),
            stage.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stage.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stage.bottomAnchor.constraint(equalTo: foot.topAnchor, constant: -Tokens.Space.s2),

            foot.leadingAnchor.constraint(equalTo: head.leadingAnchor),
            foot.trailingAnchor.constraint(equalTo: head.trailingAnchor),
            foot.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Tokens.Size.dockBottom),
        ])
        if Motion.isReduced { showFinished() }
    }

    private func setupStage() {
        stage.clipsToBounds = true
        stage.isUserInteractionEnabled = false
        camera.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        stage.addSubview(camera)
        figure.translatesAutoresizingMaskIntoConstraints = false
        camera.addSubview(figure)
        bodies = (Self.start...Self.top).map { BodyView(side: .front, colors: Self.colors(Tokens.Color.bodyRank[$0])) }
        for body in bodies + [light] {
            figure.addSubview(body)
            NSLayoutConstraint.activate([
                body.topAnchor.constraint(equalTo: figure.topAnchor),
                body.bottomAnchor.constraint(equalTo: figure.bottomAnchor),
                body.leadingAnchor.constraint(equalTo: figure.leadingAnchor),
                body.trailingAnchor.constraint(equalTo: figure.trailingAnchor),
            ])
            body.isHidden = body !== bodies.first
        }
        floorFade.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(floorFade)
        NSLayoutConstraint.activate([
            figure.topAnchor.constraint(equalTo: camera.topAnchor),
            figure.bottomAnchor.constraint(equalTo: camera.bottomAnchor),
            figure.centerXAnchor.constraint(equalTo: camera.centerXAnchor),

            floorFade.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
            floorFade.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
            floorFade.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
            floorFade.heightAnchor.constraint(equalToConstant: Tokens.Size.nav),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Laid out at its largest and only ever scaled down, so the body stays sharp.
        camera.bounds = CGRect(x: 0, y: 0, width: stage.bounds.width, height: stage.bounds.height * Self.closeUp)
        camera.center = CGPoint(x: stage.bounds.midX, y: 0)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasPlayed else { return }
        hasPlayed = true
        guard !Motion.isReduced else { return }
        let climbs = Self.stepBack.indices.map { Motion.travel * (0.5 + 2.5 * Double($0)) }
        Haptics.rise(from: climbs[0], hits: climbs.map { $0 + Motion.travel }, tail: Motion.travel)
        for (i, delay) in climbs.enumerated() { after(delay) { $0.climb(i) } }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        Haptics.stopRise()
    }

    // MARK: - The climb

    private func after(_ delay: TimeInterval, _ run: @escaping @MainActor (TutorialWelcomeViewController) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.view.window != nil else { return }
            run(self)
        }
    }

    /// Light runs up through the muscles and leaves the next rank's colour behind it.
    private func climb(_ i: Int) {
        let body = bodies[i + 1]
        // Made now, not during layout, when the body may not have its size yet.
        let mask = makeRisingMask(for: body)
        body.mask = mask
        body.isHidden = false
        let rise = Motion.travel * 1.5
        Motion.fade(rise, animations: { mask.frame.origin.y = -body.bounds.height * Self.edge }, completion: { body.mask = nil })
        runLight(rise, alpha: 1)
        Motion.animate(Motion.travel * 2) {
            let scale = Self.stepBack[i] / Self.closeUp
            self.camera.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        after(Motion.travel) { $0.hit(i) }
    }

    private func hit(_ i: Int) {
        let rank = Self.start + i + 1
        bars[rank].setValue(1, animated: true)
        Motion.fade(Motion.fast / 2, animations: {
            self.words[rank - 1].alpha = 0
            // Grows from the head down, so the head never leaves the stage.
            self.figure.transform = CGAffineTransform(translationX: 0, y: self.figure.bounds.height * (Self.hits[i] - 1) / 2)
                .scaledBy(x: Self.hits[i], y: Self.hits[i])
        }, completion: {
            self.words[rank].alpha = 1
            Motion.popIn(self.words[rank])
            Motion.animate(Motion.travel) { self.figure.transform = .identity }
        })
        guard rank == Self.top else { return }
        BadgeLabel.burstConfetti(from: words[rank], in: view)
        Motion.fade(Motion.fast) { self.floorFade.alpha = 0 } // the feet are in by now
        after(Motion.travel * 2) { $0.runLight(Motion.travel * 1.5, alpha: Self.sheen) }
    }

    private func runLight(_ duration: TimeInterval, alpha: CGFloat) {
        let band = makeBandMask()
        light.mask = band
        light.alpha = alpha
        light.isHidden = false
        Motion.fade(duration, animations: { band.frame.origin.y = -band.bounds.height }, completion: { self.light.isHidden = true })
    }

    private func showFinished() {
        bodies.forEach { $0.isHidden = false }
        bars.forEach { $0.setValue(1, animated: false) }
        for (i, word) in words.enumerated() { word.alpha = i == Self.top ? 1 : 0 }
        let scale = Self.stepBack[Self.stepBack.count - 1] / Self.closeUp
        camera.transform = CGAffineTransform(scaleX: scale, y: scale)
        floorFade.alpha = 0
    }

    /// Solid below a soft top edge; waits under the feet.
    private func makeRisingMask(for body: UIView) -> UIView {
        let size = body.bounds.size
        let soft = size.height * Self.edge
        let mask = UIView(frame: CGRect(x: 0, y: size.height, width: size.width, height: size.height + soft))
        let top = BottomFadeView(frame: CGRect(x: 0, y: 0, width: size.width, height: soft))
        let solid = UIView(frame: CGRect(x: 0, y: soft, width: size.width, height: size.height))
        solid.backgroundColor = Tokens.Color.bg
        mask.addSubview(top)
        mask.addSubview(solid)
        return mask
    }

    /// A strip of light, soft on both sides; waits under the feet.
    private func makeBandMask() -> UIView {
        let size = light.bounds.size
        let height = size.height * Self.bandHeight
        let mask = UIView(frame: CGRect(x: 0, y: size.height, width: size.width, height: height))
        let top = BottomFadeView(frame: CGRect(x: 0, y: 0, width: size.width, height: height / 3))
        let tail = BottomFadeView(frame: CGRect(x: 0, y: height / 3, width: size.width, height: height * 2 / 3))
        tail.transform = CGAffineTransform(scaleX: 1, y: -1)
        mask.addSubview(top)
        mask.addSubview(tail)
        return mask
    }
}
