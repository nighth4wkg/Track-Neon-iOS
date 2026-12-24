import UIKit

extension WorkoutViewController {
    // MARK: - Sheets
    func openWorkoutOptions() {
        guard let workout = TrackStore.shared.state.active else { return }
        let sheet = TrackSheetController(title: workout.name)
        let card1 = CardGroupView(inSheet: true)

        let arrRow = ListRowButton(title: "Arrange exercises", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
        arrRow.isEnabled = workout.exercises.count >= 2
        arrRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismiss(animated: true)
            self?.openedId = nil
            self?.arranging = true
            self?.render(animated: false)
        }, for: .touchUpInside)
        card1.addRow(arrRow)

        let renRow = ListRowButton(title: "Rename workout", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
        renRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.turnInto { self?.openRenameSheet() }
        }, for: .touchUpInside)
        card1.addRow(renRow)

        let unitSeg = SegControl(options: ["kg", "lb"], selected: TrackStore.shared.state.settings.unit == .kg ? 0 : 1, compact: true)
        unitSeg.onChange = { idx in
            TrackStore.shared.commit { s in var n = s; n.settings.unit = idx == 0 ? .kg : .lb; return n }
        }
        card1.addRow(ListRowButton(title: "Weight unit", trailingView: unitSeg, minHeight: Tokens.Size.rowControl))

        let card2 = CardGroupView(inSheet: true)
        let discRow = ListRowButton(title: "Discard workout", danger: true, trailingIcon: Tokens.symbol("trash", size: Tokens.IconSize.small))
        discRow.addAction(UIAction { [weak self, weak sheet] _ in
            guard let self, let sheet else { return }
            presentAsk(from: sheet, title: "Discard this workout?", message: "Logged sets won’t be saved.", action: "Discard workout", danger: true, immediateConfirm: true) { yes in
                guard yes, let kept = TrackStore.shared.state.active else { return }
                let keptRest = TrackStore.shared.state.restUntil
                self.isExiting = true
                RestAlert.cancel()
                RestLive.end()
                TrackStore.shared.commit { s in var n = s; n.active = nil; n.restUntil = nil; return n }
                // Position toast cleanly above Home's nav pill from frame 0
                ToastManager.shared.updateSheetTop(nil)
                ToastManager.shared.setBottomBarHeight(Tokens.Size.nav)
                self.dismiss(animated: true)
                self.navigationController?.popToRootViewController(animated: true)
                ToastManager.shared.offerUndo("Workout discarded.") {
                    guard TrackStore.shared.state.active == nil else { return false }
                    let now = nowMs()
                    let validRest: Int64? = (keptRest ?? 0) > now ? keptRest : nil
                    TrackStore.shared.commit { s in var n = s; n.active = kept; n.restUntil = validRest; return n }
                    if let until = validRest {
                        let from = RestTimer.fromMs(untilMs: until, restSeconds: TrackStore.shared.state.settings.restSeconds, now: now)
                        let sets = (done: Sets.loggedCount(kept.exercises), planned: Sets.plannedCount(kept.exercises))
                        RestAlert.schedule(untilMs: until)
                        RestLive.show(fromMs: from, untilMs: until, workout: kept.name, sets: sets)
                    }
                    return true
                }
            }
        }, for: .touchUpInside)
        card2.addRow(discRow)

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card1)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card2)
        present(sheet, animated: true)
    }

    private func openRenameSheet() {
        guard let workout = TrackStore.shared.state.active else { return }
        let sheet = TrackSheetController(title: "Rename workout")
        let field = SunkField(placeholder: "Workout name")
        field.text = workout.name
        let errLbl = makeLabel("", font: Tokens.Font.t14, color: Tokens.Color.red)
        errLbl.isHidden = true
        let saveBtn = PillButton(style: .primary, title: "Save")

        field.addAction(UIAction { [weak field, weak errLbl, weak saveBtn] _ in
            if field?.markedTextRange != nil { return }
            let text = String((field?.text ?? "").prefix(Limits.name))
            if field?.text != text { field?.text = text }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let prob = trimmed.isEmpty ? nil : TrainingEngine.splitNameTaken(TrackStore.shared.state.splits, name: trimmed, except: workout.splitId)
            errLbl?.text = prob
            errLbl?.isHidden = prob == nil
            saveBtn?.isEnabled = !trimmed.isEmpty && prob == nil
        }, for: .editingChanged)

        saveBtn.addAction(UIAction { [weak field, weak sheet] _ in
            let name = (field?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            TrackStore.shared.commit { s in
                guard var a = s.active else { return s }
                a.name = name
                var n = s; n.active = a
                n.splits = s.splits.map { sp in
                    guard sp.id == a.splitId else { return sp }
                    var c = sp; c.name = name; return c
                }
                return n
            }
            sheet?.dismiss(animated: true)
        }, for: .touchUpInside)

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(field)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
        sheet.bodyStack.addArrangedSubview(errLbl)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s4))
        sheet.bodyStack.addArrangedSubview(saveBtn)
        topMostPresenter.present(sheet, animated: true)
    }

    func openWhySheet(ex: Exercise, label: String, last: TrainingSet, target: SuggestedSets.Target, step: Double, repsOnly: Bool, unit: WeightUnit) {
        let sheet = TrackSheetController(title: "Set \(label) target", subtitle: ex.name)
        let card = CardGroupView(inSheet: true)
        let repGoal = TrackStore.shared.state.settings.resolvedRepGoal
        let kgStr = { (n: Double) in "\(Format.displayWeight(n, unit: unit)) \(unit.rawValue)" }
        let ruleText: String
        switch target.rule {
        case .weight: ruleText = "Hit \(repGoal) reps: +\(kgStr(step)), \(SuggestedSets.resetReps(for: repGoal)) reps"
        case .backoff: ruleText = "Rough set (0 RIR < \(repGoal)): −\(kgStr(step))"
        case .matchSide: ruleText = "Match other side"
        case .rep: ruleText = "Below \(repGoal) reps: +1 rep"
        case .same: ruleText = target.reps < Limits.reps ? "0 RIR: same reps again" : "At max reps: same again"
        }

        if let lkg = last.kg, let lreps = last.reps {
            card.addRow(ListRowButton(title: "Last time", value: "\(kgStr(lkg)) × \(lreps)\(Format.dot)RIR \(last.rir ?? 0)"))
        }
        card.addRow(ListRowButton(title: "Rule", value: ruleText))
        card.addRow(ListRowButton(title: "Target", value: "\(kgStr(target.kg)) × \(target.reps)", valueColor: Tokens.Color.green))

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card)
        present(sheet, animated: true)
    }

    func openExerciseOptions(_ ex: Exercise, step: Double) {
        let data = TrackStore.shared.state
        let unit = data.settings.unit
        let sheet = TrackSheetController(title: ex.name)
        let card1 = CardGroupView(inSheet: true)

        let liveExercise: () -> Exercise? = {
            TrackStore.shared.state.active?.exercises.first(where: { $0.id == ex.id })
        }

        let swapRow = ListRowButton(title: "Swap exercise", trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small))
        swapRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.turnInto {
                if let current = liveExercise() { self?.openSwapPicker(current) }
            }
        }, for: .touchUpInside)
        card1.addRow(swapRow)

        let noteKey = LiftDetection.shared.exerciseKey(ex.name)
        let legacyNoteKey = LiftDetection.shared.nameKey(ex.name)
        let currentNote = data.settings.notes?[noteKey] ?? data.settings.notes?[legacyNoteKey] ?? ""
        let noteRow = ListRowButton(
            title: "Setup note",
            value: currentNote.isEmpty ? "Add" : currentNote,
            valueColor: Tokens.Color.muted,
            trailingIcon: Tokens.symbol("chevron.right", size: Tokens.IconSize.small)
        )
        noteRow.valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        noteRow.valueLabel.lineBreakMode = .byTruncatingTail
        noteRow.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.turnInto {
                if let current = liveExercise() { self?.openSetupNoteSheet(current) }
            }
        }, for: .touchUpInside)
        card1.addRow(noteRow)

        let card2 = CardGroupView(inSheet: true)
        let remLast = ListRowButton(title: "Remove last set", trailingIcon: Tokens.symbol("minus", size: Tokens.IconSize.small))
        remLast.isEnabled = Sets.setCount(ex.sets) >= 2

        let sidesRow = ListRowButton(title: "Sides", value: Sets.sidesMode(ex).label)
        sidesRow.addAction(UIAction { [weak sidesRow, weak remLast] _ in
            TrackStore.shared.commit { s in
                TrainingEngine.updateActiveExercise(s, exerciseId: ex.id, Sets.cycleSides)
            }
            if let updated = liveExercise() {
                sidesRow?.valueLabel.text = Sets.sidesMode(updated).label
                remLast?.isEnabled = Sets.setCount(updated.sets) >= 2
            }
        }, for: .touchUpInside)
        card1.addRow(sidesRow)

        if data.settings.resolvedSuggest {
            let exKey = LiftDetection.shared.exerciseKey(ex.name)
            let legacyKey = LiftDetection.shared.nameKey(ex.name)
            let isAuto = (data.settings.steps?[exKey] ?? data.settings.steps?[legacyKey]) == nil
            let stepRow = ListRowButton(title: "Weight step", value: "\(isAuto ? "Auto\(Format.dot)" : "")\(Format.displayWeight(step, unit: unit)) \(unit.rawValue)")
            stepRow.addAction(UIAction { [weak stepRow] _ in
                let choices: [Double] = unit == .lb ? SuggestedSets.stepsLb.map { $0 / Limits.lbPerKg } : SuggestedSets.stepsKg
                TrackStore.shared.commit { s in
                    var n = s
                    var steps = n.settings.steps ?? [:]
                    let own = steps[exKey] ?? steps[legacyKey]
                    let nextIdx = own == nil ? 0 : ((choices.firstIndex(where: { abs($0 - own!) < SuggestedSets.near }) ?? -1) + 1)
                    steps.removeValue(forKey: legacyKey)
                    if nextIdx < choices.count { steps[exKey] = choices[nextIdx] } else { steps.removeValue(forKey: exKey) }
                    n.settings.steps = steps.isEmpty ? nil : steps
                    return n
                }
                let curState = TrackStore.shared.state
                let prevKg = curState.active.flatMap { act in
                    TrainingEngine.latestSplitSession(curState.sessions, splitId: act.splitId)?
                        .exercises.first(where: { $0.id == ex.id || LiftDetection.shared.exerciseKey($0.name) == exKey })?
                        .sets.compactMap(\.kg).last
                }
                let curKg = liveExercise()?.sets.compactMap(\.kg).last ?? prevKg
                let updatedStep = curState.settings.steps?[exKey] ?? curState.settings.steps?[legacyKey] ?? SuggestedSets.weightStep(sessions: curState.sessions, active: curState.active, name: ex.name, unit: unit, currentKg: curKg)
                let autoNow = (curState.settings.steps?[exKey] ?? curState.settings.steps?[legacyKey]) == nil
                stepRow?.valueLabel.text = "\(autoNow ? "Auto\(Format.dot)" : "")\(Format.displayWeight(updatedStep, unit: unit)) \(unit.rawValue)"
            }, for: .touchUpInside)
            card1.addRow(stepRow)
        }

        remLast.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismissQuickly {
                guard let current = liveExercise(), let lastId = Sets.lastGroup(current).first?.id else { return }
                self?.removeSet(ex: current, setId: lastId)
            }
        }, for: .touchUpInside)
        card2.addRow(remLast)

        let remEx = ListRowButton(title: "Remove exercise", danger: true, trailingIcon: Tokens.symbol("trash", size: Tokens.IconSize.small))
        remEx.addAction(UIAction { [weak self, weak sheet] _ in
            sheet?.dismissQuickly {
                if let current = liveExercise() { self?.removeExercise(current) }
            }
        }, for: .touchUpInside)
        card2.addRow(remEx)

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card1)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(card2)
        present(sheet, animated: true)
    }

    func openSetupNoteSheet(_ ex: Exercise) {
        let key = LiftDetection.shared.exerciseKey(ex.name)
        let legacyKey = LiftDetection.shared.nameKey(ex.name)
        let existing = TrackStore.shared.state.settings.notes?[key] ?? TrackStore.shared.state.settings.notes?[legacyKey] ?? ""
        let sheet = TrackSheetController(title: "Setup note", subtitle: ex.name)
        let field = SunkField(placeholder: "Seat 4 · Wrist cuff · 1s pause")
        field.text = existing
        field.addAction(UIAction { [weak field] _ in
            guard let field, field.markedTextRange == nil, let t = field.text, t.count > Limits.cue else { return }
            field.text = String(t.prefix(Limits.cue))
        }, for: .editingChanged)

        let saveBtn = PillButton(style: .primary, title: "Save")
        saveBtn.addAction(UIAction { [weak sheet, weak field] _ in
            let text = (field?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            TrackStore.shared.commit { s in
                var n = s
                var map = n.settings.notes ?? [:]
                map.removeValue(forKey: legacyKey)
                if text.isEmpty {
                    map.removeValue(forKey: key)
                } else {
                    map[key] = String(text.prefix(Limits.cue))
                }
                n.settings.notes = map.isEmpty ? nil : map
                return n
            }
            sheet?.dismiss(animated: true)
        }, for: .touchUpInside)

        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(field)
        sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        sheet.bodyStack.addArrangedSubview(saveBtn)

        if !existing.isEmpty {
            let clearBtn = PillButton(style: .discard, title: "Clear note")
            clearBtn.addAction(UIAction { [weak sheet] _ in
                TrackStore.shared.commit { s in
                    var n = s
                    var map = n.settings.notes ?? [:]
                    map.removeValue(forKey: key)
                    map.removeValue(forKey: legacyKey)
                    n.settings.notes = map.isEmpty ? nil : map
                    return n
                }
                sheet?.dismiss(animated: true)
            }, for: .touchUpInside)
            sheet.bodyStack.addArrangedSubview(spacer(Tokens.Space.s2))
            sheet.bodyStack.addArrangedSubview(clearBtn)
        }

        topMostPresenter.present(sheet, animated: true) { field.becomeFirstResponder() }
    }

    private func openSwapPicker(_ target: Exercise) {
        let data = TrackStore.shared.state
        let inSplit = data.splits.first(where: { $0.id == data.active?.splitId })?.exercises.contains(where: { $0.id == target.id }) ?? false
        let muscle = LiftDetection.shared.musclesFor(target.name, choices: data.settings.lifts ?? [:]).first
        let unit = data.settings.unit

        var topSeg: UIView? = nil
        if inSplit {
            let seg = SegControl(options: ["Today only", "Always"], selected: swapFor == .today ? 0 : 1)
            seg.onChange = { [weak self] idx in self?.swapFor = idx == 0 ? .today : .split }
            topSeg = seg
        }

        let picker = PickerSheetController(
            title: "Swap exercise",
            subtitle: target.name,
            top: topSeg,
            match: muscle,
            detail: { name in
                let key = LiftDetection.shared.exerciseKey(name)
                if let set = TrackStore.shared.state.sessions.flatMap(\.exercises).first(where: { LiftDetection.shared.exerciseKey($0.name) == key })?.sets.first {
                    return "Last \(Format.displayWeight(set.kg, unit: unit)) \(unit.rawValue) × \(set.reps ?? 0)"
                }
                return nil
            },
            onPick: { [weak self] newName in
                self?.performSwap(target: target, newName: newName, inSplit: inSplit)
            }
        )
        topMostPresenter.present(picker, animated: true)
    }

    func performSwap(target: Exercise, newName: String, inSplit: Bool, confirm: Bool = true) {
        let cleanName = String(newName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Limits.name))
        let todayOnly = inSplit && swapFor == .today
        func apply() {
            guard let active = TrackStore.shared.state.active else { return }
            let splitId = active.splitId
            let before = active.exercises.first(where: { $0.id == target.id }) ?? target
            let keptId = newId()
            let splitName = todayOnly ? nil : TrackStore.shared.state.splits.first(where: { $0.id == splitId })?.exercises.first(where: { $0.id == target.id })?.name
            do {
                var swapped = try TrainingEngine.swapActiveExercise(TrackStore.shared.state, id: target.id, name: cleanName, was: todayOnly ? (before.was ?? before.name) : nil, keptId: keptId)
                if !todayOnly {
                    swapped.splits = swapped.splits.map { sp in
                        guard sp.id == splitId else { return sp }
                        var c = sp
                        c.exercises = sp.exercises.map { ex in
                            guard ex.id == target.id else { return ex }
                            var e = ex; e.name = cleanName; return e
                        }
                        return c
                    }
                }
                TrackStore.shared.commit { _ in swapped }
                self.openedId = target.id
                ToastManager.shared.offerUndo(todayOnly ? "Swapped for today." : "Swapped.") {
                    guard let restored = TrainingEngine.unswapActiveExercise(TrackStore.shared.state, sessionId: active.id, before: before, keptId: keptId, splitName: splitName) else { return false }
                    TrackStore.shared.commit { _ in restored }
                    return true
                }
            } catch {
                ToastManager.shared.error(error.localizedDescription)
            }
        }
        if confirm && !todayOnly && inSplit {
            presentAsk(from: self, title: "Use \(cleanName) instead?", message: "Your split changes too.", action: "Swap") { yes in
                if yes { apply() }
            }
        } else {
            apply()
        }
    }
}
