import Foundation

enum Sets {
    static let epleyReps: Double = 30
    static let oneSidedRegex = try! NSRegularExpression(
        pattern: #"\b(one|single|1)[ -]?(leg(ged)?|arm(ed)?|hand(ed)?)\b|\bunilateral\b|\bbulgarian\b|\bpistol\b"#,
        options: [.caseInsensitive]
    )

    static func isOneSidedName(_ name: String) -> Bool {
        let lower = name.lowercased()
        let range = NSRange(lower.startIndex..., in: lower)
        return oneSidedRegex.firstMatch(in: lower, range: range) != nil
    }

    static func firstSide(_ name: String) -> Side? {
        isOneSidedName(name) ? .left : nil
    }

    static func usesSides(_ exercise: Exercise) -> Bool {
        exercise.sets.contains { $0.side != nil }
    }

    static func sidesMode(_ exercise: Exercise) -> SidesMode {
        guard let first = exercise.sets.first(where: { $0.side != nil })?.side else { return .both }
        return first == .left ? .left : .right
    }

    static func nextSide(_ exercise: Exercise) -> Side? {
        if let last = exercise.sets.last?.side { return last.other }
        return usesSides(exercise) ? .left : nil
    }

    /// Groups a left + right adjacent pair as one set; every other set alone.
    static func setGroups(_ sets: [TrainingSet]) -> [[TrainingSet]] {
        var groups: [[TrainingSet]] = []
        var i = 0
        while i < sets.count {
            let set = sets[i]
            if let side = set.side, i + 1 < sets.count, sets[i + 1].side == side.other {
                groups.append([set, sets[i + 1]])
                i += 2
            } else {
                groups.append([set])
                i += 1
            }
        }
        return groups
    }

    static func estimate(_ set: TrainingSet) -> Double {
        let kg = set.kg ?? 0
        let reps = set.reps ?? 0
        return reps <= 1 ? kg : kg * (1 + Double(reps) / epleyReps)
    }

    static func setCount(_ sets: [TrainingSet]) -> Int {
        setGroups(sets).count
    }

    static func doneCount(_ sets: [TrainingSet]) -> Int {
        setGroups(sets).filter { $0.allSatisfy(\.done) }.count
    }

    static func hasHalfDonePair(_ exercises: [Exercise]) -> Bool {
        exercises.contains { ex in
            setGroups(ex.sets).contains { group in
                group.count == 2 && group.contains(where: \.done) && !group.allSatisfy(\.done)
            }
        }
    }

    static func loggedCount(_ exercises: [Exercise]) -> Int {
        exercises.reduce(0) { sum, ex in
            sum + setGroups(ex.sets).filter { $0.allSatisfy { $0.done && TrainingEngine.validSet($0) } }.count
        }
    }

    static func loggedSetCount(_ session: Session) -> Int {
        loggedCount(session.exercises)
    }

    static func completedSets(_ session: Session) -> [TrainingSet] {
        session.exercises.flatMap { $0.sets.filter { $0.done && TrainingEngine.validSet($0) } }
    }

    /// A weight for comparing: more is always harder. Help on an assisted lift counts below zero.
    static func load(_ kg: Double?, of name: String) -> Double {
        LiftDetection.shared.isAssisted(name) ? -(kg ?? 0) : kg ?? 0
    }

    /// Below this two weights are one weight, rounded when it was shown in the other unit (0.005 kg at most).
    private static let sameWeight = 0.006

    static func beats(_ kg: Double?, _ other: Double?, of name: String) -> Bool {
        load(kg, of: name) > load(other, of: name) + sameWeight
    }

    static func bestSet(_ sets: [TrainingSet], of name: String) -> TrainingSet? {
        sets.filter(TrainingEngine.validSet).max { a, b in
            let ak = load(a.kg, of: name), bk = load(b.kg, of: name)
            if ak != bk { return ak < bk }
            return (a.reps ?? 0) < (b.reps ?? 0)
        }
    }

    static func plannedCount(_ exercises: [Exercise]) -> Int {
        exercises.reduce(0) { $0 + setCount($1.sets) }
    }

    static func setLabels(_ sets: [TrainingSet]) -> [String] {
        setGroups(sets).enumerated().flatMap { idx, group in
            group.map { set in
                let suffix = set.side.map { $0 == .left ? "L" : "R" } ?? ""
                return "\(idx + 1)\(suffix)"
            }
        }
    }

    static func nextSet(_ exercise: Exercise) -> TrainingSet {
        let last = exercise.sets.last
        return TrainingSet(kg: last?.kg, reps: last?.reps, rir: nil, done: false, side: nextSide(exercise))
    }

    static let limitMessage = "Up to \(Limits.sets) sets per exercise."

    static func addSet(_ exercise: Exercise) -> [TrainingSet] {
        var sets = exercise.sets
        sets.append(nextSet(exercise))
        if let last = setGroups(sets).last, last.count == 1, last[0].side != nil {
            var copy = exercise
            copy.sets = sets
            sets.append(nextSet(copy))
        }
        return setCount(sets) <= Limits.sets ? sets : exercise.sets
    }

    /// A set as an L and R pair: what it holds stays on `first`, the other side starts empty.
    static func pair(_ set: TrainingSet, first: Side) -> [TrainingSet] {
        var one = set
        one.side = first
        return [one, TrainingSet(side: first.other)]
    }

    static func lastGroup(_ exercise: Exercise) -> [TrainingSet] {
        setGroups(exercise.sets).last ?? []
    }

    /// History edit: repeats the last logged set (an L+R pair stays a pair) as already done, so it counts at once.
    static func repeatLastGroup(_ exercise: Exercise) -> [TrainingSet] {
        guard setCount(exercise.sets) < Limits.sets else { return exercise.sets }
        return exercise.sets + lastGroup(exercise).map { set in
            var copy = set
            copy.id = UUID().uuidString.lowercased()
            copy.done = true
            return copy
        }
    }

    /// Removes the whole set (both sides of an L+R pair) that holds `setId`.
    static func removingGroup(_ sets: [TrainingSet], containing setId: String) -> [TrainingSet] {
        setGroups(sets).filter { group in !group.contains { $0.id == setId } }.flatMap { $0 }
    }

    static func newExercise(_ name: String) -> Exercise {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Limits.name))
        let side = firstSide(trimmed)
        return Exercise(name: trimmed, sets: [TrainingSet(side: side)] + (side.map { [TrainingSet(side: $0.other)] } ?? []))
    }

    static func withSets(_ exercise: Exercise) -> Exercise {
        var next = exercise
        if let last = setGroups(next.sets).last, last.count == 1, next.sets.first?.side != nil {
            next.sets.append(nextSet(next))
        }
        while setCount(next.sets) < 3 {
            next.sets = addSet(next)
        }
        return next
    }

    /// Cycles Both -> Left first -> Right first -> Both.
    static func cycleSides(_ exercise: Exercise) -> Exercise {
        let mode = sidesMode(exercise)
        var copy = exercise
        switch mode {
        case .both:
            copy.sets = exercise.sets.flatMap { set -> [TrainingSet] in
                var left = set
                left.side = .left
                var right = set
                right.id = newId()
                right.done = false
                right.side = .right
                return [left, right]
            }
        case .left:
            copy.sets = exercise.sets.map { set in
                var s = set
                if let side = s.side { s.side = side.other }
                return s
            }
        case .right:
            copy.sets = setGroups(exercise.sets).flatMap { group -> [TrainingSet] in
                func plain(_ s: TrainingSet) -> TrainingSet {
                    var c = s; c.side = nil; return c
                }
                let first = group[0]
                let second = group.count > 1 ? group[1] : nil
                if let second, second.done && !first.done { return [plain(second)] }
                if let second, second.done { return [plain(first), plain(second)] }
                return [plain(first)]
            }
        }
        return copy
    }
}
