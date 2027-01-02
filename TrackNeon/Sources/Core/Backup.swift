import Foundation

enum Backup {
    /// Reads a picked file. Slow with a long history: keep it off the main thread.
    static func read(_ url: URL) throws -> Training {
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        try Limits.checkFileSize(url)
        return try parse(Data(contentsOf: url))
    }

    static func parse(_ data: Data) throws -> Training {
        let jsonData: Data
        if let decompressed = try? (data as NSData).decompressed(using: .lzfse) as Data,
           (try? JSONDecoder().decode(Training.self, from: data)) == nil {
            jsonData = decompressed
        } else {
            jsonData = data
        }
        let decoded: Training
        do {
            decoded = try decodeTraining(jsonData)
            try validateTraining(decoded)
        } catch let err as TrackError {
            throw err
        } catch {
            throw TrackError.message("This file is not a valid Track backup.")
        }
        return Metrics.prepareTraining(decoded)
    }

    /// Reads a normal backup, the `{"live", "sessions"}` bundle TrackStore sets aside when its split files
    /// can't be read, or a bare sessions array, so "Export unreadable data" can always be restored in-app.
    private static func decodeTraining(_ json: Data) throws -> Training {
        if let full = try? JSONDecoder().decode(Training.self, from: json) { return full }
        let root = try JSONSerialization.jsonObject(with: json)
        let live: [String: Any]?
        let sessions: [Any]?
        if let bundle = root as? [String: Any], bundle["live"] != nil || bundle["sessions"] != nil {
            // A full backup (carries `version`) that failed decode is malformed — never downgrade it to sessions-only.
            guard bundle["version"] == nil else {
                throw TrackError.message("This file is not a valid Track backup.")
            }
            live = bundle["live"] as? [String: Any]
            sessions = bundle["sessions"] as? [Any]
        } else {
            // The app's own live file, renamed aside when there was no room for a copy: all but the sessions.
            live = (root as? [String: Any]).flatMap { $0["splits"] != nil && $0["settings"] != nil ? $0 : nil }
            sessions = root as? [Any]
        }
        guard live != nil || sessions != nil else { throw TrackError.message("This file is not a valid Track backup.") }
        // Either half may be the damaged part: fill what's missing from an empty state.
        let base = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Training.initial)) as? [String: Any] ?? [:]
        var merged = base.merging(live ?? [:]) { _, fromLive in fromLive }
        merged["sessions"] = sessions ?? []
        var training = try JSONDecoder().decode(Training.self, from: JSONSerialization.data(withJSONObject: merged))
        // Same crash recovery as TrackStore load: a finished workout already in history is no longer active.
        if let act = training.active, training.sessions.contains(where: { $0.id == act.id }) {
            training.active = nil
        }
        return training
    }

    static func addFromBackup(here: Training, backup: Training) throws -> Training {
        var m = Metrics.prepareTraining(merged(here: here, backup: backup).training)
        m.sessions = Metrics.awardMissedQuests(m.sessions)
        try validateTraining(m)
        return m
    }

    static func backupAdds(here: Training, backup: Training) -> (sessions: Int, splits: Int, leftOut: Int) {
        let (both, leftOut) = merged(here: here, backup: backup)
        return (both.sessions.count - here.sessions.count, both.splits.count - here.splits.count, leftOut)
    }

    static func addedMessage(leftOut: Int) -> String {
        leftOut == 0 ? "Backup added." : "Backup added. \(Format.plural(leftOut, "split")) left out, \(Limits.splits) is the limit."
    }

    /// All its workouts, and its splits up to Track's limit.
    private static func merged(here: Training, backup: Training) -> (training: Training, leftOut: Int) {
        var ids = Set(here.splits.map(\.id) + here.sessions.map(\.id))
        if let active = here.active { ids.insert(active.id) }
        var splits = here.splits, leftOut = 0
        for split in backup.splits where !ids.contains(split.id) && TrainingEngine.splitNameTaken(splits, name: split.name) == nil {
            if splits.count < Limits.splits { splits.append(split) } else { leftOut += 1 }
        }
        let splitIdSet = Set(splits.map(\.id))
        func named(_ id: String) -> String? {
            guard let name = backup.splits.first(where: { $0.id == id })?.name.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
            return splits.first(where: { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame })?.id
        }
        let freshSessions: [Session] = backup.sessions.filter { !ids.contains($0.id) }.map { session in
            if splitIdSet.contains(session.splitId) { return session }
            var copy = session
            if let mapped = named(session.splitId) { copy.splitId = mapped }
            return copy
        }
        let sessions = CsvImport.addImported(existing: here.sessions, imported: freshSessions)
        var next = here
        next.splits = splits
        next.sessions = sessions
        next.settings.notes = filled(here.settings.notes, from: backup.settings.notes)
        next.settings.lifts = filled(here.settings.lifts, from: backup.settings.lifts)
        next.settings.steps = filled(here.settings.steps, from: backup.settings.steps)
        return (next, leftOut)
    }

    /// What is kept per exercise: mine stays, theirs fills the exercises I have nothing for.
    private static func filled<Value>(_ mine: [String: Value]?, from theirs: [String: Value]?) -> [String: Value]? {
        let taken = Set((mine ?? [:]).keys.map(LiftDetection.shared.exerciseKey))
        let missing = (theirs ?? [:]).filter { !taken.contains(LiftDetection.shared.exerciseKey($0.key)) }
        let all = (mine ?? [:]).merging(missing) { mine, _ in mine }
        return all.isEmpty ? nil : all
    }

    static func encodeSplit(_ split: Split) -> String {
        var lines = ["Track Split: \(split.name)"]
        for ex in split.exercises {
            let count = max(1, Sets.setCount(ex.sets))
            let mode = Sets.sidesMode(ex)
            let tag = mode == .left ? " (L)" : (mode == .right ? " (R)" : "")
            lines.append("- \(ex.name) · \(count)\(tag)")
        }
        return lines.joined(separator: "\n")
    }

    static func parseSharedSplit(_ raw: String) throws -> Split {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let head = lines.first, head.lowercased().hasPrefix("track split:") else {
            throw TrackError.message("That doesn’t look like a Track split")
        }
        let name = String(head.dropFirst("track split:".count).trimmingCharacters(in: .whitespacesAndNewlines).prefix(Limits.name))
        guard !name.isEmpty else { throw TrackError.message("Split needs a name") }

        var exercises: [Exercise] = []
        for line in lines.dropFirst() {
            guard exercises.count < Limits.exercises else {
                throw TrackError.message("Split has too many exercises")
            }
            let body: String
            if line.hasPrefix("- ") { body = String(line.dropFirst(2)) }
            else if line.hasPrefix("• ") { body = String(line.dropFirst(2)) }
            else { throw TrackError.message("That doesn’t look like a Track split") }

            var rest = body.trimmingCharacters(in: .whitespacesAndNewlines)
            var explicitSide: Side?
            if rest.lowercased().hasSuffix(" (l)") {
                explicitSide = .left
                rest = String(rest.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if rest.lowercased().hasSuffix(" (r)") {
                explicitSide = .right
                rest = String(rest.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let exNameRaw: String
            let setCount: Int
            if rest.hasSuffix("·") {
                throw TrackError.message("That doesn’t look like a Track split")
            }
            if let sep = rest.range(of: " · ", options: .backwards) {
                exNameRaw = String(rest[..<sep.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let countStr = String(rest[sep.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let parsed = Int(countStr), parsed >= 1 && parsed <= Limits.sets else {
                    throw TrackError.message("That doesn’t look like a Track split")
                }
                setCount = parsed
            } else {
                exNameRaw = rest
                setCount = 3
            }

            let exName = String(exNameRaw.prefix(Limits.name))
            guard !exName.isEmpty else { throw TrackError.message("That doesn’t look like a Track split") }

            var sets: [TrainingSet] = []
            if let first = explicitSide ?? Sets.firstSide(exName) {
                for _ in 0..<setCount {
                    sets.append(TrainingSet(side: first))
                    sets.append(TrainingSet(side: first.other))
                }
            } else {
                for _ in 0..<setCount { sets.append(TrainingSet(side: nil)) }
            }
            exercises.append(Exercise(name: exName, sets: sets))
        }
        return Split(name: name, exercises: exercises)
    }

    static func uniqueSplitName(_ base: String, existing: [Split]) -> String {
        let trimmed = String(base.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Limits.name))
        if TrainingEngine.splitNameTaken(existing, name: trimmed) == nil { return trimmed }
        for n in 2...999 {
            let suffix = " (\(n))"
            let head = String(trimmed.prefix(max(1, Limits.name - suffix.count)))
            let candidate = head + suffix
            if TrainingEngine.splitNameTaken(existing, name: candidate) == nil { return candidate }
        }
        let tag = " (\(UUID().uuidString.prefix(4).lowercased()))"
        return String(trimmed.prefix(max(1, Limits.name - tag.count))) + tag
    }
}
