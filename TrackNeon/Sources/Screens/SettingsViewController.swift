import UIKit
import UniformTypeIdentifiers

final class SettingsViewController: UIViewController, UIScrollViewDelegate, UIDocumentPickerDelegate {
    private let titleBar = TitleBarView(title: "Settings")
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let contentStack = UIStackView()
    private let tabBar: NavPillView
    private var pinBehavior: PinHeaderBehavior!
    nonisolated(unsafe) private var observerId: UUID?
    private var selectedTab = 0 // 0=Training, 1=Data, 2=About
    private var isDirty = false
    private var contentFade: UIViewPropertyAnimator?

    // Persistent Training controls so toggles & segmented knobs animate uninterrupted
    private var trainingBuilt = false
    private var unitSeg: SegControl?
    private var minusGoalBtn: ControlButton?
    private var plusGoalBtn: ControlButton?
    private var goalValLabel: UILabel?
    private var bodyweightRow: ListRowButton?
    private var restRow: ListRowButton?
    private var logRow: ListRowButton?
    private var logSeg: SegControl?
    private var sugSwitch: TrackSwitch?
    private var minusRepGoalBtn: ControlButton?
    private var plusRepGoalBtn: ControlButton?
    private var repGoalValLabel: UILabel?
    private var repGoalRow: ListRowButton?
    private var repGoalDivider: HairlineView?
    private var adaptSwitch: TrackSwitch?
    private var adaptRow: ListRowButton?
    private var adaptDivider: HairlineView?
    private var workoutCard: CardGroupView?

    private let restPresets = [60, 90, 120, 150, 180, 240, 300]

    init() {
        self.tabBar = NavPillView(items: [
            NavPillView.Item(label: "Training", icon: nil, customIconView: TrackMarkView(size: Tokens.IconSize.logo)),
            NavPillView.Item(label: "Data", icon: Tokens.symbol("cylinder.split.1x2", size: Tokens.IconSize.logo)),
            NavPillView.Item(label: "About", icon: Tokens.symbol("info.circle", size: Tokens.IconSize.logo)),
        ])
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.delegate = self
        view.addSubview(scrollView)

        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        // Keep tabBar permanently mounted at the top of stack so its knob never glitches on switch
        stack.addArrangedSubview(tabBar)

        contentStack.axis = .vertical
        contentStack.spacing = 0
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(contentStack)

        titleBar.backButton.addAction(UIAction { [weak self] _ in
            self?.navigationController?.popViewController(animated: true)
        }, for: .touchUpInside)
        view.addSubview(titleBar)
        pinBehavior = PinHeaderBehavior(header: titleBar)

        tabBar.onSelect = { [weak self] idx in
            guard let self, idx != self.selectedTab else { return }
            self.selectedTab = idx
            self.trainingBuilt = false
            self.renderContent(fade: true)
        }

        NSLayoutConstraint.activate([
            titleBar.topAnchor.constraint(equalTo: view.topAnchor),
            titleBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            titleBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -Tokens.Space.s6),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        observerId = TrackStore.shared.observe([.settings, .sessions]) { [weak self] _ in
            guard let self else { return }
            if self.view.window == nil { self.isDirty = true; return }
            self.renderContent(fade: false)
        }
        renderContent(fade: false)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if isDirty {
            isDirty = false
            renderContent(fade: false)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        pinBehavior.syncTopInset(for: scrollView)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        ToastManager.shared.setBottomBarHeight(0)
    }

    deinit {
        if let id = observerId { TrackStore.detachObserver(id) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidScroll(scrollView) }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { pinBehavior.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate) }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidEndDecelerating(scrollView) }

    private func render() {
        renderContent(fade: false)
    }

    private func renderContent(fade: Bool) {
        if selectedTab == 0 && trainingBuilt && !fade {
            syncTrainingValues()
            return
        }
        contentFade?.stopAnimation(true)
        contentFade = nil
        contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        trainingBuilt = false

        switch selectedTab {
        case 0: renderTraining()
        case 1: renderData()
        default: renderAbout()
        }

        if fade {
            contentStack.alpha = 0
            contentFade = Motion.fade(Motion.fast) { self.contentStack.alpha = 1 }
        } else {
            contentStack.alpha = 1
        }
    }

    private func syncTrainingValues() {
        let settings = TrackStore.shared.state.settings
        unitSeg?.setSelected(settings.unit == .kg ? 0 : 1, animated: true)
        minusGoalBtn?.isEnabled = settings.weeklyGoal > Limits.weeklyGoalMin
        plusGoalBtn?.isEnabled = settings.weeklyGoal < Limits.weeklyGoalMax
        goalValLabel?.text = "\(settings.weeklyGoal)"
        let bwStr = Format.displayWeight(settings.bodyweight, unit: settings.unit)
        bodyweightRow?.valueLabel.text = bwStr.isEmpty ? "Not set" : "\(bwStr) \(settings.unit.rawValue)"
        restRow?.valueLabel.text = "\(Format.duration(Double(settings.restSeconds))) min"
        let logMode = settings.logSets ?? .auto
        logSeg?.setSelected(logMode == .auto ? 0 : 1, animated: true)
        logRow?.subtitleLabel.text = logMode == .manual ? "Tap ✓ to log each set" : "Typing RIR logs the set"
        let showSuggest = settings.resolvedSuggest
        if let sw = sugSwitch, sw.isOn != showSuggest { sw.setOn(showSuggest, animated: true) }
        let repGoal = settings.resolvedRepGoal
        minusRepGoalBtn?.isEnabled = repGoal > Limits.repGoalMin
        plusRepGoalBtn?.isEnabled = repGoal < Limits.repGoalMax
        repGoalValLabel?.text = "\(repGoal)"
        if let asw = adaptSwitch, asw.isOn != (settings.adapt == true) { asw.setOn(settings.adapt == true, animated: true) }

        if let adaptRow, let adaptDivider, let repGoalRow, let repGoalDivider, adaptRow.isHidden == showSuggest {
            Motion.animate(Motion.standard) {
                repGoalDivider.isHidden = !showSuggest
                repGoalRow.isHidden = !showSuggest
                repGoalRow.alpha = showSuggest ? 1 : 0
                adaptDivider.isHidden = !showSuggest
                adaptRow.isHidden = !showSuggest
                adaptRow.alpha = showSuggest ? 1 : 0
                self.workoutCard?.layoutIfNeeded()
                self.contentStack.layoutIfNeeded()
            }
        }
    }

    private func renderTraining() {
        let settings = TrackStore.shared.state.settings

        contentStack.addArrangedSubview(spacer(Tokens.Space.s3))
        contentStack.addArrangedSubview(makeLabel("General", font: Tokens.Font.t14, color: Tokens.Color.muted))
        contentStack.addArrangedSubview(spacer(Tokens.Space.s3))

        let genCard = CardGroupView()
        let uSeg = SegControl(options: ["kg", "lb"], selected: settings.unit == .kg ? 0 : 1, compact: true)
        uSeg.onChange = { idx in
            TrackStore.shared.commit { s in var n = s; n.settings.unit = idx == 0 ? .kg : .lb; return n }
        }
        self.unitSeg = uSeg
        genCard.addRow(ListRowButton(title: "Weight unit", trailingView: uSeg, minHeight: Tokens.Size.rowControl))

        let minus = ControlButton(icon: Tokens.symbol("minus", size: Tokens.IconSize.medium), flat: true)
        minus.accessibilityLabel = "Decrease weekly goal"
        minus.isEnabled = settings.weeklyGoal > Limits.weeklyGoalMin
        minus.addAction(UIAction { _ in
            TrackStore.shared.commit { s in var n = s; n.settings.weeklyGoal = max(Limits.weeklyGoalMin, n.settings.weeklyGoal - 1); return n }
        }, for: .touchUpInside)
        let plus = ControlButton(icon: Tokens.symbol("plus", size: Tokens.IconSize.medium), flat: true)
        plus.accessibilityLabel = "Increase weekly goal"
        plus.isEnabled = settings.weeklyGoal < Limits.weeklyGoalMax
        plus.addAction(UIAction { _ in
            TrackStore.shared.commit { s in var n = s; n.settings.weeklyGoal = min(Limits.weeklyGoalMax, n.settings.weeklyGoal + 1); return n }
        }, for: .touchUpInside)
        let goalVal = makeLabel("\(settings.weeklyGoal)", font: Tokens.Font.t16Num)
        goalVal.textAlignment = .center
        goalVal.widthAnchor.constraint(equalToConstant: Tokens.Size.stepValue).isActive = true
        self.minusGoalBtn = minus
        self.plusGoalBtn = plus
        self.goalValLabel = goalVal
        let stepper = UIStackView(arrangedSubviews: [minus, goalVal, plus])
        stepper.axis = .horizontal; stepper.alignment = .center; stepper.spacing = Tokens.Space.s1
        genCard.addRow(ListRowButton(title: "Weekly goal", subtitle: "Days a week", trailingView: stepper, minHeight: Tokens.Size.rowControl))

        let bwStr = Format.displayWeight(settings.bodyweight, unit: settings.unit)
        let bwRow = ListRowButton(
            title: "Bodyweight",
            value: bwStr.isEmpty ? "Not set" : "\(bwStr) \(settings.unit.rawValue)",
            trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small),
            minHeight: Tokens.Size.rowControl
        )
        bwRow.addAction(UIAction { [weak self] _ in
            let sheet = TrackSheetController(title: "Bodyweight")
            sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
            sheet.bodyStack.addArrangedSubview(RankViewController.makeBodyweightForm { [weak sheet] in sheet?.dismiss(animated: true) })
            self?.present(sheet, animated: true)
        }, for: .touchUpInside)
        self.bodyweightRow = bwRow
        genCard.addRow(bwRow)
        contentStack.addArrangedSubview(genCard)

        contentStack.addArrangedSubview(spacer(Tokens.Space.s6))
        contentStack.addArrangedSubview(makeLabel("Workout", font: Tokens.Font.t14, color: Tokens.Color.muted))
        contentStack.addArrangedSubview(spacer(Tokens.Space.s3))

        let wkCard = CardGroupView()
        self.workoutCard = wkCard
        let rRow = ListRowButton(title: "Rest timer", value: "\(Format.duration(Double(settings.restSeconds))) min", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
        rRow.addAction(UIAction { [weak self] _ in self?.openRestSheet() }, for: .touchUpInside)
        self.restRow = rRow
        wkCard.addRow(rRow)

        let logMode = settings.logSets ?? .auto
        let lSeg = SegControl(options: ["Auto", "Tap"], selected: logMode == .auto ? 0 : 1, compact: true)
        lSeg.onChange = { idx in
            TrackStore.shared.commit { s in var n = s; n.settings.logSets = idx == 0 ? .auto : .manual; return n }
        }
        self.logSeg = lSeg
        let lRow = ListRowButton(title: "Log sets", subtitle: logMode == .manual ? "Tap ✓ to log each set" : "Typing RIR logs the set", trailingView: lSeg, minHeight: Tokens.Size.rowControl)
        self.logRow = lRow
        wkCard.addRow(lRow)

        let sSwitch = TrackSwitch(isOn: settings.resolvedSuggest)
        sSwitch.accessibilityLabel = "Auto-increase weight"
        sSwitch.addAction(UIAction { [weak sSwitch] _ in
            let on = sSwitch?.isOn ?? false
            TrackStore.shared.commit { s in var n = s; n.settings.suggest = on; return n }
        }, for: .valueChanged)
        self.sugSwitch = sSwitch
        wkCard.addRow(ListRowButton(title: "Auto-increase weight", subtitle: "Add weight once rep goal is hit", trailingView: sSwitch, minHeight: Tokens.Size.rowControl))

        let showAdapt = settings.resolvedSuggest

        let rgDiv = HairlineView()
        let repGoal = settings.resolvedRepGoal
        let minusRep = ControlButton(icon: Tokens.symbol("minus", size: Tokens.IconSize.medium), flat: true)
        minusRep.accessibilityLabel = "Decrease rep goal"
        minusRep.isEnabled = repGoal > Limits.repGoalMin
        minusRep.addAction(UIAction { _ in
            TrackStore.shared.commit { s in
                var n = s
                n.settings.repGoal = max(Limits.repGoalMin, s.settings.resolvedRepGoal - 1)
                return n
            }
        }, for: .touchUpInside)
        let plusRep = ControlButton(icon: Tokens.symbol("plus", size: Tokens.IconSize.medium), flat: true)
        plusRep.accessibilityLabel = "Increase rep goal"
        plusRep.isEnabled = repGoal < Limits.repGoalMax
        plusRep.addAction(UIAction { _ in
            TrackStore.shared.commit { s in
                var n = s
                n.settings.repGoal = min(Limits.repGoalMax, s.settings.resolvedRepGoal + 1)
                return n
            }
        }, for: .touchUpInside)
        let repGoalVal = makeLabel("\(repGoal)", font: Tokens.Font.t16Num)
        repGoalVal.textAlignment = .center
        repGoalVal.widthAnchor.constraint(equalToConstant: Tokens.Size.stepValue).isActive = true
        self.minusRepGoalBtn = minusRep
        self.plusRepGoalBtn = plusRep
        self.repGoalValLabel = repGoalVal
        let repStepper = UIStackView(arrangedSubviews: [minusRep, repGoalVal, plusRep])
        repStepper.axis = .horizontal; repStepper.alignment = .center; repStepper.spacing = Tokens.Space.s1
        let rgRow = ListRowButton(title: "Rep goal", trailingView: repStepper, minHeight: Tokens.Size.rowControl)
        rgDiv.isHidden = !showAdapt
        rgRow.isHidden = !showAdapt
        rgRow.alpha = showAdapt ? 1 : 0
        self.repGoalDivider = rgDiv
        self.repGoalRow = rgRow
        wkCard.stack.addArrangedSubview(rgDiv)
        wkCard.stack.addArrangedSubview(rgRow)

        let aDiv = HairlineView()
        let aSwitch = TrackSwitch(isOn: settings.adapt == true)
        aSwitch.accessibilityLabel = "Auto back-off"
        aSwitch.addAction(UIAction { [weak aSwitch] _ in
            let on = aSwitch?.isOn ?? false
            TrackStore.shared.commit { s in var n = s; n.settings.adapt = on; return n }
        }, for: .valueChanged)
        let aRow = ListRowButton(title: "Auto back-off", subtitle: "Rough set? Go lighter next", trailingView: aSwitch, minHeight: Tokens.Size.rowControl)
        aDiv.isHidden = !showAdapt
        aRow.isHidden = !showAdapt
        aRow.alpha = showAdapt ? 1 : 0
        self.adaptDivider = aDiv
        self.adaptSwitch = aSwitch
        self.adaptRow = aRow
        wkCard.stack.addArrangedSubview(aDiv)
        wkCard.stack.addArrangedSubview(aRow)

        contentStack.addArrangedSubview(wkCard)
        trainingBuilt = true
    }

    private func renderData() {
        let sessions = TrackStore.shared.state.sessions

        contentStack.addArrangedSubview(spacer(Tokens.Space.s3))
        contentStack.addArrangedSubview(makeLabel("Import", font: Tokens.Font.t14, color: Tokens.Color.muted))
        contentStack.addArrangedSubview(spacer(Tokens.Space.s3))

        let impCard = CardGroupView()
        let csvRow = ListRowButton(title: "Import history", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
        csvRow.addAction(UIAction { [weak self] _ in
            self?.present(CsvImportSheetController(onExportBackup: { [weak self] in self?.exportBackup() }), animated: true)
        }, for: .touchUpInside)
        impCard.addRow(csvRow)

        for app in ImportApp.allCases {
            let count = sessions.filter { $0.from == app }.count
            if count > 0 {
                let row = ListRowButton(title: "From \(app.rawValue)", value: Format.plural(count, "workout"), trailingIcon: Tokens.symbol("trash", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
                row.addAction(UIAction { [weak self] _ in self?.confirmRemoveImport(app) }, for: .touchUpInside)
                impCard.addRow(row)
            }
        }
        contentStack.addArrangedSubview(impCard)

        contentStack.addArrangedSubview(spacer(Tokens.Space.s6))
        contentStack.addArrangedSubview(makeLabel("Backup", font: Tokens.Font.t14, color: Tokens.Color.muted))
        contentStack.addArrangedSubview(spacer(Tokens.Space.s3))

        let bakCard = CardGroupView()
        let expRow = ListRowButton(title: "Export backup", trailingIcon: Tokens.symbol("arrow.down.to.line", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
        expRow.addAction(UIAction { [weak self] _ in self?.exportBackup() }, for: .touchUpInside)
        bakCard.addRow(expRow)

        let resRow = ListRowButton(title: "Restore backup", trailingIcon: Tokens.symbol("arrow.up.to.line", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
        resRow.addAction(UIAction { [weak self] _ in self?.pickBackupFile() }, for: .touchUpInside)
        bakCard.addRow(resRow)

        if TrackStore.shared.hasUnreadableCopy {
            let expUnread = ListRowButton(title: "Export unreadable data", trailingIcon: Tokens.symbol("arrow.down.to.line", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
            expUnread.addAction(UIAction { [weak self] _ in self?.exportUnreadable() }, for: .touchUpInside)
            bakCard.addRow(expUnread)

            let remUnread = ListRowButton(title: "Remove unreadable data", trailingIcon: Tokens.symbol("trash", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
            remUnread.addAction(UIAction { [weak self] _ in self?.confirmRemoveUnreadable() }, for: .touchUpInside)
            bakCard.addRow(remUnread)
        }
        contentStack.addArrangedSubview(bakCard)
    }

    private func renderAbout() {
        contentStack.addArrangedSubview(spacer(Tokens.Space.s3))
        let card = CardGroupView()

        let privRow = ListRowButton(title: "Privacy", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
        privRow.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(PrivacyViewController(), animated: true)
        }, for: .touchUpInside)
        card.addRow(privRow)

        let tutRow = ListRowButton(title: "Tutorial", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
        tutRow.addAction(UIAction { [weak self] _ in
            self?.present(TutorialViewController(), animated: true)
        }, for: .touchUpInside)
        card.addRow(tutRow)

        let motionName = Motion.speeds.first(where: { $0.scale == Motion.scale })?.name ?? "Default"
        let motionRow = ListRowButton(title: "Motion", value: motionName, trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
        motionRow.addAction(UIAction { [weak self] _ in self?.openMotionSheet() }, for: .touchUpInside)
        card.addRow(motionRow)

        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let verRow = ListRowButton(title: "Version", value: "\(ver) (\(build))", minHeight: Tokens.Size.rowControl)
        verRow.suppressHighlight = true
        let promoHold = UILongPressGestureRecognizer(target: self, action: #selector(handleVersionHold(_:)))
        promoHold.minimumPressDuration = 0.6
        verRow.addGestureRecognizer(promoHold)
        card.addRow(verRow)

        contentStack.addArrangedSubview(card)

        contentStack.addArrangedSubview(spacer(Tokens.Space.s3))
        let contactCard = CardGroupView()
        let contactRow = ListRowButton(title: "Found a problem?", subtitle: "n1ghthawq on Discord", value: "Copy", minHeight: Tokens.Size.rowControl)
        contactRow.addAction(UIAction { [weak contactRow] _ in
            UIPasteboard.general.string = "n1ghthawq"
            Haptics.tap()
            contactRow?.valueLabel.text = "Copied"
            DispatchQueue.main.asyncAfter(deadline: .now() + Tokens.Size.copyResetDelay) { [weak contactRow] in
                contactRow?.valueLabel.text = "Copy"
            }
        }, for: .touchUpInside)
        contactCard.addRow(contactRow)
        contentStack.addArrangedSubview(contactCard)
    }

    @objc private func handleVersionHold(_ gr: UILongPressGestureRecognizer) {
        guard gr.state == .began else { return }
        Haptics.tap()
        present(PromoDemoController(), animated: true)
    }

    private func openRestSheet() {
        let current = TrackStore.shared.state.settings.restSeconds
        let sheet = TrackSheetController(title: "Rest timer")
        let card = CardGroupView(inSheet: true)
        for sec in restPresets {
            let check: UIView? = current == sec ? greenCheck() : nil
            let row = ListRowButton(title: "\(Format.duration(Double(sec))) min", trailingView: check)
            row.addAction(UIAction { [weak sheet] _ in
                TrackStore.shared.commit { s in var n = s; n.settings.restSeconds = sec; return n }
                sheet?.dismiss(animated: true)
            }, for: .touchUpInside)
            card.addRow(row)
        }
        let isCustom = !restPresets.contains(current)
        let customRow = ListRowButton(
            title: "Custom",
            value: isCustom ? "\(Format.duration(Double(current))) min" : nil,
            trailingIcon: isCustom ? nil : Tokens.symbol("chevron.right", size: Tokens.IconSize.small),
            trailingView: isCustom ? greenCheck() : nil
        )
        customRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismissQuickly { self?.openCustomRestSheet() }
        }, for: .touchUpInside)
        card.addRow(customRow)

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    private func openCustomRestSheet() {
        let current = TrackStore.shared.state.settings.restSeconds
        let sheet = TrackSheetController(title: "Custom rest")
        let minField = SunkField(placeholder: "0", keyboard: .numberPad)
        minField.text = "\(current / 60)"
        let secField = SunkField(placeholder: "0", keyboard: .numberPad)
        secField.text = "\(current % 60)"
        let errLbl = makeLabel("Enter \(Format.duration(Double(Limits.restMin))) to \(Format.duration(Double(Limits.restMax))) min.", font: Tokens.Font.t14, color: Tokens.Color.red)
        errLbl.isHidden = true
        let saveBtn = PillButton(style: .primary, title: "Save")

        func totalSec() -> Int? {
            let mText = (minField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let sText = (secField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let m = mText.isEmpty ? 0 : Int(mText)
            let s = sText.isEmpty ? 0 : Int(sText)
            guard let m, let s, s >= 0 && s < 60 && m >= 0 && m <= Limits.restMax / 60 else { return nil }
            let t = m * 60 + s
            return (t >= Limits.restMin && t <= Limits.restMax) ? t : nil
        }

        let validateAction = UIAction { [weak errLbl, weak saveBtn] _ in
            let ok = totalSec() != nil
            errLbl?.isHidden = ok
            saveBtn?.isEnabled = ok
        }
        minField.addAction(validateAction, for: .editingChanged)
        secField.addAction(validateAction, for: .editingChanged)
        saveBtn.addAction(UIAction { [weak sheet] _ in
            guard let t = totalSec() else { return }
            TrackStore.shared.commit { s in var n = s; n.settings.restSeconds = t; return n }
            sheet?.dismiss(animated: true)
        }, for: .touchUpInside)

        let col1 = UIStackView(arrangedSubviews: [makeLabel("Minutes", font: Tokens.Font.t14, color: Tokens.Color.muted), minField])
        col1.axis = .vertical; col1.spacing = Tokens.Space.s2
        let col2 = UIStackView(arrangedSubviews: [makeLabel("Seconds", font: Tokens.Font.t14, color: Tokens.Color.muted), secField])
        col2.axis = .vertical; col2.spacing = Tokens.Space.s2
        let grid = UIStackView(arrangedSubviews: [col1, col2])
        grid.axis = .horizontal; grid.distribution = .fillEqually; grid.spacing = Tokens.Space.s3

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(grid)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
        sheet.bodyStack.addArrangedSubview(errLbl)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
        sheet.bodyStack.addArrangedSubview(saveBtn)
        present(sheet, animated: true)
    }

    private func openMotionSheet() {
        let sheet = TrackSheetController(title: "Motion")
        let card = CardGroupView(inSheet: true)
        for item in Motion.speeds {
            let row = ListRowButton(title: item.name, trailingView: Motion.scale == item.scale ? greenCheck() : nil)
            row.addAction(UIAction { [weak self, weak sheet] _ in
                Motion.scale = item.scale
                self?.render()
                sheet?.dismiss(animated: true)
            }, for: .touchUpInside)
            card.addRow(row)
        }
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    private func exportBackup() {
        guard let data = TrackStore.shared.exportJSONData() else {
            ToastManager.shared.error("Couldn’t prepare backup.")
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("track-backup-\(Metrics.dayKey(nowMs())).json")
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            ToastManager.shared.error("Couldn’t export backup.")
            return
        }
        let act = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        act.completionWithItemsHandler = { _, completed, _, err in
            try? FileManager.default.removeItem(at: url)
            DispatchQueue.main.async {
                if err != nil { ToastManager.shared.error("Couldn’t export backup.") }
                else if completed { ToastManager.shared.toast("Backup exported.") }
            }
        }
        topMostPresenter.present(act, animated: true)
    }

    private func exportUnreadable() {
        let copies = TrackStore.shared.unreadableFiles()
        guard !copies.isEmpty else {
            ToastManager.shared.error("Can’t read the kept copy.")
            return
        }
        let day = Metrics.dayKey(nowMs())
        var urls: [URL] = []
        do {
            for copy in copies {
                let name = copy.name == "track-neon-unreadable.json" ? "track-unreadable-\(day).json" : copy.name
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                try copy.data.write(to: url, options: .atomic)
                urls.append(url)
            }
        } catch {
            for u in urls { try? FileManager.default.removeItem(at: u) }
            ToastManager.shared.error("Couldn’t export kept copy.")
            return
        }
        let exportedURLs = urls
        let act = UIActivityViewController(activityItems: exportedURLs, applicationActivities: nil)
        act.completionWithItemsHandler = { _, completed, _, err in
            for u in exportedURLs { try? FileManager.default.removeItem(at: u) }
            DispatchQueue.main.async {
                if err != nil { ToastManager.shared.error("Couldn’t export kept copy.") }
                else if completed { ToastManager.shared.toast("Kept copy exported.") }
            }
        }
        topMostPresenter.present(act, animated: true)
    }

    private func confirmRemoveUnreadable() {
        presentAsk(from: self, title: "Remove unreadable data?", message: "Export first to keep a copy.", action: "Remove", danger: true) { yes in
            guard yes, let kept = TrackStore.shared.removeUnreadable() else { return }
            ToastManager.shared.offerUndo("Unreadable data removed.") {
                TrackStore.shared.restoreUnreadable(kept)
            }
        }
    }

    private func confirmRemoveImport(_ app: ImportApp) {
        let gone = TrackStore.shared.state.sessions.filter { $0.from == app }
        guard !gone.isEmpty else { return }
        presentAsk(from: self, title: "Remove imported workouts?", message: "Your Track workouts stay.", action: "Remove \(Format.plural(gone.count, "workout"))", danger: true) { yes in
            guard yes else { return }
            let ids = Set(gone.map(\.id))
            TrackStore.shared.commit { s in var n = s; n.sessions.removeAll { ids.contains($0.id) }; return n }
            ToastManager.shared.offerUndo("Imported workouts removed.") {
                TrackStore.shared.commit { s in var n = s; n.sessions = CsvImport.addImported(existing: s.sessions, imported: gone); return n }
                return true
            }
        }
    }

    private func pickBackupFile() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json])
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let parsed = try Backup.parse(data)
            openRestoreSheet(name: url.lastPathComponent, backup: parsed)
        } catch {
            ToastManager.shared.error(error.localizedDescription)
        }
    }

    private func openRestoreSheet(name: String, backup: Training) {
        let sheet = TrackSheetController(title: "Restore backup", subtitle: name)
        let adds = Backup.backupAdds(here: TrackStore.shared.state, backup: backup)
        let times = backup.sessions.map(\.startedAt)
        let rangeStr = times.isEmpty ? nil : Format.months((times.min()!, times.max()!))

        let sumCard = GradientSurfaceView(kind: .float, radius: Tokens.Radius.card)
        var sub = Format.plural(backup.splits.count, "split")
        if let rangeStr { sub += "\(Format.dot)\(rangeStr)" }
        let s = UIStackView(arrangedSubviews: [
            makeLabel(Format.plural(backup.sessions.count, "workout"), font: Tokens.Font.t20),
            makeLabel(sub, font: Tokens.Font.t14, color: Tokens.Color.muted),
        ])
        s.axis = .vertical; s.spacing = Tokens.Space.tight; s.translatesAutoresizingMaskIntoConstraints = false
        sumCard.addSubview(s)
        NSLayoutConstraint.activate([
            s.topAnchor.constraint(equalTo: sumCard.topAnchor, constant: Tokens.Space.s4),
            s.bottomAnchor.constraint(equalTo: sumCard.bottomAnchor, constant: -Tokens.Space.s4),
            s.leadingAnchor.constraint(equalTo: sumCard.leadingAnchor, constant: Tokens.Space.s4),
            s.trailingAnchor.constraint(equalTo: sumCard.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        let actions = CardGroupView(inSheet: true)
        let parts = [adds.sessions > 0 ? Format.plural(adds.sessions, "workout") : nil, adds.splits > 0 ? Format.plural(adds.splits, "split") : nil].compactMap { $0 }
        if !parts.isEmpty {
            let addRow = ListRowButton(title: "Add \(parts.joined(separator: ", "))", subtitle: "Keeps everything here", trailingIcon: Tokens.symbol("plus", size: Tokens.IconSize.small))
            addRow.addAction(UIAction { [weak self, weak sheet] _ in
                sheet?.dismissQuickly { self?.applyRestore(backup: backup, add: true) }
            }, for: .touchUpInside)
            actions.addRow(addRow)
        } else {
            let lbl = makeLabel("Everything in it is already here.", font: Tokens.Font.t14, color: Tokens.Color.muted)
            let box = UIView()
            lbl.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(lbl)
            NSLayoutConstraint.activate([
                lbl.topAnchor.constraint(equalTo: box.topAnchor, constant: Tokens.Space.s4),
                lbl.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -Tokens.Space.s4),
                lbl.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: Tokens.Space.s4),
                lbl.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -Tokens.Space.s4),
            ])
            actions.addRow(box)
        }

        let repRow = ListRowButton(title: "Replace", subtitle: "Everything here goes", danger: true, trailingIcon: Tokens.symbol("arrow.up.to.line", size: Tokens.IconSize.small))
        repRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismissQuickly {
                guard let self else { return }
                presentAsk(from: self, title: "Replace everything?", message: "Your current splits and workouts will be replaced by this backup.", action: "Replace", danger: true) { [weak self] yes in
                    guard yes else { return }
                    self?.applyRestore(backup: backup, add: false)
                }
            }
        }, for: .touchUpInside)
        actions.addRow(repRow)

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(sumCard)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(actions)
        present(sheet, animated: true)
    }

    private func applyRestore(backup: Training, add: Bool) {
        let before = TrackStore.shared.state
        do {
            var next = add ? try Backup.addFromBackup(here: before, backup: backup) : backup
            if !add {
                RestAlert.cancel()
                RestLive.end()
            }
            if let until = next.restUntil, until <= nowMs() {
                next.restUntil = nil
            }
            TrackStore.shared.commit { _ in next }
            ToastManager.shared.offerUndo(add ? "Backup added." : "Backup restored.") {
                TrackStore.shared.commit { _ in before }
                if !add, let until = before.restUntil, until > nowMs(), let act = before.active {
                    let doneSets = act.exercises.reduce(0) { $0 + Sets.doneCount($1.sets) }
                    let plannedSets = Sets.plannedCount(act.exercises)
                    RestAlert.schedule(untilMs: until)
                    RestLive.show(fromMs: RestTimer.fromMs(untilMs: until, restSeconds: before.settings.restSeconds), untilMs: until, workout: act.name, sets: (doneSets, plannedSets))
                }
                return true
            }
        } catch {
            ToastManager.shared.error(error.localizedDescription)
        }
    }

    private func greenCheck() -> UIView {
        let iv = UIImageView(image: Tokens.symbol("checkmark", size: Tokens.IconSize.medium, weight: .bold))
        iv.tintColor = Tokens.Color.green
        iv.contentMode = .scaleAspectFit
        iv.isUserInteractionEnabled = false
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.setContentHuggingPriority(.required, for: .horizontal)
        iv.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            iv.widthAnchor.constraint(equalToConstant: Tokens.IconSize.medium),
            iv.heightAnchor.constraint(equalToConstant: Tokens.IconSize.medium),
        ])
        return iv
    }
}

final class PrivacyViewController: UIViewController, UIScrollViewDelegate {
    private let titleBar = TitleBarView(title: "Privacy")
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var pinBehavior: PinHeaderBehavior!

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.delegate = self
        view.addSubview(scrollView)

        titleBar.backButton.addAction(UIAction { [weak self] _ in
            self?.navigationController?.popViewController(animated: true)
        }, for: .touchUpInside)
        view.addSubview(titleBar)

        stack.axis = .vertical; stack.spacing = Tokens.Space.s3; stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([
            titleBar.topAnchor.constraint(equalTo: view.topAnchor),
            titleBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            titleBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -Tokens.Space.s6),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        pinBehavior = PinHeaderBehavior(header: titleBar)

        stack.addArrangedSubview(makeLabel("Your workouts stay on your phone.", font: Tokens.Font.t28))
        stack.addArrangedSubview(spacer(Tokens.Space.s3))

        let sections: [(String, String)] = [
            ("Saved on this iPhone", "Workouts, splits, settings and bodyweight. No account and no tracking."),
            ("AI import", "The one thing Track sends. The photo you pick goes straight to Google Gemini with your own API key. We never see it."),
            ("Your control", "Export or restore a full backup any time in Settings › Data."),
        ]
        for (title, body) in sections {
            let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            let s = UIStackView(arrangedSubviews: [makeLabel(title, font: Tokens.Font.t16), makeLabel(body, font: Tokens.Font.t14, color: Tokens.Color.muted)])
            s.axis = .vertical; s.spacing = Tokens.Space.s2; s.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(s)
            NSLayoutConstraint.activate([
                s.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s4),
                s.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
                s.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
                s.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
            ])
            stack.addArrangedSubview(card)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        pinBehavior.syncTopInset(for: scrollView)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidScroll(scrollView) }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { pinBehavior.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate) }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidEndDecelerating(scrollView) }
}
