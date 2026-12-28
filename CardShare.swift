import Foundation

/// The words on the month's share card.
enum MonthShare {
    struct Fact: Equatable, Sendable {
        let label: String
        let value: String
        var detail: String? = nil
        var rank: Int? = nil
    }

    struct Lines: Equatable, Sendable {
        let top: String
        let label: String
        let volume: String
        let unit: String
        let facts: [Fact]
    }

    /// A fact with nothing to say is left out, so a quiet month shows no zeros.
    static func lines(_ recap: MonthRecapData, month: String, changes: [(muscle: String, from: Int, to: Int)], unit: WeightUnit) -> Lines {
        var facts = [
            Fact(label: "Workouts", value: Format.number(recap.workouts)),
            Fact(label: "Sets", value: Format.number(recap.sets)),
        ]
        if !recap.bests.isEmpty { facts.append(Fact(label: "New bests", value: Format.number(recap.bests.count))) }
        if recap.streak > 0 { facts.append(Fact(label: "Streak", value: Format.plural(recap.streak, "week"))) }
        if let lift = recap.lift {
            facts.append(Fact(label: "Best lift", value: Format.setText(kg: lift.kg, reps: lift.reps, unit: unit), detail: lift.exercise))
        }
        // One rank word stands over the names, so only the muscles that reached it are listed.
        if let top = changes.map(\.to).max() {
            let muscles = changes.filter { $0.to == top }.map(\.muscle).joined(separator: ", ")
            facts.append(Fact(label: "Ranked up", value: MuscleRanks.ranks[top], detail: muscles, rank: top))
        }
        return Lines(top: month.uppercased(), label: "VOLUME", volume: Format.total(recap.volume, unit: unit), unit: unit.rawValue, facts: facts)
    }
}

/// The words on the rank share card: every muscle, or one.
struct RankShare: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        let muscle: String
        let rank: Int?
        let detail: String?
        let set: String?
        var word: String { rank.map { MuscleRanks.ranks[$0] } ?? "Unranked" }
    }

    struct Fact: Equatable, Sendable {
        let label: String
        let value: String
    }

    enum Body: Equatable, Sendable {
        case muscles([Row])
        case lift(exercise: String, facts: [Fact])
    }

    let title: String
    let rank: Int
    let progress: Double
    let line: String
    let body: Body

    /// Best muscles first, unranked ones last.
    static func rows(_ ranks: [MuscleRank], unit: WeightUnit) -> [Row] {
        let ranked = ranks.filter { $0.best != nil }.sorted { Double($0.rank) + $0.progress > Double($1.rank) + $1.progress }
        return (ranked + ranks.filter { $0.best == nil }).map { r in
            guard let best = r.best else { return Row(muscle: r.muscle, rank: nil, detail: MuscleRanks.unrankedHint(r), set: nil) }
            return Row(muscle: r.muscle, rank: r.rank, detail: best.exercise, set: "\(Format.liftWeight(best.kg, kind: best.kind, unit: unit))\(Format.times)\(best.reps)")
        }
    }

    static func facts(_ one: MuscleRank, unit: WeightUnit) -> [Fact] {
        guard let best = one.best else { return [] }
        var facts = [Fact(label: "Best", value: "\(Format.liftWeight(best.kg, kind: best.kind, unit: unit))\(Format.times)\(best.reps)")]
        if let next = one.next {
            facts.append(Fact(label: "For \(MuscleRanks.ranks[one.rank + 1])", value: "\(Format.liftWeight(next.kg, kind: best.kind, unit: unit, target: true))\(Format.times)\(next.reps)"))
        }
        return facts
    }
}
