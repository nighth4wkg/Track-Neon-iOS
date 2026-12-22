import UIKit
import PhotosUI

/// Unified split creation & import sheet: `New | Paste | AI`.
final class AddSplitSheetController: TrackSheetController, UITextViewDelegate, PHPickerViewControllerDelegate {
    enum Tab: Int, CaseIterable {
        case new = 0
        case paste = 1
        case ai = 2
    }

    private let initialTab: Tab
    private let onCreated: (Split) -> Void
    private let tabSeg: SegControl

    // New tab
    private let newContainer = UIStackView()
    private let nameField = SunkField(placeholder: "Name, like Push A")
    private let nameErrorLabel = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
    private let templateErrorLabel = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
    private let templatesSection = UIStackView()
    private let createBtn = PillButton(style: .primary, title: "Create split", wide: true)

    // Paste tab
    private let pasteContainer = UIStackView()
    private let pasteTextView = UITextView()
    private let pastePlaceholder = makeLabel("Track Split: Push A\n- Bench press · 3", font: Tokens.Font.t14, color: Tokens.Color.placeholder)
    private let pasteErrLbl = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
    private let pasteFootRow = UIStackView()
    private let importBtn = PillButton(style: .primary, title: "Import split", wide: true)

    // AI tab
    private let aiContainer = UIStackView()
    private var apiKey = ""
    private var showKey = false
    private var imageData: Data?
    private var mimeType = "image/jpeg"
    private var previewImage: UIImage?
    private var draft: AiWorkout?
    private var aiUnit: WeightUnit = TrackStore.shared.state.settings.unit
    private var aiBusy = false
    private var aiError = ""
    private let aiReadBtn = PillButton(style: .primary, title: "Read image", wide: true)
    private let aiDraftFootRow = UIStackView()
    private let aiSaveBtn = PillButton(style: .primary, title: "Save split", wide: true)

    private var activeTab: Tab { Tab(rawValue: tabSeg.selectedIndex) ?? .new }
    override var hasUnsavedChanges: Bool { draft != nil }

    init(initialTab: Tab = .new, onCreated: @escaping (Split) -> Void) {
        self.initialTab = initialTab
        self.onCreated = onCreated
        self.tabSeg = SegControl(options: ["New", "Paste", "AI"], selected: initialTab.rawValue)
        super.init(title: "Add split", subtitle: Self.subtitle(for: initialTab))
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func subtitle(for tab: Tab) -> String {
        switch tab {
        case .new: return "Start from scratch or a template"
        case .paste: return "Paste a shared Track split"
        case .ai: return "Scan a workout photo or screenshot"
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        pinnedContainer.addArrangedSubview(spacer(0))
        pinnedContainer.addArrangedSubview(tabSeg)
        tabSeg.onChange = { [weak self] _ in
            self?.view.endEditing(true)
            self?.syncTab()
        }

        buildNewTab()
        buildPasteTab()
        buildAiTab()

        bodyStack.addArrangedSubview(newContainer)
        bodyStack.addArrangedSubview(pasteContainer)
        bodyStack.addArrangedSubview(aiContainer)

        footContainer.addArrangedSubview(createBtn)
        footContainer.addArrangedSubview(pasteFootRow)
        footContainer.addArrangedSubview(aiReadBtn)
        footContainer.addArrangedSubview(aiDraftFootRow)

        syncTab()
    }

    private func syncTab() {
        let tab = activeTab
        let reviewingAi = tab == .ai && draft != nil
        titleLabel.text = reviewingAi ? "Review your split" : "Add split"
        subtitleLabel.text = reviewingAi ? nil : Self.subtitle(for: tab)
        subtitleLabel.isHidden = reviewingAi
        tabSeg.isHidden = reviewingAi

        newContainer.isHidden = tab != .new
        pasteContainer.isHidden = tab != .paste
        aiContainer.isHidden = tab != .ai

        createBtn.isHidden = tab != .new
        pasteFootRow.isHidden = tab != .paste
        aiReadBtn.isHidden = !(tab == .ai && draft == nil)
        aiDraftFootRow.isHidden = !(tab == .ai && draft != nil)

        if tab == .ai { renderAiTab() }
    }

    // MARK: - New Tab

    private func buildNewTab() {
        newContainer.axis = .vertical
        newContainer.spacing = 0

        nameErrorLabel.isHidden = true
        templateErrorLabel.isHidden = true
        createBtn.isEnabled = false

        nameField.returnKeyType = .done
        nameField.addTarget(self, action: #selector(nameChanged), for: .editingChanged)
        nameField.addTarget(self, action: #selector(createTapped), for: .editingDidEndOnExit)
        nameField.addTarget(self, action: #selector(nameEditingBegan), for: .editingDidBegin)
        nameField.addTarget(self, action: #selector(nameEditingEnded), for: .editingDidEnd)
        createBtn.addTarget(self, action: #selector(createTapped), for: .touchUpInside)

        newContainer.addArrangedSubview(spacer(Tokens.Space.s3))
        newContainer.addArrangedSubview(nameField)
        newContainer.addArrangedSubview(spacer(Tokens.Space.s2))
        newContainer.addArrangedSubview(nameErrorLabel)

        templatesSection.axis = .vertical
        templatesSection.spacing = 0
        templatesSection.addArrangedSubview(spacer(Tokens.Space.s3))
        templatesSection.addArrangedSubview(makeLabel("Or start from a template", font: Tokens.Font.t14, color: Tokens.Color.muted))
        templatesSection.addArrangedSubview(spacer(Tokens.Space.s2))

        let templates = TrackStore.shared.isDemoMode ? [SplitTemplates.tutorial] : SplitTemplates.all
        templatesSection.addArrangedSubview(Self.makeTemplatesCard(templates, inSheet: true) { [weak self] split in
            self?.create(split, fromTemplate: true)
        })
        templatesSection.addArrangedSubview(spacer(Tokens.Space.s2))
        templatesSection.addArrangedSubview(templateErrorLabel)
        newContainer.addArrangedSubview(templatesSection)
    }

    /// Ready-made splits, one row each; also on a new user's Home.
    static func makeTemplatesCard(_ templates: [SplitTemplates.Template], inSheet: Bool, onPick: @escaping (Split) -> Void) -> CardGroupView {
        let card = CardGroupView(inSheet: inSheet)
        for tmpl in templates {
            let sub = Format.plural(tmpl.exercises.count, "exercise")
            let row = ListRowButton(title: tmpl.name, subtitle: sub, trailingIcon: Tokens.symbol("plus", size: Tokens.IconSize.medium), minHeight: Tokens.Size.row)
            row.addAction(UIAction { _ in onPick(SplitTemplates.makeSplit(tmpl)) }, for: .touchUpInside)
            card.addRow(row)
        }
        return card
    }

    @objc private func nameEditingBegan() { setTemplatesHidden(true) }
    @objc private func nameEditingEnded() { setTemplatesHidden(false) }

    private func setTemplatesHidden(_ hidden: Bool) {
        guard templatesSection.isHidden != hidden else { return }
        if Motion.isReduced {
            templatesSection.isHidden = hidden
            view.layoutIfNeeded()
        } else {
            Motion.animate(Motion.fast) {
                self.templatesSection.isHidden = hidden
                self.templatesSection.alpha = hidden ? 0 : 1
                self.view.layoutIfNeeded()
            }
        }
    }

    @objc private func nameChanged() {
        if nameField.markedTextRange != nil { return }
        let text = String((nameField.text ?? "").prefix(Limits.name))
        if nameField.text != text { nameField.text = text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = trimmed.isEmpty ? nil : TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: trimmed)
        nameErrorLabel.text = taken
        nameErrorLabel.isHidden = taken == nil
        templateErrorLabel.isHidden = true
        createBtn.isEnabled = !trimmed.isEmpty && taken == nil
    }

    @objc private func createTapped() {
        let trimmed = (nameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: trimmed) == nil else { return }
        create(Split(name: trimmed), fromTemplate: false)
    }

    private func create(_ split: Split, fromTemplate: Bool) {
        if let taken = TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: split.name) {
            if fromTemplate {
                templateErrorLabel.text = taken
                templateErrorLabel.isHidden = false
            }
            return
        }
        guard TrackStore.shared.state.splits.count < Limits.splits else {
            ToastManager.shared.error("You’ve reached the \(Limits.splits)-split limit.")
            return
        }
        TrackStore.shared.commit { s in
            var n = s; n.splits.append(split); return n
        }
        dismiss(animated: true) { self.onCreated(split) }
    }

    // MARK: - Paste Tab

    private func buildPasteTab() {
        pasteContainer.axis = .vertical
        pasteContainer.spacing = 0

        let well = SunkWellView(radius: Tokens.Radius.inner)
        pasteTextView.backgroundColor = .clear
        pasteTextView.font = Tokens.Font.t14
        pasteTextView.textColor = Tokens.Color.text
        pasteTextView.tintColor = Tokens.Color.green
        pasteTextView.keyboardAppearance = .dark
        pasteTextView.textContainerInset = UIEdgeInsets(top: Tokens.Space.s3, left: Tokens.Space.s3, bottom: Tokens.Space.s3, right: Tokens.Space.s3)
        pasteTextView.delegate = self
        pasteTextView.translatesAutoresizingMaskIntoConstraints = false

        pastePlaceholder.isUserInteractionEnabled = false
        pastePlaceholder.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(pasteTextView)
        well.addSubview(pastePlaceholder)
        NSLayoutConstraint.activate([
            well.heightAnchor.constraint(equalToConstant: Tokens.Size.pasteBox),
            pasteTextView.topAnchor.constraint(equalTo: well.topAnchor),
            pasteTextView.bottomAnchor.constraint(equalTo: well.bottomAnchor),
            pasteTextView.leadingAnchor.constraint(equalTo: well.leadingAnchor),
            pasteTextView.trailingAnchor.constraint(equalTo: well.trailingAnchor),
            pastePlaceholder.topAnchor.constraint(equalTo: well.topAnchor, constant: Tokens.Space.s3),
            pastePlaceholder.leadingAnchor.constraint(equalTo: well.leadingAnchor, constant: Tokens.Space.s3 + Tokens.Space.s1),
            pastePlaceholder.trailingAnchor.constraint(equalTo: well.trailingAnchor, constant: -Tokens.Space.s3),
        ])

        pasteErrLbl.isHidden = true
        importBtn.isEnabled = false

        let clipBtn = ControlButton(icon: Tokens.symbol("doc.on.clipboard", size: Tokens.IconSize.regular, weight: .semibold), size: Tokens.Size.primary)
        clipBtn.accessibilityLabel = "Paste from clipboard"
        clipBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            guard let clip = UIPasteboard.general.string, !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                self.pasteErrLbl.text = "Clipboard is empty."
                self.pasteErrLbl.isHidden = false
                return
            }
            Haptics.tap()
            self.pasteTextView.text = clip
            self.syncPasteValidation(showError: true)
        }, for: .touchUpInside)

        importBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            do {
                var split = try Backup.parseSharedSplit(self.pasteTextView.text ?? "")
                split.name = Backup.uniqueSplitName(split.name, existing: TrackStore.shared.state.splits)
                guard TrackStore.shared.state.splits.count < Limits.splits else {
                    ToastManager.shared.error("You’ve reached the \(Limits.splits)-split limit.")
                    return
                }
                TrackStore.shared.commit { s in var n = s; n.splits.append(split); return n }
                self.dismiss(animated: true) {
                    self.onCreated(split)
                    ToastManager.shared.toast("Split imported.")
                }
            } catch {
                self.pasteErrLbl.text = error.localizedDescription
                self.pasteErrLbl.isHidden = false
            }
        }, for: .touchUpInside)

        pasteFootRow.axis = .horizontal
        pasteFootRow.alignment = .center
        pasteFootRow.spacing = Tokens.Space.s2
        pasteFootRow.addArrangedSubview(clipBtn)
        pasteFootRow.addArrangedSubview(importBtn)

        pasteContainer.addArrangedSubview(spacer(Tokens.Space.s3))
        pasteContainer.addArrangedSubview(well)
        pasteContainer.addArrangedSubview(spacer(Tokens.Space.s2))
        pasteContainer.addArrangedSubview(pasteErrLbl)
        pasteContainer.addArrangedSubview(spacer(Tokens.Space.s2))
    }

    func textViewDidChange(_ textView: UITextView) {
        syncPasteValidation(showError: false)
    }

    private func syncPasteValidation(showError: Bool) {
        let raw = pasteTextView.text ?? ""
        let empty = raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        pastePlaceholder.isHidden = !raw.isEmpty
        if empty {
            importBtn.isEnabled = false
            pasteErrLbl.isHidden = true
            return
        }
        do {
            _ = try Backup.parseSharedSplit(raw)
            importBtn.isEnabled = true
            pasteErrLbl.isHidden = true
        } catch {
            importBtn.isEnabled = false
            if showError {
                pasteErrLbl.text = error.localizedDescription
                pasteErrLbl.isHidden = false
            } else {
                pasteErrLbl.isHidden = true
            }
        }
    }

    // MARK: - AI Tab

    private func buildAiTab() {
        aiContainer.axis = .vertical
        aiContainer.spacing = 0

        aiReadBtn.isEnabled = false
        aiReadBtn.addAction(UIAction { [weak self] _ in self?.runAiExtract() }, for: .touchUpInside)

        let againBtn = ControlButton(icon: Tokens.symbol("arrow.counterclockwise", size: Tokens.IconSize.regular, weight: .semibold), size: Tokens.Size.primary)
        againBtn.accessibilityLabel = "Another picture"
        againBtn.addAction(UIAction { [weak self] _ in
            self?.draft = nil
            self?.aiError = ""
            self?.syncTab()
        }, for: .touchUpInside)
        aiSaveBtn.addAction(UIAction { [weak self] _ in self?.saveAiDraft() }, for: .touchUpInside)

        aiDraftFootRow.axis = .horizontal
        aiDraftFootRow.alignment = .center
        aiDraftFootRow.spacing = Tokens.Space.s2
        aiDraftFootRow.addArrangedSubview(againBtn)
        aiDraftFootRow.addArrangedSubview(aiSaveBtn)
    }

    private func renderAiTab() {
        aiContainer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        aiContainer.addArrangedSubview(spacer(Tokens.Space.s3))

        if let current = draft {
            renderAiDraft(current)
        } else {
            renderAiPickerStage()
        }

        if !aiError.isEmpty {
            aiContainer.addArrangedSubview(spacer(Tokens.Space.s3))
            aiContainer.addArrangedSubview(makeLabel(aiError, font: Tokens.Font.t14, color: Tokens.Color.red))
        }
        aiContainer.addArrangedSubview(spacer(Tokens.Space.s2))
    }

    private func renderAiPickerStage() {
        let getKey = UIButton(type: .system)
        getKey.setTitle("Get key", for: .normal)
        getKey.setTitleColor(Tokens.Color.green, for: .normal)
        getKey.titleLabel?.font = Tokens.Font.t14Strong
        getKey.addAction(UIAction { _ in
            if let url = URL(string: "https://aistudio.google.com/apikey") { UIApplication.shared.open(url) }
        }, for: .touchUpInside)
        let keyHead = UIStackView(arrangedSubviews: [makeLabel("Gemini API key", font: Tokens.Font.t14, color: Tokens.Color.muted), UIView(), getKey])
        keyHead.axis = .horizontal; keyHead.alignment = .center
        aiContainer.addArrangedSubview(keyHead)
        aiContainer.addArrangedSubview(spacer(Tokens.Space.s2))

        aiReadBtn.title = aiBusy ? "Reading…" : "Read image"
        aiReadBtn.isEnabled = !aiBusy && imageData != nil && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let keyField = SunkField(placeholder: "Paste your Gemini key")
        keyField.isSecureTextEntry = !showKey
        keyField.text = apiKey
        keyField.isEnabled = !aiBusy
        keyField.addAction(UIAction { [weak self, weak keyField] _ in
            guard let self else { return }
            self.apiKey = keyField?.text ?? ""
            self.aiReadBtn.isEnabled = !self.aiBusy && self.imageData != nil && !self.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }, for: .editingChanged)
        let eye = ControlButton(icon: Tokens.symbol(showKey ? "eye.slash" : "eye", size: Tokens.IconSize.medium), flat: true)
        eye.accessibilityLabel = showKey ? "Hide key" : "Show key"
        eye.addAction(UIAction { [weak self] _ in
            self?.showKey.toggle()
            self?.renderAiTab()
        }, for: .touchUpInside)
        keyField.rightView = eye
        keyField.rightViewMode = .always
        aiContainer.addArrangedSubview(keyField)

        aiContainer.addArrangedSubview(spacer(Tokens.Space.s4 + Tokens.Space.s1))
        if let img = previewImage {
            let drop = UIControl()
            drop.backgroundColor = Tokens.Color.well
            drop.layer.cornerRadius = Tokens.Radius.inner
            drop.layer.cornerCurve = .continuous
            drop.layer.borderWidth = Tokens.Size.hairline
            drop.layer.borderColor = Tokens.Color.line.cgColor
            drop.heightAnchor.constraint(equalToConstant: Tokens.Size.dropPhoto).isActive = true
            drop.addAction(UIAction { [weak self] _ in self?.pickAiPhoto() }, for: .touchUpInside)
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
            aiContainer.addArrangedSubview(drop)
        } else {
            let pickBtn = PillButton(style: .secondary, title: "Choose workout photo", icon: Tokens.symbol("photo", size: Tokens.IconSize.small, weight: .semibold), wide: true)
            pickBtn.addAction(UIAction { [weak self] _ in self?.pickAiPhoto() }, for: .touchUpInside)
            aiContainer.addArrangedSubview(pickBtn)
        }
    }

    private func renderAiDraft(_ current: AiWorkout) {
        aiContainer.addArrangedSubview(makeLabel("Split name", font: Tokens.Font.t14, color: Tokens.Color.muted))
        aiContainer.addArrangedSubview(spacer(Tokens.Space.s2))
        let draftNameField = SunkField(placeholder: "Split name")
        draftNameField.text = current.name
        draftNameField.addAction(UIAction { [weak self, weak draftNameField] _ in
            self?.draft?.name = draftNameField?.text ?? ""
            self?.aiError = ""
        }, for: .editingChanged)
        aiContainer.addArrangedSubview(draftNameField)

        aiContainer.addArrangedSubview(spacer(Tokens.Space.s3))
        let unitCard = CardGroupView(inSheet: true)
        let uSeg = SegControl(options: ["kg", "lb"], selected: aiUnit == .kg ? 0 : 1, compact: true)
        uSeg.onChange = { [weak self] idx in
            guard let self else { return }
            let nextUnit: WeightUnit = idx == 0 ? .kg : .lb
            self.aiUnit = nextUnit
            if var d = self.draft {
                for ei in d.exercises.indices {
                    for si in d.exercises[ei].sets.indices {
                        d.exercises[ei].sets[si].unit = nextUnit
                    }
                }
                self.draft = d
            }
            self.renderAiTab()
        }
        unitCard.addRow(ListRowButton(title: "Weight unit", trailingView: uSeg, minHeight: Tokens.Size.row))
        aiContainer.addArrangedSubview(unitCard)

        aiContainer.addArrangedSubview(spacer(Tokens.Space.s3))
        for (ei, ex) in current.exercises.enumerated() {
            let card = GradientSurfaceView(kind: .float, radius: Tokens.Radius.card)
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
                self?.renderAiTab()
            }, for: .touchUpInside)
            let h = UIStackView(arrangedSubviews: [exField, remEx])
            h.axis = .horizontal; h.spacing = Tokens.Space.s2
            cs.addArrangedSubview(h)

            for (si, s) in ex.sets.enumerated() {
                let kgVal = s.weight.map { s.unit == .lb ? $0 / Limits.lbPerKg : $0 }
                let wField = SunkField(placeholder: aiUnit.rawValue, keyboard: .decimalPad)
                wField.text = Format.displayWeight(kgVal, unit: aiUnit)
                wField.textAlignment = .center
                wField.addAction(UIAction { [weak self, weak wField] _ in
                    guard let self, ei < (self.draft?.exercises.count ?? 0), si < (self.draft?.exercises[ei].sets.count ?? 0) else { return }
                    let val = Double((wField?.text ?? "").replacingOccurrences(of: ",", with: "."))
                    self.draft?.exercises[ei].sets[si].weight = val
                    self.draft?.exercises[ei].sets[si].unit = self.aiUnit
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
                    self.renderAiTab()
                }, for: .touchUpInside)

                let idxLbl = makeLabel("\(si + 1)", font: Tokens.Font.t14Num, color: Tokens.Color.muted)
                idxLbl.widthAnchor.constraint(equalToConstant: Tokens.Size.colIndex).isActive = true
                let row = UIStackView(arrangedSubviews: [idxLbl, wField, rField, rirField, remSet])
                row.axis = .horizontal; row.alignment = .center; row.spacing = Tokens.Space.s2
                wField.widthAnchor.constraint(equalTo: rField.widthAnchor).isActive = true
                rField.widthAnchor.constraint(equalTo: rirField.widthAnchor).isActive = true
                cs.addArrangedSubview(row)
            }
            aiContainer.addArrangedSubview(card)
            aiContainer.addArrangedSubview(spacer(Tokens.Space.s3))
        }
        aiSaveBtn.isEnabled = !current.exercises.isEmpty
    }

    private func pickAiPhoto() {
        var cfg = PHPickerConfiguration()
        cfg.filter = .images
        cfg.selectionLimit = 1
        let picker = PHPickerViewController(configuration: cfg)
        picker.delegate = self
        topMostPresenter.present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let item = results.first?.itemProvider else { return }
        guard item.canLoadObject(ofClass: UIImage.self) else {
            aiError = "That photo format isn\u{2019}t supported. Try another picture."
            renderAiTab()
            return
        }
        Self.loadPickedImage(from: item) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let pair):
                    self.previewImage = pair.image
                    self.imageData = pair.data
                    self.mimeType = "image/jpeg"
                    self.aiError = ""
                case .failure(let err):
                    self.aiError = err.localizedDescription
                }
                self.renderAiTab()
            }
        }
    }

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

    private func runAiExtract() {
        guard let data = imageData, !aiBusy else { return }
        aiBusy = true; aiError = ""; renderAiTab()
        let key = apiKey, u = aiUnit, mt = mimeType
        Task {
            do {
                let result = try await AiImport.extractWorkout(imageData: data, mimeType: mt, apiKey: key, unit: u)
                await MainActor.run {
                    self.aiBusy = false
                    self.imageData = nil
                    self.previewImage = nil
                    self.draft = result
                    self.syncTab()
                }
            } catch {
                await MainActor.run {
                    self.aiBusy = false
                    self.aiError = error.localizedDescription
                    self.renderAiTab()
                }
            }
        }
    }

    private func saveAiDraft() {
        guard let draft else { return }
        do {
            var split = try AiImport.toImportedSplit(draft)
            split.name = Backup.uniqueSplitName(split.name, existing: TrackStore.shared.state.splits)
            guard TrackStore.shared.state.splits.count < Limits.splits else {
                aiError = "You’ve reached the \(Limits.splits)-split limit."; renderAiTab(); return
            }
            TrackStore.shared.commit { s in var n = s; n.splits.append(split); return n }
            dismiss(animated: true) {
                self.onCreated(split)
                ToastManager.shared.toast("Split imported.")
            }
        } catch {
            aiError = error.localizedDescription
            renderAiTab()
        }
    }
}
