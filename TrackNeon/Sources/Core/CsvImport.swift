import Foundation

struct CsvImportName {
    let name: String
    let sets: Int
    let to: String?
}

struct CsvImportResult {
    let app: ImportApp
    let sessions: [Session]
    let skipped: Int
    let capped: Int
    let bad: Int
    let sets: Int
    let unit: WeightUnit?
    let range: (Int64, Int64)
    let names: [CsvImportName]
}

enum CsvImport {
    static let defaultRir = 0
    static let untitled = "Workout"
    private static let minuteMs: Int64 = 60_000
    private static let englishMonths = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let maxDuration: Double = 7 * 24 * 3600
    private static let durationRegex = try! NSRegularExpression(pattern: #"^(?:(\d+)\s*h)?\s*(?:(\d+)\s*m(?:in)?)?\s*(?:(\d+)\s*s)?$"#, options: .caseInsensitive)
    private static let isoDateRegex = try! NSRegularExpression(pattern: #"^(\d{4})-(\d{2})-(\d{2})[ T](\d{1,2}):(\d{2})(?::(\d{2}))?$"#)
    private static let namedDateRegex = try! NSRegularExpression(pattern: #"^(\d{1,2}) ([A-Za-z]{3})[a-z]* (\d{4}),? (\d{1,2}):(\d{2})(?::(\d{2}))?$"#)

    private static let fallbackLock = NSLock()
    nonisolated(unsafe) private static let fallbackFormatters: [DateFormatter] = [
        "MMM d, yyyy, h:mm a", "MMM d, yyyy, HH:mm", "dd.MM.yyyy, HH:mm", "yyyy/MM/dd HH:mm", "d MMM yyyy, HH:mm"
    ].map { fmt in
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = fmt
        return f
    }

    static func readCsv(_ text: String) -> [[String]] {
        let body = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let delimiter = delimiterOf(body)
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        let chars = Array(body)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if quoted {
                if ch == "\"" && i + 1 < chars.count && chars[i + 1] == "\"" {
                    field.append("\"")
                    i += 1
                } else if ch == "\"" {
                    quoted = false
                } else {
                    field.append(ch)
                }
            } else if ch == "\"" {
                quoted = true
            } else if ch == delimiter {
                row.append(field)
                field = ""
            } else if ch == "\n" || ch == "\r" {
                if ch == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            } else {
                field.append(ch)
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows.filter { $0.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    }

    private static func delimiterOf(_ text: String) -> Character {
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        let stripped = firstLine.replacingOccurrences(of: #""[^"]*""#, with: "", options: .regularExpression)
        let semis = stripped.filter { $0 == ";" }.count
        let commas = stripped.filter { $0 == "," }.count
        return semis > commas ? ";" : ","
    }

    private static func parseDuration(_ value: String) -> Int? {
        let t = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        if t.allSatisfy(\.isNumber) { return Double(t).flatMap(realDuration) }
        guard let m = durationRegex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        func group(_ idx: Int) -> Double {
            let r = m.range(at: idx)
            guard r.location != NSNotFound, let sr = Range(r, in: t) else { return 0 }
            return Double(t[sr]) ?? 0
        }
        return realDuration(group(1) * 3600 + group(2) * 60 + group(3))
    }

    /// A length no workout can have counts as missing.
    private static func realDuration(_ seconds: Double) -> Int? {
        seconds <= maxDuration ? Int(seconds) : nil
    }

    private static func parseNumber(_ value: String, thousands: Bool) -> Double? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let text: String
        if thousands && trimmed.range(of: #"^\d{1,3}(?:,\d{3})+(?:\.\d+)?$"#, options: .regularExpression) != nil {
            text = trimmed.replacingOccurrences(of: ",", with: "")
        } else {
            text = trimmed.replacingOccurrences(of: ",", with: ".")
        }
        guard text.range(of: #"^\d+(?:\.\d+)?$|^\.\d+$"#, options: .regularExpression) != nil else { return nil }
        return Double(text)
    }

    static func parseTime(_ value: String, timeZone: TimeZone = .current) -> Int64? {
        let t = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone

        func buildDate(y: Int, m: Int, d: Int, h: Int, min: Int, s: Int) -> Int64? {
            let comps = DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s)
            guard let date = cal.date(from: comps) else { return nil }
            let check = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            guard check.year == y && check.month == m && check.day == d && check.hour == h && check.minute == min else { return nil }
            return Int64(date.timeIntervalSince1970 * 1000)
        }

        // ISO: 2024-03-01 18:30(:00)
        if let m = isoDateRegex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) {
            func g(_ i: Int) -> Int {
                let r = m.range(at: i)
                guard r.location != NSNotFound, let sr = Range(r, in: t) else { return 0 }
                return Int(t[sr]) ?? 0
            }
            return buildDate(y: g(1), m: g(2), d: g(3), h: g(4), min: g(5), s: g(6))
        }

        // English named: 1 Mar 2024, 18:30
        if let m = namedDateRegex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) {
            let mr = Range(m.range(at: 2), in: t)!
            if let monthIdx = englishMonths.firstIndex(of: String(t[mr]).lowercased()) {
                func g(_ i: Int) -> Int {
                    let r = m.range(at: i)
                    guard r.location != NSNotFound, let sr = Range(r, in: t) else { return 0 }
                    return Int(t[sr]) ?? 0
                }
                return buildDate(y: g(3), m: monthIdx + 1, d: g(1), h: g(4), min: g(5), s: g(6))
            }
        }

        // Fallback localized formats via cached DateFormatters (Hevy web exports)
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        for f in fallbackFormatters {
            if let d = f.date(from: t) { return Int64(d.timeIntervalSince1970 * 1000) }
        }
        return nil
    }

    private static func sessionKey(startedAt: Int64, name: String) -> String {
        "\(startedAt / minuteMs)|\(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    private static func clip(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Limits.name)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func nameMatcher(library: [String]) -> (String) -> String? {
        let ld = LiftDetection.shared
        var known: [String: String] = [:]
        for track in library { known[ld.exerciseKey(track)] = track }

        func liftId(_ name: String) -> String? {
            if case .lift(let l) = ld.detectLift(name) { return l.id }
            return nil
        }

        var byLift: [String: [String]]? = nil
        func plain(_ name: String) -> String? {
            guard case .lift(let found) = ld.detectLift(name) else { return nil }
            if byLift == nil {
                var map: [String: [String]] = [:]
                for track in library {
                    if let lid = liftId(track) { map[lid, default: []].append(track) }
                }
                byLift = map
            }
            let words = Set((ld.matchKey(name) + " " + ld.matchKey(found.name)).split(separator: " ").map(String.init))
            let candidates = Array(Set((byLift?[found.id] ?? []).compactMap { known[ld.exerciseKey($0)] }))
            let fits = candidates.filter { track in
                ld.matchKey(track).split(separator: " ").allSatisfy { words.contains(String($0)) }
            }
            let most = fits.max { ld.matchKey($0).split(separator: " ").count < ld.matchKey($1).split(separator: " ").count }
            guard let most else { return nil }
            let allWords = Set(ld.matchKey(most).split(separator: " ").map(String.init))
            let covers = fits.allSatisfy { ld.matchKey($0).split(separator: " ").allSatisfy { allWords.contains(String($0)) } }
            return covers ? most : nil
        }

        func bare(_ name: String, base: String, gear: String?) -> String? {
            guard case .lift(let found) = ld.detectLift(name), let def = found.defaultName else { return nil }
            func stem(_ s: String) -> String {
                let k = ld.matchKey(s)
                return k.hasSuffix("s") ? String(k.dropLast()) : k
            }
            guard stem(base) == stem(found.name) else { return nil }
            let trackKey = ld.matchKey(def)
            let trackWords = trackKey.split(separator: " ").map(String.init)
            let fits: Bool
            if let gear {
                let gk = ld.matchKey(gear)
                let isBarbell = gk == "barbell" &&
                    ld.gear["machine"]?.firstMatch(in: trackKey, range: NSRange(trackKey.startIndex..., in: trackKey)) == nil &&
                    ld.gear["pair"]?.firstMatch(in: trackKey, range: NSRange(trackKey.startIndex..., in: trackKey)) == nil
                fits = gk.split(separator: " ").allSatisfy { trackWords.contains(String($0)) } || isBarbell
            } else {
                fits = true
            }
            return fits ? known[ld.exerciseKey(def)] : nil
        }

        let parenRegex = try! NSRegularExpression(pattern: #"^(.+?)\s*\(([^)]+)\)$"#)
        return { name in
            if let hit = known[ld.exerciseKey(name)] { return hit }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            var base = trimmed
            var gear: String? = nil
            if let m = parenRegex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let r1 = Range(m.range(at: 1), in: trimmed),
               let r2 = Range(m.range(at: 2), in: trimmed) {
                base = String(trimmed[r1])
                gear = String(trimmed[r2])
                let options = ["\(gear!) \(base)", "\(base) \(gear!)", base]
                for opt in options {
                    if let hit = known[ld.exerciseKey(opt)], liftId(hit) == liftId(name) {
                        return hit
                    }
                }
            }
            return plain(name) ?? bare(name, base: base, gear: gear)
        }
    }

    static func nameImported(_ sessions: [Session], to: [String: String?]) -> [Session] {
        sessions.map { session in
            var order: [String] = []
            var map: [String: Exercise] = [:]
            for ex in session.exercises {
                let name = (to[ex.name] ?? nil) ?? ex.name
                let low = LiftDetection.shared.exerciseKey(name)
                if var same = map[low] {
                    same.sets = Array((same.sets + ex.sets).prefix(Limits.sets))
                    map[low] = same
                } else {
                    var copy = ex; copy.name = name
                    order.append(low)
                    map[low] = copy
                }
            }
            var s = session
            s.exercises = order.compactMap { map[$0] }
            return s
        }
    }

    static func importCsv(text: String, existing: Training, unit: WeightUnit, library: [String]) throws -> CsvImportResult {
        let parsed = readCsv(text)
        guard let head = parsed.first else { throw TrackError.message("This file is empty.") }
        let rows = Array(parsed.dropFirst())
        let thousands = delimiterOf(text.trimmingCharacters(in: .whitespacesAndNewlines)) == "," &&
            rows.contains { $0.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).range(of: #"^\d+\.\d+$"#, options: .regularExpression) != nil } }

        let colNames = head.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        func col(_ opts: String...) -> Int {
            for o in opts { if let i = colNames.firstIndex(of: o) { return i } }
            return -1
        }
        let hevy = col("exercise_title") >= 0
        let app: ImportApp = hevy ? .hevy : .strong
        let idxTime = hevy ? col("start_time") : col("date")
        let idxEnd = hevy ? col("end_time") : -1
        let idxWorkout = hevy ? col("title") : col("workout name")
        let idxExercise = hevy ? col("exercise_title") : col("exercise name")
        let idxKind = hevy ? col("set_type") : col("set order")
        let idxKg = hevy ? col("weight_kg") : col("weight (kg)")
        let idxLb = hevy ? col("weight_lbs", "weight_lb") : col("weight (lbs)", "weight (lb)")
        let idxWeight = hevy ? -1 : col("weight")
        let idxUnit = hevy ? -1 : col("weight unit", "unit")
        let idxReps = col("reps")
        let idxRpe = col("rpe")
        let idxNumber = hevy ? -1 : col("workout #")
        let idxDuration = hevy ? -1 : col("duration (sec)", "duration", "workout duration")

        if idxTime < 0 || idxWorkout < 0 || idxExercise < 0 || idxReps < 0 || (idxKg < 0 && idxLb < 0 && idxWeight < 0) {
            throw TrackError.message("Not supported yet.")
        }

        final class Draft {
            let name: String
            let startedAt: Int64
            let finishedAt: Int64
            var exOrder: [String] = []
            var exercises: [String: (name: String, sets: [(kg: Double, reps: Int, rir: Int)])] = [:]
            init(name: String, startedAt: Int64, finishedAt: Int64) {
                self.name = name; self.startedAt = startedAt; self.finishedAt = finishedAt
            }
        }

        var draftOrder: [String] = []
        var drafts: [String: Draft] = [:]
        var bad = 0
        var undated = 0

        for row in rows {
            func cell(_ idx: Int) -> String {
                idx >= 0 && idx < row.count ? row[idx].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            }
            let kind = cell(idxKind).lowercased()
            if kind == "rest timer" || kind == "note" || kind == "w" || kind == "warmup" || kind == "warm-up" { continue }
            let startedAt = parseTime(cell(idxTime))
            let workout = clip(cell(idxWorkout)).isEmpty ? untitled : clip(cell(idxWorkout))
            let exercise = clip(cell(idxExercise))
            let repsNum = parseNumber(cell(idxReps), thousands: thousands)
            let pounds = idxLb >= 0 ? parseNumber(cell(idxLb), thousands: thousands) : nil
            let plain = idxWeight >= 0 ? parseNumber(cell(idxWeight), thousands: thousands) : nil
            let unitCell = cell(idxUnit).lowercased()
            let plainUnit: WeightUnit = (unitCell == "lb" || unitCell == "lbs") ? .lb : ((unitCell == "kg" || unitCell == "kgs") ? .kg : unit)
            let kg: Double?
            if idxKg >= 0 && !cell(idxKg).isEmpty {
                kg = parseNumber(cell(idxKg), thousands: thousands)
            } else if let pounds {
                kg = pounds / Limits.lbPerKg
            } else if let plain {
                kg = plainUnit == .lb ? plain / Limits.lbPerKg : plain
            } else {
                kg = 0
            }
            if startedAt == nil { undated += 1 }
            guard let startedAt, !workout.isEmpty, !exercise.isEmpty, let kg else { bad += 1; continue }
            guard let repsNum, repsNum > 0, repsNum.rounded() == repsNum, repsNum <= Double(Limits.reps), kg <= Limits.kg else { continue }
            let reps = Int(repsNum)
            let rpe = parseNumber(cell(idxRpe), thousands: thousands)
            let rir: Int = (rpe == nil || rpe! > 10) ? defaultRir : min(Limits.rir, max(0, Int((10 - rpe!).rounded())))

            let id = (idxNumber >= 0 && !cell(idxNumber).isEmpty) ? "#\(cell(idxNumber))" : sessionKey(startedAt: startedAt, name: workout)
            let draft: Draft
            if let existingDraft = drafts[id] {
                draft = existingDraft
            } else {
                let end = parseTime(cell(idxEnd))
                let secs = idxDuration >= 0 ? parseDuration(cell(idxDuration)) : nil
                let finishedAt: Int64 = (end != nil && end! >= startedAt) ? end! : (secs != nil ? startedAt + Int64(secs!) * 1000 : startedAt)
                draft = Draft(name: workout, startedAt: startedAt, finishedAt: finishedAt)
                draftOrder.append(id)
                drafts[id] = draft
            }
            let named = exercise.lowercased()
            if draft.exercises[named] == nil {
                draft.exOrder.append(named)
                draft.exercises[named] = (exercise, [])
            }
            draft.exercises[named]!.sets.append((kg, reps, rir))
        }

        var known = Set(existing.sessions.map { sessionKey(startedAt: $0.startedAt, name: $0.name) })
        let splitMap = Dictionary(existing.splits.map { ($0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), $0.id) }, uniquingKeysWith: { first, _ in first })
        var skipped = 0, capped = 0
        var sessions: [Session] = []

        let sortedDrafts = draftOrder.compactMap { drafts[$0] }.sorted { $0.startedAt > $1.startedAt }
        for draft in sortedDrafts {
            let k = sessionKey(startedAt: draft.startedAt, name: draft.name)
            if known.contains(k) { skipped += 1; continue }
            known.insert(k)
            var trimmed = false
            let exercises: [Exercise] = draft.exOrder.compactMap { key in
                guard let entry = draft.exercises[key], !entry.sets.isEmpty else { return nil }
                if entry.sets.count > Limits.sets { trimmed = true }
                return Exercise(
                    id: newId(),
                    name: entry.name,
                    sets: Array(entry.sets.prefix(Limits.sets)).map { TrainingSet(id: newId(), kg: $0.kg, reps: $0.reps, rir: $0.rir, done: true) }
                )
            }
            if exercises.isEmpty { continue }
            if exercises.count > Limits.exercises { trimmed = true }
            if trimmed { capped += 1 }
            let splitId = splitMap[draft.name.lowercased()] ?? "imported:\(draft.name)"
            sessions.append(Session(
                id: newId(),
                splitId: splitId,
                name: draft.name,
                exercises: Array(exercises.prefix(Limits.exercises)),
                startedAt: draft.startedAt,
                finishedAt: draft.finishedAt,
                from: app
            ))
        }

        if sessions.isEmpty && skipped == 0 {
            throw TrackError.message(undated > 0 && drafts.isEmpty ? "Can’t read the dates in this \(app.rawValue) file." : "No workouts found in this \(app.rawValue) file.")
        }

        var counts: [String: Int] = [:]
        for s in sessions {
            for ex in s.exercises { counts[ex.name, default: 0] += ex.sets.count }
        }
        let matcher = nameMatcher(library: library)
        let names = counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { CsvImportName(name: $0.key, sets: $0.value, to: matcher($0.key)) }
        let times = sessions.map(\.startedAt)
        let range: (Int64, Int64) = times.isEmpty ? (0, 0) : (times.min()!, times.max()!)
        let asksUnit: WeightUnit? = (idxWeight >= 0 && idxKg < 0 && idxLb < 0 && idxUnit < 0) ? unit : nil

        return CsvImportResult(
            app: app,
            sessions: sessions,
            skipped: skipped,
            capped: capped,
            bad: bad,
            sets: counts.values.reduce(0, +),
            unit: asksUnit,
            range: range,
            names: names
        )
    }

    static func addImported(existing: [Session], imported: [Session]) -> [Session] {
        let known = Set(existing.map { sessionKey(startedAt: $0.startedAt, name: $0.name) })
        let fresh = imported.filter { !known.contains(sessionKey(startedAt: $0.startedAt, name: $0.name)) }
        return newestFirst(existing + fresh)
    }

    static func newestFirst(_ sessions: [Session]) -> [Session] {
        sessions.sorted { ($0.finishedAt ?? $0.startedAt) > ($1.finishedAt ?? $1.startedAt) }
    }
}
