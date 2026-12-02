import Foundation

enum Backup {
    static func parse(_ data: Data) throws -> Training {
        let decoded: Training
        do {
            decoded = try JSONDecoder().decode(Training.self, from: data)
        } catch {
            throw TrackError.message("This file is not a valid Track backup.")
        }
        do {
            try validateTraining(decoded)
        } catch {
            throw TrackError.message("This file is not a valid Track backup.")
        }
        return Metrics.prepareTraining(decoded)
    }

    static func parse(_ text: String) throws -> Training {
        guard let data = text.data(using: .utf8) else {
            throw TrackError.message("This file is not a valid Track backup.")
        }
        return try parse(data)
    }

    static func addFromBackup(here: Training, backup: Training) throws -> Training {
        let m = Metrics.prepareTraining(merged(here: here, backup: backup))
        try validateTraining(m)
        return m
    }

    static func backupAdds(here: Training, backup: Training) -> (sessions: Int, splits: Int) {
        let both = merged(here: here, backup: backup)
        return (both.sessions.count - here.sessions.count, both.splits.count - here.splits.count)
    }

    private static func merged(here: Training, backup: Training) -> Training {
        var ids = Set(here.splits.map(\.id) + here.sessions.map(\.id))
        if let active = here.active { ids.insert(active.id) }
        var splits = here.splits
        for split in backup.splits {
            if splits.count >= Limits.splits { break }
            if !ids.contains(split.id) && TrainingEngine.splitNameTaken(splits, name: split.name) == nil {
                splits.append(split)
            }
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
        return next
    }
}
