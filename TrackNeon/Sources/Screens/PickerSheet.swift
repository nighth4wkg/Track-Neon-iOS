import UIKit

/// Exercise picker sheet (Add exercise, Swap exercise, or CSV name matching).
final class PickerSheetController: TrackSheetController {
    /// Adds the exercise and gives back how to take it out again.
    private var onAdd: ((String) -> () -> Void)?
    private var isAdding: Bool { onAdd != nil }
    private let matchMuscle: String?
    private let likeName: String?
    private let detailProvider: ((String) -> String?)?
    private let topView: UIView?
    private let onPick: (String) -> Void

    private let searchField = SearchFieldView(accessibilityLabel: "Search exercises")
    private let muscleBtn: MuscleButton
    private let muscles: [String]
    private var selectedMuscle = "All"
    private var query = ""
    private var shownCount = 30
    private var undos: [String: () -> Void] = [:]
    /// The same exercise can be in two lists at once; both rows change together.
    private var showAdded: [String: [() -> Void]] = [:]
    private let usage: [String: Int]
    private let library: [String]
    private let recents: [String]

    convenience init(onAdd: @escaping (String) -> () -> Void) {
        self.init(title: "Add exercise", onPick: { _ in })
        self.onAdd = onAdd
    }

    init(title: String, subtitle: String? = nil, top: UIView? = nil, match: String? = nil, like: String? = nil, detail: ((String) -> String?)? = nil, onPick: @escaping (String) -> Void) {
        self.matchMuscle = match
        self.likeName = like ?? subtitle
        self.detailProvider = detail
        self.topView = top
        self.onPick = onPick
        let state = TrackStore.shared.state
        let ld = LiftDetection.shared
        self.usage = ExerciseSearch.usageScores(splits: state.splits, sessions: state.sessions)
        let lib = ld.withOwnNames(state)
        self.library = lib
        let libByKey = Dictionary(lib.map { (ld.exerciseKey($0), $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var recentOut: [String] = []
        outer: for s in state.sessions {
            for ex in s.exercises {
                let k = ld.exerciseKey(ex.name)
                if seen.insert(k).inserted, let match = libByKey[k] {
                    recentOut.append(match)
                    if recentOut.count >= 3 { break outer }
                }
            }
        }
        self.recents = recentOut
        self.muscles = ["All"] + ld.groups
        self.muscleBtn = MuscleButton(muscles: ld.groups)
        super.init(title: title, subtitle: subtitle, bare: false, tall: true)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        pinnedContainer.addArrangedSubview(spacer(0))
        if let topView {
            pinnedContainer.addArrangedSubview(topView)
        }
        let searchRow = UIStackView(arrangedSubviews: [searchField, muscleBtn])
        searchRow.axis = .horizontal
        searchRow.spacing = Tokens.Space.s2
        pinnedContainer.addArrangedSubview(searchRow)

        searchField.onInput = { [weak self] text in
            self?.query = text
            self?.shownCount = 30
            self?.rebuildList()
        }
        muscleBtn.addAction(UIAction { [weak self] _ in self?.openMuscles() }, for: .touchUpInside)

        rebuildList()
        let toWarm = library
        DispatchQueue.global(qos: .userInitiated).async { ExerciseSearch.warm(toWarm) }
    }

    private func openMuscles() {
        view.endEditing(true)
        let sheet = TrackSheetController(title: "Muscle")
        let card = CardGroupView(inSheet: true)
        for muscle in muscles {
            let isChosen = muscle == selectedMuscle
            let row = ListRowButton(title: muscle == "All" ? "All muscles" : muscle, leadingView: BodyPartView(muscle: muscle), trailingView: isChosen ? makeCheckmark() : nil)
            if isChosen { row.accessibilityTraits.insert(.selected) }
            row.addAction(UIAction { [weak self, weak sheet] _ in
                self?.choose(muscle)
                sheet?.dismiss(animated: true)
            }, for: .touchUpInside)
            card.addRow(row)
        }
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    private func choose(_ muscle: String) {
        selectedMuscle = muscle
        muscleBtn.show(muscle)
        shownCount = 30
        rebuildList()
        scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.adjustedContentInset.top), animated: false)
    }

    private func rebuildList() {
        showAdded = [:]
        bodyStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let ld = LiftDetection.shared
        let choices = TrackStore.shared.state.settings.lifts ?? [:]
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        let trimmedKey = trimmed.isEmpty ? "" : ld.exerciseKey(trimmed)
        let hasCustom = !trimmed.isEmpty && !library.contains(where: { ld.exerciseKey($0) == trimmedKey })

        // Best match (for swap / CSV match)
        if trimmed.isEmpty && selectedMuscle == "All", let matchMuscle {
            let matches = bestMatches(muscle: matchMuscle, choices: choices)
            if !matches.isEmpty {
                bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
                bodyStack.addArrangedSubview(makeLabel("Best match", font: Tokens.Font.t14, color: Tokens.Color.muted))
                bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
                let stack = makeStack()
                for m in matches { stack.addArrangedSubview(makeRow(name: m, choices: choices)) }
                bodyStack.addArrangedSubview(stack)
            }
        }

        // Recent (when adding)
        if matchMuscle == nil && trimmed.isEmpty && selectedMuscle == "All" {
            if !recents.isEmpty {
                bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
                bodyStack.addArrangedSubview(makeLabel("Recent", font: Tokens.Font.t14, color: Tokens.Color.muted))
                bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
                let stack = makeStack()
                for r in recents { stack.addArrangedSubview(makeRow(name: r, choices: choices)) }
                bodyStack.addArrangedSubview(stack)
            }
        }

        // Filtered results first so algo matches appear immediately at the top
        let pool = selectedMuscle == "All" ? library : library.filter { ld.musclesFor($0, choices: choices).contains(selectedMuscle) }
        let results = ExerciseSearch.rankedExercises(names: pool, query: trimmed, usage: usage)

        if !results.isEmpty || trimmed.isEmpty {
            bodyStack.addArrangedSubview(spacer(bodyStack.arrangedSubviews.isEmpty ? Tokens.Space.s3 : Tokens.Space.s6))
            // With a muscle picked, the button beside the search already says what the list is.
            if !trimmed.isEmpty || selectedMuscle == "All" {
                bodyStack.addArrangedSubview(makeLabel(trimmed.isEmpty ? "All exercises" : Format.plural(results.count, "result"), font: Tokens.Font.t14, color: Tokens.Color.muted))
                bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
            }

            let stack = makeStack()
            for name in results.prefix(shownCount) {
                stack.addArrangedSubview(makeRow(name: name, choices: choices))
            }
            bodyStack.addArrangedSubview(stack)

            if results.count > shownCount {
                bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
                let moreBtn = PillButton(style: .secondary, title: "Show more", wide: true)
                moreBtn.addAction(UIAction { [weak self] _ in
                    self?.shownCount += 30
                    self?.rebuildList()
                }, for: .touchUpInside)
                bodyStack.addArrangedSubview(moreBtn)
            }
        }

        // Custom name row sits below algo matches (or at top when there are 0 matches)
        if hasCustom {
            bodyStack.addArrangedSubview(spacer(bodyStack.arrangedSubviews.isEmpty ? Tokens.Space.s3 : Tokens.Space.s4))
            bodyStack.addArrangedSubview(makeLabel("Or add custom", font: Tokens.Font.t14, color: Tokens.Color.muted))
            bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
            bodyStack.addArrangedSubview(makeRow(name: trimmed, choices: choices))
        }
    }

    private func bestMatches(muscle: String, choices: [String: String]) -> [String] {
        let ld = LiftDetection.shared
        let like = likeName ?? ""
        let words = Set(ld.nameKey(like).split(separator: " ").map(String.init))
        func shared(_ name: String) -> Int {
            ld.nameKey(name).split(separator: " ").filter { words.contains(String($0)) }.count
        }
        func liftId(_ name: String) -> String? {
            if case .lift(let l) = ld.detectLift(name) { return l.id }
            return nil
        }
        let targetLift = liftId(like)
        let candidates = ExerciseSearch.rankedExercises(
            names: library.filter { $0 != like && ld.musclesFor($0, choices: choices).contains(muscle) },
            query: "",
            usage: usage
        )
        return candidates.enumerated().sorted { a, b in
            let sa = (targetLift != nil && liftId(a.element) == targetLift) ? 1 : 0
            let sb = (targetLift != nil && liftId(b.element) == targetLift) ? 1 : 0
            if sa != sb { return sa > sb }
            let ua = (usage[ld.exerciseKey(a.element)] ?? 0) > 0 ? 1 : 0
            let ub = (usage[ld.exerciseKey(b.element)] ?? 0) > 0 ? 1 : 0
            if ua != ub { return ua > ub }
            let sha = shared(a.element), shb = shared(b.element)
            if sha != shb { return sha > shb }
            return a.offset < b.offset
        }.prefix(5).map(\.element)
    }

    private func makeStack() -> UIStackView {
        let s = UIStackView()
        s.axis = .vertical
        s.spacing = Tokens.Space.s3
        return s
    }

    private func makeRow(name: String, choices: [String: String]) -> UIView {
        let added = undos[name] != nil
        let card = GradientSurfaceView(kind: .control, radius: Tokens.Radius.card)
        card.translatesAutoresizingMaskIntoConstraints = false

        let nameLbl = makeLabel(name, font: Tokens.Font.t16, color: Tokens.Color.text)
        let detail = detailProvider?(name) ?? LiftDetection.shared.musclesFor(name, choices: choices).first ?? "Exercise"
        let metaLbl = makeLabel(added ? "Added" : detail, font: Tokens.Font.t14, color: added ? Tokens.Color.green : Tokens.Color.muted)
        let titles = UIStackView(arrangedSubviews: [nameLbl, metaLbl])
        titles.axis = .vertical
        titles.spacing = Tokens.Space.tight
        titles.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let hit = UIControl()
        hit.translatesAutoresizingMaskIntoConstraints = false
        hit.isAccessibilityElement = true
        hit.accessibilityTraits = .button
        hit.accessibilityLabel = "\(isAdding ? (added ? "Remove" : "Add") : "Use") \(name)"
        card.addSubview(hit)

        let btn = ControlButton(
            icon: Tokens.symbol(added ? "checkmark" : "plus", size: Tokens.IconSize.medium, weight: .bold),
            surface: added ? .green : .card,
            color: added ? Tokens.Color.onGreen : Tokens.Color.text
        )
        btn.isUserInteractionEnabled = false

        if isAdding {
            showAdded[name, default: []].append { [weak self, weak hit, weak btn, weak metaLbl] in
                guard let self, let hit, let btn, let metaLbl else { return }
                let added = self.undos[name] != nil
                hit.accessibilityLabel = "\(added ? "Remove" : "Add") \(name)"
                if let icon = Tokens.symbol(added ? "checkmark" : "plus", size: Tokens.IconSize.medium, weight: .bold) {
                    btn.changeSymbol(to: icon)
                }
                btn.iconColor = added ? Tokens.Color.onGreen : Tokens.Color.text // after the change, so the old symbol keeps its colour
                btn.changeSurface(to: added ? .green : .card)
                Motion.fade(Motion.fast / 2) { metaLbl.alpha = 0 } completion: { [weak self, weak metaLbl] in
                    // Asks again: a fast second tap may have turned it back.
                    let added = self?.undos[name] != nil
                    metaLbl?.text = added ? "Added" : detail
                    metaLbl?.textColor = added ? Tokens.Color.green : Tokens.Color.muted
                    Motion.fade(Motion.fast / 2) { metaLbl?.alpha = 1 }
                }
            }
        }

        let pickAction = UIAction { [weak self] _ in
            guard let self else { return }
            if let onAdd = self.onAdd {
                if let undo = self.undos.removeValue(forKey: name) {
                    undo()
                } else {
                    self.undos[name] = onAdd(name)
                }
                Haptics.tap()
                self.showAdded[name]?.forEach { $0() }
            } else {
                // Dismiss picker BEFORE invoking onPick so follow-up confirm sheets (e.g. Swap "Always") stay visible.
                self.dismissQuickly { self.onPick(name) }
            }
        }
        hit.addAction(pickAction, for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [titles, btn])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s3
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        hit.addSubview(row)

        NSLayoutConstraint.activate([
            card.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.row),
            hit.topAnchor.constraint(equalTo: card.topAnchor),
            hit.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            hit.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            hit.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            row.topAnchor.constraint(equalTo: hit.topAnchor, constant: Tokens.Space.s3),
            row.bottomAnchor.constraint(equalTo: hit.bottomAnchor, constant: -Tokens.Space.s3),
            row.leadingAnchor.constraint(equalTo: hit.leadingAnchor, constant: Tokens.Space.s4),
            row.trailingAnchor.constraint(equalTo: hit.trailingAnchor, constant: -Tokens.Space.s4),
        ])
        return card
    }
}

/// Opens the muscle list. As wide as the longest name, so picking one never resizes the search beside it.
private final class MuscleButton: UIControl {
    private let nameLabel = makeLabel("", font: Tokens.Font.t14Strong, lines: 1)

    override var isHighlighted: Bool {
        didSet { showPress(isHighlighted) }
    }

    init(muscles: [String]) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button

        let bg = GradientSurfaceView(kind: .control, radius: Tokens.Radius.inner)
        bg.isUserInteractionEnabled = false
        bg.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bg)

        let row = UIStackView(arrangedSubviews: [nameLabel, makeChevron()])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s2
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        let widest = muscles.map { ($0 as NSString).size(withAttributes: [.font: Tokens.Font.t14Strong]).width }.max() ?? 0
        nameLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Tokens.Size.control),
            nameLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: widest.rounded(.up)),
            bg.topAnchor.constraint(equalTo: topAnchor),
            bg.bottomAnchor.constraint(equalTo: bottomAnchor),
            bg.leadingAnchor.constraint(equalTo: leadingAnchor),
            bg.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.Space.s4),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Tokens.Space.s4),
        ])
        show("All")
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ muscle: String) {
        nameLabel.text = muscle == "All" ? "Muscle" : muscle
        accessibilityLabel = "Muscle: \(muscle)"
    }
}
