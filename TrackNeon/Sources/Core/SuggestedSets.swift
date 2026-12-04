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

    enum Rule { case same, rep, weight }

    struct Target {
        let kg: Double
        let reps: Int
        let rir: Int
    }

    private static func round2(_ kg: Double) -> Double {
        (kg * 10_000).rounded() / 10_000
    }

    static func weightStep(sessions: [Session], name: String) -> Double {
        let targetKey = LiftDetection.shared.exerciseKey(name)
        var weightSet = Set<Double>()
        for s in sessions {
            for ex in s.exercises where LiftDetection.shared.exerciseKey(ex.name) == targetKey {
                for set in ex.sets where set.done && TrainingEngine.validSet(set) {
                    if let kg = set.kg { weightSet.insert(kg) }
                }
            }
        }
        let sorted = weightSet.sorted()
        var gap = Double.infinity
        if sorted.count >= 2 {
            for i in 1..<sorted.count {
                gap = min(gap, sorted[i] - sorted[i - 1])
            }
        }
        return gap.isFinite ? round2(gap) : defaultStep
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
        case .same:
            nextKg = kg
            nextReps = reps
        }
        let finalKg = held ? 0 : max(0, round2(nextKg + Double(shift) * step))
        return Target(kg: finalKg, reps: nextReps, rir: aim)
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
