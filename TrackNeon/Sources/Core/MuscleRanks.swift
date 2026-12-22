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
    let overCap: Int?

    static func == (lhs: MuscleRank, rhs: MuscleRank) -> Bool {
        lhs.muscle == rhs.muscle && lhs.rank == rhs.rank && lhs.progress == rhs.progress &&
        lhs.best == rhs.best && lhs.next?.kg == rhs.next?.kg && lhs.next?.reps == rhs.next?.reps && lhs.overCap == rhs.overCap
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
        if rank.best != nil { return nil }
        if let cap = rank.overCap { return "Log \(cap) reps or fewer" }
        return hints[rank.muscle]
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
        var overCap: [String: Int] = [:]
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
                    cache[ex.name] = nil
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
                    let counted = found.lift.anyReps ? min(reps, cap) : reps
                    if counted > cap {
                        for group in found.groups { overCap[group] = min(cap, overCap[group] ?? cap) }
                        continue
                    }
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
                return MuscleRank(muscle: muscle, rank: 0, progress: 0, best: nil, next: nil, overCap: overCap[muscle])
            }
            let rank = min(ranks.count - 1, Int(floor(top.score)))
            let elite = rank == ranks.count - 1
            return MuscleRank(
                muscle: muscle,
                rank: rank,
                progress: elite ? 1 : top.score - Double(rank),
                best: top.best,
                next: elite ? nil : nextWeight(top, rank: rank, bodyweightKg: bodyweightKg),
                overCap: nil
            )
        }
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
