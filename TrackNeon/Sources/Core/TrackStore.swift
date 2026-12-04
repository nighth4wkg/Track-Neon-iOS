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

    private let ioQueue = DispatchQueue(label: "com.neon.trackios.storage", qos: .utility)
    private let fileURL: URL
    private let legacyFileURL: URL
    private let unreadableURL: URL
    private var saveWorkItem: DispatchWorkItem?
    private var observers: [UUID: (mask: StoreChange, handler: (StoreChange) -> Void)] = [:]

    private convenience init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.init(directory: docs, ignoreLaunchArgs: false)
    }

    init(directory: URL, ignoreLaunchArgs: Bool = true) {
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

    private func loadInitial(ignoreLaunchArgs: Bool = false) {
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
        hasUnreadableCopy = FileManager.default.fileExists(atPath: unreadableURL.path)
        let sourceURL: URL
        let isCompressed: Bool
        if FileManager.default.fileExists(atPath: fileURL.path) {
            sourceURL = fileURL
            isCompressed = true
        } else if FileManager.default.fileExists(atPath: legacyFileURL.path) {
            sourceURL = legacyFileURL
            isCompressed = false
        } else {
            state = .initial
            return
        }
        do {
            let raw = try Data(contentsOf: sourceURL)
            let data: Data
            if isCompressed {
                data = try (raw as NSData).decompressed(using: .lzfse) as Data
            } else {
                data = raw
            }
            let decoded = try JSONDecoder().decode(Training.self, from: data)
            try validateTraining(decoded)
            state = Metrics.prepareTraining(decoded)
            if !isCompressed {
                // Seamlessly migrate legacy plain JSON to LZFSE-compressed file (~85% smaller on disk)
                scheduleSave(state)
            }
        } catch {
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
            if let readableBytes {
                try? readableBytes.write(to: destURL, options: .atomic)
                try? FileManager.default.removeItem(at: sourceURL)
            } else {
                try? FileManager.default.moveItem(at: sourceURL, to: destURL)
            }
            hasUnreadableCopy = FileManager.default.fileExists(atPath: unreadableURL.path)
            storageError = "Kept unreadable data in Settings › Data."
            state = .initial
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
        var updated = update(current)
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
        let next = Metrics.prepareTraining(synced)

        var diff: StoreChange = []
        if next.splits != current.splits { diff.insert(.splits) }
        if next.sessions != current.sessions { diff.insert(.sessions) }
        if next.active != current.active { diff.insert(.active) }
        if next.settings != current.settings { diff.insert(.settings) }
        if next.restUntil != current.restUntil { diff.insert(.rest) }

        state = next
        if !diff.isEmpty { notify(diff) }
        scheduleSave(next)
    }

    private func scheduleSave(_ snapshot: Training) {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-demoData") || args.contains("-emptyData") { return }
        saveWorkItem?.cancel()
        let work = Self.makeSaveWorkItem(snapshot: snapshot, fileURL: fileURL, legacyFileURL: legacyFileURL)
        saveWorkItem = work
        // Coalesce rapid taps (150ms) off the main thread; flushSync() writes immediately on backgrounding.
        ioQueue.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func flushSync() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-demoData") || args.contains("-emptyData") { return }
        saveWorkItem?.cancel()
        saveWorkItem = nil
        let snapshot = state
        let target = fileURL
        let legacy = legacyFileURL
        Self.writeSync(on: ioQueue, snapshot: snapshot, fileURL: target, legacyFileURL: legacy)
    }

    /// Must stay `nonisolated` so Swift 6 does not attach a `@MainActor` executor assertion to the `ioQueue` closure.
    nonisolated static func makeSaveWorkItem(snapshot: Training, fileURL: URL, legacyFileURL: URL) -> DispatchWorkItem {
        DispatchWorkItem {
            do {
                let json = try JSONEncoder().encode(snapshot)
                let compressed = try (json as NSData).compressed(using: .lzfse) as Data
                try compressed.write(to: fileURL, options: .atomic)
                if FileManager.default.fileExists(atPath: legacyFileURL.path) {
                    try? FileManager.default.removeItem(at: legacyFileURL)
                }
            } catch {
                Task { @MainActor in
                    let msg = "Not saved on this device."
                    TrackStore.shared.storageError = msg
                    ToastManager.shared.error(msg)
                }
            }
        }
    }

    nonisolated private static func writeSync(on queue: DispatchQueue, snapshot: Training, fileURL: URL, legacyFileURL: URL) {
        queue.sync {
            if let json = try? JSONEncoder().encode(snapshot),
               let compressed = try? (json as NSData).compressed(using: .lzfse) as Data {
                try? compressed.write(to: fileURL, options: .atomic)
                if FileManager.default.fileExists(atPath: legacyFileURL.path) {
                    try? FileManager.default.removeItem(at: legacyFileURL)
                }
            }
        }
    }

    func exportJSONData() -> Data? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? enc.encode(state)
    }

    func unreadableData() -> Data? {
        try? Data(contentsOf: unreadableURL)
    }

    func removeUnreadable() -> Data? {
        let kept = unreadableData()
        try? FileManager.default.removeItem(at: unreadableURL)
        let dir = unreadableURL.deletingLastPathComponent()
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for f in files where f.lastPathComponent.hasPrefix("track-neon-unreadable-") {
                try? FileManager.default.removeItem(at: f)
            }
        }
        hasUnreadableCopy = false
        notify(.settings)
        return kept
    }

    func restoreUnreadable(_ data: Data) -> Bool {
        do {
            try data.write(to: unreadableURL, options: .atomic)
            hasUnreadableCopy = true
            notify(.settings)
            return true
        } catch {
            return false
        }
    }
}
