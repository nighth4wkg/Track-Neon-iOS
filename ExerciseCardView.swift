import UIKit

/// Shared column header (`Set | [Last |] kg/lb | Reps | RIR | Done`) used by Workout and Edit Workout.
final class SetColumnHeaderView: UIView {
    private let unitLabel: UILabel

    init(unit: WeightUnit, includeLast: Bool) {
        self.unitLabel = makeLabel(unit.rawValue, font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = Tokens.Space.s1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        let setLbl = makeLabel("Set", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let repsLbl = makeLabel("Reps", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let rirLbl = makeLabel("RIR", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        let doneLbl = makeLabel("Done", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
        var labels: [UILabel] = [setLbl]
        var constraints: [NSLayoutConstraint] = [
            setLbl.widthAnchor.constraint(equalToConstant: Tokens.Size.colSet),
            doneLbl.widthAnchor.constraint(equalToConstant: Tokens.Size.colDone),
            repsLbl.widthAnchor.constraint(equalTo: unitLabel.widthAnchor),
            rirLbl.widthAnchor.constraint(equalTo: unitLabel.widthAnchor),
        ]
        if includeLast {
            let lastLbl = makeLabel("Last", font: Tokens.Font.t12, color: Tokens.Color.muted, lines: 1)
            labels.append(lastLbl)
            constraints.append(lastLbl.widthAnchor.constraint(equalToConstant: Tokens.Size.colLast))
        }
        labels.append(contentsOf: [unitLabel, repsLbl, rirLbl, doneLbl])
        for l in labels {
            l.textAlignment = .center
            stack.addArrangedSubview(l)
        }
        NSLayoutConstraint.activate(constraints)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setUnit(_ unit: WeightUnit) {
        unitLabel.text = unit.rawValue
    }
}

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
        let setupNote: String?
        let armedHeader: Bool
        let armedSetId: String?
        let justCompletedSetId: String?
        let lastSetText: (Int) -> String?
        let lastSetObj: (Int) -> TrainingSet?
        let suggested: (Int) -> SuggestedSets.Target?
        var setCallout: String? = nil
    }

    struct Callbacks {
        let onOpen: () -> Void
        let onOptions: () -> Void
        let onEditSetupNote: () -> Void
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
    private let setupNoteBtn = UIControl()
    private let setupNoteLabel = makeLabel("", font: Tokens.Font.t12Regular, color: Tokens.Color.muted, lines: 2)
    private let moreBtn = ControlButton(icon: Tokens.symbol("ellipsis", size: Tokens.IconSize.regular), flat: true)
    private let removeExBtn = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.regular, weight: .bold), flat: true, color: Tokens.Color.red)
    private var headerSwipe: SwipeArmHandler?

    // Open body (column headers + set rows + Add set)
    private let bodyContainer = UIView()
    private let colHeader = SetColumnHeaderView(unit: .kg, includeLast: true)
    private let rowsStack = UIStackView()
    private let addSetBtn = UIButton(type: .system)

    private var callbacks: Callbacks?
    private var isExpanded = false
    private var isHeaderArmed = false
    var setRowViews: [String: SetRowView] = [:]
    private var needsPreAnimationRowLayout = false
    private var renderedSetSignature: String = ""

    init(exerciseId: String) {
        self.exerciseId = exerciseId
        super.init(frame: CGRect(origin: .zero, size: Tokens.Size.cardSeed))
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
        titles.spacing = Tokens.Space.tight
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

        let pinIcon = UIImageView(image: Tokens.symbol("pin.fill", size: Tokens.IconSize.micro, weight: .regular))
        pinIcon.tintColor = Tokens.Color.placeholder
        pinIcon.contentMode = .scaleAspectFit
        pinIcon.isUserInteractionEnabled = false
        pinIcon.translatesAutoresizingMaskIntoConstraints = false
        pinIcon.setContentHuggingPriority(.required, for: .horizontal)
        pinIcon.setContentCompressionResistancePriority(.required, for: .horizontal)

        setupNoteLabel.isUserInteractionEnabled = false
        setupNoteLabel.translatesAutoresizingMaskIntoConstraints = false

        setupNoteBtn.addSubview(pinIcon)
        setupNoteBtn.addSubview(setupNoteLabel)
        setupNoteBtn.addAction(UIAction { [weak self] _ in self?.callbacks?.onEditSetupNote() }, for: .touchUpInside)
        setupNoteBtn.accessibilityLabel = "Edit setup note"
        setupNoteBtn.isHidden = true
        NSLayoutConstraint.activate([
            setupNoteLabel.topAnchor.constraint(equalTo: setupNoteBtn.topAnchor, constant: Tokens.Space.s2),
            setupNoteLabel.bottomAnchor.constraint(equalTo: setupNoteBtn.bottomAnchor, constant: -Tokens.Space.s1),
            pinIcon.leadingAnchor.constraint(equalTo: setupNoteBtn.leadingAnchor),
            pinIcon.topAnchor.constraint(equalTo: setupNoteLabel.topAnchor, constant: Tokens.Space.tight),
            pinIcon.widthAnchor.constraint(equalToConstant: Tokens.IconSize.micro),
            pinIcon.heightAnchor.constraint(equalToConstant: Tokens.IconSize.micro),
            setupNoteLabel.leadingAnchor.constraint(equalTo: pinIcon.trailingAnchor, constant: Tokens.Space.s1 + Tokens.Space.tight),
            setupNoteLabel.trailingAnchor.constraint(equalTo: setupNoteBtn.trailingAnchor),
        ])

        let headTitles = UIStackView(arrangedSubviews: [openName, openSub, setupNoteBtn])
        headTitles.axis = .vertical
        headTitles.spacing = Tokens.Space.tight
        headTitles.setCustomSpacing(0, after: openSub)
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
    }

    /// Updates card content and returns true ONLY when expanded/collapsed state actually flipped.
    @discardableResult
    func configure(_ cfg: Config, callbacks: Callbacks, animateToggle: Bool) -> Bool {
        self.callbacks = callbacks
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
        if let callout = cfg.setCallout {
            openSub.text = callout
            openSub.textColor = Tokens.Color.green
            openSub.accessibilityIdentifier = "midSetCallout"
        } else {
            openSub.text = ex.was.map { "Instead of \($0)" } ?? "\(cfg.muscle)\(Format.dot)Rest \(Format.duration(Double(cfg.restSeconds)))"
            openSub.textColor = Tokens.Color.muted
            openSub.accessibilityIdentifier = nil
        }
        let trimmedNote = (cfg.setupNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        setupNoteLabel.text = trimmedNote
        setupNoteBtn.isHidden = trimmedNote.isEmpty
        moreBtn.accessibilityLabel = "\(ex.name) options"
        removeExBtn.accessibilityLabel = "Remove \(ex.name)"
        Motion.swap(moreBtn, for: removeExBtn, on: cfg.armedHeader)
        colHeader.setUnit(cfg.unit)

        // ONLY build/update set rows when this card is expanded (keeps Start/Continue workout instant!)
        if cfg.isExpanded {
            let setSig = ex.sets.enumerated().map { idx, s in
                let t = s.done ? nil : cfg.suggested(idx)
                return "\(s.id):\(s.kg ?? -1):\(s.reps ?? -1):\(s.rir ?? -1):\(s.done):\(s.side?.rawValue ?? ""):\(t?.kg ?? -1):\(t?.reps ?? -1)"
            }.joined(separator: ",")
            let sig = "\(cfg.unit.rawValue)|\(cfg.autoLog)|\(cfg.step)|\(cfg.prKg ?? -1)|\(cfg.armedSetId ?? "")|\(cfg.justCompletedSetId ?? "")|\(setSig)"
            if sig != renderedSetSignature {
                renderedSetSignature = sig
                syncSetRows(cfg)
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

    /// Call in the completion handler of the parent's `Motion.animate` block (and on non-animated layout passes).
    func finishToggleVisibility() {
        closedBtn.isHidden = isExpanded
        closedBtn.alpha = isExpanded ? 0 : 1
        openHeader.isHidden = !isExpanded
        openHeader.alpha = isExpanded ? 1 : 0
        bodyContainer.isHidden = !isExpanded
        bodyContainer.alpha = isExpanded ? 1 : 0
    }

    /// Gives newly created set rows (and their doneBtn/bgView) their final size before `cardAnimator` starts,
    /// so interrupting `cardAnimator` mid-flight can never leave a button frozen at 0 or half size.
    func layoutNewRowsIfNeeded(width: CGFloat) {
        guard needsPreAnimationRowLayout else { return }
        needsPreAnimationRowLayout = false
        if bounds.width < 1 {
            bounds.size.width = width
        }
        bodyContainer.layoutIfNeeded()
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

    private func syncSetRows(_ cfg: Config) {
        let ex = cfg.exercise
        let labels = Sets.setLabels(ex.sets)
        let firstUndoneIdx = ex.sets.firstIndex(where: { !$0.done })
        let hadRows = !setRowViews.isEmpty
        let activeIds = Set(ex.sets.map(\.id))

        // Remove only rows whose set was actually deleted
        for (id, rowView) in setRowViews where !activeIds.contains(id) {
            rowsStack.removeArrangedSubview(rowView)
            rowView.removeFromSuperview()
            setRowViews.removeValue(forKey: id)
        }

        // Update existing rows in-place; only create & fade in brand-new rows
        for (si, set) in ex.sets.enumerated() {
            let lbl = si < labels.count ? labels[si] : "\(si + 1)"
            let hint = set.done ? nil : cfg.suggested(si)
            let lastText = cfg.lastSetText(si)
            let lastObj = cfg.lastSetObj(si)
            let isNext = !set.done && firstUndoneIdx == si

            let rowView: SetRowView
            let isNew: Bool
            if let existing = setRowViews[set.id] {
                rowView = existing
                isNew = false
            } else {
                rowView = SetRowView(setId: set.id)
                setRowViews[set.id] = rowView
                isNew = true
                needsPreAnimationRowLayout = true
            }

            rowView.configure(
                set: set,
                label: lbl,
                isNext: isNext,
                unit: cfg.unit,
                autoLog: cfg.autoLog,
                prKg: cfg.prKg.flatMap { Sets.load(set.kg, of: cfg.exercise.name) > Sets.load($0, of: cfg.exercise.name) + 1e-3 ? $0 : nil },
                hint: hint,
                lastText: lastText,
                lastObj: lastObj,
                armed: cfg.armedSetId == set.id,
                justCompleted: set.done && set.id == cfg.justCompletedSetId,
                callbacks: callbacks
            )

            if isNew {
                rowsStack.insertArrangedSubview(rowView, at: min(si, rowsStack.arrangedSubviews.count))
                if hadRows && !Motion.isReduced {
                    rowView.alpha = 0
                    Motion.fade(Motion.fast) { rowView.alpha = 1 }
                }
            } else if rowsStack.arrangedSubviews.firstIndex(of: rowView) != si {
                rowsStack.removeArrangedSubview(rowView)
                rowsStack.insertArrangedSubview(rowView, at: min(si, rowsStack.arrangedSubviews.count))
            }
        }

        // Wire Next button on numeric keyboard: kg -> Reps -> RIR -> next set's kg
        let orderedRows = ex.sets.compactMap { setRowViews[$0.id] }
        for (i, row) in orderedRows.enumerated() {
            let nextRow = (i + 1 < orderedRows.count) ? orderedRows[i + 1] : nil
            row.wireKeyboardNext(nextRow: nextRow)
        }
    }
}

/// Persistent single set row — updated in place so adding/removing/arming/ticking never refreshes sibling rows.
final class SetRowView: UIStackView {
    let setId: String
    private let mainRow = UIStackView()
    private let numLbl = makeLabel("", font: Tokens.Font.t16Num, lines: 1)
    private let lastBtn = UIButton(type: .system)
    let kgField = SunkField(placeholder: "", keyboard: .decimalPad, centered: true)
    let repsField = SunkField(placeholder: "", keyboard: .numberPad, centered: true)
    private let rirField = SunkField(placeholder: "", keyboard: .numberPad, centered: true)

    private let actionBox = UIView()
    let undoneBtn = ControlButton(icon: Tokens.symbol("checkmark", size: Tokens.IconSize.regular, weight: .bold), surface: .control, color: Tokens.Color.muted, roundedSquare: true)
    let doneBtn = ControlButton(icon: Tokens.symbol("checkmark", size: Tokens.IconSize.regular, weight: .bold), surface: .green, color: Tokens.Color.onGreen, roundedSquare: true)
    private let deleteBtn = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.regular, weight: .bold), flat: false, surface: .control, color: Tokens.Color.red, roundedSquare: true)

    private let prRow = UIStackView()
    private let prDetailLabel = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.muted)

    private var swipeHandler: SwipeArmHandler?
    private var currentSet: TrainingSet?
    private var currentLabel: String = ""
    private var currentHint: SuggestedSets.Target?
    private var currentLastObj: TrainingSet?
    private var currentAutoLog = false
    private var currentUnit: WeightUnit = .kg
    private var isArmed = false
    private var rirTyped = false
    private var callbacks: ExerciseCardView.Callbacks?

    init(setId: String) {
        self.setId = setId
        super.init(frame: .zero)
        axis = .vertical
        spacing = Tokens.Space.s2
        accessibilityIdentifier = "setRow.\(setId)"

        mainRow.axis = .horizontal
        mainRow.alignment = .center
        mainRow.spacing = Tokens.Space.s1

        numLbl.textAlignment = .center
        numLbl.widthAnchor.constraint(equalToConstant: Tokens.Size.colSet).isActive = true
        mainRow.addArrangedSubview(numLbl)

        lastBtn.setTitleColor(Tokens.Color.muted, for: .normal)
        lastBtn.titleLabel?.font = Tokens.Font.t12Num
        lastBtn.titleLabel?.adjustsFontSizeToFitWidth = true
        lastBtn.titleLabel?.textAlignment = .center
        lastBtn.widthAnchor.constraint(equalToConstant: Tokens.Size.colLast).isActive = true
        lastBtn.heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
        lastBtn.addAction(UIAction { [weak self] _ in
            guard let self, let lastObj = self.currentLastObj, let hint = self.currentHint else { return }
            self.callbacks?.onWhySet(self.currentLabel, lastObj, hint)
        }, for: .touchUpInside)
        mainRow.addArrangedSubview(lastBtn)

        mainRow.addArrangedSubview(kgField)
        mainRow.addArrangedSubview(repsField)
        mainRow.addArrangedSubview(rirField)
        repsField.widthAnchor.constraint(equalTo: kgField.widthAnchor).isActive = true
        rirField.widthAnchor.constraint(equalTo: kgField.widthAnchor).isActive = true

        actionBox.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            actionBox.widthAnchor.constraint(equalToConstant: Tokens.Size.control),
            actionBox.heightAnchor.constraint(equalToConstant: Tokens.Size.control),
        ])
        for btn in [undoneBtn, doneBtn, deleteBtn] {
            btn.translatesAutoresizingMaskIntoConstraints = false
            actionBox.addSubview(btn)
            NSLayoutConstraint.activate([
                btn.topAnchor.constraint(equalTo: actionBox.topAnchor),
                btn.bottomAnchor.constraint(equalTo: actionBox.bottomAnchor),
                btn.leadingAnchor.constraint(equalTo: actionBox.leadingAnchor),
                btn.trailingAnchor.constraint(equalTo: actionBox.trailingAnchor),
            ])
        }
        mainRow.addArrangedSubview(actionBox)
        addArrangedSubview(mainRow)

        prRow.axis = .horizontal
        prRow.alignment = .center
        prRow.spacing = Tokens.Space.s2
        prRow.addArrangedSubview(BadgeLabel.makeTrophyIcon(size: Tokens.IconSize.compact))
        prRow.addArrangedSubview(prDetailLabel)
        prRow.addArrangedSubview(UIView())
        prRow.isHidden = true
        addArrangedSubview(prRow)

        kgField.addAction(UIAction { [weak self] _ in
            guard let self, let set = self.currentSet else { return }
            self.callbacks?.onEditSet(set, self.readInput(fillHint: false), self.currentAutoLog && self.rirTyped, self.currentHint)
        }, for: .editingDidEnd)
        repsField.addAction(UIAction { [weak self] _ in
            guard let self, let set = self.currentSet else { return }
            self.callbacks?.onEditSet(set, self.readInput(fillHint: false), self.currentAutoLog && self.rirTyped, self.currentHint)
        }, for: .editingDidEnd)
        rirField.addAction(UIAction { [weak self] _ in
            guard let self, let set = self.currentSet else { return }
            self.rirTyped = true
            let n = self.rirField.text ?? ""
            if self.currentAutoLog && !n.isEmpty && n.allSatisfy(\.isNumber), let val = Int(n), val == 0 || val * 10 > Limits.rir {
                self.callbacks?.onEditSet(set, self.readInput(fillHint: true), true, self.currentHint)
            }
        }, for: .editingChanged)
        rirField.addAction(UIAction { [weak self] _ in
            guard let self, let set = self.currentSet else { return }
            let n = self.rirField.text ?? ""
            let auto = self.currentAutoLog && self.rirTyped && !n.isEmpty
            self.rirTyped = false
            self.callbacks?.onEditSet(set, self.readInput(fillHint: auto), auto, self.currentHint)
        }, for: .editingDidEnd)

        NotificationCenter.default.addObserver(self, selector: #selector(keepTyping), name: .trackKeepTyping, object: nil)

        let toggleAction = UIAction { [weak self] _ in
            guard let self, let set = self.currentSet else { return }
            self.rirTyped = false
            let input = self.readInput(fillHint: true)
            if !set.done {
                if (self.kgField.text ?? "").isEmpty, !input.weight.isEmpty { self.kgField.text = input.weight }
                if (self.repsField.text ?? "").isEmpty, !input.reps.isEmpty { self.repsField.text = input.reps }
            }
            self.callbacks?.onToggleSet(set, input, [self.kgField, self.repsField], self.kgField, self.repsField)
        }
        undoneBtn.addAction(toggleAction, for: .touchUpInside)
        doneBtn.addAction(toggleAction, for: .touchUpInside)
        deleteBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.callbacks?.onArmSet(self.setId, false)
            self.callbacks?.onRemoveSet(self.setId)
        }, for: .touchUpInside)

        swipeHandler = SwipeArmHandler(view: mainRow, armed: { [weak self] in
            self?.isArmed ?? false
        }, setArmed: { [weak self] on in
            guard let self else { return }
            self.callbacks?.onArmSet(self.setId, on)
        })
    }

    required init(coder: NSCoder) { fatalError() }

    func focusWeight() {
        kgField.becomeFirstResponder()
    }

    /// Only saves: ending the edit here could tick the set by itself.
    @objc private func keepTyping() {
        guard kgField.isFirstResponder || repsField.isFirstResponder || rirField.isFirstResponder, let set = currentSet else { return }
        let typed = readInput(fillHint: false)
        // A box emptied to type a new number must not cost a ticked set its tick.
        if set.done && !TrainingEngine.parseSetInput(set, input: typed, unit: currentUnit).done { return }
        callbacks?.onEditSet(set, typed, false, currentHint)
    }

    func wireKeyboardNext(nextRow: SetRowView?) {
        kgField.onNextField = { [weak self] in self?.repsField.becomeFirstResponder() }
        repsField.onNextField = { [weak self] in self?.rirField.becomeFirstResponder() }
        rirField.onNextField = nextRow.map { next in
            { [weak next] in next?.focusWeight() }
        }
    }

    private func readInput(fillHint: Bool) -> SetInput {
        let w = (kgField.text ?? "").isEmpty && fillHint ? (kgField.placeholder ?? "") : (kgField.text ?? "")
        let r = (repsField.text ?? "").isEmpty && fillHint ? (repsField.placeholder ?? "") : (repsField.text ?? "")
        let i = rirField.text ?? ""
        return SetInput(weight: w, reps: r, rir: i)
    }

    /// Last time's set: the reps go under a weight too long to share its line, like "146.25×10".
    static func lastLines(_ text: String) -> [String] {
        let width = (text as NSString).size(withAttributes: [.font: Tokens.Font.t12Num]).width
        guard width > Tokens.Size.colLast + Tokens.Space.s1, let cross = text.firstIndex(of: "×") else { return [text] }
        return [String(text[..<cross]), String(text[cross...])]
    }

    func configure(
        set: TrainingSet,
        label: String,
        isNext: Bool,
        unit: WeightUnit,
        autoLog: Bool,
        prKg: Double?,
        hint: SuggestedSets.Target?,
        lastText: String?,
        lastObj: TrainingSet?,
        armed: Bool,
        justCompleted: Bool,
        callbacks: ExerciseCardView.Callbacks?
    ) {
        self.currentSet = set
        self.currentLabel = label
        self.currentHint = hint
        self.currentLastObj = lastObj
        self.currentAutoLog = autoLog
        self.currentUnit = unit
        self.isArmed = armed
        self.callbacks = callbacks

        numLbl.text = label
        numLbl.textColor = isNext ? Tokens.Color.green : Tokens.Color.text

        let title = lastText ?? "–"
        if lastBtn.accessibilityLabel != title {
            lastBtn.accessibilityLabel = title
            let lines = Self.lastLines(title)
            UIView.performWithoutAnimation {
                lastBtn.titleLabel?.numberOfLines = lines.count
                lastBtn.setTitle(lines.joined(separator: "\n"), for: .normal)
                lastBtn.layoutIfNeeded()
            }
        }
        lastBtn.isUserInteractionEnabled = (hint != nil && lastObj != nil)

        kgField.setPlaceholder(hint.map { Format.displayWeight($0.kg, unit: unit) } ?? "")
        if !kgField.isFirstResponder {
            let nextKg = Format.displayWeight(set.kg, unit: unit)
            if kgField.text != nextKg { kgField.text = nextKg }
        }
        kgField.accessibilityLabel = "\(unit.rawValue), set \(label)"

        repsField.setPlaceholder(hint.map { "\($0.reps)" } ?? "")
        if !repsField.isFirstResponder {
            let nextReps = set.reps.map(String.init) ?? ""
            if repsField.text != nextReps { repsField.text = nextReps }
        }
        repsField.accessibilityLabel = "Reps, set \(label)"

        if !rirField.isFirstResponder {
            let nextRir = set.rir.map(String.init) ?? ""
            if rirField.text != nextRir { rirField.text = nextRir }
        }
        rirField.accessibilityLabel = "Reps in reserve, set \(label)"

        Motion.swap(nil, for: deleteBtn, on: armed)
        doneBtn.isHidden = armed || !set.done
        undoneBtn.isHidden = armed || set.done
        deleteBtn.accessibilityLabel = "Delete set \(label)"
        doneBtn.accessibilityLabel = "Set \(label) done"
        undoneBtn.accessibilityLabel = "Mark set \(label) done"
        if justCompleted && !armed {
            Motion.popIn(doneBtn)
        }

        if set.done, let kg = set.kg, let pr = prKg {
            let wasHidden = prRow.isHidden
            prDetailLabel.text = "\(Format.displayWeight(kg, unit: unit)) \(unit.rawValue) beats \(Format.displayWeight(pr, unit: unit)) \(unit.rawValue)"
            prRow.isHidden = false
            if justCompleted && wasHidden, let host = window {
                Motion.confetti(from: prRow, in: host)
            }
        } else {
            prRow.isHidden = true
        }
    }
}
