import UIKit

/// The finish page's body: what the workout trained, each muscle in its rank colour.
final class WorkoutRanksCard: GradientSurfaceView {
    var onAddBodyweight: (() -> Void)?
    private var ranks: WorkoutRanks
    /// Still showing the ranks from before the workout; `playRise` swaps them.
    private var isBefore: Bool

    private let button = CardRowButton()
    private let titleLabel = makeLabel("", font: Tokens.Font.t28)
    private let wordLabel = makeLabel("", font: Tokens.Font.t28, lines: 1)
    private let lineLabel = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.muted)
    private let chevron = makeChevron()
    private let titleRow = UIStackView()
    private let bodies = UIStackView()

    init(_ ranks: WorkoutRanks, playsRise: Bool) {
        self.ranks = ranks
        isBefore = playsRise && ranks.rise != nil
        super.init(kind: .card)

        titleRow.addArrangedSubview(titleLabel)
        titleRow.addArrangedSubview(wordLabel)
        titleRow.alignment = .leading
        let text = UIStackView(arrangedSubviews: [titleRow, lineLabel])
        text.axis = .vertical
        text.alignment = .leading
        text.spacing = Tokens.Space.tight
        let head = UIStackView(arrangedSubviews: [text, chevron])
        head.alignment = .center
        head.spacing = Tokens.Space.s3

        bodies.distribution = .fillEqually
        bodies.spacing = Tokens.Space.s6
        bodies.translatesAutoresizingMaskIntoConstraints = false
        let bodyHost = UIView()
        bodyHost.addSubview(bodies)

        let content = UIStackView(arrangedSubviews: [head, bodyHost])
        content.axis = .vertical
        content.spacing = Tokens.Space.s4
        content.isUserInteractionEnabled = false
        button.addPadded(content)
        button.isAccessibilityElement = true
        button.addAction(UIAction { [weak self] _ in self?.onAddBodyweight?() }, for: .touchUpInside)
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)

        // Two figures side by side are as tall as the card is wide, less the gap between them.
        // A page a little too tall shrinks them by up to one more gap; a page with room to spare spreads out round them.
        let full = bodyHost.heightAnchor.constraint(greaterThanOrEqualTo: bodyHost.widthAnchor, constant: -Tokens.Space.s6)
        full.priority = Self.fullBodies
        let snug = bodyHost.heightAnchor.constraint(equalTo: bodyHost.widthAnchor, constant: -Tokens.Space.s6)
        snug.priority = UILayoutPriority(1)
        let widest = bodies.widthAnchor.constraint(equalTo: bodyHost.widthAnchor)
        widest.priority = .defaultLow
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            bodyHost.heightAnchor.constraint(greaterThanOrEqualTo: bodyHost.widthAnchor, constant: -2 * Tokens.Space.s6),
            full, snug, widest,
            bodies.centerXAnchor.constraint(equalTo: bodyHost.centerXAnchor),
            bodies.centerYAnchor.constraint(equalTo: bodyHost.centerYAnchor),
            bodies.widthAnchor.constraint(lessThanOrEqualTo: bodyHost.widthAnchor),
            bodies.heightAnchor.constraint(lessThanOrEqualTo: bodyHost.heightAnchor),
        ])
        show()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Gives way before any text does; `shrinksToFit` is what pushes it.
    private static let fullBodies = UILayoutPriority(UILayoutPriority.defaultHigh.rawValue - 2)
    static let shrinksToFit = UILayoutPriority(UILayoutPriority.defaultHigh.rawValue - 1)

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let rise = ranks.rise else { titleRow.axis = .horizontal; return }
        let font: [NSAttributedString.Key: Any] = [.font: wordLabel.font as Any]
        let space = " ".size(withAttributes: font).width
        // The rank goes under the title on a narrow phone. Both words count, so the swap never moves it.
        let words = [rise.before, rise.after].map { Self.word($0).size(withAttributes: font).width }
        let needed = titleLabel.intrinsicContentSize.width + space + (words.max() ?? 0).rounded(.up)
        let stacks = needed > bounds.width - 2 * Tokens.Space.s4
        titleRow.axis = stacks ? .vertical : .horizontal
        titleRow.spacing = stacks ? 0 : space
    }

    var hasRise: Bool { ranks.rise != nil }

    /// The new rank pops in where the old one was. Returns the word, or nil when there is nothing to play.
    func playRise() -> UIView? {
        guard isBefore, let rise = ranks.rise else { return nil }
        isBefore = false
        Motion.crossFade(bodies, animated: true) { self.showBodies() }
        showWord(rise.after)
        Motion.popIn(wordLabel, fromLeading: true)
        Motion.fade(Motion.standard) { self.lineLabel.alpha = 1 }
        return wordLabel
    }

    /// New data, such as a bodyweight entered from this card.
    func update(_ ranks: WorkoutRanks) {
        guard ranks != self.ranks else { return }
        self.ranks = ranks
        isBefore = false
        Motion.crossFade(button, animated: window != nil) {
            self.show()
            self.layoutIfNeeded()
        }
    }

    private func show() {
        titleLabel.text = ranks.title
        let line = NSMutableAttributedString()
        for word in ranks.line {
            line.append(NSAttributedString(string: word.text, attributes: word.rank.map { [.foregroundColor: Tokens.Color.rank[$0]] }))
        }
        lineLabel.attributedText = line
        lineLabel.alpha = isBefore ? 0 : 1
        wordLabel.isHidden = ranks.rise == nil
        if let rise = ranks.rise { showWord(isBefore ? rise.before : rise.after) }
        chevron.isHidden = !ranks.needsBodyweight
        showBodies()

        button.isUserInteractionEnabled = ranks.needsBodyweight
        button.accessibilityTraits = ranks.needsBodyweight ? .button : .staticText
        button.accessibilityLabel = [ranks.title, ranks.rise.map { Self.word($0.after) }].compactMap { $0 }.joined(separator: " ")
        button.accessibilityValue = line.string
        setNeedsLayout()
    }

    private static func word(_ rank: Int?) -> String {
        rank.map { MuscleRanks.ranks[$0] } ?? "Unranked"
    }

    private func showWord(_ rank: Int?) {
        wordLabel.text = Self.word(rank)
        wordLabel.textColor = rank.map { Tokens.Color.rank[$0] } ?? Tokens.Color.muted
    }

    private func showBodies() {
        var colors: [String: UIColor] = [:]
        for muscle in ranks.muscles {
            let rank = isBefore ? muscle.before : muscle.after
            colors[muscle.name] = ranks.needsBodyweight ? Tokens.Color.green : rank.map { Tokens.Color.bodyRank[$0] }
        }
        bodies.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for side in [BodyView.Side.front, .back] {
            bodies.addArrangedSubview(BodyView(side: side, colors: colors))
        }
    }
}
