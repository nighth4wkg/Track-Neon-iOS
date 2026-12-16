import UIKit
import UniformTypeIdentifiers

// MARK: - CSV History Import Sheet (Strong / Hevy)
final class CsvImportSheetController: TrackSheetController, UIDocumentPickerDelegate {
    private enum Stage {
        case file
        case preview(fileName: String, found: CsvImportResult)
        case done(fileName: String, found: CsvImportResult, added: Int)
    }

    private var stage: Stage = .file
    private var rawText = ""
    private var nameMap: [String: String?] = [:]
    private var rereadToken = 0
    weak var previewImportBtn: PillButton?
    weak var previewUnitSeg: SegControl?
    private let onExportBackup: (() -> Void)?

    init(onExportBackup: (() -> Void)? = nil) {
        self.onExportBackup = onExportBackup
        super.init(title: "Import history")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        render()
    }

    private func render() {
        previewImportBtn = nil
        previewUnitSeg = nil
        bodyStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        footContainer.arrangedSubviews.forEach { $0.removeFromSuperview() }

        switch stage {
        case .file:
            titleLabel.text = "Import history"
            subtitleLabel.isHidden = true

            let card = GradientSurfaceView(kind: .float, radius: Tokens.Radius.card)
            let icon = UIImageView(image: Tokens.symbol("cylinder.split.1x2", size: Tokens.IconSize.mark))
            icon.tintColor = Tokens.Color.green
            icon.contentMode = .scaleAspectFit

            let cardTitle = makeLabel("Import history", font: Tokens.Font.t20)
            cardTitle.textAlignment = .center
            let cardSub = makeLabel("Strong or Hevy CSV export", font: Tokens.Font.t14, color: Tokens.Color.muted)
            cardSub.textAlignment = .center

            let col = UIStackView(arrangedSubviews: [icon, spacer(Tokens.Space.s2), cardTitle, cardSub])
            col.axis = .vertical
            col.alignment = .center
            col.spacing = Tokens.Space.s1
            col.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(col)
            NSLayoutConstraint.activate([
                col.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s6),
                col.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s6),
                col.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
                col.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
            ])
            bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
            bodyStack.addArrangedSubview(card)

            let pickBtn = PillButton(style: .primary, title: "Choose CSV file", wide: true)
            pickBtn.addAction(UIAction { [weak self] _ in self?.pickFile() }, for: .touchUpInside)
            footContainer.addArrangedSubview(pickBtn)

        case .preview(let fileName, let found):
            titleLabel.text = "From \(found.app.rawValue)"
            subtitleLabel.text = fileName
            subtitleLabel.isHidden = false

            bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
            bodyStack.addArrangedSubview(makeLabel(Format.plural(found.sessions.count, "workout"), font: Tokens.Font.t20))
            bodyStack.addArrangedSubview(makeLabel("\(Format.plural(found.names.count, "exercise"))\(Format.dot)\(Format.number(found.sets)) sets\(Format.dot)\(Format.months(found.range))", font: Tokens.Font.t14, color: Tokens.Color.muted))
            bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))

            func addFact(_ k: String, _ v: String) {
                let r = UIStackView(arrangedSubviews: [makeLabel(k, font: Tokens.Font.t14, color: Tokens.Color.muted), UIView(), makeLabel(v, font: Tokens.Font.t14, color: Tokens.Color.muted)])
                r.axis = .horizontal
                bodyStack.addArrangedSubview(r)
            }
            if found.skipped > 0 { addFact("Already in Track", "\(Format.number(found.skipped)) skipped") }
            addFact("Warm-up sets", "Left out")
            addFact("No RPE logged", "Saved as RIR \(CsvImport.defaultRir)")
            if found.bad > 0 { addFact("Unreadable rows", "\(Format.number(found.bad)) left out") }
            if found.capped > 0 { addFact("Over Track's limit", "\(Format.plural(found.capped, "workout")) left out") }

            if let u = found.unit {
                bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
                let card = CardGroupView(inSheet: true)
                let seg = SegControl(options: ["kg", "lb"], selected: u == .kg ? 0 : 1, compact: true)
                self.previewUnitSeg = seg
                seg.onChange = { [weak self] idx in
                    guard let self else { return }
                    let nextUnit: WeightUnit = idx == 0 ? .kg : .lb
                    let snapshot = TrackStore.shared.state
                    let lib = LiftDetection.shared.withOwnNames(snapshot)
                    let text = self.rawText
                    self.rereadToken += 1
                    let token = self.rereadToken
                    self.previewImportBtn?.isEnabled = false
                    Self.parseCsvOffMain(text: text, existing: snapshot, unit: nextUnit, library: lib) { [weak self] result in
                        Task { @MainActor in
                            guard let self, self.rereadToken == token, case .preview = self.stage else { return }
                            switch result {
                            case .success(let reread):
                                self.stage = .preview(fileName: fileName, found: reread)
                                self.render()
                            case .failure(let err):
                                self.previewImportBtn?.isEnabled = true
                                self.previewUnitSeg?.setSelected(u == .kg ? 0 : 1, animated: true)
                                ToastManager.shared.error(err.localizedDescription)
                            }
                        }
                    }
                }
                card.addRow(ListRowButton(title: "Weight unit", trailingView: seg, minHeight: Tokens.Size.rowControl))
                bodyStack.addArrangedSubview(card)
            }

            let unmatched = found.names.filter { $0.to == nil }
            let matched = found.names.filter { $0.to != nil }
            if !unmatched.isEmpty {
                bodyStack.addArrangedSubview(spacer(Tokens.Space.s6))
                bodyStack.addArrangedSubview(makeLabel("To match\(Format.dot)\(Format.number(unmatched.count))", font: Tokens.Font.t14, color: Tokens.Color.muted))
                bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
                let card = CardGroupView(inSheet: true)
                for item in unmatched { card.addRow(makeNameMatchRow(item)) }
                bodyStack.addArrangedSubview(card)
            }
            if !matched.isEmpty {
                bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
                let card = CardGroupView(inSheet: true)
                let row = ListRowButton(title: "Matched\(Format.dot)\(Format.number(matched.count))", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
                row.addAction(UIAction { [weak self] _ in self?.openMatchedSheet(matched) }, for: .touchUpInside)
                card.addRow(row)
                bodyStack.addArrangedSubview(card)
            }
            if let onExport = onExportBackup {
                bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
                let link = UIButton(type: .system)
                link.setTitle("Export a backup first", for: .normal)
                link.setTitleColor(Tokens.Color.green, for: .normal)
                link.titleLabel?.font = Tokens.Font.t14Strong
                link.addAction(UIAction { _ in onExport() }, for: .touchUpInside)
                bodyStack.addArrangedSubview(link)
            }

            let importBtn = PillButton(style: .primary, title: "Import \(Format.plural(found.sessions.count, "workout"))")
            importBtn.addAction(UIAction { [weak self] _ in self?.commitImport(fileName: fileName, found: found) }, for: .touchUpInside)
            self.previewImportBtn = importBtn
            footContainer.addArrangedSubview(importBtn)

        case .done(let fileName, let found, let added):
            titleLabel.text = "Imported"
            subtitleLabel.text = fileName
            subtitleLabel.isHidden = false

            let sumCard = GradientSurfaceView(kind: .float, radius: Tokens.Radius.card)
            let s = UIStackView(arrangedSubviews: [
                makeLabel("\(Format.plural(added, "workout")) added", font: Tokens.Font.t20),
                makeLabel("From \(found.app.rawValue)\(Format.dot)\(Format.months(found.range))", font: Tokens.Font.t14, color: Tokens.Color.muted),
            ])
            s.axis = .vertical; s.spacing = Tokens.Space.tight; s.translatesAutoresizingMaskIntoConstraints = false
            sumCard.addSubview(s)
            NSLayoutConstraint.activate([
                s.topAnchor.constraint(equalTo: sumCard.topAnchor, constant: Tokens.Space.s4),
                s.bottomAnchor.constraint(equalTo: sumCard.bottomAnchor, constant: -Tokens.Space.s4),
                s.leadingAnchor.constraint(equalTo: sumCard.leadingAnchor, constant: Tokens.Space.s4),
                s.trailingAnchor.constraint(equalTo: sumCard.trailingAnchor, constant: -Tokens.Space.s4),
            ])

            let facts = CardGroupView(inSheet: true)
            facts.addRow(ListRowButton(title: "Already in Track", value: "\(Format.number(found.skipped + found.sessions.count - added)) skipped"))
            facts.addRow(ListRowButton(title: "Replaced or deleted", value: "Nothing", valueColor: Tokens.Color.green))

            bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
            bodyStack.addArrangedSubview(sumCard)
            bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
            bodyStack.addArrangedSubview(facts)

            let state = TrackStore.shared.state
            let choices = state.settings.lifts ?? [:]
            var hasRankReveal = false

            let seeHistoryBtn = PillButton(style: .primary, title: "See History", wide: true)
            seeHistoryBtn.addAction(UIAction { [weak self] _ in
                self?.dismiss(animated: true) {
                    SceneDelegate.navController?.popToRootViewController(animated: true)
                    SceneDelegate.rootTabs?.selectTab(1, animated: true)
                    ToastManager.shared.toast("\(Format.plural(added, "workout")) added to History.")
                }
            }, for: .touchUpInside)

            if let bw = state.settings.bodyweight {
                let ranked = MuscleRanks.compute(state.sessions, bodyweightKg: bw, choices: choices).filter { $0.best != nil }
                if !ranked.isEmpty {
                    hasRankReveal = true
                    seeHistoryBtn.setStyle(.secondary)
                    let (overall, _) = MuscleRanks.overallRank(ranked)
                    let closest = MuscleRanks.closestWin(ranked)
                    let tierName = MuscleRanks.ranks[overall]
                    let accent = Tokens.Color.rank[overall]

                    let rankCard = GradientSurfaceView(kind: .float, radius: Tokens.Radius.card)
                    var rankRows: [UIView] = [
                        makeLabel("Your rank", font: Tokens.Font.t12, color: Tokens.Color.muted),
                        makeLabel(tierName, font: Tokens.Font.t28, color: accent),
                    ]
                    if let win = closest, let next = win.next, let best = win.best {
                        let target = "\(Format.liftWeight(next.kg, kind: best.kind, unit: state.settings.unit, target: true))\(Format.times)\(next.reps)"
                        rankRows.append(makeLabel("Closest win\(Format.dot)\(win.muscle) → \(MuscleRanks.ranks[win.rank + 1]) (\(target))", font: Tokens.Font.t14, color: Tokens.Color.muted))
                    }
                    let rStack = UIStackView(arrangedSubviews: rankRows)
                    rStack.axis = .vertical; rStack.spacing = Tokens.Space.tight; rStack.translatesAutoresizingMaskIntoConstraints = false
                    rankCard.addSubview(rStack)
                    NSLayoutConstraint.activate([
                        rStack.topAnchor.constraint(equalTo: rankCard.topAnchor, constant: Tokens.Space.s4),
                        rStack.bottomAnchor.constraint(equalTo: rankCard.bottomAnchor, constant: -Tokens.Space.s4),
                        rStack.leadingAnchor.constraint(equalTo: rankCard.leadingAnchor, constant: Tokens.Space.s4),
                        rStack.trailingAnchor.constraint(equalTo: rankCard.trailingAnchor, constant: -Tokens.Space.s4),
                    ])
                    bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
                    bodyStack.addArrangedSubview(rankCard)
                }
            } else if !MuscleRanks.compute(state.sessions, bodyweightKg: Limits.bodyweightMin, choices: choices).filter({ $0.best != nil }).isEmpty {
                let bwCard = GradientSurfaceView(kind: .float, radius: Tokens.Radius.card)
                let bwStack = UIStackView(arrangedSubviews: [
                    makeLabel("Unlock your ranks", font: Tokens.Font.t16),
                    makeLabel("Add your bodyweight to see where your imported lifts rank.", font: Tokens.Font.t14, color: Tokens.Color.muted),
                    RankViewController.makeBodyweightForm(
                        neutralWhenInvalid: true,
                        onValidChange: { [weak seeHistoryBtn] valid in
                            seeHistoryBtn?.setStyle(valid ? .secondary : .primary)
                        },
                        onDone: { [weak self] in
                            self?.view.endEditing(true)
                            self?.render()
                        }
                    ),
                ])
                bwStack.axis = .vertical; bwStack.spacing = Tokens.Space.s2; bwStack.translatesAutoresizingMaskIntoConstraints = false
                bwCard.addSubview(bwStack)
                NSLayoutConstraint.activate([
                    bwStack.topAnchor.constraint(equalTo: bwCard.topAnchor, constant: Tokens.Space.s4),
                    bwStack.bottomAnchor.constraint(equalTo: bwCard.bottomAnchor, constant: -Tokens.Space.s4),
                    bwStack.leadingAnchor.constraint(equalTo: bwCard.leadingAnchor, constant: Tokens.Space.s4),
                    bwStack.trailingAnchor.constraint(equalTo: bwCard.trailingAnchor, constant: -Tokens.Space.s4),
                ])
                bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
                bodyStack.addArrangedSubview(bwCard)
            }

            bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
            if hasRankReveal {
                let seeRankBtn = PillButton(style: .primary, title: "See your Rank", wide: true)
                seeRankBtn.addAction(UIAction { [weak self] _ in
                    self?.dismiss(animated: true) {
                        SceneDelegate.navController?.popToRootViewController(animated: true)
                        SceneDelegate.rootTabs?.selectTab(3, animated: true)
                    }
                }, for: .touchUpInside)
                bodyStack.addArrangedSubview(seeRankBtn)
                bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
            }
            bodyStack.addArrangedSubview(seeHistoryBtn)
        }
    }

    private func makeNameMatchRow(_ item: CsvImportName, onChanged: (() -> Void)? = nil) -> UIView {
        let mapped = nameMap[item.name] ?? nil
        let row = ListRowButton(
            title: item.name,
            value: mapped.map { "→ \($0)" } ?? "Own",
            valueColor: mapped != nil ? Tokens.Color.green : Tokens.Color.muted,
            trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small)
        )
        row.addAction(UIAction { [weak self] _ in self?.openNameMatcher(item, onChanged: onChanged) }, for: .touchUpInside)
        return row
    }

    private func openMatchedSheet(_ items: [CsvImportName]) {
        let sheet = TrackSheetController(title: "Matched\(Format.dot)\(Format.number(items.count))")
        let card = CardGroupView(inSheet: true)
        func rebuild() {
            card.clearRows()
            for item in items { card.addRow(makeNameMatchRow(item, onChanged: { rebuild() })) }
        }
        rebuild()
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    private func openNameMatcher(_ item: CsvImportName, onChanged: (() -> Void)? = nil) {
        let keepCard = CardGroupView(inSheet: true)
        let isOwn = (nameMap[item.name] ?? nil) == nil
        let notRanked = LiftDetection.shared.rankingFor(item.name, choices: TrackStore.shared.state.settings.lifts ?? [:]) == nil
        let check: UIView? = isOwn ? {
            let iv = UIImageView(image: Tokens.symbol("checkmark", size: Tokens.IconSize.medium, weight: .bold))
            iv.tintColor = Tokens.Color.green; return iv
        }() : nil
        let keepRow = ListRowButton(title: "Keep as its own", subtitle: notRanked ? "Not ranked" : nil, trailingView: check)
        keepCard.addRow(keepRow)

        let picker = PickerSheetController(
            title: item.name,
            subtitle: "\(Format.plural(item.sets, "set"))\(Format.dot)match to Track",
            top: keepCard,
            match: LiftDetection.shared.musclesFor(item.name).first,
            like: item.name
        ) { [weak self] picked in
            self?.nameMap[item.name] = picked
            self?.render()
            onChanged?()
        }
        keepRow.addAction(UIAction { [weak self, weak picker] _ in
            self?.nameMap[item.name] = nil
            picker?.dismiss(animated: true) {
                self?.render()
                onChanged?()
            }
        }, for: .touchUpInside)
        topMostPresenter.present(picker, animated: true)
    }

    private func pickFile() {
        let types: [UTType] = [.commaSeparatedText, .plainText]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types)
        picker.delegate = self
        topMostPresenter.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let fileName = url.lastPathComponent
        let state = TrackStore.shared.state
        let unit = state.settings.unit
        let library = LiftDetection.shared.withOwnNames(state)
        Self.loadCsvOffMain(url: url, existing: state, unit: unit, library: library) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let pair):
                    if pair.found.sessions.isEmpty {
                        ToastManager.shared.error("Everything in this file is already in Track.")
                        return
                    }
                    self.showPreview(fileName: fileName, rawText: pair.text, found: pair.found)
                case .failure(let error):
                    ToastManager.shared.error(error.localizedDescription)
                }
            }
        }
    }

    func showPreview(fileName: String, rawText: String, found: CsvImportResult) {
        self.rawText = rawText
        self.nameMap = Dictionary(uniqueKeysWithValues: found.names.map { ($0.name, $0.to) })
        self.stage = .preview(fileName: fileName, found: found)
        self.render()
    }

    func showDone(fileName: String, found: CsvImportResult, added: Int) {
        self.stage = .done(fileName: fileName, found: found, added: added)
        self.render()
    }

    nonisolated private static func parseCsvOffMain(
        text: String,
        existing: Training,
        unit: WeightUnit,
        library: [String],
        completion: @escaping @Sendable (Result<CsvImportResult, Error>) -> Void
    ) {
        Task.detached(priority: .userInitiated) {
            do {
                completion(.success(try CsvImport.importCsv(text: text, existing: existing, unit: unit, library: library)))
            } catch {
                completion(.failure(error))
            }
        }
    }

    nonisolated private static func loadCsvOffMain(
        url: URL,
        existing: Training,
        unit: WeightUnit,
        library: [String],
        completion: @escaping @Sendable (Result<(text: String, found: CsvImportResult), Error>) -> Void
    ) {
        Task.detached(priority: .userInitiated) {
            let secured = url.startAccessingSecurityScopedResource()
            defer { if secured { url.stopAccessingSecurityScopedResource() } }
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                let found = try CsvImport.importCsv(text: text, existing: existing, unit: unit, library: library)
                completion(.success((text, found)))
            } catch {
                completion(.failure(error))
            }
        }
    }

    private func commitImport(fileName: String, found: CsvImportResult) {
        let before = TrackStore.shared.state.sessions.count
        let renamed = CsvImport.nameImported(found.sessions, to: nameMap)
        TrackStore.shared.commit { s in
            var n = s
            n.sessions = CsvImport.addImported(existing: s.sessions, imported: renamed)
            return n
        }
        let added = TrackStore.shared.state.sessions.count - before
        stage = .done(fileName: fileName, found: found, added: added)
        render()
    }
}
