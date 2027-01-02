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

    private var backupSwitch: TrackSwitch?
    private var backupRow: ListRowButton?
    private var folderRow: ListRowButton?
    private var folderDivider: HairlineView?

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
        AutoBackup.shared.onChange = { [weak self] in self?.syncBackup() }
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
        let glideData = selectedTab == 1 && !fade && !contentStack.arrangedSubviews.isEmpty && view.window != nil
        let build = {
            self.contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            self.trainingBuilt = false
            switch self.selectedTab {
            case 0: self.renderTraining()
            case 1: self.renderData()
            default: self.renderAbout()
            }
        }
        if glideData {
            Motion.glideList(in: scrollView, views: { self.contentStack.arrangedSubviews }, changes: build)
        } else {
            build()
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

    private func syncBackup() {
        guard let backupSwitch, let backupRow, let folderRow, let folderDivider else { return }
        let backup = AutoBackup.shared
        if backupSwitch.isOn != backup.isOn { backupSwitch.setOn(backup.isOn, animated: true) }
        backupRow.subtitleLabel.text = backup.status
        backupRow.subtitleLabel.textColor = backup.failed ? Tokens.Color.red : Tokens.Color.muted
        if backup.isOn {
            folderRow.valueLabel.text = backup.folderText
            folderRow.accessibilityValue = backup.folderText
        }
        guard folderRow.isHidden == backup.isOn else { return }
        Motion.animate(Motion.standard) {
            folderDivider.isHidden = !backup.isOn
            folderRow.isHidden = !backup.isOn
            folderRow.alpha = backup.isOn ? 1 : 0
            self.contentStack.layoutIfNeeded()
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

        let goal = makeStepper("weekly goal", value: settings.weeklyGoal, in: Limits.weeklyGoalMin...Limits.weeklyGoalMax) { $0.weeklyGoal = $1($0.weeklyGoal) }
        self.minusGoalBtn = goal.minus
        self.plusGoalBtn = goal.plus
        self.goalValLabel = goal.value
        genCard.addRow(ListRowButton(title: "Weekly goal", subtitle: "Days a week", trailingView: goal.view, minHeight: Tokens.Size.rowControl))

        let bwStr = Format.displayWeight(settings.bodyweight, unit: settings.unit)
        let bwRow = ListRowButton(
            title: "Bodyweight",
            value: bwStr.isEmpty ? "Not set" : "\(bwStr) \(settings.unit.rawValue)",
            trailingIcon: Tokens.rowArrow,
            minHeight: Tokens.Size.rowControl
        )
        bwRow.addAction(UIAction { [weak self] _ in
            self?.present(RankViewController.makeBodyweightSheet(), animated: true)
        }, for: .touchUpInside)
        self.bodyweightRow = bwRow
        genCard.addRow(bwRow)
        contentStack.addArrangedSubview(genCard)

        contentStack.addArrangedSubview(spacer(Tokens.Space.s6))
        contentStack.addArrangedSubview(makeLabel("Workout", font: Tokens.Font.t14, color: Tokens.Color.muted))
        contentStack.addArrangedSubview(spacer(Tokens.Space.s3))

        let wkCard = CardGroupView()
        self.workoutCard = wkCard
        let rRow = ListRowButton(title: "Rest timer", value: "\(Format.duration(Double(settings.restSeconds))) min", trailingIcon: Tokens.rowArrow, minHeight: Tokens.Size.rowControl)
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
        let rep = makeStepper("rep goal", value: repGoal, in: Limits.repGoalMin...Limits.repGoalMax) { $0.repGoal = $1($0.resolvedRepGoal) }
        self.minusRepGoalBtn = rep.minus
        self.plusRepGoalBtn = rep.plus
        self.repGoalValLabel = rep.value
        let rgRow = ListRowButton(title: "Rep goal", trailingView: rep.view, minHeight: Tokens.Size.rowControl)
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
        impCard.accessibilityIdentifier = "settingsDataImport"
        let csvRow = ListRowButton(title: "Import history", trailingIcon: Tokens.rowArrow, minHeight: Tokens.Size.rowControl)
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
        let bakLabel = makeLabel("Backup", font: Tokens.Font.t14, color: Tokens.Color.muted)
        bakLabel.accessibilityIdentifier = "settingsDataBackupTitle"
        contentStack.addArrangedSubview(bakLabel)
        contentStack.addArrangedSubview(spacer(Tokens.Space.s3))

        let bakCard = CardGroupView()
        bakCard.accessibilityIdentifier = "settingsDataBackup"
        let isOn = AutoBackup.shared.isOn
        let autoSwitch = TrackSwitch(isOn: isOn)
        autoSwitch.accessibilityLabel = "Automatic backup"
        autoSwitch.addAction(UIAction { [weak autoSwitch] _ in
            if autoSwitch?.isOn == true { AutoBackup.shared.turnOn() } else { AutoBackup.shared.turnOff() }
        }, for: .valueChanged)
        let autoRow = ListRowButton(title: "Automatic backup", subtitle: AutoBackup.shared.status, trailingView: autoSwitch, minHeight: Tokens.Size.rowControl)
        bakCard.addRow(autoRow)

        let pickRow = ListRowButton(title: "Folder", value: "", trailingIcon: Tokens.rowArrow, minHeight: Tokens.Size.rowControl)
        pickRow.valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) // a long name is cut off
        pickRow.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            AutoBackup.shared.pickFolder(from: self)
        }, for: .touchUpInside)
        let pickDivider = HairlineView()
        pickDivider.isHidden = !isOn
        pickRow.isHidden = !isOn
        pickRow.alpha = isOn ? 1 : 0
        bakCard.stack.addArrangedSubview(pickDivider)
        bakCard.stack.addArrangedSubview(pickRow)
        backupSwitch = autoSwitch
        backupRow = autoRow
        folderRow = pickRow
        folderDivider = pickDivider
        syncBackup()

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

        let privRow = ListRowButton(title: "Privacy", trailingIcon: Tokens.rowArrow, minHeight: Tokens.Size.rowControl)
        privRow.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(PrivacyViewController(), animated: true)
        }, for: .touchUpInside)
        card.addRow(privRow)

        let tutRow = ListRowButton(title: "Tutorial", trailingIcon: Tokens.rowArrow, minHeight: Tokens.Size.rowControl)
        tutRow.addAction(UIAction { [weak self] _ in
            self?.present(TutorialViewController(), animated: true)
        }, for: .touchUpInside)
        card.addRow(tutRow)

        let motionName = Motion.speeds.first(where: { $0.scale == Motion.scale })?.name ?? "Default"
        let motionRow = ListRowButton(title: "Motion", value: motionName, trailingIcon: Tokens.rowArrow, minHeight: Tokens.Size.rowControl)
        motionRow.addAction(UIAction { [weak self] _ in self?.openMotionSheet() }, for: .touchUpInside)
        card.addRow(motionRow)

        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let verRow = ListRowButton(title: "Version", value: "\(ver) (\(build))", minHeight: Tokens.Size.rowControl)
        verRow.suppressHighlight = true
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
            trailingIcon: isCustom ? nil : Tokens.rowArrow,
            trailingView: isCustom ? greenCheck() : nil
        )
        customRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.turnInto { self?.openCustomRestSheet() }
        }, for: .touchUpInside)
        card.addRow(customRow)

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    private func openCustomRestSheet() {
        let current = TrackStore.shared.state.settings.restSeconds
        let sheet = TrackSheetController(
            title: "Custom rest",
            subtitle: "\(Format.duration(Double(Limits.restMin))) to \(Format.duration(Double(Limits.restMax))) min"
        )
        let minField = SunkField(placeholder: "0", keyboard: .numberPad)
        minField.text = "\(current / 60)"
        minField.accessibilityLabel = "Minutes"
        let secField = SunkField(placeholder: "0", keyboard: .numberPad)
        secField.text = "\(current % 60)"
        secField.accessibilityLabel = "Seconds"
        let saveBtn = PillButton(style: .primary, title: "Save")

        /// Each box's number, or nil when that box alone can't be right. An empty box is 0.
        let parts = { [weak minField, weak secField] () -> (min: Int?, sec: Int?) in
            func whole(_ field: SunkField?, upTo most: Int) -> Int? {
                let text = (field?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard let n = text.isEmpty ? 0 : Int(text), (0...most).contains(n) else { return nil }
                return n
            }
            return (whole(minField, upTo: Limits.restMax / 60), whole(secField, upTo: 59))
        }

        func totalSec() -> Int? {
            guard let m = parts().min, let s = parts().sec else { return nil }
            let t = m * 60 + s
            return (Limits.restMin...Limits.restMax).contains(t) ? t : nil
        }

        /// Too short is only wrong once typing stops: "1" may still become "15".
        let check = { [weak sheet, weak minField, weak secField, weak saveBtn] (typing: Bool) in
            guard let sheet, let minField, let secField else { return }
            let (m, s) = parts()
            let total = m.flatMap { m in s.map { m * 60 + $0 } }
            minField.isInvalid = m == nil
            secField.isInvalid = s == nil || (total ?? 0) > Limits.restMax || (!typing && total.map { $0 < Limits.restMin } == true)
            sheet.subtitleLabel.showProblem(minField.isInvalid || secField.isInvalid ? sheet.sheetSubtitle : nil, else: sheet.sheetSubtitle)
            saveBtn?.isEnabled = totalSec() != nil
        }
        for field in [minField, secField] {
            field.addAction(UIAction { _ in check(true) }, for: .editingChanged)
            field.addAction(UIAction { _ in check(false) }, for: .editingDidEnd)
        }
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
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s6))
        sheet.bodyStack.addArrangedSubview(saveBtn)
        topMostPresenter.present(sheet, animated: true)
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
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("track-backup-\(Format.fileDay(nowMs())).json")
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
            ToastManager.shared.error("Couldn’t open it.")
            return
        }
        let day = Format.fileDay(nowMs())
        var urls: [URL] = []
        do {
            for copy in copies {
                let name = copy.name == "track-neon-unreadable.json" ? "track-unreadable-\(day).json" : copy.name.replacingOccurrences(of: "track-neon-", with: "track-")
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                try copy.data.write(to: url, options: .atomic)
                urls.append(url)
            }
        } catch {
            for u in urls { try? FileManager.default.removeItem(at: u) }
            ToastManager.shared.error("Couldn’t export it.")
            return
        }
        let exportedURLs = urls
        let act = UIActivityViewController(activityItems: exportedURLs, applicationActivities: nil)
        act.completionWithItemsHandler = { _, completed, _, err in
            for u in exportedURLs { try? FileManager.default.removeItem(at: u) }
            DispatchQueue.main.async {
                if err != nil { ToastManager.shared.error("Couldn’t export it.") }
                else if completed { ToastManager.shared.toast("Unreadable data exported.") }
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
            let before = TrackStore.shared.state.sessions
            let left = Metrics.removeSessions(before, ids: ids)
            TrackStore.shared.commit { s in var n = s; n.sessions = left; return n }
            let minted = Metrics.newBadges(left, since: before)
            ToastManager.shared.offerUndo("Imported workouts removed.") {
                TrackStore.shared.commit { s in var n = s; n.sessions = Metrics.returnSessions(s.sessions, removed: gone, minted: minted); return n }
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
        Task { [weak self] in
            do {
                let backup = try await Task.detached(priority: .userInitiated) { try Backup.read(url) }.value
                self?.openRestoreSheet(name: url.lastPathComponent, backup: backup)
            } catch {
                ToastManager.shared.error(error.localizedDescription)
            }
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
        s.axis = .vertical; s.spacing = Tokens.Space.tight
        sumCard.addPadded(s)

        let actions = CardGroupView(inSheet: true)
        let parts = [adds.sessions > 0 ? Format.plural(adds.sessions, "workout") : nil, adds.splits > 0 ? Format.plural(adds.splits, "split") : nil].compactMap { $0 }
        if !parts.isEmpty {
            let addRow = ListRowButton(title: "Add \(parts.joined(separator: ", "))", subtitle: "Everything here stays", trailingIcon: Tokens.symbol("plus", size: Tokens.IconSize.small))
            addRow.addAction(UIAction { [weak self, weak sheet] _ in
                sheet?.dismissQuickly { self?.applyRestore(backup: backup, add: true) }
            }, for: .touchUpInside)
            actions.addRow(addRow)
        } else {
            let lbl = makeLabel("Already in Track.", font: Tokens.Font.t14, color: Tokens.Color.muted)
            let box = UIView()
            box.addPadded(lbl)
            actions.addRow(box)
        }

        let repRow = ListRowButton(title: "Replace", subtitle: "Deletes everything here", danger: true, trailingIcon: Tokens.symbol("arrow.up.to.line", size: Tokens.IconSize.small))
        repRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.turnInto {
                guard let self else { return }
                presentAsk(from: self, title: "Replace everything?", message: "Your splits and workouts here will be deleted.", action: "Replace", danger: true) { [weak self] yes in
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
        let leftOut = add ? Backup.backupAdds(here: before, backup: backup).leftOut : 0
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
            ToastManager.shared.offerUndo(add ? Backup.addedMessage(leftOut: leftOut) : "Backup restored.") {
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

    private func makeStepper(
        _ name: String, value: Int, in range: ClosedRange<Int>, change: @escaping (inout Settings, (Int) -> Int) -> Void
    ) -> (view: UIView, minus: ControlButton, plus: ControlButton, value: UILabel) {
        func button(_ symbol: String, _ label: String, _ by: Int, enabled: Bool) -> ControlButton {
            let btn = ControlButton(icon: Tokens.symbol(symbol, size: Tokens.IconSize.medium), flat: true)
            btn.accessibilityLabel = label
            btn.isEnabled = enabled
            btn.addAction(UIAction { _ in
                TrackStore.shared.commit { s in var n = s; change(&n.settings) { min(range.upperBound, max(range.lowerBound, $0 + by)) }; return n }
            }, for: .touchUpInside)
            return btn
        }
        let minus = button("minus", "Decrease \(name)", -1, enabled: value > range.lowerBound)
        let plus = button("plus", "Increase \(name)", 1, enabled: value < range.upperBound)
        let number = makeLabel("\(value)", font: Tokens.Font.t16Num)
        number.textAlignment = .center
        number.widthAnchor.constraint(equalToConstant: Tokens.Size.stepValue).isActive = true
        let stepper = UIStackView(arrangedSubviews: [minus, number, plus])
        stepper.axis = .horizontal; stepper.alignment = .center; stepper.spacing = Tokens.Space.s1
        return (stepper, minus, plus, number)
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
            ("Saved on this iPhone", "Workouts, splits, settings and bodyweight. No account, no tracking."),
            ("Backup", "Copies go to Track’s folder in Files, or one you choose."),
        ]
        for (title, body) in sections {
            let card = GradientSurfaceView(kind: .card, radius: Tokens.Radius.card)
            let s = UIStackView(arrangedSubviews: [makeLabel(title, font: Tokens.Font.t16), makeLabel(body, font: Tokens.Font.t14, color: Tokens.Color.muted)])
            s.axis = .vertical; s.spacing = Tokens.Space.s2
            card.addPadded(s)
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
