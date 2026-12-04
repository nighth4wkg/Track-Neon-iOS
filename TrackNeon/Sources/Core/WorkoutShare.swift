import Foundation

/// Text for the post-workout share card and sticker:
/// `PUSH · DEC 4 · 1h 5m` / `8,420 kg` (labelled VOLUME) / `6 exercises · 16 sets · 2 PRs`.
enum WorkoutShare {
    struct Lines: Equatable {
        let top: String
        let label: String
        let volume: String
        let unit: String
        let bottom: String
    }

    static func lines(_ sessions: [Session], session: Session, unit: WeightUnit) -> Lines {
        let fin = session.finishedAt ?? session.startedAt
        let top = "\(session.name.uppercased())\(Format.dot)\(Format.shortDay(fin).uppercased())\(Format.dot)\(Format.hoursMinutes(Metrics.sessionMinutes(session)))"
        let exercises = session.exercises.filter { !$0.sets.filter { $0.done && TrainingEngine.validSet($0) }.isEmpty }.count
        var parts = [Format.plural(exercises, "exercise"), Format.plural(Sets.loggedCount(session.exercises), "set")]
        let bests = Metrics.freshBestIds(sessions, session: session).count
        if bests > 0 { parts.append(Format.plural(bests, "PR")) }
        return Lines(
            top: top,
            label: "VOLUME",
            volume: Format.total(Metrics.volume(session), unit: unit),
            unit: unit.rawValue,
            bottom: parts.joined(separator: Format.dot)
        )
    }
}
