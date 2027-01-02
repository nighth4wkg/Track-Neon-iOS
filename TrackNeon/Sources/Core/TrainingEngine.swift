import Foundation

struct SetInput {
    var weight: String
    var reps: String
    var rir: String
}

enum SplitTemplates {
    struct Template {
        let name: String
        let exercises: [String]
    }

    static let all: [Template] = [
        Template(name: "Push", exercises: [
            "Bench press",
            "Incline bench press",
            "Dumbbell shoulder press",
            "Dumbbell lateral raise",
            "Triceps pushdown",
            "Cable overhead triceps extension",
        ]),
        Template(name: "Pull", exercises: [
            "Lat pulldown",
            "Dumbbell row",
            "Reverse fly machine",
            "Wide-grip seated machine row",
            "Dumbbell curl",
        ]),
        Template(name: "Legs", exercises: [
            "Back squat",
            "Leg extension",
            "Romanian deadlift",
            "Seated leg curl",
            "Hip adduction machine",
            "Hip abduction machine",
            "Hip thrust",
            "Standing calf raise",
        ]),
        Template(name: "Full body", exercises: [
            "Bench press",
            "Incline bench press",
            "Lat pulldown",
            "Dumbbell row",
            "Dumbbell shoulder press",
            "Reverse fly machine",
            "Back squat",
            "Romanian deadlift",
            "Hip thrust",
            "Machine triceps extension",
            "Cable overhead triceps extension",
            "Dumbbell curl",
            "Reverse curl",
        ]),
    ]

    static func makeSplit(_ template: Template) -> Split {
        Split(
            id: newId(),
            name: template.name,
            exercises: template.exercises.map { Sets.withSets(Sets.newExercise($0)) }
        )
    }
}

enum TrainingEngine {
    static func fitsKg(_ kg: Double) -> Bool { kg >= 0 && kg <= Limits.kg }
    static func fitsReps(_ reps: Int) -> Bool { reps > 0 && reps <= Limits.reps }
    static func fitsRir(_ rir: Int) -> Bool { rir >= 0 && rir <= Limits.rir }

    static func setProblem(_ set: TrainingSet, unit: WeightUnit = .kg) -> String? {
        if set.kg == nil { return set.reps == nil ? "Enter weight and reps first." : "Enter weight first." }
        if !fitsKg(set.kg!) { return "Enter weight \(Format.wholeRange(min: 0, max: Limits.kg, unit: unit))." }
        if set.reps == nil { return "Enter reps first." }
        if !fitsReps(set.reps!) { return "Enter reps 1 to \(Format.number(Limits.reps))." }
        if set.rir == nil || !fitsRir(set.rir!) { return "Enter RIR 0 to \(Limits.rir)." }
        return nil
    }

    static func validSet(_ set: TrainingSet) -> Bool {
        setProblem(set) == nil
    }

    static func move<T>(_ items: [T], from index: Int, by direction: Int) -> [T] {
        var next = items
        let dest = index + direction
        guard index >= 0, index < next.count, dest >= 0, dest < next.count else { return next }
        let item = next.remove(at: index)
        next.insert(item, at: dest)
        return next
    }

    static func splitNameTaken(_ splits: [Split], name: String, except: String? = nil) -> String? {
        let wanted = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Limits.name))
        let taken = splits.contains { split in
            split.id != except && split.name.compare(wanted, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
        return taken ? "Name already in use" : nil
    }

    private static func parseWhole(_ text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        guard t.allSatisfy(\.isASCII), t.allSatisfy(\.isNumber), let n = Int(t) else { return -1 } // invalid sentinel
        return n
    }

    static func typedSet(_ set: TrainingSet, input: SetInput, unit: WeightUnit, autoLog: Bool = false, bodyweight: Bool = false) -> TrainingSet {
        let logging = set.done || (autoLog && !input.rir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        let kg: Double?
        if logging && bodyweight && input.weight.isEmpty {
            kg = 0
        } else if input.weight == Format.displayWeight(set.kg, unit: unit) {
            kg = set.kg
        } else {
            kg = Format.weightInKg(input.weight, unit: unit)
        }
        let reps = parseWhole(input.reps)
        let rir = parseWhole(input.rir) ?? (logging ? 0 : nil)
        return TrainingSet(id: set.id, kg: kg, reps: reps, rir: rir, done: logging, side: set.side)
    }

    static func parseSetInput(_ set: TrainingSet, input: SetInput, unit: WeightUnit, autoLog: Bool = false, bodyweight: Bool = false) -> TrainingSet {
        let typed = typedSet(set, input: input, unit: unit, autoLog: autoLog, bodyweight: bodyweight)
        let kg = typed.kg.flatMap { fitsKg($0) ? $0 : nil }
        let reps = typed.reps.flatMap { fitsReps($0) ? $0 : nil }
        let rir = typed.rir.flatMap { fitsRir($0) ? $0 : nil }
        var next = TrainingSet(id: set.id, kg: kg, reps: reps, rir: rir, done: false, side: set.side)
        next.done = typed.done && validSet(next)
        return next
    }

    static func toggleDone(_ set: TrainingSet, bodyweight: Bool = false, unit: WeightUnit = .kg) throws -> TrainingSet {
        if set.done {
            var copy = set; copy.done = false; return copy
        }
        var copy = set
        if bodyweight && copy.kg == nil { copy.kg = 0 }
        let candidate = TrainingSet(id: copy.id, kg: copy.kg, reps: copy.reps, rir: copy.rir ?? 0, done: false, side: copy.side)
        if let problem = setProblem(candidate, unit: unit) {
            throw TrackError.message(problem)
        }
        var done = candidate
        done.done = true
        return done
    }

    /// A split's finished workouts, newest first.
    private static func splitSessions(_ sessions: [Session], splitId: String) -> [Session] {
        sessions
            .filter { $0.splitId == splitId && $0.finishedAt != nil }
            .sorted { a, b in
                if a.finishedAt! != b.finishedAt! { return a.finishedAt! > b.finishedAt! }
                return a.id > b.id
            }
    }

    static func latestSplitSession(_ sessions: [Session], splitId: String) -> Session? {
        splitSessions(sessions, splitId: splitId).first
    }

    /// Each lift as it was last done in this split, by exercise key. Looks past days it was skipped or swapped out.
    static func lastByLift(_ sessions: [Session], splitId: String) -> [String: [Exercise]] {
        var last: [String: [Exercise]] = [:]
        for session in splitSessions(sessions, splitId: splitId) {
            let lifts = Dictionary(grouping: session.exercises) { LiftDetection.shared.exerciseKey($0.name) }
            last.merge(lifts) { newer, _ in newer }
        }
        return last
    }

    /// The name decides. A swapped-in lift is saved in the other lift's place, so the id only tells two places of one lift apart.
    static func lastTime(of ex: Exercise, in lifts: [String: [Exercise]], occurrence: Int = 0) -> Exercise? {
        let same = lifts[LiftDetection.shared.exerciseKey(ex.name)] ?? []
        return same.first { $0.id == ex.id } ?? (occurrence < same.count ? same[occurrence] : nil)
    }

    static func startSession(_ state: Training, split: Split, now: Int64 = nowMs(), carryOverProvided: Bool = false) throws -> Training {
        if state.active != nil { throw TrackError.message("Finish or discard your workout first.") }
        if split.exercises.isEmpty { throw TrackError.message("Add an exercise first.") }

        let lifts = lastByLift(state.sessions, splitId: split.id)
        let slots = state.splits.first { $0.id == split.id }?.exercises ?? []
        var occurrences: [String: Int] = [:]
        let exercises: [Exercise] = split.exercises.map { ex in
            let k = LiftDetection.shared.exerciseKey(ex.name)
            let occ = occurrences[k, default: 0]
            occurrences[k] = occ + 1
            let last = lastTime(of: ex, in: lifts, occurrence: occ)
            let sets: [TrainingSet] = ex.sets.enumerated().map { idx, routineSet in
                let prevSet = last.flatMap { idx < $0.sets.count ? $0.sets[idx] : nil }
                // Blank only where last time's set gives a suggestion; a first time keeps the routine numbers.
                if state.settings.resolvedSuggest, let prev = prevSet, validSet(prev) {
                    return TrainingSet(id: newId(), kg: nil, reps: nil, rir: nil, done: false, side: routineSet.side)
                }
                if carryOverProvided {
                    return TrainingSet(
                        id: newId(),
                        kg: routineSet.kg,
                        reps: routineSet.reps,
                        rir: validSet(routineSet) ? routineSet.rir : nil,
                        done: false,
                        side: routineSet.side
                    )
                }
                if let prev = prevSet, validSet(prev) {
                    return TrainingSet(id: newId(), kg: prev.kg, reps: prev.reps, rir: prev.rir, done: false, side: routineSet.side)
                }
                // Fall back to routine weights/reps (e.g. a split read from a photo by an older version) when there is no prior history
                return TrainingSet(
                    id: newId(),
                    kg: routineSet.kg,
                    reps: routineSet.reps,
                    rir: routineSet.rir,
                    done: false,
                    side: routineSet.side
                )
            }
            // Repeating a day with a swap: still only for that day, the split keeps its own lift.
            let own = slots.first { $0.id == ex.id && LiftDetection.shared.exerciseKey($0.name) != k }?.name
            return Exercise(id: ex.id, name: ex.name, was: own, sets: sets)
        }

        var next = state
        next.active = Session(
            id: newId(),
            splitId: split.id,
            name: split.name,
            exercises: exercises,
            startedAt: now,
            finishedAt: nil,
            repeats: carryOverProvided ? true : nil
        )
        next.restUntil = nil
        return next
    }

    /// A workout still open this long after its start gets a reminder, then saves itself.
    static let remindAfterMs: Int64 = 4 * 3_600_000
    static let saveAfterMs: Int64 = 5 * 3_600_000
    /// No set for this long: the training is over, whatever the clock says.
    static let idleMs: Int64 = 3_600_000

    /// Notes when a set gets ticked, wherever that happened: the workout page or the Lock Screen.
    static func stampLogged(_ next: Training, after before: Training, now: Int64 = nowMs()) -> Training {
        guard let active = next.active, let old = before.active, active.id == old.id,
              Sets.loggedCount(active.exercises) > Sets.loggedCount(old.exercises) else { return next }
        var stamped = next
        stamped.active?.lastLoggedAt = now
        return stamped
    }

    /// Saves a workout that was left open, ending at its last set. Nil while someone may still be training, or with nothing to save.
    static func finishForgotten(_ state: Training, now: Int64 = nowMs()) -> Training? {
        // A workout begun before this version has no time for its last set: the last change is the closest.
        guard var active = state.active, let last = active.lastLoggedAt ?? state.editedAt,
              now - active.startedAt >= saveAfterMs, now - last >= idleMs else { return nil }
        active.lastLoggedAt = last
        var open = state
        open.active = active
        return try? finishSession(open, now: now)
    }

    static func finishSession(_ state: Training, now: Int64 = nowMs()) throws -> Training {
        guard let active = state.active else { throw TrackError.message("No active workout.") }
        if Sets.loggedCount(active.exercises) == 0 { throw TrackError.message("Mark at least one set done first.") }

        let end = active.lastLoggedAt.flatMap { now - $0 >= idleMs ? $0 : nil } ?? now
        let finishedAt = max(end, active.startedAt)
        let cleanedExercises: [Exercise] = active.exercises.compactMap { ex in
            let doneSets = Sets.setGroups(ex.sets)
                .filter { $0.allSatisfy { $0.done && validSet($0) } }
                .flatMap { $0 }
            guard !doneSets.isEmpty else { return nil }
            return Exercise(id: ex.id, name: ex.name, was: nil, keptFrom: nil, sets: doneSets)
        }
        var finished = active
        finished.finishedAt = finishedAt
        finished.exercises = cleanedExercises
        finished.repeats = nil
        finished.lastLoggedAt = nil

        var next = state
        next.sessions.insert(finished, at: 0)
        next.active = nil
        next.restUntil = nil
        return next
    }

    static func syncRoutine(_ state: Training) -> Training {
        guard let active = state.active, active.repeats != true,
              let routineIdx = state.splits.firstIndex(where: { $0.id == active.splitId }) else { return state }
        let routine = state.splits[routineIdx]
        let swapped = Set(active.exercises.compactMap(\.keptFrom))
        let slots: [Exercise] = active.exercises.filter { $0.keptFrom == nil }.map { ex in
            var copy = ex
            if let own = routine.exercises.first(where: { $0.id == ex.id }) {
                // A swap never changes how many sets the split has, and one for today only leaves its L and R too.
                if ex.was != nil {
                    copy.sets = own.sets
                } else if swapped.contains(ex.id) {
                    copy.sets = Sets.usesSides(ex) == Sets.usesSides(own) ? own.sets
                        : Sets.usesSides(ex) ? own.sets.flatMap { Sets.pair($0, first: Sets.sidesMode(ex) == .right ? .right : .left) }
                        : Sets.setGroups(own.sets).map { _ in TrainingSet() }
                }
            }
            return copy
        }
        let same = routine.name == active.name &&
            routine.exercises.count == slots.count &&
            zip(routine.exercises, slots).allSatisfy { a, b in
                a.id == b.id &&
                a.name == (b.was ?? b.name) &&
                a.sets.count == b.sets.count &&
                zip(a.sets, b.sets).allSatisfy { $0.side == $1.side }
            }
        if same { return state }

        let updated = Split(
            id: routine.id,
            name: active.name,
            exercises: slots.map { ex in
                Exercise(
                    id: ex.id,
                    name: ex.was ?? ex.name,
                    sets: ex.sets.map { TrainingSet(side: $0.side) }
                )
            }
        )
        var next = state
        next.splits[routineIdx] = updated
        return next
    }

    /// Whether exercises were added to or removed from the running workout, so finishing would change its split's list.
    static func splitListChanged(_ state: Training) -> Bool {
        guard let active = state.active, active.repeats != true,
              let split = state.splits.first(where: { $0.id == active.splitId }) else { return false }
        return Set(split.exercises.map(\.id)) != Set(active.exercises.filter { $0.keptFrom == nil }.map(\.id))
    }

    /// Leaves the split's list as it is; a new name, a swap for good and set counts still reach it.
    static func keepSplitList(_ state: Training) -> Training {
        var next = syncRoutine(state)
        guard let split = state.splits.first(where: { $0.id == state.active?.splitId }),
              let at = next.splits.firstIndex(where: { $0.id == split.id }) else { return state }
        let synced = next.splits[at].exercises
        next.splits[at].exercises = split.exercises.map { own in synced.first { $0.id == own.id } ?? own }
        next.active?.repeats = true
        return next
    }

    static func updateActiveExercise(_ state: Training, exerciseId: String, _ update: (Exercise) -> Exercise) -> Training {
        guard var active = state.active else { return state }
        active.exercises = active.exercises.map { $0.id == exerciseId ? update($0) : $0 }
        var next = state
        next.active = active
        return next
    }

    static func swapActiveExercise(_ state: Training, id: String, name: String, was: String? = nil, keptId: String = newId()) throws -> Training {
        guard var active = state.active,
              let at = active.exercises.firstIndex(where: { $0.id == id }) else {
            throw TrackError.message("This exercise was removed.")
        }
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Limits.name))
        guard !trimmed.isEmpty else {
            throw TrackError.message("Exercise name is invalid.")
        }
        let old = active.exercises[at]
        let groups = Sets.setGroups(old.sets)
        let done = groups.filter { $0.contains(where: \.done) }.flatMap { $0 }
        let left = groups.filter { !$0.contains(where: \.done) }.flatMap { $0 }
        let sets = done.isEmpty ? old.sets : (!left.isEmpty ? left : Sets.newExercise(trimmed).sets)
        var swapped = Exercise(
            id: old.id,
            name: trimmed,
            was: (was != nil && was != trimmed) ? was : nil,
            keptFrom: old.keptFrom,
            sets: sets
        )
        if Sets.isOneSidedName(trimmed) {
            if !Sets.usesSides(swapped) { swapped = Sets.cycleSides(swapped) }
        } else if Sets.usesSides(swapped) {
            swapped.sets = Sets.setGroups(swapped.sets).map { group in
                // The side with numbers, under its own id, so Undo gives them back to that side.
                var set = group.first { $0.kg != nil || $0.reps != nil || $0.rir != nil } ?? group[0]
                set.side = nil
                return set
            }
        }
        var replacement: [Exercise] = []
        if !done.isEmpty {
            replacement.append(Exercise(id: keptId, name: old.name, keptFrom: old.keptFrom ?? old.id, sets: done))
        }
        replacement.append(swapped)
        active.exercises.replaceSubrange(at...at, with: replacement)
        var next = state
        next.active = active
        return next
    }

    /// Ticked sets stay on the old exercise, so "Swapped" alone would not match the screen.
    static func swapMessage(_ before: Exercise, todayOnly: Bool) -> String {
        if before.sets.contains(where: \.done) { return "\(before.name) kept." }
        return todayOnly ? "Swapped for today." : "Swapped."
    }

    static func unswapActiveExercise(_ state: Training, sessionId: String, before: Exercise, keptId: String, splitName: String? = nil) -> Training? {
        guard var active = state.active, active.id == sessionId,
              let nowIdx = active.exercises.firstIndex(where: { $0.id == before.id }) else { return nil }
        var now = active.exercises[nowIdx]
        var kept = active.exercises.first { $0.id == keptId && $0.name == before.name }
        // The swap, or the Sides menu since, may have given L and R: back to what it was.
        let sided = Sets.usesSides(before)
        while !sided, Sets.usesSides(now) { now = Sets.cycleSides(now) }
        while !sided, let card = kept, Sets.usesSides(card) { kept = Sets.cycleSides(card) }

        let mine = Set(before.sets.map(\.id))
        let nowGroups = Sets.setGroups(now.sets), keptGroups = Sets.setGroups(kept?.sets ?? [])
        let current = Dictionary(uniqueKeysWithValues: (keptGroups + nowGroups).joined().map { ($0.id, $0) })
        func added(_ groups: [[TrainingSet]]) -> [[TrainingSet]] {
            groups.filter { group in !group.contains { mine.contains($0.id) } }
        }
        /// An exercise with L and R never holds a plain set: one added since gets its other side, left empty.
        func whole(_ groups: [[TrainingSet]]) -> [TrainingSet] {
            groups.flatMap { $0.count == 1 && sided ? Sets.pair($0[0], first: $0[0].side ?? before.sets.compactMap(\.side)[0]) : $0 }
        }
        let beforeGroups = Sets.setGroups(before.sets)
        var nowAdded = added(nowGroups)
        if beforeGroups.allSatisfy({ $0.contains(where: \.done) }), let fresh = nowAdded.first,
           fresh.allSatisfy({ !$0.done && $0.kg == nil && $0.reps == nil && $0.rir == nil }) {
            nowAdded.removeFirst()
        }
        let lastMoved = beforeGroups.lastIndex { $0.contains(where: \.done) }

        var sets: [TrainingSet] = []
        for (index, group) in beforeGroups.enumerated() {
            let here = (keptGroups + nowGroups).filter { $0.contains { set in group.contains { $0.id == set.id } } }
            if here.contains(where: { $0.count == 2 }) {
                sets += whole(here) // as pairs now, its own or given again since
            } else if !here.isEmpty {
                // A row of its own by now: each side back, the other with its old numbers only if the swap put it away.
                let hidden = !Sets.isOneSidedName(now.name) && !group.contains(where: \.done)
                sets += group.map { old in
                    var set = current[old.id] ?? (hidden ? old : TrainingSet())
                    set.side = set.side ?? old.side
                    return set
                }
            }
            if index == lastMoved { sets += whole(added(keptGroups)) }
        }
        sets += whole(nowAdded)
        var back = before
        back.sets = sets

        active.exercises = active.exercises.filter { $0.id != kept?.id }.map { $0.id == now.id ? back : $0 }
        var next = state
        next.active = active
        if let splitName {
            next.splits = next.splits.map { split in
                guard split.id == active.splitId else { return split }
                var s = split
                s.exercises = s.exercises.map { ex in
                    guard ex.id == before.id else { return ex }
                    var e = ex; e.name = splitName; return e
                }
                return s
            }
        }
        return next
    }

    static func restoreActiveSet(_ state: Training, sessionId: String, exerciseId: String, set: TrainingSet, at index: Int) -> Training? {
        guard let active = state.active, active.id == sessionId,
              let ex = active.exercises.first(where: { $0.id == exerciseId }) else { return nil }
        if ex.sets.contains(where: { $0.id == set.id }) { return state }
        return updateActiveExercise(state, exerciseId: exerciseId) { current in
            var copy = current
            copy.sets.insert(set, at: min(max(index, 0), copy.sets.count))
            return copy
        }
    }

    static func restoreActiveExercise(_ state: Training, sessionId: String, exercise: Exercise, at index: Int) -> Training? {
        guard var active = state.active, active.id == sessionId else { return nil }
        if active.exercises.contains(where: { $0.id == exercise.id }) { return state }
        active.exercises.insert(exercise, at: min(max(index, 0), active.exercises.count))
        var next = state
        next.active = active
        return next
    }
}
