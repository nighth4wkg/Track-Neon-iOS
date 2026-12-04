import Foundation

enum SuggestedSets {
    static let bottom = 8
    static let top = 12
    static let aim = 2
    static let hard = 0
    static let easy = 4
    static let defaultStep: Double = 2.5
    static let stepsKg: [Double] = [1, 2, 2.5, 5, 10]
    static let stepsLb: [Double] = [2.5, 5, 10, 20]
    static let near: Double = 0.01

    enum Rule { case same, rep, weight, backoff, matchSide }

    struct Target {
        let kg: Double
        let reps: Int
        let rir: Int
        let rule: Rule
    }

    private static func round2(_ kg: Double) -> Double {
        (kg * 10_000).rounded() / 10_000
    }

    /// Learns the user's real increment from recent weights near `currentKg` (requiring a repeated pattern >= 2x);
    /// otherwise estimates a realistic gym step from equipment + load so one-off setup changes never poison it.
    static func weightStep(
        sessions: [Session],
        active: Session? = nil,
        name: String,
        unit: WeightUnit = .kg,
        currentKg: Double? = nil
    ) -> Double {
        let targetKey = LiftDetection.shared.exerciseKey(name)
        var weightSet = Set<Double>()
        let allSessions = active.map { [$0] + sessions } ?? sessions
        var matchedSessions = 0
        for s in allSessions {
            var foundInSession = false
            for ex in s.exercises where LiftDetection.shared.exerciseKey(ex.name) == targetKey {
                for set in ex.sets where set.done && TrainingEngine.validSet(set) {
                    if let kg = set.kg, kg > 0 {
                        foundInSession = true
                        if let cur = currentKg, cur > 0 {
                            // Ignore weights from a completely different setup (e.g. 37.5 kg elbow cuff vs 15 kg wrist cuff)
                            if kg < cur * 0.4 || kg > cur * 2.2 { continue }
                        }
                        weightSet.insert(round2(kg))
                    }
                }
            }
            if foundInSession {
                matchedSessions += 1
                if matchedSessions >= 8 { break }
            }
        }
        let sorted = weightSet.sorted()
        if sorted.count >= 3 {
            var counts: [Double: Int] = [:]
            let minGap = unit == .lb ? (2.5 / Limits.lbPerKg) : 1.25
            let maxGap = unit == .lb ? (25.0 / Limits.lbPerKg) : 10.0
            for i in 1..<sorted.count {
                let diff = round2(sorted[i] - sorted[i - 1])
                if diff >= minGap && diff <= maxGap {
                    let bucket = (diff * 20).rounded() / 20
                    counts[bucket, default: 0] += 1
                }
            }
            if let best = counts.max(by: { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }),
               best.value >= 2 {
                return round2(best.key)
            }
        }
        return estimatedStep(name: name, unit: unit, currentKg: currentKg ?? sorted.last)
    }

    /// Equipment- and load-aware step guess when an exercise has < 2 distinct historical weights.
    static func estimatedStep(name: String, unit: WeightUnit = .kg, currentKg: Double? = nil) -> Double {
        let lower = name.lowercased()
        let load = currentKg ?? 0
        let lb = { (v: Double) in round2(v / Limits.lbPerKg) }

        let isCableOrMachine = [
            "cable", "machine", "pulley", "pushdown", "pulldown", "pec deck", "chest fly",
            "leg press", "hack", "smith", "extension", "leg curl", "seated row", "face pull",
            "keenan", "stack", "lever"
        ].contains { lower.contains($0) }

        if isCableOrMachine {
            if unit == .lb { return load > 30 ? lb(10) : lb(5) }
            return load > 30 ? 5.0 : 2.5
        }

        let isDumbbell = ["dumbbell", "db ", " db", "kettlebell", "kb "].contains { lower.contains($0) }
        if isDumbbell {
            if unit == .lb { return lb(5) }
            return load > 20 ? 2.5 : 2.0
        }

        let isLowerCompound = ["squat", "deadlift", "rdl", "sldl", "hip thrust", "shrug"].contains { lower.contains($0) }
        if isLowerCompound {
            return unit == .lb ? lb(10) : 5.0
        }

        return unit == .lb ? lb(5) : defaultStep
    }

    static func resetReps(for repGoal: Int) -> Int {
        max(1, repGoal - 4)
    }

    static func nextRule(last: TrainingSet, repGoal: Int = Limits.repGoalDefault, held: Bool) -> Rule {
        let reps = last.reps ?? 0
        if reps >= repGoal {
            if !held { return .weight }
            return reps < Limits.reps ? .rep : .same
        }
        return .rep
    }

    static func suggestedSet(
        last: TrainingSet?,
        step: Double,
        shift: Int = 0,
        repGoal: Int = Limits.repGoalDefault,
        bodyOnly: Bool = false
    ) -> Target? {
        guard let last, last.done, TrainingEngine.validSet(last), let kg = last.kg, let reps = last.reps else { return nil }
        let held = bodyOnly && kg == 0
        let rule = nextRule(last: last, repGoal: repGoal, held: held)
        let nextKg: Double
        let nextReps: Int
        switch rule {
        case .weight:
            nextKg = kg + step
            nextReps = resetReps(for: repGoal)
        case .rep:
            nextKg = kg
            nextReps = reps + 1
        default:
            nextKg = kg
            nextReps = reps
        }
        let finalKg = held ? 0 : max(0, round2(nextKg + Double(shift) * step))
        return Target(kg: finalKg, reps: nextReps, rir: aim, rule: shift < 0 ? .backoff : rule)
    }

    /// Smart target for `exercise.sets[index]`: reacts immediately to sets already completed TODAY
    /// (unilateral L/R matching, in-session Auto-increase weight, and in-session Auto back-off),
    /// falling back to `lastSessionSet` when no earlier set is done yet today.
    static func targetForSet(
        exercise: Exercise,
        index: Int,
        lastSessionSet: TrainingSet?,
        step: Double,
        repGoal: Int = Limits.repGoalDefault,
        adapt: Bool = false,
        bodyOnly: Bool = false
    ) -> Target? {
        guard index >= 0 && index < exercise.sets.count else { return nil }
        let targetId = exercise.sets[index].id
        let groups = Sets.setGroups(exercise.sets)

        var prevDoneGroup: [TrainingSet]? = nil
        for group in groups {
            if let pos = group.firstIndex(where: { $0.id == targetId }) {
                // Second side of a unilateral L/R pair matches the first side logged today
                if pos > 0, let first = group.first, first.done, TrainingEngine.validSet(first),
                   let kg = first.kg, let reps = first.reps {
                    return Target(kg: kg, reps: reps, rir: first.rir ?? aim, rule: .matchSide)
                }
                break
            }
            let validDone = group.filter { $0.done && TrainingEngine.validSet($0) }
            if validDone.count == group.count && !validDone.isEmpty {
                prevDoneGroup = validDone
            }
        }

        if let prev = prevDoneGroup, let ref = prev.min(by: { ($0.reps ?? 0) < ($1.reps ?? 0) }),
           let kg = ref.kg, let reps = ref.reps {
            let held = bodyOnly && kg == 0
            let minRir = prev.map { $0.rir ?? aim }.min() ?? aim

            // Auto back-off: rough set today (0 RIR and below rep goal) -> drop weight by 1 step
            if adapt && !held && minRir <= hard && reps < repGoal {
                return Target(kg: max(0, round2(kg - step)), reps: reps, rir: aim, rule: .backoff)
            }
            // Auto-increase weight: hit rep goal today -> bump weight by +1 step immediately
            if reps >= repGoal {
                if !held {
                    return Target(kg: round2(kg + step), reps: resetReps(for: repGoal), rir: aim, rule: .weight)
                }
                return Target(kg: 0, reps: min(Limits.reps, reps + 1), rir: aim, rule: reps < Limits.reps ? .rep : .same)
            }
            // Solid working set below rep goal -> stay at today's weight, push +1 rep
            return Target(kg: kg, reps: min(repGoal, reps + 1), rir: aim, rule: .rep)
        }

        // No earlier set done yet today -> use previous session's set
        return suggestedSet(last: lastSessionSet, step: step, shift: 0, repGoal: repGoal, bodyOnly: bodyOnly)
    }

    static func todayShift(sets: [TrainingSet], index: Int, repGoal: Int = Limits.repGoalDefault) -> Int {
        guard index >= 0 && index < sets.count else { return 0 }
        let targetId = sets[index].id
        var shift = 0
        for group in Sets.setGroups(sets) {
            if group.contains(where: { $0.id == targetId }) { break }
            if !group.allSatisfy(\.done) { continue }
            let isRough = group.contains { ($0.rir ?? aim) <= hard && ($0.reps ?? 0) < repGoal }
            if isRough { shift -= 1 }
        }
        return shift
    }

    static func loggedBodyOnly(_ sessions: [Session]) -> Set<String> {
        var newest: [String: (at: Int64, zero: Bool)] = [:]
        for session in sessions {
            let at = session.finishedAt ?? session.startedAt
            for ex in session.exercises {
                let sets = ex.sets.filter { $0.done && TrainingEngine.validSet($0) }
                if sets.isEmpty { continue }
                let key = LiftDetection.shared.nameKey(ex.name)
                let zero = sets.allSatisfy { $0.kg == 0 }
                if let seen = newest[key] {
                    if at > seen.at { newest[key] = (at, zero) }
                    else if at == seen.at { newest[key] = (at, seen.zero && zero) }
                } else {
                    newest[key] = (at, zero)
                }
            }
        }
        return Set(newest.compactMap { $0.value.zero ? $0.key : nil })
    }
}
