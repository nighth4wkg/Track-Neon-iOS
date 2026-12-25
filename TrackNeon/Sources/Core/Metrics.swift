import Foundation

enum ActivityPeriod: String, CaseIterable {
    case day, week, month
    var label: String {
        switch self { case .day: return "Day"; case .week: return "Week"; case .month: return "Month" }
    }
    var shortLabel: String { String(label.prefix(1)) }
}

struct QuestDef {
    enum Metric {
        case sessions, sets, days, exercises, records, recordSessions, weeklySessions, weeklyRecordSessions, streak

        var unit: String {
            switch self {
            case .sessions: return "workouts"
            case .sets: return "sets"
            case .days: return "training days"
            case .exercises: return "exercises"
            case .records: return "records"
            case .recordSessions: return "record workouts"
            case .weeklySessions: return "workouts in a week"
            case .weeklyRecordSessions: return "record workouts in a week"
            case .streak: return "weeks in a row"
            }
        }

        /// Short enough to follow "22 of 25" under a medal.
        var shortUnit: String {
            switch self {
            case .days: return "days"
            case .recordSessions: return "workouts"
            case .weeklySessions, .weeklyRecordSessions: return "this week"
            case .streak: return "weeks"
            default: return unit
            }
        }
    }
    enum Difficulty: String { case easy = "Easy", medium = "Medium", hard = "Hard", extreme = "Extremely difficult" }
    let id: String
    let title: String
    let description: String
    let difficulty: Difficulty
    let xp: Int
    let metric: Metric
    let threshold: Int

    var unit: String { threshold == 1 ? String(metric.unit.dropLast()) : metric.unit }
    /// Weekly counts on the way to a badge are this week's.
    var progressUnit: String { unit.replacingOccurrences(of: "in a week", with: "this week") }

    /// How far along this badge is; a full one stays full.
    func count(in counts: [Metric: Int]) -> Int { min(counts[metric, default: 0], threshold) }
}

struct QuestProgressItem {
    let quest: QuestDef
    let completed: (sessionId: String, date: Int64, xp: Int)?
}

struct Evidence {
    let exercise: String
    let kg: Double
    let reps: Int
    let rir: Int
    let date: Int64
    let sessionId: String
    let load: Double
}

struct Improvement {
    enum Kind { case weight, reps }
    let kind: Kind
    let before: Evidence
    let after: Evidence
}

struct SessionReward {
    let sessionId: String
    let earned: Int
    let training: Int
    let base: Int
    let achievementBonus: Int
    let questBonus: Int
    let sets: Int
}

struct ProgressionResult {
    let total: Int
    let current: Int
    let level: Int
    let required: Int
    let rewards: [SessionReward]
}

enum Metrics {
    static let dailyStartXP = 20
    static let xpPerSet = 5
    static let dailySetCap = 12
    static let dailyXPCap = dailyStartXP + xpPerSet * dailySetCap

    static let quests: [QuestDef] = [
        QuestDef(id: "first-session", title: "First Step", description: "Finish 1 workout", difficulty: .easy, xp: 20, metric: .sessions, threshold: 1),
        QuestDef(id: "ten-sets", title: "Set in Motion", description: "Complete 10 sets", difficulty: .easy, xp: 25, metric: .sets, threshold: 10),
        QuestDef(id: "two-sessions", title: "Back for More", description: "Finish 2 workouts", difficulty: .easy, xp: 30, metric: .sessions, threshold: 2),
        QuestDef(id: "three-days", title: "Three-Day Start", description: "Train on 3 days", difficulty: .easy, xp: 30, metric: .days, threshold: 3),
        QuestDef(id: "first-record", title: "New Ground", description: "Break a record", difficulty: .easy, xp: 35, metric: .records, threshold: 1),
        QuestDef(id: "three-in-week", title: "Weekly Rhythm", description: "3 workouts in one week", difficulty: .easy, xp: 40, metric: .weeklySessions, threshold: 3),
        QuestDef(id: "five-sessions", title: "Building a Habit", description: "Finish 5 workouts", difficulty: .medium, xp: 50, metric: .sessions, threshold: 5),
        QuestDef(id: "fifty-sets", title: "Quality Volume", description: "Complete 50 sets", difficulty: .medium, xp: 55, metric: .sets, threshold: 50),
        QuestDef(id: "five-exercises", title: "Well Rounded", description: "Log 5 different exercises", difficulty: .medium, xp: 60, metric: .exercises, threshold: 5),
        QuestDef(id: "three-records", title: "Record Collector", description: "Break 3 records", difficulty: .medium, xp: 65, metric: .records, threshold: 3),
        QuestDef(id: "two-record-workouts-week", title: "Breakthrough Week", description: "2 record workouts in a week", difficulty: .medium, xp: 70, metric: .weeklyRecordSessions, threshold: 2),
        QuestDef(id: "three-week-streak", title: "Three Weeks Strong", description: "Train 3 weeks in a row", difficulty: .medium, xp: 75, metric: .streak, threshold: 3),
        QuestDef(id: "ten-sessions", title: "Double Digits", description: "Finish 10 workouts", difficulty: .medium, xp: 80, metric: .sessions, threshold: 10),
        QuestDef(id: "twenty-sessions", title: "Committed", description: "Finish 20 workouts", difficulty: .hard, xp: 100, metric: .sessions, threshold: 20),
        QuestDef(id: "two-fifty-sets", title: "Volume Builder", description: "Complete 250 sets", difficulty: .hard, xp: 110, metric: .sets, threshold: 250),
        QuestDef(id: "ten-days", title: "Ten Training Days", description: "Train on 10 days", difficulty: .hard, xp: 120, metric: .days, threshold: 10),
        QuestDef(id: "five-record-workouts", title: "Proven Progress", description: "Records in 5 workouts", difficulty: .hard, xp: 130, metric: .recordSessions, threshold: 5),
        QuestDef(id: "six-week-streak", title: "Six Weeks Strong", description: "Train 6 weeks in a row", difficulty: .hard, xp: 140, metric: .streak, threshold: 6),
        QuestDef(id: "four-in-week", title: "High-Frequency Week", description: "4 workouts in one week", difficulty: .hard, xp: 150, metric: .weeklySessions, threshold: 4),
        QuestDef(id: "fifty-sessions", title: "Fifty Finished", description: "Finish 50 workouts", difficulty: .extreme, xp: 200, metric: .sessions, threshold: 50),
        QuestDef(id: "five-hundred-sets", title: "Deep Work", description: "Complete 500 sets", difficulty: .extreme, xp: 225, metric: .sets, threshold: 500),
        QuestDef(id: "twenty-five-days", title: "Training Regular", description: "Train on 25 days", difficulty: .extreme, xp: 250, metric: .days, threshold: 25),
        QuestDef(id: "twelve-week-streak", title: "Twelve Weeks Strong", description: "Train 12 weeks in a row", difficulty: .extreme, xp: 300, metric: .streak, threshold: 12),
        QuestDef(id: "hundred-sessions", title: "Century of Work", description: "Finish 100 workouts", difficulty: .extreme, xp: 400, metric: .sessions, threshold: 100),
    ]

    static func questReward(_ id: String) -> Int {
        quests.first { $0.id == id }?.xp ?? 0
    }

    static func volume(_ session: Session) -> Double {
        Sets.completedSets(session).reduce(0) { $0 + ($1.kg ?? 0) * Double($1.reps ?? 0) }
    }

    static func sessionMinutes(_ session: Session) -> Int {
        guard let fin = session.finishedAt, fin >= session.startedAt else { return 0 }
        let mins = ((Double(fin) - Double(session.startedAt)) / 60_000).rounded()
        guard mins.isFinite else { return 0 }
        return max(1, Int(min(Double(Int.max), mins)))
    }

    static func dayKey(_ ms: Int64) -> String {
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func localDateKey(_ ms: Int64) -> String { dayKey(ms) }

    /// One day, week or month before `time`: an unfinished one is compared with where the last one stood by now.
    static func samePoint(before time: Int64, _ unit: Calendar.Component) -> Int64 {
        let date = Date(timeIntervalSince1970: Double(time) / 1000)
        return Int64(Calendar.current.date(byAdding: unit, value: -1, to: date)!.timeIntervalSince1970 * 1000)
    }

    /// Monday 00:00:00 local time in ms.
    static func weekStart(_ ms: Int64) -> Int64 {
        let cal = Calendar.current
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        let startOfDay = cal.startOfDay(for: date)
        let weekday = cal.component(.weekday, from: startOfDay) // 1=Sun, 2=Mon..7=Sat
        let daysFromMonday = (weekday + 5) % 7
        // Asked again on the Monday: where clocks change at midnight, a Sunday can start at 01:00.
        let monday = cal.startOfDay(for: cal.date(byAdding: .day, value: -daysFromMonday, to: startOfDay)!)
        return Int64(monday.timeIntervalSince1970 * 1000)
    }

    /// Days since 1970 on this phone's clock. Plain counting: asking the calendar for every workout took most of the time.
    private static func dayNumber(_ ms: Int64) -> Int {
        let seconds = Double(ms) / 1000
        let local = seconds + Double(Calendar.current.timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: seconds)))
        return Int((local / 86_400).rounded(.down))
    }

    /// Weeks from Monday to Sunday; the next week is always one more. 1 January 1970 was a Thursday.
    private static func weekNumber(_ ms: Int64) -> Int {
        Int((Double(dayNumber(ms) + 3) / 7).rounded(.down))
    }

    static func weeklySessions(_ sessions: [Session], at time: Int64) -> [Session] {
        let week = weekNumber(time)
        return sessions.filter { $0.finishedAt.map(weekNumber) == week }
    }

    static func previousPeriodTime(_ time: Int64, period: ActivityPeriod) -> Int64 {
        let cal = Calendar.current
        let date = Date(timeIntervalSince1970: Double(time) / 1000)
        let prev: Date
        switch period {
        case .day: prev = cal.date(byAdding: .day, value: -1, to: date)!
        case .week: prev = cal.date(byAdding: .day, value: -7, to: date)!
        case .month: prev = cal.date(byAdding: .month, value: -1, to: date)!
        }
        return Int64(prev.timeIntervalSince1970 * 1000)
    }

    static func weeklyStreak(_ sessions: [Session], at time: Int64) -> Int {
        let weeks = Set(sessions.compactMap { $0.finishedAt.map(weekNumber) })
        var week = weekNumber(time)
        if !weeks.contains(week) { week -= 1 }
        var streak = 0
        while weeks.contains(week) {
            streak += 1
            week -= 1
        }
        return streak
    }

    static func levelRequirement(_ level: Int) -> Int {
        min(300, 100 + 50 * max(0, level - 1))
    }

    static func experienceProgress(_ total: Int) -> (total: Int, current: Int, level: Int, required: Int) {
        let clamped = max(0, total)
        var level = 1
        var current = clamped
        while current >= levelRequirement(level) {
            current -= levelRequirement(level)
            level += 1
        }
        return (clamped, current, level, levelRequirement(level))
    }

    static func workoutReward(_ session: Session, priorDailySets: Int = 0) -> (base: Int, setBonus: Int, sets: Int) {
        let sets = Sets.loggedSetCount(session)
        let prior = max(0, min(dailySetCap, priorDailySets))
        if sets == 0 || prior >= dailySetCap { return (0, 0, 0) }
        let counted = min(dailySetCap - prior, sets)
        let base = prior == 0 ? dailyStartXP : 0
        return (base, counted * xpPerSet, counted)
    }

    static func progression(_ sessions: [Session]) -> ProgressionResult {
        var level = 1
        var current = 0
        var total = 0
        var dailySets: [Int: Int] = [:]
        var rewards: [SessionReward] = []

        let ordered = sessions.filter { $0.finishedAt != nil }.sorted { a, b in
            if a.finishedAt! != b.finishedAt! { return a.finishedAt! < b.finishedAt! }
            return a.id < b.id
        }
        for session in ordered {
            let key = dayNumber(session.finishedAt!)
            let r = workoutReward(session, priorDailySets: dailySets[key, default: 0])
            let training = session.xpEarned ?? (r.base + r.setBonus)
            let questBonus = (session.questAwards ?? []).reduce(0) { $0 + $1.xp }
            let earned = training + questBonus
            total += earned
            current += earned
            rewards.append(SessionReward(
                sessionId: session.id,
                earned: earned,
                training: training,
                base: session.xpBase ?? session.xpEarned ?? (r.base + r.setBonus),
                achievementBonus: session.xpBonus ?? 0,
                questBonus: questBonus,
                sets: r.sets
            ))
            while current >= levelRequirement(level) {
                current -= levelRequirement(level)
                level += 1
            }
            dailySets[key, default: 0] += r.sets
        }
        return ProgressionResult(total: total, current: current, level: level, required: levelRequirement(level), rewards: rewards)
    }

    static func stabilizeSessionRewards(_ sessions: [Session]) -> [Session] {
        let rewards = progression(sessions).rewards
        let byId = Dictionary(uniqueKeysWithValues: rewards.map { ($0.sessionId, $0.training) })
        return sessions.map { s in
            if s.xpEarned != nil { return s }
            guard let earned = byId[s.id] else { return s }
            var copy = s; copy.xpEarned = earned; return copy
        }
    }

    static func personalRecords(_ sessions: [Session]) -> [(name: String, kg: Double)] {
        var records: [String: (name: String, kg: Double, at: Int64)] = [:]
        for session in sessions {
            let at = session.finishedAt ?? Int64.max
            for ex in session.exercises {
                let key = LiftDetection.shared.exerciseKey(ex.name)
                for set in ex.sets where set.done && TrainingEngine.validSet(set) && set.kg != nil {
                    let was = records[key]
                    let newer = was == nil || at >= was!.at
                    let beaten = was.map { Sets.load(set.kg, of: ex.name) > Sets.load($0.kg, of: ex.name) } ?? true
                    records[key] = (
                        name: newer ? ex.name : was!.name,
                        kg: beaten ? set.kg! : was!.kg,
                        at: newer ? at : was!.at
                    )
                }
            }
        }
        return records.values
            .map { ($0.name, $0.kg) }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    static func improvements(_ sessions: [Session]) -> [Improvement] {
        /// One lift's best: the most reps at each weight, the most weight at each number of reps.
        struct Best { var reps: [Double: Evidence] = [:]; var weight: [Int: Evidence] = [:] }
        var best: [String: Best] = [:]
        var records: [Improvement] = []
        let ordered = sessions.filter { $0.finishedAt != nil }.sorted { a, b in
            if a.finishedAt! != b.finishedAt! { return a.finishedAt! < b.finishedAt! }
            return a.id < b.id
        }
        for session in ordered {
            var today: [String: Best] = [:]
            for ex in session.exercises {
                let key = LiftDetection.shared.exerciseKey(ex.name)
                var here = today[key] ?? Best()
                for set in ex.sets where set.done && TrainingEngine.validSet(set) {
                    let ev = Evidence(
                        exercise: ex.name, kg: set.kg!, reps: set.reps!, rir: set.rir!,
                        date: session.finishedAt!, sessionId: session.id, load: Sets.load(set.kg, of: ex.name)
                    )
                    if here.reps[ev.kg].map({ $0.reps < ev.reps }) ?? true { here.reps[ev.kg] = ev }
                    if here.weight[ev.reps].map({ $0.load < ev.load }) ?? true { here.weight[ev.reps] = ev }
                }
                today[key] = here
            }
            for (key, day) in today {
                var known = best.removeValue(forKey: key) ?? Best()
                for (kg, after) in day.reps {
                    let before = known.reps[kg]
                    if let before, after.reps <= before.reps { continue }
                    if let before { records.append(Improvement(kind: .reps, before: before, after: after)) }
                    known.reps[kg] = after
                }
                for (reps, after) in day.weight {
                    let before = known.weight[reps]
                    if let before, after.load <= before.load + 1e-3 { continue }
                    if let before { records.append(Improvement(kind: .weight, before: before, after: after)) }
                    known.weight[reps] = after
                }
                best[key] = known
            }
        }
        return records.sorted { a, b in
            if a.after.date != b.after.date { return a.after.date > b.after.date }
            return a.after.sessionId > b.after.sessionId
        }
    }

    /// Cached history baseline for `midSetCallout` so rendering a workout with 500+ sessions
    /// evaluates the candidate set in O(1) instead of re-scanning all history on every render.
    struct CalloutBaseline {
        let ranksByMuscle: [String: MuscleRank]

        init(sessions: [Session], bodyweightKg: Double?, choices: [String: String] = [:]) {
            if let bw = bodyweightKg, bw >= Limits.bodyweightMin {
                let computed = MuscleRanks.compute(sessions, bodyweightKg: bw, choices: choices)
                self.ranksByMuscle = Dictionary(uniqueKeysWithValues: computed.map { ($0.muscle, $0) })
            } else {
                self.ranksByMuscle = [:]
            }
        }
    }

    /// One-line mid-set callout under the active set when its target or typed values would
    /// reach the next muscle rank tier (`MuscleRanks`).
    /// Includes today's already-done sets in `active` so repeating the set that reached it does not fire again.
    static func midSetCallout(
        sessions: [Session],
        active: Session? = nil,
        exerciseName: String,
        candidateKg: Double?,
        candidateReps: Int?,
        unit: WeightUnit,
        bodyweightKg: Double?,
        choices: [String: String] = [:],
        baseline: CalloutBaseline? = nil
    ) -> String? {
        guard let reps = candidateReps, reps > 0 else { return nil }
        let kg = candidateKg ?? 0
        guard TrainingEngine.fitsKg(kg), TrainingEngine.fitsReps(reps) else { return nil }

        let base = baseline ?? CalloutBaseline(sessions: sessions, bodyweightKg: bodyweightKg, choices: choices)

        // Build a tiny session of today's completed sets (if any) so today's logged sets count as prior bests.
        let todayDoneExercises: [Exercise] = (active?.exercises ?? []).compactMap { ex in
            let done = ex.sets.filter { $0.done && TrainingEngine.validSet($0) }
            return done.isEmpty ? nil : Exercise(id: ex.id, name: ex.name, sets: done)
        }
        let todaySession: Session? = todayDoneExercises.isEmpty ? nil : Session(
            id: "callout_today", splitId: "", name: "", exercises: todayDoneExercises, startedAt: 1, finishedAt: 2
        )

        if let bw = bodyweightKg, bw >= Limits.bodyweightMin {
            let probe = Session(
                id: "callout_probe",
                splitId: "",
                name: "",
                exercises: [Exercise(name: exerciseName, sets: [TrainingSet(kg: kg, reps: reps, rir: 0, done: true)])],
                startedAt: 1,
                finishedAt: 3
            )
            let todayRanks: [String: MuscleRank] = todaySession.map {
                Dictionary(uniqueKeysWithValues: MuscleRanks.compute([$0], bodyweightKg: bw, choices: choices).map { ($0.muscle, $0) })
            } ?? [:]
            let probeRanks = MuscleRanks.compute([probe], bodyweightKg: bw, choices: choices)
            for p in probeRanks where p.best != nil {
                let hist = base.ranksByMuscle[p.muscle]
                let tod = todayRanks[p.muscle]
                let beforeBest = (tod?.best != nil && (hist?.best == nil || (tod!.rank > hist!.rank || (tod!.rank == hist!.rank && tod!.progress > hist!.progress))))
                    ? tod : hist
                guard let b = beforeBest, b.best != nil else { continue }
                if p.rank > b.rank {
                    let tier = MuscleRanks.ranks[p.rank]
                    if kg > 0 {
                        return "Hit \(Format.setText(kg: kg, reps: reps, unit: unit)) for \(tier) rank"
                    }
                    return "Hit \(Format.plural(reps, "rep")) for \(tier) rank"
                }
            }
        }

        return nil
    }

    private static func qualificationTimeline(_ sessions: [Session]) -> (history: [Session], timeline: [String: [String]], qualified: Set<String>, totals: [QuestDef.Metric: Int], recordSessions: Set<String>) {
        let history = sessions
            .filter { $0.finishedAt != nil && Sets.completedSets($0).contains(where: TrainingEngine.validSet) }
            .sorted { a, b in
                if a.finishedAt! != b.finishedAt! { return a.finishedAt! < b.finishedAt! }
                return a.id < b.id
            }
        var recordCounts: [String: Int] = [:]
        for rec in improvements(history) { recordCounts[rec.after.sessionId, default: 0] += 1 }
        var days = Set<Int>()
        var exercises = Set<String>()
        var recordSessions = Set<String>()
        var open = quests
        var qualified = Set<String>()
        var timeline: [String: [String]] = [:]
        var totals: [QuestDef.Metric: Int] = [:]
        var totalSets = 0
        var totalRecords = 0
        var streak = 0
        var longest = 0
        var thisWeek: Int?
        var weekSessions = 0, mostSessions = 0
        var weekRecords = 0, mostRecords = 0

        for session in history {
            for ex in session.exercises {
                let sets = Sets.setCount(ex.sets.filter { $0.done && TrainingEngine.validSet($0) })
                if sets == 0 { continue }
                totalSets += sets
                exercises.insert(LiftDetection.shared.exerciseKey(ex.name))
            }
            days.insert(dayNumber(session.finishedAt!))
            // History is in order, so a week is over once the next one starts.
            let week = weekNumber(session.finishedAt!)
            if week != thisWeek {
                streak = thisWeek == week - 1 ? streak + 1 : 1
                longest = max(longest, streak)
                thisWeek = week
                weekSessions = 0
                weekRecords = 0
            }
            weekSessions += 1
            mostSessions = max(mostSessions, weekSessions)
            let sRec = recordCounts[session.id, default: 0]
            totalRecords += sRec
            if sRec > 0 {
                recordSessions.insert(session.id)
                weekRecords += 1
                mostRecords = max(mostRecords, weekRecords)
            }
            totals = [
                .sessions: timeline.count + 1,
                .sets: totalSets,
                .days: days.count,
                .exercises: exercises.count,
                .records: totalRecords,
                .recordSessions: recordSessions.count,
                .weeklySessions: mostSessions,
                .weeklyRecordSessions: mostRecords,
                .streak: longest,
            ]
            let earned = open.filter { totals[$0.metric, default: 0] >= $0.threshold }.map(\.id)
            if !earned.isEmpty { open.removeAll { earned.contains($0.id) } }
            qualified.formUnion(earned)
            timeline[session.id] = earned
        }
        return (history, timeline, qualified, totals, recordSessions)
    }

    static func prepareTraining(_ state: Training) -> Training {
        var seen = Set<String>()
        var changed = state.questVersion == 0
        let generated = state.questVersion == 0 ? qualificationTimeline(state.sessions).timeline : nil
        let sessions: [Session] = state.sessions.map { session in
            let source: [QuestAward]
            if let gen = generated?[session.id], let fin = session.finishedAt {
                source = gen.map { QuestAward(questId: $0, earnedAt: fin, xp: questReward($0)) }
            } else {
                source = session.questAwards ?? []
            }
            let filtered = source.filter { award in
                if seen.contains(award.questId) { changed = true; return false }
                seen.insert(award.questId)
                return true
            }
            if filtered == (session.questAwards ?? []) && (generated == nil || filtered.isEmpty) { return session }
            changed = true
            var copy = session
            copy.questAwards = filtered.isEmpty ? nil : filtered
            return copy
        }
        if !changed { return state }
        var next = state
        next.questVersion = 1
        next.sessions = sessions
        return next
    }

    static func awardLatestQuests(_ state: Training) -> Training {
        let migrated = prepareTraining(state)
        var prepared = migrated
        prepared.sessions = stabilizeSessionRewards(migrated.sessions)
        let tl = qualificationTimeline(prepared.sessions)
        guard let latest = tl.history.last, let fin = latest.finishedAt else { return prepared }
        let awarded = Set(prepared.sessions.flatMap { ($0.questAwards ?? []).map(\.questId) })
        let nextIds = tl.qualified.filter { !awarded.contains($0) }
        if nextIds.isEmpty { return prepared }
        prepared.sessions = prepared.sessions.map { s in
            guard s.id == latest.id else { return s }
            var copy = s
            let existing = copy.questAwards ?? []
            copy.questAwards = existing + nextIds.map { QuestAward(questId: $0, earnedAt: fin, xp: questReward($0)) }
            return copy
        }
        return prepared
    }

    /// Awards badges already reached but never given, each to the workout that reached it (imports, merged backups).
    static func awardMissedQuests(_ sessions: [Session]) -> [Session] {
        let awarded = Set(sessions.flatMap { ($0.questAwards ?? []).map(\.questId) })
        let timeline = qualificationTimeline(sessions).timeline
        return sessions.map { s in
            let missed = (timeline[s.id] ?? []).filter { !awarded.contains($0) }
            guard !missed.isEmpty, let fin = s.finishedAt else { return s }
            var copy = s
            copy.questAwards = (s.questAwards ?? []) + missed.map { QuestAward(questId: $0, earnedAt: fin, xp: questReward($0)) }
            return copy
        }
    }

    /// Takes workouts out; the ones that stay keep every badge they reach on their own.
    static func removeSessions(_ sessions: [Session], ids: Set<String>) -> [Session] {
        awardMissedQuests(sessions.filter { !ids.contains($0.id) })
    }

    /// Undo of `removeSessions`.
    static func returnSessions(_ sessions: [Session], removed: [Session]) -> [Session] {
        let here = Set(sessions.map(\.id))
        return CsvImport.newestFirst(giveBackAwards(sessions, to: removed) + removed.filter { !here.contains($0.id) })
    }

    /// Badges that moved here when `removed` left go back with them.
    private static func giveBackAwards(_ sessions: [Session], to removed: [Session]) -> [Session] {
        let theirs = Set(removed.flatMap { ($0.questAwards ?? []).map(\.questId) })
        return sessions.map { s in
            guard let awards = s.questAwards, awards.contains(where: { theirs.contains($0.questId) }) else { return s }
            var copy = s
            let own = awards.filter { !theirs.contains($0.questId) }
            copy.questAwards = own.isEmpty ? nil : own
            return copy
        }
    }

    /// Where each badge's count stands now: totals for life, but the running streak and this week.
    static func questCounts(_ sessions: [Session], at now: Int64) -> [QuestDef.Metric: Int] {
        let reached = qualificationTimeline(sessions)
        let week = weeklySessions(reached.history, at: now)
        var counts = reached.totals
        counts[.streak] = weeklyStreak(reached.history, at: now)
        counts[.weeklySessions] = week.count
        counts[.weeklyRecordSessions] = week.filter { reached.recordSessions.contains($0.id) }.count
        return counts
    }

    /// The open badge closest to done. One that is full gets its award with the next workout, so it is never "next".
    static func nextQuest(_ items: [QuestProgressItem], counts: [QuestDef.Metric: Int]) -> QuestDef? {
        func share(_ quest: QuestDef) -> Double { Double(quest.count(in: counts)) / Double(quest.threshold) }
        return items.filter { $0.completed == nil && share($0.quest) < 1 }.map(\.quest)
            .max { (share($0), -$0.xp) < (share($1), -$1.xp) }
    }

    static func questProgress(_ sessions: [Session]) -> [QuestProgressItem] {
        var awards: [String: (sessionId: String, date: Int64, xp: Int)] = [:]
        for s in sessions {
            for a in s.questAwards ?? [] {
                awards[a.questId] = (s.id, a.earnedAt, a.xp)
            }
        }
        return quests.map { QuestProgressItem(quest: $0, completed: awards[$0.id]) }
    }

    static func filterHistorySessions(_ sessions: [Session], query: String = "", from: String = "", to: String = "") -> [Session] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let terms = trimmed.isEmpty ? [] : trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        let datePattern = #"^\d{4}-\d{2}-\d{2}$"#
        var fromDate = from.range(of: datePattern, options: .regularExpression) != nil ? from : ""
        var toDate = to.range(of: datePattern, options: .regularExpression) != nil ? to : ""
        // Picked the wrong way round, it is still the days between them.
        if !toDate.isEmpty && fromDate > toDate { swap(&fromDate, &toDate) }
        return sessions.filter { session in
            guard let fin = session.finishedAt else { return false }
            if !fromDate.isEmpty || !toDate.isEmpty {
                let d = localDateKey(fin)
                if !fromDate.isEmpty && d < fromDate { return false }
                if !toDate.isEmpty && d > toDate { return false }
            }
            if terms.isEmpty { return true }
            let haystack = ([session.name] + session.exercises.map(\.name)).joined(separator: " ").lowercased()
            return terms.allSatisfy { haystack.contains($0) }
        }.sorted { a, b in
            let af = a.finishedAt ?? 0, bf = b.finishedAt ?? 0
            if af != bf { return af > bf }
            return a.id < b.id
        }
    }

    static func removeHistorySession(_ sessions: [Session], id: String) -> (sessions: [Session], removed: Session?, index: Int) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return (sessions, nil, -1) }
        let stabilized = stabilizeSessionRewards(sessions)
        let removed = stabilized.first { $0.id == id }
        return (removeSessions(stabilized, ids: [id]), removed, index)
    }

    static func restoreHistorySession(_ sessions: [Session], session: Session, at index: Int) -> [Session] {
        if sessions.contains(where: { $0.id == session.id }) { return sessions }
        var restored = giveBackAwards(sessions, to: [session])
        restored.insert(session, at: min(max(index, 0), restored.count))
        return restored
    }

    /// Swaps a finished workout's exercises for an edited copy. Rewards are frozen first (same as delete).
    /// XP is earned per set, so it is counted again only when the set count changes; a weight or reps fix keeps it.
    static func editHistorySession(_ sessions: [Session], id: String, exercises: [Exercise]) -> (sessions: [Session], before: Session?) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return (sessions, nil) }
        var stabilized = stabilizeSessionRewards(sessions)
        let before = stabilized[index]
        stabilized[index].exercises = exercises.filter { !$0.sets.isEmpty }
        if Sets.loggedSetCount(stabilized[index]) != Sets.loggedSetCount(before) {
            stabilized[index].xpEarned = nil
            stabilized = stabilizeSessionRewards(stabilized)
        }
        return (stabilized, before)
    }

    /// Exercise ids whose best set beats every workout finished BEFORE this one,
    /// so a workout shared later from History still counts its own bests.
    static func freshBestIds(_ sessions: [Session], session: Session) -> Set<String> {
        let fin = session.finishedAt ?? Int64.max
        let earlier = sessions.filter { $0.id != session.id && ($0.finishedAt ?? Int64.max) < fin }
        let before = Dictionary(uniqueKeysWithValues: personalRecords(earlier).map { (LiftDetection.shared.exerciseKey($0.name), $0.kg) })
        return Set(session.exercises.compactMap { ex in
            guard let best = Sets.bestSet(ex.sets, of: ex.name), let prev = before[LiftDetection.shared.exerciseKey(ex.name)] else { return nil }
            return Sets.load(best.kg, of: ex.name) > Sets.load(prev, of: ex.name) ? ex.id : nil
        })
    }
}
