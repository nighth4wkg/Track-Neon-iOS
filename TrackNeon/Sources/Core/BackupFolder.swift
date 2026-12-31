import Foundation

/// The files automatic backup keeps in the picked folder. Slow in iCloud: keep it off the main thread.
enum BackupFolder {
    static let keep = 10
    /// Not Export's name: only files with this name are ever deleted.
    static let prefix = "track-auto-"

    static func save(_ data: Data, in folder: URL, now: Date = Date()) throws {
        // A deleted folder can still be reached in the trash, where the copies would be lost.
        guard !folder.pathComponents.contains(".Trash") else { throw CocoaError(.fileNoSuchFile) }
        let file = folder.appendingPathComponent("\(prefix)\(stamp(now)).json")
        try coordinated(file, .forReplacing) {
            try data.write(to: $0, options: .atomic)
            guard try Data(contentsOf: $0) == data else { throw CocoaError(.fileWriteUnknown) }
        }
        // The new copy is safe by now, so an old one that can't be removed is not a failure.
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let copies = all.filter { $0.lastPathComponent.hasPrefix(prefix) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for old in copies.dropLast(keep) where old.lastPathComponent != file.lastPathComponent {
            // A bigger old copy holds more history, as after a reinstall: it stays.
            guard let size = try? FileManager.default.attributesOfItem(atPath: old.path)[.size] as? Int, size <= data.count else { continue }
            try? coordinated(old, .forDeleting) { try FileManager.default.removeItem(at: $0) }
        }
    }

    /// Sorts by time, whatever clock or calendar the phone uses.
    private static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f.string(from: date)
    }

    private static func coordinated(_ url: URL, _ how: NSFileCoordinator.WritingOptions, _ work: (URL) throws -> Void) throws {
        var refused: NSError?
        var failed: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: how, error: &refused) {
            do { try work($0) } catch { failed = error }
        }
        if let problem = refused ?? failed { throw problem }
    }
}
