import Foundation

struct MonthRecapData {
    struct BestLift {
        let exercise: String
        let kg: Double
        let reps: Int
        let time: Int64
        let fresh: Bool
    }

    struct NewBest {
        let now: Evidence
        let was: Evidence
    }

    let workouts: Int
    let minutes: Int
    let days: Set<String>
    let sets: Int
    let volume: Double
    let before: Double
    let lift: BestLift?
    let bests: [NewBest]
    let streak: Int
}

enum MonthRecap {
    static func monthGoal(weekly: Int, year: Int, month: Int) -> Int {
        let comps = DateComponents(year: year, month: month, day: 1)
        let cal = Calendar.current
        let date = cal.date(from: comps)!
        let days = cal.range(of: .day, in: .month, for: date)?.count ?? 30
        return Int((Double(weekly * days) / 7).rounded())
    }

    private static func within(_ sessions: [Session], year: Int, month: Int) -> [Session] {
        let cal = Calendar.current
        return sessions.filter { s in
            guard let fin = s.finishedAt else { return false }
            let c = cal.dateComponents([.year, .month], from: Date(timeIntervalSince1970: Double(fin) / 1000))
            return c.year == year && c.month == month
        }
    }

    /// `month` is 1...12 (standard Swift Calendar month).
    static func compute(_ sessions: [Session], year: Int, month: Int, now: Int64 = nowMs()) -> MonthRecapData? {
        let cal = Calendar.current
        let first = cal.date(from: DateComponents(year: year, month: month, day: 1))!
        let nextMonth = cal.date(byAdding: .month, value: 1, to: first)!
        let end = Int64(nextMonth.timeIntervalSince1970 * 1000) - 1
        let inMonth = within(sessions, year: year, month: month)
        if inMonth.isEmpty || end >= now { return nil }

        let ids = Set(inMonth.map(\.id))
        var topLift: (exercise: String, load: Double, kg: Double, reps: Int, time: Int64)?
        for s in inMonth {
            for ex in s.exercises {
                for set in ex.sets where set.done && TrainingEngine.validSet(set) {
                    let load = Sets.load(set.kg, of: ex.name), reps = set.reps!
                    if topLift == nil || load > topLift!.load || (load == topLift!.load && reps > topLift!.reps) {
                        topLift = (ex.name, load, set.kg!, reps, s.finishedAt!)
                    }
                }
            }
        }

        let records = Metrics.improvements(sessions)
            .filter { ids.contains($0.after.sessionId) }
            .sorted { a, b in
                if a.after.date != b.after.date { return a.after.date < b.after.date }
                if a.after.load != b.after.load { return a.after.load < b.after.load }
                if a.after.reps != b.after.reps { return a.after.reps < b.after.reps }
                return a.after.exercise.localizedCompare(b.after.exercise) == .orderedDescending
            }
        var bestOrder: [String] = []
        var bestMap: [String: MonthRecapData.NewBest] = [:]
        for rec in records {
            let k = LiftDetection.shared.exerciseKey(rec.after.exercise)
            bestOrder.removeAll { $0 == k }
            bestOrder.append(k)
            bestMap[k] = MonthRecapData.NewBest(now: rec.after, was: rec.before)
        }
        let bests = bestOrder.reversed().compactMap { bestMap[$0] }

        let prevYear = month == 1 ? year - 1 : year
        let prevMonth = month == 1 ? 12 : month - 1
        let beforeVol = within(sessions, year: prevYear, month: prevMonth).reduce(0) { $0 + Metrics.volume($1) }

        let bestLift: MonthRecapData.BestLift? = topLift.map { l in
            let fresh = bests.contains { b in
                LiftDetection.shared.exerciseKey(b.now.exercise) == LiftDetection.shared.exerciseKey(l.exercise) &&
                b.now.kg == l.kg && b.now.reps == l.reps
            }
            return MonthRecapData.BestLift(exercise: l.exercise, kg: l.kg, reps: l.reps, time: l.time, fresh: fresh)
        }

        return MonthRecapData(
            workouts: inMonth.count,
            minutes: inMonth.reduce(0) { $0 + Metrics.sessionMinutes($1) },
            days: Set(inMonth.compactMap { $0.finishedAt.map(Metrics.localDateKey) }),
            sets: inMonth.reduce(0) { $0 + Sets.loggedSetCount($1) },
            volume: inMonth.reduce(0) { $0 + Metrics.volume($1) },
            before: beforeVol,
            lift: bestLift,
            bests: bests,
            streak: Metrics.weeklyStreak(sessions.filter { ($0.finishedAt ?? Int64.max) <= end }, at: end)
        )
    }
}
