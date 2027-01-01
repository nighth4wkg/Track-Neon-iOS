import Foundation

struct StoreChange: OptionSet {
    let rawValue: Int
    static let splits   = StoreChange(rawValue: 1 << 0)
    static let sessions = StoreChange(rawValue: 1 << 1)
    static let active   = StoreChange(rawValue: 1 << 2)
    static let settings = StoreChange(rawValue: 1 << 3)
    static let rest     = StoreChange(rawValue: 1 << 4)
    static let all: StoreChange = [.splits, .sessions, .active, .settings, .rest]
}

@MainActor
final class TrackStore {
    static let shared = TrackStore()

    private(set) var state: Training = .initial
    private(set) var hasUnreadableCopy: Bool = false
    private(set) var storageError: String? = nil
    private var savedRealState: Training?
    var isDemoMode: Bool { savedRealState != nil }

    /// Lightweight live state stored separately from completed session history
    /// so tapping sets during a workout never re-encodes or re-compresses years of past workouts.
    private struct LiveSnapshot: Codable {
        var version: Int
        var splits: [Split]
        var questVersion: Int
        var active: Session?
        var settings: Settings
        var restUntil: Int64?
        var editedAt: Int64?
    }

    private let ioQueue = DispatchQueue(label: "com.neon.trackios.storage", qos: .utility)
    private let liveFileURL: URL
    private let sessionsFileURL: URL
    private let fileURL: URL
    private let legacyFileURL: URL
    private let unreadableURL: URL
    /// The saved files exist but could not be opened, so nothing may be written over them yet.
    private var waitsForFiles = false
    private var saveWorkItem: DispatchWorkItem?
    private var sessionsRevision: UInt64 = 0
    var currentSessionsRevision: Int { Int(sessionsRevision) }
    private var persistedSessionsRevision: UInt64 = 0
    private var observers: [UUID: (mask: StoreChange, handler: (StoreChange) -> Void)] = [:]

    private convenience init() {
        let hidden = URL.applicationSupportDirectory.appendingPathComponent("Track")
        self.init(directory: Self.moveData(from: .documentsDirectory, to: hidden), ignoreLaunchArgs: false)
    }

    /// The Files app shows Documents, so the live data moves out of it. Returns the folder that holds the data now.
    /// Each move is a rename: whole or not at all, and it needs no free space. Stopped halfway, the next start
    /// moves the rest. If one can't move, all go back, so the data is never split over two folders.
    nonisolated static func moveData(from old: URL, to new: URL) -> URL {
        let fm = FileManager.default
        func names(in folder: URL) throws -> [String] {
            try fm.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("track-neon-") }
        }
        func move(_ name: String, from: URL, to: URL) throws {
            let target = to.appendingPathComponent(name)
            guard !fm.fileExists(atPath: target.path) else { return } // never over a file that is already there
            try fm.moveItem(at: from.appendingPathComponent(name), to: target)
        }
        do {
            try fm.createDirectory(at: new, withIntermediateDirectories: true)
            for name in try names(in: old) { try move(name, from: old, to: new) }
            return new
        } catch {
            for name in (try? names(in: new)) ?? [] { try? move(name, from: new, to: old) }
            // Some may be stuck in the new folder: the app opens the one that holds the history.
            func holdsHistory(_ folder: URL) -> Bool {
                ["track-neon-sessions.lzfse", "track-neon-data.lzfse", "track-neon-data.json"]
                    .contains { fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
            }
            return holdsHistory(new) && !holdsHistory(old) ? new : old
        }
    }

    init(directory: URL, ignoreLaunchArgs: Bool = true) {
        self.liveFileURL = directory.appendingPathComponent("track-neon-live.lzfse")
        self.sessionsFileURL = directory.appendingPathComponent("track-neon-sessions.lzfse")
        self.fileURL = directory.appendingPathComponent("track-neon-data.lzfse")
        self.legacyFileURL = directory.appendingPathComponent("track-neon-data.json")
        self.unreadableURL = directory.appendingPathComponent("track-neon-unreadable.json")
        loadInitial(ignoreLaunchArgs: ignoreLaunchArgs)
    }

    /// Subscribes only to the slices in `mask`, preventing unrelated screens from waking up.
    @discardableResult
    func observe(_ mask: StoreChange, handler: @escaping (StoreChange) -> Void) -> UUID {
        let id = UUID()
        observers[id] = (mask, handler)
        return id
    }

    func removeObserver(_ id: UUID) {
        observers.removeValue(forKey: id)
    }

    nonisolated static func detachObserver(_ id: UUID) {
        Task { @MainActor in
            TrackStore.shared.removeObserver(id)
        }
    }

    private func notify(_ change: StoreChange) {
        for (_, entry) in observers where !entry.mask.intersection(change).isEmpty {
            entry.handler(change)
        }
    }

    private func isTestLaunch() -> Bool {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-demoData") || args.contains("-emptyData")
        #else
        return false
        #endif
    }

    private struct FileUnread: Error {}

    private func read(_ url: URL) throws -> Data {
        do { return try Data(contentsOf: url) } catch { throw FileUnread() }
    }

    /// Second try once the app is on screen: the phone may have been locked, or busy, the first time.
    @discardableResult
    func reloadIfWaiting() -> Bool {
        guard waitsForFiles, !isDemoMode else { return false }
        waitsForFiles = false
        loadInitial(ignoreLaunchArgs: true, lastTry: true)
        notify(.all)
        return true
    }

    private func loadInitial(ignoreLaunchArgs: Bool = false, lastTry: Bool = false) {
        #if DEBUG
        if !ignoreLaunchArgs {
            let args = ProcessInfo.processInfo.arguments
            if let idx = args.firstIndex(of: "-demoData"), idx + 1 < args.count {
                let path = args[idx + 1]
                if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                   let demo = try? decodeAndShiftDemo(data) {
                    state = Metrics.prepareTraining(demo)
                    return
                }
            }
            if args.contains("-emptyData") {
                state = .initial
                return
            }
        }
        #endif
        hasUnreadableCopy = keptCopyExists
        let fm = FileManager.default
        let hasLive = fm.fileExists(atPath: liveFileURL.path)
        let hasSessions = fm.fileExists(atPath: sessionsFileURL.path)
        if hasLive || hasSessions {
            // If sessions file is missing while a legacy single-file backup still exists, recover from legacy instead of wiping history.
            if hasSessions || (!fm.fileExists(atPath: fileURL.path) && !fm.fileExists(atPath: legacyFileURL.path)) {
                do {
                    let live: LiveSnapshot
                    if hasLive {
                        let liveRaw = try read(liveFileURL)
                        let liveJson = try (liveRaw as NSData).decompressed(using: .lzfse) as Data
                        live = try JSONDecoder().decode(LiveSnapshot.self, from: liveJson)
                    } else {
                        let empty = Training.initial
                        live = LiveSnapshot(version: empty.version, splits: empty.splits, questVersion: empty.questVersion, active: nil, settings: empty.settings, restUntil: nil, editedAt: nil)
                    }
                    let sessions: [Session]
                    if hasSessions {
                        let sRaw = try read(sessionsFileURL)
                        let sJson = try (sRaw as NSData).decompressed(using: .lzfse) as Data
                        sessions = try HistoryReader.sessions(from: sJson)
                    } else {
                        sessions = []
                    }
                    // Crash recovery: if a crash happened between writing sessions and live after finishing a workout,
                    // the finished workout is already safely in `sessions`, so drop the duplicate `active`.
                    var active = live.active
                    var recoveredCrash = !hasLive
                    if let act = active, sessions.contains(where: { $0.id == act.id }) {
                        active = nil
                        recoveredCrash = true
                    }
                    let decoded = Training(
                        version: live.version,
                        splits: live.splits,
                        sessions: sessions,
                        questVersion: live.questVersion,
                        active: active,
                        settings: live.settings,
                        restUntil: live.restUntil,
                        editedAt: live.editedAt
                    )
                    try validateTraining(decoded)
                    state = Metrics.prepareTraining(decoded)
                    if recoveredCrash { scheduleSave(state) }
                    return
                } catch is FileUnread where !lastTry {
                    waitsForFiles = true
                    return
                } catch {
                    quarantineSplitUnreadable()
                    return
                }
            }
        }

        let sourceURL: URL
        let isCompressed: Bool
        if fm.fileExists(atPath: fileURL.path) {
            sourceURL = fileURL
            isCompressed = true
        } else if fm.fileExists(atPath: legacyFileURL.path) {
            sourceURL = legacyFileURL
            isCompressed = false
        } else {
            state = .initial
            return
        }
        do {
            let raw = try read(sourceURL)
            let data: Data = isCompressed ? (try (raw as NSData).decompressed(using: .lzfse) as Data) : raw
            let decoded = try JSONDecoder().decode(Training.self, from: data)
            try validateTraining(decoded)
            state = Metrics.prepareTraining(decoded)
            // Seamlessly migrate single-file storage into split live + sessions LZFSE files
            sessionsRevision += 1
            scheduleSave(state)
        } catch is FileUnread where !lastTry {
            waitsForFiles = true
        } catch {
            quarantineUnreadable(sourceURL: sourceURL, isCompressed: isCompressed)
        }
    }

    /// Quarantines BOTH `liveFileURL` and `sessionsFileURL` together into a single readable JSON backup
    /// so neither file is ever orphaned or overwritten by a subsequent save.
    private func quarantineSplitUnreadable() {
        func readableJSONObject(from url: URL) -> Any? {
            guard let raw = try? Data(contentsOf: url) else { return nil }
            let bytes = (try? (raw as NSData).decompressed(using: .lzfse) as Data) ?? raw
            if let obj = try? JSONSerialization.jsonObject(with: bytes) { return obj }
            return String(data: bytes, encoding: .utf8) ?? bytes.base64EncodedString()
        }
        var bundle: [String: Any] = [:]
        let liveObj = readableJSONObject(from: liveFileURL)
        let sessObj = readableJSONObject(from: sessionsFileURL)
        if let liveObj { bundle["live"] = liveObj }
        if let sessObj { bundle["sessions"] = sessObj }

        let destURL: URL = !hasUnreadableCopy
            ? unreadableURL
            : liveFileURL.deletingLastPathComponent().appendingPathComponent("track-neon-unreadable-\(nowMs()).json")
        var copied = false
        if !bundle.isEmpty, let data = try? JSONSerialization.data(withJSONObject: bundle, options: [.prettyPrinted, .sortedKeys]) {
            copied = (try? data.write(to: destURL, options: .atomic)) != nil
        }
        // Only delete an original if its own contents made it into the quarantine bundle; otherwise rename aside.
        setAside(liveFileURL, copied: copied && liveObj != nil)
        setAside(sessionsFileURL, copied: copied && sessObj != nil)
        hasUnreadableCopy = keptCopyExists
        storageError = "Unreadable data is in Settings."
        state = .initial
    }

    private func quarantineUnreadable(sourceURL: URL, isCompressed: Bool) {
        // Quarantine unreadable copy as readable JSON when LZFSE-valid, so Export unreadable data is always inspectable.
        let rawBytes = try? Data(contentsOf: sourceURL)
        let readableBytes: Data? = isCompressed
            ? (rawBytes.flatMap { try? ($0 as NSData).decompressed(using: .lzfse) as Data } ?? rawBytes)
            : rawBytes
        let destURL: URL
        if !hasUnreadableCopy {
            destURL = unreadableURL
        } else {
            destURL = sourceURL.deletingLastPathComponent().appendingPathComponent("track-neon-unreadable-\(nowMs()).json")
        }
        let copied = readableBytes.map { (try? $0.write(to: destURL, options: .atomic)) != nil } ?? false
        if copied {
            try? FileManager.default.removeItem(at: sourceURL)
        } else {
            try? FileManager.default.moveItem(at: sourceURL, to: destURL)
        }
        hasUnreadableCopy = keptCopyExists
        storageError = "Unreadable data is in Settings."
        state = .initial
    }

    /// The readable copy, or an original renamed aside when the phone had no room for a copy.
    private var keptCopyExists: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: unreadableURL.path) ||
            ((try? fm.contentsOfDirectory(atPath: unreadableURL.deletingLastPathComponent().path)) ?? [])
                .contains { $0.hasPrefix("track-neon-unreadable-") }
    }

    /// Deletes an original only once its readable copy is on disk; otherwise renames it aside
    /// (a rename needs no free space) so the next save can never overwrite it.
    private func setAside(_ url: URL, copied: Bool) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        if copied {
            try? fm.removeItem(at: url)
        } else {
            let kept = url.deletingLastPathComponent().appendingPathComponent("track-neon-unreadable-\(nowMs())-\(url.lastPathComponent)")
            try? fm.moveItem(at: url, to: kept)
        }
    }

    private func decodeAndShiftDemo(_ data: Data) throws -> Training {
        guard var jsonStr = String(data: data, encoding: .utf8) else { throw TrackError.message("Invalid demo data") }
        // Shift all timestamps (> 1e12) so the latest finishedAt lands 1 day ago, matching the prototype demo.
        let regex = try NSRegularExpression(pattern: #"\b(1\d{12})\b"#)
        let matches = regex.matches(in: jsonStr, range: NSRange(jsonStr.startIndex..., in: jsonStr))
        let nums = matches.compactMap { m -> Int64? in
            guard let r = Range(m.range(at: 1), in: jsonStr) else { return nil }
            return Int64(jsonStr[r])
        }
        if let maxTs = nums.max() {
            let targetLatest = nowMs() - 86_400_000
            let delta = targetLatest - maxTs
            for m in matches.reversed() {
                if let r = Range(m.range(at: 1), in: jsonStr), let v = Int64(jsonStr[r]) {
                    jsonStr.replaceSubrange(r, with: String(v + delta))
                }
            }
        }
        let shifted = Data(jsonStr.utf8)
        return try JSONDecoder().decode(Training.self, from: shifted)
    }

    func commit(_ update: (Training) -> Training) {
        let current = state
        var updated = TrainingEngine.stampLogged(update(current), after: current)
        updated.editedAt = nowMs()
        let finished = current.active != nil && updated.active == nil && updated.sessions.first?.id == current.active?.id
        let synced: Training
        if finished {
            var temp = updated
            temp.active = current.active
            var withRoutine = TrainingEngine.syncRoutine(temp)
            withRoutine.active = nil
            synced = withRoutine
        } else {
            synced = updated
        }
        let sessionsChanged = synced.sessions != current.sessions
        let next = (sessionsChanged || synced.questVersion == 0) ? Metrics.prepareTraining(synced) : synced

        var diff: StoreChange = []
        if next.splits != current.splits { diff.insert(.splits) }
        if sessionsChanged || next.sessions != current.sessions { diff.insert(.sessions) }
        if next.active != current.active { diff.insert(.active) }
        if next.settings != current.settings { diff.insert(.settings) }
        if next.restUntil != current.restUntil { diff.insert(.rest) }

        state = next
        if diff.contains(.sessions) { sessionsRevision += 1 }
        if !diff.isEmpty { notify(diff) }
        scheduleSave(next)
    }

    func beginDemo(_ demo: Training) {
        if savedRealState == nil {
            flushSync()
            savedRealState = state
        }
        state = Metrics.prepareTraining(demo)
        sessionsRevision += 1
        notify(.all)
    }

    func endDemo() {
        guard let real = savedRealState else { return }
        savedRealState = nil
        state = real
        sessionsRevision += 1
        notify(.all)
        reloadIfWaiting()
    }

    private func scheduleSave(_ snapshot: Training) {
        if isTestLaunch() || isDemoMode || waitsForFiles { return }
        saveWorkItem?.cancel()
        let targetRev = sessionsRevision
        let writeSessions = (targetRev > persistedSessionsRevision) || !FileManager.default.fileExists(atPath: sessionsFileURL.path)
        let work = Self.makeSplitSaveWorkItem(
            snapshot: snapshot,
            liveURL: liveFileURL,
            sessionsURL: sessionsFileURL,
            writeSessions: writeSessions,
            legacyURLs: [fileURL, legacyFileURL]
        ) { [weak self] wroteSessions in
            guard let self, wroteSessions else { return }
            self.persistedSessionsRevision = max(self.persistedSessionsRevision, targetRev)
        }
        saveWorkItem = work
        // Coalesce rapid taps (150ms) off the main thread; flushSync() writes immediately on backgrounding.
        ioQueue.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func flushSync() {
        if isTestLaunch() || isDemoMode || waitsForFiles { return }
        saveWorkItem?.cancel()
        saveWorkItem = nil
        let snapshot = state
        let targetRev = sessionsRevision
        let writeSessions = (targetRev > persistedSessionsRevision) || !FileManager.default.fileExists(atPath: sessionsFileURL.path)
        let ok = Self.writeSplitSync(
            on: ioQueue,
            snapshot: snapshot,
            liveURL: liveFileURL,
            sessionsURL: sessionsFileURL,
            writeSessions: writeSessions,
            legacyURLs: [fileURL, legacyFileURL]
        )
        if ok && writeSessions {
            persistedSessionsRevision = max(persistedSessionsRevision, targetRev)
        }
    }

    nonisolated private static let notSaved = "Not saved on this device."

    nonisolated private static func persistSplit(
        snapshot: Training,
        liveURL: URL,
        sessionsURL: URL,
        writeSessions: Bool,
        legacyURLs: [URL]
    ) throws {
        let enc = JSONEncoder()
        let live = LiveSnapshot(
            version: snapshot.version,
            splits: snapshot.splits,
            questVersion: snapshot.questVersion,
            active: snapshot.active,
            settings: snapshot.settings,
            restUntil: snapshot.restUntil,
            editedAt: snapshot.editedAt
        )
        // Write sessions FIRST so a mid-save crash after finishing a workout never clears `active` before history is on disk.
        if writeSessions {
            let sessData = try (enc.encode(snapshot.sessions) as NSData).compressed(using: .lzfse) as Data
            try sessData.write(to: sessionsURL, options: .atomic)
        }
        let liveData = try (enc.encode(live) as NSData).compressed(using: .lzfse) as Data
        try liveData.write(to: liveURL, options: .atomic)
        if FileManager.default.fileExists(atPath: sessionsURL.path) {
            for old in legacyURLs where old != liveURL && old != sessionsURL {
                if FileManager.default.fileExists(atPath: old.path) {
                    try? FileManager.default.removeItem(at: old)
                }
            }
        }
    }

    /// Must stay `nonisolated` so Swift 6 does not attach a `@MainActor` executor assertion to the `ioQueue` closure.
    nonisolated static func makeSplitSaveWorkItem(
        snapshot: Training,
        liveURL: URL,
        sessionsURL: URL,
        writeSessions: Bool,
        legacyURLs: [URL],
        onSuccess: (@MainActor @Sendable (Bool) -> Void)? = nil
    ) -> DispatchWorkItem {
        DispatchWorkItem {
            do {
                try persistSplit(snapshot: snapshot, liveURL: liveURL, sessionsURL: sessionsURL, writeSessions: writeSessions, legacyURLs: legacyURLs)
                Task { @MainActor in
                    if TrackStore.shared.storageError == notSaved {
                        TrackStore.shared.storageError = nil
                    }
                    onSuccess?(writeSessions)
                }
            } catch {
                reportNotSaved()
            }
        }
    }

    nonisolated private static func reportNotSaved() {
        Task { @MainActor in
            TrackStore.shared.storageError = notSaved
            ToastManager.shared.error(notSaved)
        }
    }

    nonisolated private static func writeSplitSync(
        on queue: DispatchQueue,
        snapshot: Training,
        liveURL: URL,
        sessionsURL: URL,
        writeSessions: Bool,
        legacyURLs: [URL]
    ) -> Bool {
        queue.sync {
            do {
                try persistSplit(snapshot: snapshot, liveURL: liveURL, sessionsURL: sessionsURL, writeSessions: writeSessions, legacyURLs: legacyURLs)
                return true
            } catch {
                reportNotSaved()
                return false
            }
        }
    }

    func exportJSONData() -> Data? { try? Self.json(state) }

    nonisolated static func json(_ training: Training) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(training)
    }

    /// Nil while these are not the person's own saved workouts.
    var forBackup: Training? { isTestLaunch() || isDemoMode || waitsForFiles ? nil : state }

    func unreadableFiles() -> [(name: String, data: Data)] {
        var out: [(name: String, data: Data)] = []
        if let main = try? Data(contentsOf: unreadableURL) {
            out.append((unreadableURL.lastPathComponent, main))
        }
        let dir = unreadableURL.deletingLastPathComponent()
        let extras = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("track-neon-unreadable-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for url in extras {
            if let data = try? Data(contentsOf: url) {
                out.append((url.lastPathComponent, data))
            }
        }
        return out
    }

    func removeUnreadable() -> [(URL, Data)]? {
        var kept: [(URL, Data)] = []
        if let data = try? Data(contentsOf: unreadableURL) {
            kept.append((unreadableURL, data))
            try? FileManager.default.removeItem(at: unreadableURL)
        }
        let dir = unreadableURL.deletingLastPathComponent()
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for f in files where f.lastPathComponent.hasPrefix("track-neon-unreadable-") {
                if let data = try? Data(contentsOf: f) {
                    kept.append((f, data))
                    try? FileManager.default.removeItem(at: f)
                }
            }
        }
        hasUnreadableCopy = keptCopyExists
        notify(.settings)
        return kept.isEmpty ? nil : kept
    }

    func restoreUnreadable(_ copies: [(URL, Data)]) -> Bool {
        var restored = false
        for (url, data) in copies {
            if (try? data.write(to: url, options: .atomic)) != nil {
                restored = true
            }
        }
        hasUnreadableCopy = keptCopyExists
        notify(.settings)
        return restored
    }
}
