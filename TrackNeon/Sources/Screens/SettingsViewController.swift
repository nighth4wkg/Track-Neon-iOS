import UIKit
import UniformTypeIdentifiers

final class SettingsViewController: UIViewController, UIScrollViewDelegate, UIDocumentPickerDelegate {
    private let titleBar = TitleBarView(title: "Settings")
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let tabBar: NavPillView
    private var pinBehavior: PinHeaderBehavior!
    private var observerId: UUID?
    private var selectedTab = 0 // 0=Training, 1=Data, 2=About
    private var copiedState: String? = nil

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
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.delegate = self
        view.addSubview(scrollView)

        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        titleBar.backButton.addAction(UIAction { [weak self] _ in
            self?.navigationController?.popViewController(animated: true)
        }, for: .touchUpInside)
        view.addSubview(titleBar)
        pinBehavior = PinHeaderBehavior(header: titleBar)

        tabBar.onSelect = { [weak self] idx in
            self?.selectedTab = idx
            self?.render()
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

        observerId = TrackStore.shared.observe([.settings, .sessions]) { [weak self] _ in self?.render() }
        render()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let topInset = titleBar.bounds.height
        if scrollView.contentInset.top != topInset {
            scrollView.contentInset.top = topInset
            scrollView.contentOffset.y = -topInset
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        ToastManager.shared.setBottomBarHeight(0)
    }

    deinit {
        if let id = observerId { TrackStore.shared.removeObserver(id) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidScroll(scrollView) }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { pinBehavior.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate) }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { pinBehavior.scrollViewDidEndDecelerating(scrollView) }

    private func render() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        stack.addArrangedSubview(tabBar)

        switch selectedTab {
        case 0: renderTraining()
        case 1: renderData()
        default: renderAbout()
        }
    }

    private func renderTraining() {
        let settings = TrackStore.shared.state.settings

        stack.addArrangedSubview(spacer(Tokens.Space.s3))
        stack.addArrangedSubview(makeLabel("General", font: Tokens.Font.t14, color: Tokens.Color.muted))
        stack.addArrangedSubview(spacer(Tokens.Space.s3))

        let genCard = CardGroupView()
        let unitSeg = SegControl(options: ["kg", "lb"], selected: settings.unit == .kg ? 0 : 1, compact: true)
        unitSeg.onChange = { idx in
            TrackStore.shared.commit { s in var n = s; n.settings.unit = idx == 0 ? .kg : .lb; return n }
        }
        genCard.addRow(ListRowButton(title: "Weight unit", trailingView: unitSeg, minHeight: Tokens.Size.rowControl))

        let minus = ControlButton(icon: Tokens.symbol("minus", size: Tokens.IconSize.medium), flat: true)
        minus.isEnabled = settings.weeklyGoal > Limits.weeklyGoalMin
        minus.addAction(UIAction { _ in
            TrackStore.shared.commit { s in var n = s; n.settings.weeklyGoal -= 1; return n }
        }, for: .touchUpInside)
        let plus = ControlButton(icon: Tokens.symbol("plus", size: Tokens.IconSize.medium), flat: true)
        plus.isEnabled = settings.weeklyGoal < Limits.weeklyGoalMax
        plus.addAction(UIAction { _ in
            TrackStore.shared.commit { s in var n = s; n.settings.weeklyGoal += 1; return n }
        }, for: .touchUpInside)
        let goalVal = makeLabel("\(settings.weeklyGoal)", font: Tokens.Font.t16Num)
        let stepper = UIStackView(arrangedSubviews: [minus, goalVal, plus])
        stepper.axis = .horizontal; stepper.alignment = .center; stepper.spacing = Tokens.Space.s3
        genCard.addRow(ListRowButton(title: "Weekly goal", subtitle: "Days a week", trailingView: stepper, minHeight: Tokens.Size.rowControl))
        stack.addArrangedSubview(genCard)

        stack.addArrangedSubview(spacer(Tokens.Space.s6))
        stack.addArrangedSubview(makeLabel("Workout", font: Tokens.Font.t14, color: Tokens.Color.muted))
        stack.addArrangedSubview(spacer(Tokens.Space.s3))

        let wkCard = CardGroupView()
        let restRow = ListRowButton(title: "Rest timer", value: "\(Format.duration(Double(settings.restSeconds))) min", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
        restRow.addAction(UIAction { [weak self] _ in self?.openRestSheet() }, for: .touchUpInside)
        wkCard.addRow(restRow)

        let logMode = settings.logSets ?? .auto
        let logSeg = SegControl(options: ["Auto", "Tap"], selected: logMode == .auto ? 0 : 1, compact: true)
        logSeg.onChange = { idx in
            TrackStore.shared.commit { s in var n = s; n.settings.logSets = idx == 0 ? .auto : .manual; return n }
        }
        wkCard.addRow(ListRowButton(title: "Log sets", subtitle: logMode == .manual ? "Tap ✓ to log each set" : "Typing RIR logs the set", trailingView: logSeg, minHeight: Tokens.Size.rowControl))

        let sugSwitch = TrackSwitch(isOn: settings.suggest == true)
        sugSwitch.addAction(UIAction { [weak sugSwitch] _ in
            let on = sugSwitch?.isOn ?? false
            TrackStore.shared.commit { s in var n = s; n.settings.suggest = on; return n }
        }, for: .valueChanged)
        wkCard.addRow(ListRowButton(title: "Suggest weights", subtitle: "From last time", trailingView: sugSwitch, minHeight: Tokens.Size.rowControl))

        if settings.suggest == true {
            let adaptSwitch = TrackSwitch(isOn: settings.adapt == true)
            adaptSwitch.addAction(UIAction { [weak adaptSwitch] _ in
                let on = adaptSwitch?.isOn ?? false
                TrackStore.shared.commit { s in var n = s; n.settings.adapt = on; return n }
            }, for: .valueChanged)
            wkCard.addRow(ListRowButton(title: "Auto-adjust", subtitle: "Hard set, go lighter", trailingView: adaptSwitch, minHeight: Tokens.Size.rowControl))
        }
        stack.addArrangedSubview(wkCard)
    }

    private func renderData() {
        let sessions = TrackStore.shared.state.sessions

        stack.addArrangedSubview(spacer(Tokens.Space.s3))
        stack.addArrangedSubview(makeLabel("Import", font: Tokens.Font.t14, color: Tokens.Color.muted))
        stack.addArrangedSubview(spacer(Tokens.Space.s3))

        let impCard = CardGroupView()
        let aiRow = ListRowButton(title: "AI import", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
        aiRow.addAction(UIAction { [weak self] _ in self?.present(AiImportSheetController(), animated: true) }, for: .touchUpInside)
        impCard.addRow(aiRow)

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
        stack.addArrangedSubview(impCard)

        stack.addArrangedSubview(spacer(Tokens.Space.s6))
        stack.addArrangedSubview(makeLabel("Backup", font: Tokens.Font.t14, color: Tokens.Color.muted))
        stack.addArrangedSubview(spacer(Tokens.Space.s3))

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
        stack.addArrangedSubview(bakCard)
    }

    private func renderAbout() {
        stack.addArrangedSubview(spacer(Tokens.Space.s3))
        let card = CardGroupView()

        let contactRow = ListRowButton(title: "Found a problem?", subtitle: "n1ghthawq on Discord", value: copiedState ?? "Copy", minHeight: Tokens.Size.rowControl)
        contactRow.addAction(UIAction { [weak self] _ in
            UIPasteboard.general.string = "n1ghthawq"
            Haptics.tap()
            self?.copiedState = "Copied"
            self?.render()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.copiedState = nil
                self?.render()
            }
        }, for: .touchUpInside)
        card.addRow(contactRow)

        let privRow = ListRowButton(title: "Privacy", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
        privRow.addAction(UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(PrivacyViewController(), animated: true)
        }, for: .touchUpInside)
        card.addRow(privRow)

        let motionName = Motion.speeds.first(where: { $0.scale == Motion.scale })?.name ?? "Default"
        let motionRow = ListRowButton(title: "Motion", value: motionName, trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small), minHeight: Tokens.Size.rowControl)
        motionRow.addAction(UIAction { [weak self] _ in self?.openMotionSheet() }, for: .touchUpInside)
        card.addRow(motionRow)

        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let verRow = ListRowButton(title: "Version", value: "\(ver) (\(build))", minHeight: Tokens.Size.rowControl)
        verRow.suppressHighlight = true
        card.addRow(verRow)

        stack.addArrangedSubview(card)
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
            sheet?.dismiss(animated: true) { self?.openCustomRestSheet() }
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
            guard let m, let s, s >= 0 && s < 60 && m >= 0 else { return nil }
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
                sheet?.dismiss(animated: true) { self?.render() }
            }, for: .touchUpInside)
            card.addRow(row)
        }
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    private func exportBackup() {
        guard let data = TrackStore.shared.exportJSONData() else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("track-backup-\(Metrics.dayKey(nowMs())).json")
        try? data.write(to: url, options: .atomic)
        let act = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        present(act, animated: true)
        ToastManager.shared.toast("Backup download started")
    }

    private func exportUnreadable() {
        guard let data = TrackStore.shared.unreadableData() else {
            ToastManager.shared.error("Can’t read the kept copy.")
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("track-unreadable-\(Metrics.dayKey(nowMs())).json")
        try? data.write(to: url, options: .atomic)
        present(UIActivityViewController(activityItems: [url], applicationActivities: nil), animated: true)
        ToastManager.shared.toast("Download started")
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
            ToastManager.shared.error("Not a Track backup file.")
        }
    }

    private func openRestoreSheet(name: String, backup: Training) {
        let sheet = TrackSheetController(title: "Restore backup", subtitle: name)
        let adds = Backup.backupAdds(here: TrackStore.shared.state, backup: backup)
        let times = backup.sessions.map(\.startedAt)
        let rangeStr = times.isEmpty ? nil : Format.months((times.min()!, times.max()!))

        let sumCard = GradientSurfaceView(kind: .control, radius: Tokens.Radius.card)
        var sub = Format.plural(backup.splits.count, "split")
        if let rangeStr { sub += "\(Format.dot)\(rangeStr)" }
        let s = UIStackView(arrangedSubviews: [
            makeLabel(Format.plural(backup.sessions.count, "workout"), font: Tokens.Font.t20),
            makeLabel(sub, font: Tokens.Font.t14, color: Tokens.Color.muted),
        ])
        s.axis = .vertical; s.spacing = 2; s.translatesAutoresizingMaskIntoConstraints = false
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
                sheet?.dismiss(animated: true) { self?.applyRestore(backup: backup, add: true) }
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
            sheet?.dismiss(animated: true) { self?.applyRestore(backup: backup, add: false) }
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
            let next = add ? try Backup.addFromBackup(here: before, backup: backup) : backup
            TrackStore.shared.commit { _ in next }
            ToastManager.shared.offerUndo(add ? "Backup added." : "Backup restored.") {
                TrackStore.shared.commit { _ in before }
                return true
            }
        } catch {
            ToastManager.shared.error("Too big for this device.")
        }
    }

    private func greenCheck() -> UIView {
        let iv = UIImageView(image: Tokens.symbol("checkmark", size: Tokens.IconSize.medium, weight: .bold))
        iv.tintColor = Tokens.Color.green
        return iv
    }
}

final class PrivacyViewController: UIViewController {
    private let titleBar = TitleBarView(title: "Privacy")
    private let scrollView = UIScrollView()
    private let stack = UIStackView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.Color.bg

        titleBar.backButton.addAction(UIAction { [weak self] _ in
            self?.navigationController?.popViewController(animated: true)
        }, for: .touchUpInside)
        view.addSubview(titleBar)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)

        stack.axis = .vertical; stack.spacing = Tokens.Space.s3; stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([
            titleBar.topAnchor.constraint(equalTo: view.topAnchor),
            titleBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            titleBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: titleBar.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -Tokens.Space.s6),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: Tokens.Space.s4),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -Tokens.Space.s4),
        ])

        stack.addArrangedSubview(makeLabel("Your data, plainly.", font: Tokens.Font.t28))
        stack.addArrangedSubview(makeLabel("What Track keeps on your iPhone, where it goes, and how to take it with you.", font: Tokens.Font.t14, color: Tokens.Color.muted))
        stack.addArrangedSubview(spacer(Tokens.Space.s3))

        let sections: [(String, String)] = [
            ("What we store", "Only the workouts, splits, settings and bodyweight you enter. There is no account and no tracking."),
            ("Where it goes", "Your training is saved locally on this iPhone only. It is never sold, shared for advertising, or used to train AI."),
            ("AI import", "The photo you choose is sent straight from your iPhone to Google Gemini with your own API key. We never see or keep the key."),
            ("Your control", "Export a full backup any time in Settings › Data."),
            ("Questions", "Message n1ghthawq on Discord."),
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
}
