import UIKit

/// All badges: the one closest to done, the earned ones hardest first, then the open ones in order.
final class AchievementsSheetController: TrackSheetController {
    private let items: [QuestProgressItem]

    init() {
        let items = Metrics.questProgress(TrackStore.shared.state.sessions)
        self.items = items
        let done = items.filter { $0.completed != nil }.count
        super.init(title: "Badges", subtitle: "\(done) of \(items.count) completed", tall: true)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let counts = Metrics.questCounts(TrackStore.shared.state.sessions, at: nowMs())
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        if let next = Metrics.nextQuest(items, counts: counts) {
            bodyStack.addArrangedSubview(makeNextCard(next, count: next.count(in: counts)))
            bodyStack.addArrangedSubview(spacer(Tokens.Space.s6))
        }

        let earned = items.filter { $0.completed != nil }
        let ordered: [QuestProgressItem] = earned.reversed() + items.filter { $0.completed == nil }
        let cells = ordered.map { item -> BadgeCell in
            let count = item.quest.count(in: counts)
            return BadgeCell(item, count: count) { [weak self] medal in
                self?.present(BadgeSheetController(item, count: count, from: medal), animated: true)
            }
        }
        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = Tokens.Space.s6
        for start in stride(from: 0, to: cells.count, by: BadgeCell.perRow) {
            grid.addArrangedSubview(BadgeCell.row(Array(cells[start..<min(start + BadgeCell.perRow, cells.count)])))
        }
        bodyStack.addArrangedSubview(grid)
    }

    private func makeNextCard(_ quest: QuestDef, count: Int) -> UIView {
        let progress = "\(count) of \(quest.threshold) \(quest.progressUnit)"
        let reward = "\(quest.xp) XP"
        let head = UIStackView(arrangedSubviews: [
            makeLabel("Next", font: Tokens.Font.t12Regular, color: Tokens.Color.muted),
            UIView(),
            makeLabel(reward, font: Tokens.Font.t12Regular, color: Tokens.Color.muted),
        ])
        let progressLbl = makeLabel(progress, font: Tokens.Font.t16)
        let info = UIStackView(arrangedSubviews: [head, progressLbl, BarView(value: CGFloat(count) / CGFloat(quest.threshold))])
        info.axis = .vertical
        info.spacing = Tokens.Space.tight
        info.setCustomSpacing(Tokens.Space.s2, after: progressLbl)

        let row = UIStackView(arrangedSubviews: [MedalView(quest: quest, earned: false, size: Tokens.Size.medalSmall), info])
        row.alignment = .center
        row.spacing = Tokens.Space.s3
        let card = GradientSurfaceView(kind: .float, radius: Tokens.Radius.card)
        card.addPadded(row)
        card.isAccessibilityElement = true
        card.accessibilityLabel = "Next badge, \(quest.title)"
        card.accessibilityValue = "\(progress), \(reward)"
        return card
    }
}

/// One badge up close: its rule, when it was earned or how far along it is, and its reward.
/// It grows out of the medal that was tapped.
final class BadgeSheetController: TrackSheetController {
    private let item: QuestProgressItem
    private let count: Int

    init(_ item: QuestProgressItem, count: Int, from medal: MedalView) {
        self.item = item
        self.count = count
        super.init(title: item.quest.title, subtitle: item.quest.description)
        heroSource = medal
        MorphProbe.markTap("badge-open")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let quest = item.quest
        let medal = MedalView(quest: quest, earned: item.completed != nil, size: Tokens.Size.medalHero)
        hero = medal
        let medalRow = UIStackView(arrangedSubviews: [medal])
        medalRow.axis = .vertical
        medalRow.alignment = .center
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
        bodyStack.addArrangedSubview(medalRow)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))

        let status: UIView
        if let earned = item.completed {
            status = makeDetailTile(title: "Earned", value: Format.shortDay(earned.date), detail: Format.year(earned.date))
        } else {
            bodyStack.addArrangedSubview(BarView(value: CGFloat(count) / CGFloat(quest.threshold)))
            bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
            status = makeDetailTile(title: "Progress", value: "\(count) of \(quest.threshold)", detail: quest.progressUnit)
        }
        let reward = makeDetailTile(
            title: "Reward",
            value: item.completed.map { "+\($0.xp) XP" } ?? "\(quest.xp) XP",
            valueColor: item.completed != nil ? Tokens.Color.green : Tokens.Color.text,
            detail: quest.difficulty.rawValue
        )
        let tiles = UIStackView(arrangedSubviews: [status, reward])
        tiles.distribution = .fillEqually
        tiles.spacing = Tokens.Space.s3
        bodyStack.addArrangedSubview(tiles)
    }
}

/// A badge in a row of three: its medal over what it counts, or over how far along it is.
final class BadgeCell: UIControl {
    static let perRow = 3
    let medal: MedalView

    override var isHighlighted: Bool {
        didSet { showPress(isHighlighted) }
    }

    init(_ item: QuestProgressItem, count: Int, onTap: @escaping (MedalView) -> Void) {
        let quest = item.quest
        let earned = item.completed != nil
        medal = MedalView(quest: quest, earned: earned, size: Tokens.Size.medal)
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = quest.title
        accessibilityValue = item.completed.map { "\(quest.description), earned \(Format.shortDayYear($0.date))" }
            ?? "\(count) of \(quest.threshold) \(quest.progressUnit)"
        addAction(UIAction { [medal] _ in onTap(medal) }, for: .touchUpInside)

        let caption = makeLabel(
            Self.caption(quest, count: earned ? 0 : count),
            font: Tokens.Font.t14Strong, color: earned ? Tokens.Color.text : Tokens.Color.muted
        )
        caption.textAlignment = .center
        let stack = UIStackView(arrangedSubviews: [medal, caption])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Tokens.Space.s2
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            // Keeps two long captions side by side from reading as one line.
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.Space.s1),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Tokens.Space.s1),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    static func row(_ cells: [BadgeCell]) -> UIStackView {
        let row = UIStackView(arrangedSubviews: cells)
        row.alignment = .top
        row.distribution = .fillEqually
        return row
    }

    /// "Workouts in a week", or "23 of 50 workouts" on the way; a line never breaks inside the short words.
    private static func caption(_ quest: QuestDef, count: Int) -> String {
        guard count > 0 else {
            return (quest.unit.prefix(1).uppercased() + quest.unit.dropFirst())
                .replacingOccurrences(of: "in a ", with: "in\u{00a0}a\u{00a0}")
        }
        return "\(count)\u{00a0}of\u{00a0}\(quest.threshold) \(quest.metric.shortUnit)"
            .replacingOccurrences(of: "this week", with: "this\u{00a0}week")
    }
}
