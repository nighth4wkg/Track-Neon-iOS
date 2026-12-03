import UIKit

/// Persistent UIKit exercise card with a clipsToBounds viewport so its height animates in lockstep
/// with sibling cards' Y positions (zero collision on expand/collapse).
final class ExerciseCardView: UIView {
    struct Config {
        let exercise: Exercise
        let index: Int
        let isExpanded: Bool
        let isCurrent: Bool
        let unit: WeightUnit
        let restSeconds: Int
        let autoLog: Bool
        let muscle: String
        let lastFirst: String?
        let prKg: Double?
        let bodyOnly: Bool
        let repsOnly: Bool
        let step: Double
        let armedHeader: Bool
        let armedSetId: String?
        let justCompletedSetId: String?
        let lastSetText: (Int) -> String?
        let lastSetObj: (Int) -> TrainingSet?
        let suggested: (Int) -> SuggestedSets.Target?
    }

    struct Callbacks {
        let onOpen: () -> Void
        let onOptions: () -> Void
        let onRemoveExercise: () -> Void
        let onArmHeader: (Bool) -> Void
        let onArmSet: (String, Bool) -> Void
        let onRemoveSet: (String) -> Void
        let onAddSet: () -> Void
        let onWhySet: (String, TrainingSet, SuggestedSets.Target) -> Void
        let onEditSet: (TrainingSet, SetInput, Bool, SuggestedSets.Target?) -> Void
        let onToggleSet: (TrainingSet, SetInput, [SunkField], SunkField, SunkField) -> Void
    }

    let exerciseId: String
    let surface = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
    private let clip = UIView()

    // Closed header
    private let closedBtn = UIControl()
    private let tile = TileRingView()
    private let closedName = makeLabel("", font: Tokens.Font.t16)
    private let closedDetail = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.muted, lines: 1)
    private let chevron = UIImageView(image: Tokens.symbol("chevron.down", size: Tokens.IconSize.medium, weight: .semibold))

    // Open header
    private let openHeader = UIView()
    private let openName = makeLabel("", font: Tokens.Font.t20)
    private let openSub = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.muted)
    private let moreBtn = ControlButton(icon: Tokens.symbol("ellipsis", size: Tokens.IconSize.regular), flat: true)
    private let removeExBtn = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.regular, weight: .bold), flat: true, color: Tokens.Color.red)
    private var headerSwipe: SwipeArmHandler?

    // Open body (column headers + set rows + Add set)
    private let bodyContainer = UIView()
    private let colHeader = UIView()
    private let colUnitLabel = makeLabel("kg", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
    private let rowsStack = UIStackView()
    private let addSetBtn = UIButton(type: .system)

    private var callbacks: Callbacks?
    private var isExpanded = false
    private var isHeaderArmed = false
    private var swipeHandlers: [SwipeArmHandler] = []
    private var lastConfig: Config?
    private var renderedSetSignature: String = ""

    init(exerciseId: String) {
        self.exerciseId = exerciseId
        super.init(frame: CGRect(x: 0, y: 0, width: 361, height: 68))
        accessibilityIdentifier = "ex.\(exerciseId)"

        surface.frame = bounds
        surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(surface)

        clip.frame = bounds
        clip.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        clip.clipsToBounds = true
        addSubview(clip)

        setupClosed()
        setupOpen()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupClosed() {
        closedBtn.translatesAutoresizingMaskIntoConstraints = false
        closedBtn.addAction(UIAction { [weak self] _ in self?.callbacks?.onOpen() }, for: .touchUpInside)

        tile.isUserInteractionEnabled = false
        chevron.tintColor = Tokens.Color.muted
        chevron.setContentHuggingPriority(.required, for: .horizontal)

        let titles = UIStackView(arrangedSubviews: [closedName, closedDetail])
        titles.axis = .vertical
        titles.spacing = 2
        titles.isUserInteractionEnabled = false

        let row = UIStackView(arrangedSubviews: [tile, titles, chevron])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s3
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        closedBtn.addSubview(row)
        clip.addSubview(closedBtn)

        NSLayoutConstraint.activate([
            closedBtn.topAnchor.constraint(equalTo: clip.topAnchor),
            closedBtn.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            closedBtn.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            closedBtn.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.control + 2 * Tokens.Space.s3),
            row.topAnchor.constraint(equalTo: closedBtn.topAnchor, constant: Tokens.Space.s3),
            row.bottomAnchor.constraint(equalTo: closedBtn.bottomAnchor, constant: -Tokens.Space.s3),
            row.leadingAnchor.constraint(equalTo: closedBtn.leadingAnchor, constant: Tokens.Space.s4),
            row.trailingAnchor.constraint(equalTo: closedBtn.trailingAnchor, constant: -Tokens.Space.s4),
        ])
    }

    private func setupOpen() {
        openHeader.translatesAutoresizingMaskIntoConstraints = false
        let headTitles = UIStackView(arrangedSubviews: [openName, openSub])
        headTitles.axis = .vertical
        headTitles.spacing = 2
        headTitles.translatesAutoresizingMaskIntoConstraints = false
        openHeader.addSubview(headTitles)

        moreBtn.addAction(UIAction { [weak self] _ in self?.callbacks?.onOptions() }, for: .touchUpInside)
        removeExBtn.addAction(UIAction { [weak self] _ in
            self?.callbacks?.onArmHeader(false)
            self?.callbacks?.onRemoveExercise()
        }, for: .touchUpInside)
        removeExBtn.isHidden = true

        openHeader.addSubview(moreBtn)
        openHeader.addSubview(removeExBtn)
        clip.addSubview(openHeader)

        NSLayoutConstraint.activate([
            openHeader.topAnchor.constraint(equalTo: clip.topAnchor, constant: Tokens.Space.s4),
            openHeader.leadingAnchor.constraint(equalTo: clip.leadingAnchor, constant: Tokens.Space.s4),
            openHeader.trailingAnchor.constraint(equalTo: clip.trailingAnchor, constant: -Tokens.Space.s4),
            headTitles.topAnchor.constraint(equalTo: openHeader.topAnchor),
            headTitles.bottomAnchor.constraint(equalTo: openHeader.bottomAnchor),
            headTitles.leadingAnchor.constraint(equalTo: openHeader.leadingAnchor),
            headTitles.trailingAnchor.constraint(equalTo: moreBtn.leadingAnchor, constant: -Tokens.Space.s3),
            moreBtn.trailingAnchor.constraint(equalTo: openHeader.trailingAnchor),
            moreBtn.centerYAnchor.constraint(equalTo: openHeader.centerYAnchor),
            removeExBtn.trailingAnchor.constraint(equalTo: openHeader.trailingAnchor),
            removeExBtn.centerYAnchor.constraint(equalTo: openHeader.centerYAnchor),
        ])

        headerSwipe = SwipeArmHandler(view: openHeader, allowHold: false, armed: { [weak self] in
            self?.isHeaderArmed ?? false
        }, setArmed: { [weak self] on in
            self?.callbacks?.onArmHeader(on)
        })

        // Body container (column headers + set rows + Add set)
        bodyContainer.translatesAutoresizingMaskIntoConstraints = false
        clip.addSubview(bodyContainer)

        setupColumnHeader()
        rowsStack.axis = .vertical
        rowsStack.spacing = Tokens.Space.s2
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        addSetBtn.setImage(Tokens.symbol("plus", size: Tokens.IconSize.small, weight: .semibold), for: .normal)
        addSetBtn.setTitle(" Add set", for: .normal)
        addSetBtn.titleLabel?.font = Tokens.Font.t14Strong
        addSetBtn.tintColor = Tokens.Color.green
        addSetBtn.translatesAutoresizingMaskIntoConstraints = false
        addSetBtn.addAction(UIAction { [weak self] _ in self?.callbacks?.onAddSet() }, for: .touchUpInside)

        bodyContainer.addSubview(colHeader)
        bodyContainer.addSubview(rowsStack)
        bodyContainer.addSubview(addSetBtn)

        NSLayoutConstraint.activate([
            bodyContainer.topAnchor.constraint(equalTo: openHeader.bottomAnchor, constant: Tokens.Space.s4),
            bodyContainer.leadingAnchor.constraint(equalTo: clip.leadingAnchor, constant: Tokens.Space.s4),
            bodyContainer.trailingAnchor.constraint(equalTo: clip.trailingAnchor, constant: -Tokens.Space.s4),

            colHeader.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            colHeader.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            colHeader.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),

            rowsStack.topAnchor.constraint(equalTo: colHeader.bottomAnchor, constant: Tokens.Space.s2),
            rowsStack.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),

            addSetBtn.topAnchor.constraint(equalTo: rowsStack.bottomAnchor, constant: Tokens.Space.s4),
            addSetBtn.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            addSetBtn.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            addSetBtn.heightAnchor.constraint(equalToConstant: Tokens.Size.control),
            addSetBtn.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
        ])
    }

    private func setupColumnHeader() {
        colHeader.translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = Tokens.Space.s1
        stack.translatesAutoresizingMaskIntoConstraints = false
        colHeader.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: colHeader.topAnchor),
            stack.bottomAnchor.constraint(equalTo: colHeader.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: colHeader.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: colHeader.trailingAnchor),
        ])
        let setLbl = makeLabel("Set", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let lastLbl = makeLabel("Last", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let repsLbl = makeLabel("Reps", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let rirLbl = makeLabel("RIR", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let doneLbl = makeLabel("Done", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        for l in [setLbl, lastLbl, colUnitLabel, repsLbl, rirLbl, doneLbl] {
            l.textAlignment = .center
            stack.addArrangedSubview(l)
        }
        NSLayoutConstraint.activate([
            setLbl.widthAnchor.constraint(equalToConstant: 24),
            lastLbl.widthAnchor.constraint(equalToConstant: 48),
            doneLbl.widthAnchor.constraint(equalToConstant: 44),
            repsLbl.widthAnchor.constraint(equalTo: colUnitLabel.widthAnchor),
            rirLbl.widthAnchor.constraint(equalTo: colUnitLabel.widthAnchor),
        ])
    }

    /// Updates card content and returns true ONLY when expanded/collapsed state actually flipped.
    @discardableResult
    func configure(_ cfg: Config, callbacks: Callbacks, animateToggle: Bool) -> Bool {
        self.callbacks = callbacks
        self.lastConfig = cfg
        self.isHeaderArmed = cfg.armedHeader
        let wasExpanded = isExpanded
        let toggled = (wasExpanded != cfg.isExpanded)
        isExpanded = cfg.isExpanded

        let ex = cfg.exercise
        let isFinished = !cfg.isExpanded && Sets.setCount(ex.sets) > 0 && Sets.doneCount(ex.sets) == Sets.setCount(ex.sets)
        alpha = isFinished ? Tokens.Size.finishedAlpha : 1

        // Closed state views
        tile.configure(number: cfg.index + 1, progress: CGFloat(Sets.doneCount(ex.sets)) / CGFloat(max(1, Sets.setCount(ex.sets))), isCurrent: cfg.isCurrent)
        closedName.text = ex.name
        var sub = "\(Sets.doneCount(ex.sets)) of \(Format.plural(Sets.setCount(ex.sets), "set"))"
        if let lf = cfg.lastFirst { sub += "\(Format.dot)last \(lf)" }
        closedDetail.text = sub

        // Open header views
        openName.text = ex.name
        openSub.text = ex.was.map { "Instead of \($0)" } ?? "\(cfg.muscle)\(Format.dot)Rest \(Format.duration(Double(cfg.restSeconds)))"
        moreBtn.accessibilityLabel = "\(ex.name) options"
        removeExBtn.accessibilityLabel = "Remove \(ex.name)"
        moreBtn.isHidden = cfg.armedHeader
        removeExBtn.isHidden = !cfg.armedHeader
        colUnitLabel.text = cfg.unit.rawValue

        // ONLY build/update set rows when this card is expanded (keeps Start/Continue workout instant!)
        if cfg.isExpanded {
            let sig = "\(cfg.unit.rawValue)|\(cfg.armedSetId ?? "")|\(cfg.justCompletedSetId ?? "")|" + ex.sets.map { "\($0.id):\($0.kg ?? -1):\($0.reps ?? -1):\($0.rir ?? -1):\($0.done):\($0.side?.rawValue ?? "")" }.joined(separator: ",")
            if sig != renderedSetSignature {
                let prevIds = Set(rowsStack.arrangedSubviews.compactMap(\.accessibilityIdentifier))
                renderedSetSignature = sig
                rebuildSetRows(cfg, fadeNewFrom: prevIds.isEmpty ? nil : prevIds)
            }
        }

        closedBtn.isUserInteractionEnabled = !cfg.isExpanded
        openHeader.isUserInteractionEnabled = cfg.isExpanded
        bodyContainer.isUserInteractionEnabled = cfg.isExpanded

        if animateToggle && toggled && !Motion.isReduced {
            closedBtn.isHidden = false
            openHeader.isHidden = false
            bodyContainer.isHidden = false
        } else if toggled || rowsStack.arrangedSubviews.isEmpty {
            closedBtn.isHidden = cfg.isExpanded
            closedBtn.alpha = cfg.isExpanded ? 0 : 1
            openHeader.isHidden = !cfg.isExpanded
            openHeader.alpha = cfg.isExpanded ? 1 : 0
            bodyContainer.isHidden = !cfg.isExpanded
            bodyContainer.alpha = cfg.isExpanded ? 1 : 0
        }
        return toggled
    }

    /// Call inside the parent's `Motion.animate` block when `isExpanded` toggled.
    func applyToggleAlphas() {
        closedBtn.alpha = isExpanded ? 0 : 1
        openHeader.alpha = isExpanded ? 1 : 0
        bodyContainer.alpha = isExpanded ? 1 : 0
    }

    /// Call in the completion handler of the parent's `Motion.animate` block.
    func finishToggleVisibility() {
        closedBtn.isHidden = isExpanded
        openHeader.isHidden = !isExpanded
        bodyContainer.isHidden = !isExpanded
    }

    /// Exact target height at `width` for either closed or open state.
    func targetHeight(for width: CGFloat) -> CGFloat {
        let targetSize = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
        if isExpanded {
            let hHead = openHeader.systemLayoutSizeFitting(
                CGSize(width: width - 2 * Tokens.Space.s4, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height
            let hBody = bodyContainer.systemLayoutSizeFitting(
                CGSize(width: width - 2 * Tokens.Space.s4, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height
            return Tokens.Space.s4 + hHead + Tokens.Space.s4 + hBody + Tokens.Space.s4
        } else {
            let h = closedBtn.systemLayoutSizeFitting(
                targetSize,
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height
            return max(Tokens.Size.control + 2 * Tokens.Space.s3, h)
        }
    }

    private func rebuildSetRows(_ cfg: Config, fadeNewFrom existingIds: Set<String>? = nil) {
        swipeHandlers = []
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let ex = cfg.exercise
        let labels = Sets.setLabels(ex.sets)
        let firstUndoneIdx = ex.sets.firstIndex(where: { !$0.done })

        for (si, set) in ex.sets.enumerated() {
            let lbl = si < labels.count ? labels[si] : "\(si + 1)"
            let hint = set.done ? nil : cfg.suggested(si)
            let lastText = cfg.lastSetText(si)
            let lastObj = cfg.lastSetObj(si)
            let isNext = !set.done && firstUndoneIdx == si

            let row = UIStackView()
            row.axis = .horizontal
            row.alignment = .center
            row.spacing = Tokens.Space.s1
            row.accessibilityIdentifier = "setRow.\(set.id)"

            let numLbl = makeLabel(lbl, font: Tokens.Font.t16Num, color: isNext ? Tokens.Color.green : Tokens.Color.text, lines: 1)
            numLbl.textAlignment = .center
            numLbl.widthAnchor.constraint(equalToConstant: 24).isActive = true
            row.addArrangedSubview(numLbl)

            if let hint, let lastObj {
                let btn = UIButton(type: .system)
                btn.setTitle(lastText ?? "–", for: .normal)
                btn.setTitleColor(Tokens.Color.muted, for: .normal)
                btn.titleLabel?.font = Tokens.Font.t12Num
                btn.titleLabel?.adjustsFontSizeToFitWidth = true
                btn.widthAnchor.constraint(equalToConstant: 48).isActive = true
                btn.heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
                btn.addAction(UIAction { [weak self] _ in
                    self?.callbacks?.onWhySet(lbl, lastObj, hint)
                }, for: .touchUpInside)
                row.addArrangedSubview(btn)
            } else {
                let l = makeLabel(lastText ?? "–", font: Tokens.Font.t12Num, color: Tokens.Color.muted, lines: 1)
                l.textAlignment = .center
                l.adjustsFontSizeToFitWidth = true
                l.widthAnchor.constraint(equalToConstant: 48).isActive = true
                row.addArrangedSubview(l)
            }

            let kgField = SunkField(placeholder: hint.map { Format.displayWeight($0.kg, unit: cfg.unit) } ?? "", keyboard: .decimalPad, centered: true)
            kgField.text = Format.displayWeight(set.kg, unit: cfg.unit)
            kgField.accessibilityLabel = "\(cfg.unit.rawValue), set \(lbl)"

            let repsField = SunkField(placeholder: hint.map { "\($0.reps)" } ?? "", keyboard: .numberPad, centered: true)
            repsField.text = set.reps.map(String.init) ?? ""
            repsField.accessibilityLabel = "Reps, set \(lbl)"

            let rirField = SunkField(placeholder: "", keyboard: .numberPad, centered: true)
            rirField.text = set.rir.map(String.init) ?? ""
            rirField.accessibilityLabel = "Reps in reserve, set \(lbl)"

            row.addArrangedSubview(kgField)
            row.addArrangedSubview(repsField)
            row.addArrangedSubview(rirField)
            repsField.widthAnchor.constraint(equalTo: kgField.widthAnchor).isActive = true
            rirField.widthAnchor.constraint(equalTo: kgField.widthAnchor).isActive = true

            var rirTyped = false
            let autoLog = cfg.autoLog

            func readInput(fillHint: Bool) -> SetInput {
                let w = (kgField.text ?? "").isEmpty && fillHint ? (kgField.placeholder ?? "") : (kgField.text ?? "")
                let r = (repsField.text ?? "").isEmpty && fillHint ? (repsField.placeholder ?? "") : (repsField.text ?? "")
                let i = rirField.text ?? ""
                return SetInput(weight: w, reps: r, rir: i)
            }

            kgField.addAction(UIAction { [weak self] _ in self?.callbacks?.onEditSet(set, readInput(fillHint: false), autoLog && rirTyped, hint) }, for: .editingDidEnd)
            repsField.addAction(UIAction { [weak self] _ in self?.callbacks?.onEditSet(set, readInput(fillHint: false), autoLog && rirTyped, hint) }, for: .editingDidEnd)
            rirField.addAction(UIAction { [weak self] _ in
                rirTyped = true
                let n = rirField.text ?? ""
                if autoLog && !n.isEmpty && n.allSatisfy(\.isNumber), let val = Int(n), val == 0 || val * 10 > Limits.rir {
                    self?.callbacks?.onEditSet(set, readInput(fillHint: false), true, hint)
                }
            }, for: .editingChanged)
            rirField.addAction(UIAction { [weak self] _ in self?.callbacks?.onEditSet(set, readInput(fillHint: false), autoLog && rirTyped, hint) }, for: .editingDidEnd)

            let armed = cfg.armedSetId == set.id
            let doneBtn: ControlButton
            if armed {
                doneBtn = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.regular, weight: .bold), flat: false, surface: .control, color: Tokens.Color.red, roundedSquare: true)
                doneBtn.accessibilityLabel = "Delete set \(lbl)"
                doneBtn.addAction(UIAction { [weak self] _ in
                    self?.callbacks?.onArmSet(set.id, false)
                    self?.callbacks?.onRemoveSet(set.id)
                }, for: .touchUpInside)
            } else {
                doneBtn = ControlButton(
                    icon: Tokens.symbol("checkmark", size: Tokens.IconSize.regular, weight: .bold),
                    surface: set.done ? .green : .control,
                    color: set.done ? Tokens.Color.onGreen : Tokens.Color.muted,
                    roundedSquare: true
                )
                doneBtn.accessibilityLabel = set.done ? "Set \(lbl) done" : "Mark set \(lbl) done"
                if set.done && set.id == cfg.justCompletedSetId {
                    Motion.popIn(doneBtn)
                }
                doneBtn.addAction(UIAction { [weak self] _ in
                    rirTyped = false
                    self?.callbacks?.onToggleSet(set, readInput(fillHint: true), [kgField, repsField], kgField, repsField)
                }, for: .touchUpInside)
            }
            row.addArrangedSubview(doneBtn)

            let swipe = SwipeArmHandler(view: row, armed: { [weak self] in self?.lastConfig?.armedSetId == set.id }, setArmed: { [weak self] on in
                self?.callbacks?.onArmSet(set.id, on)
            })
            swipeHandlers.append(swipe)
            rowsStack.addArrangedSubview(row)
            if let existingIds, !existingIds.contains("setRow.\(set.id)") {
                row.alpha = 0
                Motion.fade(Motion.fast) { row.alpha = 1 }
            }

            if set.done, let kg = set.kg, let pr = cfg.prKg, kg > pr {
                let badgeRow = UIStackView(arrangedSubviews: [
                    BadgeLabel(text: "New best"),
                    makeLabel("\(Format.displayWeight(kg, unit: cfg.unit)) \(cfg.unit.rawValue) beats \(Format.displayWeight(pr, unit: cfg.unit)) \(cfg.unit.rawValue)", font: Tokens.Font.t14, color: Tokens.Color.muted),
                    UIView(),
                ])
                badgeRow.axis = .horizontal
                badgeRow.alignment = .center
                badgeRow.spacing = Tokens.Space.s2
                rowsStack.addArrangedSubview(badgeRow)
            }
        }
    }
}
