import UIKit

/// Unified split creation & import sheet: `New | Paste`.
final class AddSplitSheetController: TrackSheetController, UITextViewDelegate {
    enum Tab: Int, CaseIterable {
        case new = 0
        case paste = 1
    }

    private let onCreated: (Split) -> Void
    private let tabSeg: SegControl

    // New tab
    private let newContainer = UIStackView()
    private let nameField = SunkField(placeholder: "Name, like Push A")
    private let templatesSection = UIStackView()
    private let createBtn = PillButton(style: .primary, title: "Create split", wide: true)

    // Paste tab
    private let pasteContainer = UIStackView()
    private let pasteTextView = UITextView()
    private let pastePlaceholder = makeLabel("Track Split: Push A\n- Bench press · 3", font: Tokens.Font.t14, color: Tokens.Color.placeholder)
    private let pasteWell = SunkWellView(radius: Tokens.Radius.inner)
    private let pasteFootRow = UIStackView()
    private let importBtn = PillButton(style: .primary, title: "Import split", wide: true)

    private var activeTab: Tab { Tab(rawValue: tabSeg.selectedIndex) ?? .new }

    init(onCreated: @escaping (Split) -> Void) {
        self.onCreated = onCreated
        self.tabSeg = SegControl(options: ["New", "Paste"], selected: Tab.new.rawValue)
        super.init(title: "Add split")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Room for the line that says what is wrong, so nothing under the title moves when it shows.
        subtitleLabel.superview?.heightAnchor.constraint(
            greaterThanOrEqualToConstant: Tokens.Font.t20.lineHeight + Tokens.Space.tight + Tokens.Font.t14.lineHeight
        ).isActive = true
        pinnedContainer.addArrangedSubview(spacer(0))
        pinnedContainer.addArrangedSubview(tabSeg)
        tabSeg.onChange = { [weak self] _ in
            self?.changeContents {
                self?.view.endEditing(true)
                self?.syncTab()
            }
        }

        buildNewTab()
        buildPasteTab()

        bodyStack.addArrangedSubview(newContainer)
        bodyStack.addArrangedSubview(pasteContainer)

        footContainer.addArrangedSubview(createBtn)
        footContainer.addArrangedSubview(pasteFootRow)

        syncTab()
    }

    private func syncTab() {
        let tab = activeTab
        showProblem(nil)

        newContainer.isHidden = tab != .new
        pasteContainer.isHidden = tab != .paste

        createBtn.isHidden = tab != .new
        pasteFootRow.isHidden = tab != .paste

        switch tab {
        case .new: nameChanged()
        case .paste: syncPasteValidation(showError: true)
        }
    }

    private func showProblem(_ problem: String?) {
        subtitleLabel.showProblem(problem, else: nil)
        subtitleLabel.isHidden = problem == nil
    }

    // MARK: - New Tab

    private func buildNewTab() {
        newContainer.axis = .vertical
        newContainer.spacing = 0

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

        templatesSection.axis = .vertical
        templatesSection.spacing = 0
        templatesSection.addArrangedSubview(spacer(Tokens.Space.s3))
        templatesSection.addArrangedSubview(makeLabel("Ready-made splits", font: Tokens.Font.t14, color: Tokens.Color.muted))
        templatesSection.addArrangedSubview(spacer(Tokens.Space.s2))

        templatesSection.addArrangedSubview(Self.makeTemplatesCard(SplitTemplates.all, inSheet: true) { [weak self] split in
            self?.create(split)
        })
        templatesSection.addArrangedSubview(spacer(Tokens.Space.s2))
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
    @objc private func nameEditingEnded() {
        if activeTab == .new {
            setTemplatesHidden(false)
        } else {
            templatesSection.isHidden = false
            templatesSection.alpha = 1
        }
    }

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
        showProblem(taken)
        nameField.isInvalid = taken != nil
        createBtn.isEnabled = !trimmed.isEmpty && taken == nil
    }

    @objc private func createTapped() {
        let trimmed = (nameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: trimmed) == nil else { return }
        create(Split(name: trimmed))
    }

    private func create(_ split: Split) {
        guard TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: split.name) == nil else {
            showProblem("You already have \(split.name)")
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

        let well = pasteWell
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

        importBtn.isEnabled = false

        let clipBtn = ControlButton(icon: Tokens.symbol("doc.on.clipboard", size: Tokens.IconSize.regular, weight: .semibold), size: Tokens.Size.primary)
        clipBtn.accessibilityLabel = "Paste from clipboard"
        clipBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            guard let clip = UIPasteboard.general.string, !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                self.showPasteProblem("Clipboard is empty")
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
                self.showPasteProblem(error.localizedDescription)
            }
        }, for: .touchUpInside)

        pasteFootRow.axis = .horizontal
        pasteFootRow.alignment = .center
        pasteFootRow.spacing = Tokens.Space.s2
        pasteFootRow.addArrangedSubview(clipBtn)
        pasteFootRow.addArrangedSubview(importBtn)

        pasteContainer.addArrangedSubview(spacer(Tokens.Space.s3))
        pasteContainer.addArrangedSubview(well)
        pasteContainer.addArrangedSubview(spacer(Tokens.Space.s4))
    }

    func textViewDidChange(_ textView: UITextView) {
        syncPasteValidation(showError: false)
    }

    private func showPasteProblem(_ problem: String?) {
        showProblem(problem)
        pasteWell.isInvalid = problem != nil
    }

    private func syncPasteValidation(showError: Bool) {
        let raw = pasteTextView.text ?? ""
        let empty = raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        pastePlaceholder.isHidden = !raw.isEmpty
        if empty {
            importBtn.isEnabled = false
            showPasteProblem(nil)
            return
        }
        do {
            _ = try Backup.parseSharedSplit(raw)
            importBtn.isEnabled = true
            showPasteProblem(nil)
        } catch {
            importBtn.isEnabled = false
            showPasteProblem(showError ? error.localizedDescription : nil)
        }
    }
}
