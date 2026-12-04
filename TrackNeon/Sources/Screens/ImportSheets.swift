import UIKit
import PhotosUI
import UniformTypeIdentifiers

// MARK: - AI Picture Import Sheet
final class AiImportSheetController: TrackSheetController, PHPickerViewControllerDelegate {
    private var apiKey = ""
    private var showKey = false
    private var imageData: Data?
    private var mimeType = "image/jpeg"
    private var previewImage: UIImage?
    private var draft: AiWorkout?
    private var unit: WeightUnit = TrackStore.shared.state.settings.unit
    private var busy = false
    private var errorText = ""

    init() { super.init(title: "AI import") }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        render()
    }

    private func render() {
        bodyStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        titleLabel.text = draft == nil ? "AI import" : "Review your split"
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))

        if let current = draft {
            renderDraft(current)
        } else {
            renderPickerStage()
        }

        if !errorText.isEmpty {
            bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
            bodyStack.addArrangedSubview(makeLabel(errorText, font: Tokens.Font.t14, color: Tokens.Color.red))
        }
    }

    private func renderPickerStage() {
        // Key header + Get key link
        let getKey = UIButton(type: .system)
        getKey.setTitle("Get key", for: .normal)
        getKey.setTitleColor(Tokens.Color.green, for: .normal)
        getKey.titleLabel?.font = Tokens.Font.t14Strong
        getKey.addAction(UIAction { _ in
            if let url = URL(string: "https://aistudio.google.com/apikey") { UIApplication.shared.open(url) }
        }, for: .touchUpInside)
        let keyHead = UIStackView(arrangedSubviews: [makeLabel("Gemini API key", font: Tokens.Font.t14, color: Tokens.Color.muted), UIView(), getKey])
        keyHead.axis = .horizontal; keyHead.alignment = .center
        bodyStack.addArrangedSubview(keyHead)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))

        let readBtn = PillButton(style: .primary, title: busy ? "Reading…" : "Read image")
        readBtn.isEnabled = !busy && imageData != nil && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        readBtn.addAction(UIAction { [weak self] _ in self?.runExtract() }, for: .touchUpInside)

        let keyField = SunkField(placeholder: "Paste your Gemini key")
        keyField.isSecureTextEntry = !showKey
        keyField.text = apiKey
        keyField.isEnabled = !busy
        keyField.addAction(UIAction { [weak self, weak keyField, weak readBtn] _ in
            guard let self else { return }
            self.apiKey = keyField?.text ?? ""
            readBtn?.isEnabled = !self.busy && self.imageData != nil && !self.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }, for: .editingChanged)
        let eye = ControlButton(icon: Tokens.symbol(showKey ? "eye.slash" : "eye", size: Tokens.IconSize.medium), flat: true)
        eye.addAction(UIAction { [weak self] _ in
            self?.showKey.toggle()
            self?.render()
        }, for: .touchUpInside)
        let keyRow = UIStackView(arrangedSubviews: [keyField, eye])
        keyRow.axis = .horizontal; keyRow.alignment = .center; keyRow.spacing = Tokens.Space.s1
        bodyStack.addArrangedSubview(keyRow)

        bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
        bodyStack.addArrangedSubview(makeLabel("Workout picture", font: Tokens.Font.t14, color: Tokens.Color.muted))
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))

        // Dashed drop box
        let drop = UIControl()
        drop.layer.cornerRadius = Tokens.Radius.inner
        drop.layer.cornerCurve = .continuous
        drop.layer.borderWidth = Tokens.Size.border
        drop.layer.borderColor = Tokens.Color.faint.cgColor
        drop.heightAnchor.constraint(equalToConstant: Tokens.Size.dropPhoto).isActive = true
        drop.addAction(UIAction { [weak self] _ in self?.pickPhoto() }, for: .touchUpInside)
        if let img = previewImage {
            let iv = UIImageView(image: img)
            iv.contentMode = .scaleAspectFit
            iv.isUserInteractionEnabled = false
            iv.translatesAutoresizingMaskIntoConstraints = false
            drop.addSubview(iv)
            NSLayoutConstraint.activate([
                iv.topAnchor.constraint(equalTo: drop.topAnchor, constant: Tokens.Space.s1),
                iv.bottomAnchor.constraint(equalTo: drop.bottomAnchor, constant: -Tokens.Space.s1),
                iv.leadingAnchor.constraint(equalTo: drop.leadingAnchor, constant: Tokens.Space.s1),
                iv.trailingAnchor.constraint(equalTo: drop.trailingAnchor, constant: -Tokens.Space.s1),
            ])
        } else {
            let lbl = makeLabel("Choose picture", font: Tokens.Font.t16, color: Tokens.Color.green)
            lbl.isUserInteractionEnabled = false
            lbl.translatesAutoresizingMaskIntoConstraints = false
            drop.addSubview(lbl)
            NSLayoutConstraint.activate([lbl.centerXAnchor.constraint(equalTo: drop.centerXAnchor), lbl.centerYAnchor.constraint(equalTo: drop.centerYAnchor)])
        }
        bodyStack.addArrangedSubview(drop)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
        bodyStack.addArrangedSubview(makeLabel("JPG, PNG, WebP or HEIC\(Format.dot)up to \(AiImport.maxPictureMB) MB", font: Tokens.Font.t14, color: Tokens.Color.muted))

        bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
        bodyStack.addArrangedSubview(readBtn)
    }

    private func renderDraft(_ current: AiWorkout) {
        bodyStack.addArrangedSubview(makeLabel("Split name", font: Tokens.Font.t14, color: Tokens.Color.muted))
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
        let nameField = SunkField(placeholder: "Split name")
        nameField.text = current.name
        nameField.addAction(UIAction { [weak self, weak nameField] _ in
            self?.draft?.name = nameField?.text ?? ""
            self?.errorText = ""
        }, for: .editingChanged)
        bodyStack.addArrangedSubview(nameField)

        bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
        let uSeg = SegControl(options: ["kg", "lb"], selected: unit == .kg ? 0 : 1, compact: true)
        uSeg.onChange = { [weak self] idx in
            guard let self else { return }
            let nextUnit: WeightUnit = idx == 0 ? .kg : .lb
            self.unit = nextUnit
            if var d = self.draft {
                for ei in d.exercises.indices {
                    for si in d.exercises[ei].sets.indices {
                        d.exercises[ei].sets[si].unit = nextUnit
                    }
                }
                self.draft = d
            }
            self.render()
        }
        let unitRow = UIStackView(arrangedSubviews: [makeLabel("Weight unit", font: Tokens.Font.t14, color: Tokens.Color.muted), UIView(), uSeg])
        unitRow.axis = .horizontal; unitRow.alignment = .center
        bodyStack.addArrangedSubview(unitRow)

        bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
        for (ei, ex) in current.exercises.enumerated() {
            let card = GradientSurfaceView(kind: .control, radius: Tokens.Radius.card)
            let cs = UIStackView(); cs.axis = .vertical; cs.spacing = Tokens.Space.s2; cs.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(cs)
            NSLayoutConstraint.activate([
                cs.topAnchor.constraint(equalTo: card.topAnchor, constant: Tokens.Space.s4),
                cs.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Tokens.Space.s4),
                cs.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Tokens.Space.s4),
                cs.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Tokens.Space.s4),
            ])
            let exField = SunkField(placeholder: "Exercise name")
            exField.text = ex.name
            exField.addAction(UIAction { [weak self, weak exField] _ in self?.draft?.exercises[ei].name = exField?.text ?? "" }, for: .editingChanged)
            let remEx = ControlButton(icon: Tokens.symbol("trash", size: Tokens.IconSize.medium), flat: true)
            remEx.addAction(UIAction { [weak self] _ in
                self?.draft?.exercises.remove(at: ei)
                self?.render()
            }, for: .touchUpInside)
            let h = UIStackView(arrangedSubviews: [exField, remEx])
            h.axis = .horizontal; h.spacing = Tokens.Space.s2
            cs.addArrangedSubview(h)

            for (si, s) in ex.sets.enumerated() {
                let kgVal = s.weight.map { s.unit == .lb ? $0 / Limits.lbPerKg : $0 }
                let wField = SunkField(placeholder: unit.rawValue, keyboard: .decimalPad)
                wField.text = Format.displayWeight(kgVal, unit: unit)
                wField.textAlignment = .center
                wField.addAction(UIAction { [weak self, weak wField] _ in
                    guard let self, ei < (self.draft?.exercises.count ?? 0), si < (self.draft?.exercises[ei].sets.count ?? 0) else { return }
                    let val = Double((wField?.text ?? "").replacingOccurrences(of: ",", with: "."))
                    self.draft?.exercises[ei].sets[si].weight = val
                    self.draft?.exercises[ei].sets[si].unit = self.unit
                }, for: .editingChanged)

                let rField = SunkField(placeholder: "Reps", keyboard: .numberPad)
                rField.text = s.reps.map(String.init) ?? ""
                rField.textAlignment = .center
                rField.addAction(UIAction { [weak self, weak rField] _ in
                    guard let self, ei < (self.draft?.exercises.count ?? 0), si < (self.draft?.exercises[ei].sets.count ?? 0) else { return }
                    self.draft?.exercises[ei].sets[si].reps = Int(rField?.text ?? "")
                }, for: .editingChanged)

                let rirField = SunkField(placeholder: "RIR", keyboard: .numberPad)
                rirField.text = s.rir.map(String.init) ?? ""
                rirField.textAlignment = .center
                rirField.addAction(UIAction { [weak self, weak rirField] _ in
                    guard let self, ei < (self.draft?.exercises.count ?? 0), si < (self.draft?.exercises[ei].sets.count ?? 0) else { return }
                    self.draft?.exercises[ei].sets[si].rir = Int(rirField?.text ?? "")
                }, for: .editingChanged)

                let remSet = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.small), flat: true)
                remSet.accessibilityLabel = "Remove set \(si + 1)"
                remSet.addAction(UIAction { [weak self] _ in
                    guard let self, ei < (self.draft?.exercises.count ?? 0), si < (self.draft?.exercises[ei].sets.count ?? 0) else { return }
                    self.draft?.exercises[ei].sets.remove(at: si)
                    if self.draft?.exercises[ei].sets.isEmpty == true {
                        self.draft?.exercises.remove(at: ei)
                    }
                    self.render()
                }, for: .touchUpInside)

                let idxLbl = makeLabel("\(si + 1)", font: Tokens.Font.t14Num, color: Tokens.Color.muted)
                idxLbl.widthAnchor.constraint(equalToConstant: Tokens.Size.colIndex).isActive = true
                let row = UIStackView(arrangedSubviews: [idxLbl, wField, rField, rirField, remSet])
                row.axis = .horizontal; row.alignment = .center; row.spacing = Tokens.Space.s2
                wField.widthAnchor.constraint(equalTo: rField.widthAnchor).isActive = true
                rField.widthAnchor.constraint(equalTo: rirField.widthAnchor).isActive = true
                cs.addArrangedSubview(row)
            }
            bodyStack.addArrangedSubview(card)
            bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        }

        let saveBtn = PillButton(style: .primary, title: "Save split")
        saveBtn.isEnabled = !current.exercises.isEmpty
        saveBtn.addAction(UIAction { [weak self] _ in self?.saveDraft() }, for: .touchUpInside)
        let againBtn = PillButton(style: .secondary, title: "Another picture", wide: true)
        againBtn.addAction(UIAction { [weak self] _ in
            self?.draft = nil; self?.errorText = ""; self?.render()
        }, for: .touchUpInside)
        bodyStack.addArrangedSubview(saveBtn)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(againBtn)
    }

    private func pickPhoto() {
        var cfg = PHPickerConfiguration()
        cfg.filter = .images
        cfg.selectionLimit = 1
        let picker = PHPickerViewController(configuration: cfg)
        picker.delegate = self
        var top: UIViewController = self
        while let next = top.presentedViewController { top = next }
        top.present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let item = results.first?.itemProvider, item.canLoadObject(ofClass: UIImage.self) else { return }
        Self.loadPickedImage(from: item) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let pair):
                    self.previewImage = pair.image
                    self.imageData = pair.data
                    self.mimeType = "image/jpeg"
                    self.errorText = ""
                case .failure(let err):
                    self.errorText = err.localizedDescription
                }
                self.render()
            }
        }
    }

    /// Runs `NSItemProvider.loadObject` outside `@MainActor` so Swift 6 never traps on its background callback queue.
    nonisolated private static func loadPickedImage(
        from item: NSItemProvider,
        completion: @escaping @Sendable (Result<(image: UIImage, data: Data), Error>) -> Void
    ) {
        item.loadObject(ofClass: UIImage.self) { obj, err in
            guard let rawImg = obj as? UIImage else {
                completion(.failure(err ?? TrackError.message("Couldn’t load that photo. Try another picture.")))
                return
            }
            let img = downscale(rawImg, maxEdge: 2048)
            guard let data = img.jpegData(compressionQuality: 0.85) else {
                completion(.failure(TrackError.message("Couldn’t prepare that photo. Try another picture.")))
                return
            }
            completion(.success((img, data)))
        }
    }

    nonisolated private static func downscale(_ image: UIImage, maxEdge: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxEdge, longest > 0 else { return image }
        let ratio = maxEdge / longest
        let target = CGSize(width: floor(size.width * ratio), height: floor(size.height * ratio))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: target, format: fmt).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private func runExtract() {
        guard let data = imageData, !busy else { return }
        busy = true; errorText = ""; render()
        let key = apiKey, u = unit, mt = mimeType
        Task {
            do {
                let result = try await AiImport.extractWorkout(imageData: data, mimeType: mt, apiKey: key, unit: u)
                await MainActor.run {
                    self.busy = false
                    self.imageData = nil
                    self.previewImage = nil
                    self.draft = result
                    self.render()
                }
            } catch {
                await MainActor.run {
                    self.busy = false
                    self.errorText = error.localizedDescription
                    self.render()
                }
            }
        }
    }

    private func saveDraft() {
        guard let draft else { return }
        do {
            let split = try AiImport.toImportedSplit(draft)
            if let taken = TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: split.name) {
                errorText = taken; render(); return
            }
            TrackStore.shared.commit { s in var n = s; n.splits.append(split); return n }
            dismiss(animated: true) {
                SceneDelegate.navController?.pushViewController(SplitViewController(splitId: split.id), animated: true)
                ToastManager.shared.toast("Split imported")
            }
        } catch {
            errorText = error.localizedDescription
            render()
        }
    }
}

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
        bodyStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        footContainer.arrangedSubviews.forEach { $0.removeFromSuperview() }

        switch stage {
        case .file:
            titleLabel.text = "Import history"
            subtitleLabel.isHidden = true
            let drop = UIControl()
            drop.layer.cornerRadius = Tokens.Radius.inner
            drop.layer.cornerCurve = .continuous
            drop.layer.borderWidth = Tokens.Size.border
            drop.layer.borderColor = Tokens.Color.faint.cgColor
            drop.heightAnchor.constraint(equalToConstant: Tokens.Size.dropFile).isActive = true
            drop.addAction(UIAction { [weak self] _ in self?.pickFile() }, for: .touchUpInside)
            let lbl = makeLabel("Choose CSV file", font: Tokens.Font.t16, color: Tokens.Color.green)
            lbl.isUserInteractionEnabled = false; lbl.translatesAutoresizingMaskIntoConstraints = false
            drop.addSubview(lbl)
            NSLayoutConstraint.activate([lbl.centerXAnchor.constraint(equalTo: drop.centerXAnchor), lbl.centerYAnchor.constraint(equalTo: drop.centerYAnchor)])
            bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
            bodyStack.addArrangedSubview(drop)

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
                seg.onChange = { [weak self] idx in
                    guard let self else { return }
                    let nextUnit: WeightUnit = idx == 0 ? .kg : .lb
                    let lib = LiftDetection.shared.withOwnNames(TrackStore.shared.state)
                    if let reread = try? CsvImport.importCsv(text: self.rawText, existing: TrackStore.shared.state, unit: nextUnit, library: lib) {
                        self.stage = .preview(fileName: fileName, found: reread)
                        self.render()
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
            footContainer.addArrangedSubview(importBtn)

        case .done(let fileName, let found, let added):
            titleLabel.text = "Imported"
            subtitleLabel.text = fileName
            subtitleLabel.isHidden = false

            let sumCard = GradientSurfaceView(kind: .control, radius: Tokens.Radius.card)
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

            let seeBtn = PillButton(style: .primary, title: "See History")
            seeBtn.addAction(UIAction { [weak self] _ in
                self?.dismiss(animated: true) {
                    SceneDelegate.navController?.popToRootViewController(animated: true)
                    SceneDelegate.rootTabs?.selectTab(1, animated: true)
                    ToastManager.shared.toast("\(Format.plural(added, "workout")) added to History.")
                }
            }, for: .touchUpInside)

            bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
            bodyStack.addArrangedSubview(sumCard)
            bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
            bodyStack.addArrangedSubview(facts)
            bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
            bodyStack.addArrangedSubview(seeBtn)
        }
    }

    private func makeNameMatchRow(_ item: CsvImportName) -> UIView {
        let mapped = nameMap[item.name] ?? nil
        let row = ListRowButton(
            title: item.name,
            value: mapped.map { "→ \($0)" } ?? "Own",
            valueColor: mapped != nil ? Tokens.Color.green : Tokens.Color.muted,
            trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small)
        )
        row.addAction(UIAction { [weak self] _ in self?.openNameMatcher(item) }, for: .touchUpInside)
        return row
    }

    private func openMatchedSheet(_ items: [CsvImportName]) {
        let sheet = TrackSheetController(title: "Matched\(Format.dot)\(Format.number(items.count))")
        let card = CardGroupView(inSheet: true)
        for item in items { card.addRow(makeNameMatchRow(item)) }
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    private func openNameMatcher(_ item: CsvImportName) {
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
        }
        keepRow.addAction(UIAction { [weak self, weak picker] _ in
            self?.nameMap[item.name] = nil
            picker?.dismiss(animated: true) { self?.render() }
        }, for: .touchUpInside)
        var top: UIViewController = self
        while let next = top.presentedViewController { top = next }
        top.present(picker, animated: true)
    }

    private func pickFile() {
        let types: [UTType] = [.commaSeparatedText, .plainText]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types)
        picker.delegate = self
        var top: UIViewController = self
        while let next = top.presentedViewController { top = next }
        top.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            rawText = text
            let state = TrackStore.shared.state
            let found = try CsvImport.importCsv(text: text, existing: state, unit: state.settings.unit, library: LiftDetection.shared.withOwnNames(state))
            if found.sessions.isEmpty {
                ToastManager.shared.error("Everything in this file is already in Track.")
                return
            }
            nameMap = Dictionary(uniqueKeysWithValues: found.names.map { ($0.name, $0.to) })
            stage = .preview(fileName: url.lastPathComponent, found: found)
            render()
        } catch {
            ToastManager.shared.error(error.localizedDescription)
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
