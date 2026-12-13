import Foundation

/// Text for the post-workout share card and sticker:
/// `PUSH · DEC 4 · 1h 5m` / `8,420 kg` (labelled VOLUME) / `6 exercises · 16 sets · 2 PRs`.
enum WorkoutShare {
    struct TopLift: Equatable, Sendable {
        let name: String
        let detail: String
        let isPR: Bool
    }

    struct Lines: Equatable, Sendable {
        let top: String
        let label: String
        let volume: String
        let unit: String
        let bottom: String
        let topLifts: [TopLift]

        init(top: String, label: String, volume: String, unit: String, bottom: String, topLifts: [TopLift] = []) {
            self.top = top
            self.label = label
            self.volume = volume
            self.unit = unit
            self.bottom = bottom
            self.topLifts = topLifts
        }
    }

    static func lines(_ sessions: [Session], session: Session, unit: WeightUnit) -> Lines {
        let fin = session.finishedAt ?? session.startedAt
        let top = "\(session.name.uppercased())\(Format.dot)\(Format.shortDay(fin).uppercased())\(Format.dot)\(Format.hoursMinutes(Metrics.sessionMinutes(session)))"
        let exercises = session.exercises.filter { !$0.sets.filter { $0.done && TrainingEngine.validSet($0) }.isEmpty }.count
        var parts = [Format.plural(exercises, "exercise"), Format.plural(Sets.loggedCount(session.exercises), "set")]
        let freshIds = Metrics.freshBestIds(sessions, session: session)
        let bests = freshIds.count
        if bests > 0 { parts.append(Format.plural(bests, "PR")) }

        let ranked: [(lift: TopLift, score: Double)] = session.exercises.compactMap { ex in
            let doneSets = ex.sets.filter(\.done)
            guard let best = Sets.bestSet(doneSets) else { return nil }
            let kg = best.kg ?? 0
            let reps = best.reps ?? 0
            let score = kg > 0 ? Sets.estimate(kg: kg, reps: reps) : Double(reps)
            let lift = TopLift(
                name: ex.name,
                detail: Format.setText(kg: best.kg, reps: best.reps, unit: unit),
                isPR: freshIds.contains(ex.id)
            )
            return (lift, score)
        }
        let topLifts = ranked
            .sorted { a, b in
                if a.lift.isPR != b.lift.isPR { return a.lift.isPR }
                return a.score > b.score
            }
            .prefix(4)
            .map(\.lift)

        return Lines(
            top: top,
            label: "VOLUME",
            volume: Format.total(Metrics.volume(session), unit: unit),
            unit: unit.rawValue,
            bottom: parts.joined(separator: Format.dot),
            topLifts: Array(topLifts)
        )
    }
}
