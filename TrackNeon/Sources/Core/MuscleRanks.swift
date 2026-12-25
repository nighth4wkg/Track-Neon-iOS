import Foundation

enum LoadKind: Equatable {
    case weight, added, assisted
}

struct BestRankLift: Equatable {
    let exercise: String
    let lift: String
    let kg: Double
    let reps: Int
    let kind: LoadKind
}

struct MuscleRank: Equatable {
    let muscle: String
    let rank: Int
    let progress: Double
    let best: BestRankLift?
    let next: (kg: Double, reps: Int)?

    static func == (lhs: MuscleRank, rhs: MuscleRank) -> Bool {
        lhs.muscle == rhs.muscle && lhs.rank == rhs.rank && lhs.progress == rhs.progress &&
        lhs.best == rhs.best && lhs.next?.kg == rhs.next?.kg && lhs.next?.reps == rhs.next?.reps
    }
}

struct CountedName: Equatable {
    let key: String
    let name: String
    let groups: [String]
    let auto: [String]
    let chosen: Bool
    let known: Bool
}

/// What one workout did for the muscles it trained, and how the finish page says it.
struct WorkoutRanks: Equatable {
    struct Muscle: Equatable {
        let name: String
        let before: Int?
        let after: Int?
        var hasRisen: Bool { (after ?? -1) > (before ?? -1) }
    }
    /// A piece of a line; one with a `rank` wears that rank's colour.
    struct Word: Equatable {
        let text: String
        var rank: Int?
    }

    let muscles: [Muscle]
    let needsBodyweight: Bool
    /// Nothing had a rank before this workout.
    let isFirst: Bool

    private var risen: [Muscle] {
        isFirst || needsBodyweight ? [] : muscles.filter(\.hasRisen).sorted { ($0.after ?? 0) > ($1.after ?? 0) }
    }

    /// The one muscle the title is about; its rank follows the title.
    var rise: Muscle? { risen.count == 1 ? risen[0] : nil }

    var title: String {
        if needsBodyweight { return "Unlock your ranks" }
        if isFirst { return muscles.filter(\.hasRisen).count == 1 ? "Your first rank" : "Your first ranks" }
        if let rise { return "\(rise.name) \(rise.name.hasSuffix("s") ? "are" : "is")" }
        if !risen.isEmpty { return "\(risen.count) new ranks" }
        return muscles.count > 3 ? "Trained today" : listed(muscles.map { [Word(text: $0.name)] }).map(\.text).joined()
    }

    var line: [Word] {
        if needsBodyweight { return [Word(text: "Add your bodyweight")] }
        if let rise { return [Word(text: rise.before.map { "Up from \(MuscleRanks.ranks[$0])" } ?? "First time ranked")] }
        if !risen.isEmpty { return listed(risen.map { [Word(text: "\($0.name) "), rankWord($0.after ?? 0)] }) }
        let held = Set(muscles.compactMap(\.after)).sorted(by: >).map(rankWord)
        guard let last = held.last else { return [Word(text: "Unranked")] }
        return held.count == 1 ? held : listed(held.dropLast().map { [$0] }) + [Word(text: " and "), last]
    }

    private func rankWord(_ rank: Int) -> Word {
        Word(text: MuscleRanks.ranks[rank], rank: rank)
    }

    /// "Chest, shoulders, arms": only the first muscle keeps its capital.
    private func listed(_ items: [[Word]]) -> [Word] {
        items.enumerated().flatMap { i, words -> [Word] in
            guard i > 0, let first = words.first else { return words }
            let name = first.rank == nil ? Word(text: first.text.lowercased()) : first
            return [Word(text: ", "), name] + words.dropFirst()
        }
    }
}

enum MuscleRanks {
    static let ranks = ["Starter", "Novice", "Solid", "Strong", "Elite"]
    static var muscles: [String] { LiftDetection.shared.groups }

    private static let hints: [String: String] = [
        "Chest": "Log a bench press",
        "Back": "Log a row or pulldown",
        "Shoulders": "Log an overhead press",
        "Arms": "Log a curl or pushdown",
        "Legs": "Log a squat or leg press",
        "Core": "Log a cable crunch",
    ]

    static func barScale(_ bodyweightKg: Double) -> Double {
        let s = LiftDetection.shared.bodyweightScale
        let clamped = min(s.to, max(s.from, bodyweightKg))
        return pow(s.reference / clamped, 1 - s.power)
    }

    private static func oneRepMax(kg: Double, reps: Int) -> Double {
        Sets.estimate(TrainingSet(id: "", kg: kg, reps: reps, rir: 0, done: true))
    }

    static func unrankedHint(_ rank: MuscleRank) -> String? {
        rank.best == nil ? hints[rank.muscle] : nil
    }

    static func countedNames(_ sessions: [Session], choices: [String: String] = [:]) -> [CountedName] {
        let ld = LiftDetection.shared
        var names: [String: String] = [:]
        for s in sessions {
            for ex in s.exercises {
                names[ld.exerciseKey(ex.name)] = ex.name
            }
        }
        return names.map { key, name in
            CountedName(
                key: key,
                name: name,
                groups: ld.rankingFor(name, choices: choices)?.groups ?? [],
                auto: ld.rankingFor(name, choices: [:])?.groups ?? [],
                chosen: ld.choiceFor(name, choices: choices) != nil,
                known: ld.detectLift(name) != .unknown
            )
        }.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    private struct Top {
        let score: Double
        let at: [Double]
        let base: Double
        let sign: Double
        let scale: Double
        let sides: Double
        let reps: Int
        let best: BestRankLift
    }

    private static func ladder(ratio: Double, at: [Double]) -> Double {
        if ratio < at[0] { return ratio / at[0] }
        for i in 1..<at.count {
            if ratio < at[i] {
                return Double(i) + (ratio - at[i - 1]) / (at[i] - at[i - 1])
            }
        }
        return Double(at.count)
    }

    private static func nextWeight(_ top: Top, rank: Int, bodyweightKg: Double) -> (kg: Double, reps: Int)? {
        let perSide = top.at[rank] * bodyweightKg / oneRepMax(kg: 1, reps: top.reps) / top.sides
        let kg = top.sign * (perSide - top.base) / top.scale
        if top.sign > 0 { return (ceil(kg * 2) / 2, top.reps) }
        return kg < 0 ? nil : (floor(kg * 2) / 2, top.reps)
    }

    static func compute(_ sessions: [Session], bodyweightKg: Double, choices: [String: String] = [:]) -> [MuscleRank] {
        let ld = LiftDetection.shared
        var best: [String: Top] = [:]
        let bars = barScale(bodyweightKg)

        struct RankedInfo {
            let lift: Lift
            let at: [Double]
            let groups: [String]
            let load: LoadRule
        }
        var cache: [String: RankedInfo?] = [:]

        for session in sessions {
            for ex in session.exercises {
                let found: RankedInfo?
                if let cached = cache[ex.name] {
                    found = cached
                } else if let r = ld.rankingFor(ex.name, choices: choices), let at = r.lift.at {
                    let info = RankedInfo(lift: r.lift, at: at, groups: r.groups, load: ld.loadFor(r.lift, name: ex.name))
                    cache[ex.name] = info
                    found = info
                } else {
                    cache[ex.name] = .some(nil)
                    found = nil
                }
                guard let found else { continue }
                let scaledAt = found.at.map { $0 * bars }
                let base = (found.lift.bodyweight ?? 0) * bodyweightKg
                let cap = found.lift.bodyweight != nil ? ld.bodyweightMaxReps : ld.maxReps

                for set in ex.sets {
                    guard set.done, let kg = set.kg, let reps = set.reps, reps > 0 else { continue }
                    if found.lift.bodyweight == nil && kg == 0 { continue }
                    let sides = (!found.lift.perSide && (set.side != nil || found.load.oneSided)) ? found.load.side : 1
                    let load = (base + found.load.sign * kg * found.load.scale) * sides
                    if load <= 0 { continue }
                    // The one-rep-max estimate overstates longer sets, so they count as `cap` reps
                    let counted = min(reps, cap)
                    let score = ladder(ratio: oneRepMax(kg: load, reps: counted) / bodyweightKg, at: scaledAt)
                    let kind: LoadKind = found.lift.bodyweight == nil ? .weight : (found.load.sign < 0 ? .assisted : .added)
                    for group in found.groups where score > (best[group]?.score ?? -1) {
                        best[group] = Top(
                            score: score,
                            at: scaledAt,
                            base: base,
                            sign: found.load.sign,
                            scale: found.load.scale,
                            sides: sides,
                            reps: counted,
                            best: BestRankLift(exercise: ex.name, lift: found.lift.name, kg: kg, reps: reps, kind: kind)
                        )
                    }
                }
            }
        }

        return muscles.map { muscle in
            guard let top = best[muscle] else {
                return MuscleRank(muscle: muscle, rank: 0, progress: 0, best: nil, next: nil)
            }
            let rank = min(ranks.count - 1, Int(floor(top.score)))
            let elite = rank == ranks.count - 1
            return MuscleRank(
                muscle: muscle,
                rank: rank,
                progress: elite ? 1 : top.score - Double(rank),
                best: top.best,
                next: elite ? nil : nextWeight(top, rank: rank, bodyweightKg: bodyweightKg)
            )
        }
    }

    /// Nil when the workout trained nothing Track knows a muscle for.
    static func workoutRanks(_ session: Session, sessions: [Session], bodyweightKg: Double?, choices: [String: String] = [:]) -> WorkoutRanks? {
        let logged = session.exercises.filter { ex in ex.sets.contains { $0.done && TrainingEngine.validSet($0) } }
        let trained = Set(logged.flatMap { LiftDetection.shared.musclesFor($0.name, choices: choices) })
        guard !trained.isEmpty else { return nil }

        var before: [String: Int] = [:]
        var after: [String: Int] = [:]
        if let bodyweightKg {
            let fin = session.finishedAt ?? Int64.max
            let earlier = sessions.filter { $0.id != session.id && ($0.finishedAt ?? Int64.max) < fin }
            for rank in compute(earlier, bodyweightKg: bodyweightKg, choices: choices) where rank.best != nil {
                before[rank.muscle] = rank.rank
            }
            after = before
            for rank in compute([session], bodyweightKg: bodyweightKg, choices: choices) where rank.best != nil {
                after[rank.muscle] = max(rank.rank, before[rank.muscle] ?? 0)
            }
        }
        return WorkoutRanks(
            muscles: muscles.filter(trained.contains).map { WorkoutRanks.Muscle(name: $0, before: before[$0], after: after[$0]) },
            needsBodyweight: bodyweightKg == nil,
            isFirst: before.isEmpty && !after.isEmpty
        )
    }

    static func overallRank(_ ranked: [MuscleRank]) -> (rank: Int, progress: Double) {
        let topIdx = ranks.count - 1
        let score: Double = ranked.isEmpty ? 0 : ranked.reduce(0.0) { $0 + min(Double(topIdx), Double($1.rank) + $1.progress) } / Double(ranked.count)
        let overall = min(topIdx, Int(floor(score)))
        let part = overall == topIdx ? 1.0 : (score - Double(overall))
        return (overall, part)
    }

    static func closestWin(_ ranked: [MuscleRank]) -> MuscleRank? {
        ranked.filter { $0.next != nil }.sorted { $0.progress > $1.progress }.first
    }

    /// "Closest win · Strong back"
    static func closestWinTitle(_ win: MuscleRank) -> String {
        "Closest win\(Format.dot)\(ranks[win.rank + 1]) \(win.muscle.lowercased())"
    }
}
