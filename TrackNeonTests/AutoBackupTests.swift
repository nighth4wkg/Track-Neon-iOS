import XCTest
@testable import TrackNeon

/// The copies in the picked folder.
final class BackupFolderTests: XCTestCase {
    private var folder: URL!
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("backup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

    /// One copy a minute, so all are from the same day.
    private func save(_ text: String, minute: Int) throws {
        try BackupFolder.save(Data(text.utf8), in: folder, now: start.addingTimeInterval(Double(minute) * 60))
    }

    func testKeepsTheTenNewestCopies() throws {
        for i in 0..<13 { try save("copy \(10 + i)", minute: i) }
        let kept = try names().map { try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }
        XCTAssertEqual(kept, (13...22).map { "copy \($0)" })
    }

    func testLeavesOtherFilesAlone() throws {
        let export = "track-backup-2020-01-01.json"
        try Data("x".utf8).write(to: folder.appendingPathComponent(export))
        for i in 0..<12 { try save("copy", minute: i) }
        XCTAssertTrue(try names().contains(export), "Export's own file is never deleted")
        XCTAssertEqual(try names().count, BackupFolder.keep + 1)
    }

    /// After a reinstall the first small copies must not push out the full history.
    func testASmallHistoryNeverPushesOutABigOne() throws {
        for i in 0..<3 { try save("years of workouts \(i)", minute: i) }
        for i in 3..<20 { try save("new", minute: i) }
        let kept = try names().map { try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }
        XCTAssertEqual(kept.filter { $0.hasPrefix("years") }.count, 3)
        XCTAssertEqual(kept.filter { $0 == "new" }.count, BackupFolder.keep)
    }

    func testAFolderThatIsGoneFails() throws {
        try FileManager.default.removeItem(at: folder)
        XCTAssertThrowsError(try save("copy", minute: 0))
        let trash = folder.appendingPathComponent(".Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        XCTAssertThrowsError(try BackupFolder.save(Data("copy".utf8), in: trash), "A folder in the trash counts as gone")
    }

    func testSavedWhen() throws {
        let noon = try XCTUnwrap(Calendar.current.date(bySettingHour: 14, minute: 36, second: 0, of: start))
        let ms = Int64(noon.timeIntervalSince1970 * 1000), day: Int64 = 86_400_000
        XCTAssertTrue(Format.savedWhen(ms, now: ms).hasPrefix("today, "))
        XCTAssertTrue(Format.savedWhen(ms, now: ms).contains(":36"))
        XCTAssertEqual(Format.savedWhen(ms, now: ms + day), "yesterday")
        XCTAssertEqual(Format.savedWhen(ms, now: ms + 3 * day), "3 days ago")
    }
}

// MARK: - Needs the app

@MainActor
final class AutoBackupTests: XCTestCase {
    /// For tests that are not about a stuck save: a Mac that has just started let a small one wait over 20 s (run 53256513351).
    private static let calm = Duration.seconds(120)

    private func training(_ count: Int) -> Training {
        var t = Training.initial
        t.sessions = (0..<count).map { Session(id: "s\($0)", splitId: "", name: "Push", exercises: [
            Exercise(id: "e\($0)", name: "Bench press", sets: [TrainingSet(kg: 60, reps: 8, rir: 2, done: true)]),
        ], startedAt: 1_750_000_000_000 + Int64($0), finishedAt: 1_750_003_600_000 + Int64($0)) }
        return t
    }

    private func newFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("own-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func setUpBackup() throws -> (backup: AutoBackup, folder: URL, defaults: UserDefaults) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picked-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let backup = AutoBackup(defaults: defaults, patience: Self.calm)
        try backup.choose(folder)
        return (backup, folder, defaults)
    }

    func testTheCopyRestoresAndTheFolderIsRemembered() async throws {
        let (backup, folder, defaults) = try setUpBackup()
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(backup.status, "After every workout")
        await backup.save(training(2))?.value
        XCTAssertTrue(backup.status.hasPrefix("Saved today, "), backup.status)
        XCTAssertEqual(backup.folderText, folder.lastPathComponent)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(try Backup.read(XCTUnwrap(files.first)).sessions.map(\.id).sorted(), ["s0", "s1"])
        XCTAssertTrue(AutoBackup(defaults: defaults).status.hasPrefix("Saved today, "), "Still on after the app opens again")
    }

    func testNoWorkoutsSavesNothing() async throws {
        let (backup, folder, _) = try setUpBackup()
        defer { try? FileManager.default.removeItem(at: folder) }
        await backup.save(training(0))?.value
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        XCTAssertFalse(backup.failed)
    }

    func testAFailedSaveSaysSoUntilOneWorks() async throws {
        let (backup, folder, _) = try setUpBackup()
        try FileManager.default.removeItem(at: folder)
        await backup.save(training(1))?.value
        XCTAssertEqual(backup.status, "Last backup failed")
        XCTAssertEqual(backup.folderText, "Choose again")

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try backup.choose(folder)
        await backup.save(training(1))?.value
        XCTAssertFalse(backup.failed)
    }

    /// Seen on the phone, 1.0.267: a new copy on its way to iCloud, and Settings still gave the time of the one before.
    func testTheRowSaysWhenACopyIsOnItsWay() async throws {
        let (backup, folder, _) = try setUpBackup()
        await backup.save(training(1))?.value
        var rows: [String] = []
        backup.onChange = { rows.append(backup.status) }
        await backup.save(training(2))?.value
        XCTAssertEqual(rows.first, "Saving…")
        XCTAssertTrue(rows.last?.hasPrefix("Saved today, ") == true, "\(rows)")

        try FileManager.default.removeItem(at: folder)
        rows = []
        await backup.save(training(3))?.value
        XCTAssertEqual(rows.first, "Saving…")
        XCTAssertEqual(rows.last, "Last backup failed")
    }

    /// A save that took longer than the patience still counts once it is done.
    private func caughtUp(_ backup: AutoBackup) async throws {
        for _ in 0..<1500 where backup.failed { try await Task.sleep(for: .milliseconds(20)) }
    }

    func testAStuckSaveSaysSoAndHoldsNothingBack() async throws {
        let stuck1 = DispatchSemaphore(value: 0)
        let stuck2 = DispatchSemaphore(value: 0)
        defer { stuck1.signal(); stuck2.signal() }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)), own = try newFolder()
        let backup = AutoBackup(defaults: defaults, ownFolder: own, patience: .seconds(2)) { training, bookmark, own in
            if training.sessions.count == 1 { stuck1.wait() }
            if training.sessions.count == 3 { stuck2.wait() }
            return try AutoBackup.write(training, to: bookmark, own: own)
        }
        try backup.choose(own)
        await backup.save(training(1))?.value
        XCTAssertEqual(backup.status, "Last backup failed")
        await backup.save(training(2))?.value
        try await caughtUp(backup)
        XCTAssertTrue(backup.status.hasPrefix("Saved today, "), "The next one gets through: \(backup.status)")

        // Stuck again, then let go: the row catches up by itself.
        await backup.save(training(3))?.value
        XCTAssertEqual(backup.status, "Last backup failed")
        stuck2.signal()
        try await caughtUp(backup)
        XCTAssertTrue(backup.status.hasPrefix("Saved today, "), backup.status)
    }

    /// Seen on the phone, 1.0.267: a workout without a copy. The app can be closed before iCloud is done.
    func testACopyCutOffByClosingTheAppIsMadeAtTheNextOpening() async throws {
        let stuck = DispatchSemaphore(value: 0)
        defer { stuck.signal() }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)), own = try newFolder()
        let closed = AutoBackup(defaults: defaults, ownFolder: own) { training, bookmark, own in
            stuck.wait()
            return (nil, "Track")
        }
        try closed.choose(own)
        closed.save(training(1))
        XCTAssertNil(closed.finishInterrupted(training(1)), "One is already on its way")

        let opened = AutoBackup(defaults: defaults, ownFolder: own, patience: Self.calm)
        XCTAssertNil(opened.finishInterrupted(nil), "The history can't be read yet")
        await opened.finishInterrupted(training(1))?.value
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: own.path).count, 1)
        XCTAssertTrue(opened.status.hasPrefix("Saved today, "), opened.status)
        XCTAssertNil(AutoBackup(defaults: defaults, ownFolder: own).finishInterrupted(training(1)), "Nothing left to do")
    }

    func testTheSwitchStaysOnAfterAnUpdate() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(Data(#"{"folderName":"Test","savedAt":1,"failed":false}"#.utf8), forKey: "track.neon.autoBackup") // as 1.0.267 wrote it
        let backup = AutoBackup(defaults: defaults, ownFolder: try newFolder())
        XCTAssertTrue(backup.isOn)
        XCTAssertNil(backup.finishInterrupted(training(1)))
    }

    func testSwitchedOffWhileSavingStaysOff() async throws {
        let (backup, folder, defaults) = try setUpBackup()
        defer { try? FileManager.default.removeItem(at: folder) }
        let save = backup.save(training(1))
        backup.turnOff()
        await save?.value
        XCTAssertFalse(backup.isOn)
        XCTAssertFalse(AutoBackup(defaults: defaults).isOn)
    }

    func testSwitchingOnSavesInTracksOwnFolder() async throws {
        let own = try newFolder(), defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let backup = AutoBackup(defaults: defaults, ownFolder: own, patience: Self.calm)
        backup.turnOn()
        XCTAssertTrue(backup.isOn)
        XCTAssertEqual(backup.folderText, "Track")
        await backup.save(training(2))?.value
        XCTAssertTrue(backup.status.hasPrefix("Saved today, "), backup.status)
        XCTAssertEqual(backup.folderText, "Track")

        // An update can give the app a new address: the next copy goes there.
        let moved = try newFolder()
        let later = AutoBackup(defaults: defaults, ownFolder: moved, patience: Self.calm)
        XCTAssertEqual(later.folderText, "Track")
        await later.save(training(3))?.value
        XCTAssertFalse(later.failed)
        let files = try FileManager.default.contentsOfDirectory(at: moved, includingPropertiesForKeys: nil)
        XCTAssertEqual(try Backup.read(XCTUnwrap(files.first)).sessions.count, 3)
    }

    func testAnotherFolderAndBackToTracksOwn() async throws {
        let own = try newFolder(), other = try newFolder()
        let backup = AutoBackup(defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)), ownFolder: own, patience: Self.calm)
        backup.turnOn()
        try backup.choose(other)
        XCTAssertEqual(backup.folderText, other.lastPathComponent)
        await backup.save(training(1))?.value
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: other.path).count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: own.path), [])
        try backup.choose(own)
        XCTAssertEqual(backup.folderText, "Track")
    }

    func testOwnFolderSwitchedOffWhileSavingStaysOff() async throws {
        let backup = AutoBackup(defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString)), ownFolder: try newFolder(), patience: Self.calm)
        backup.turnOn()
        let save = backup.save(training(1))
        await Task.yield() // the save has begun
        backup.turnOff()
        await save?.value
        XCTAssertFalse(backup.isOn)
    }

    func testBothFoldersAreInTheFilesApp() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "UIFileSharingEnabled") as? Bool, true)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "LSSupportsOpeningDocumentsInPlace") as? Bool, true)
    }

    /// Workouts saved by an older version are all there after the move, and the new version saves on.
    func testOldWorkoutsSurviveTheMove() throws {
        let old = try newFolder(), new = try newFolder().appendingPathComponent("Track")
        let before = TrackStore(directory: old)
        before.commit { _ in self.training(3) }
        before.flushSync()
        let home = TrackStore.moveData(from: old, to: new)
        XCTAssertEqual(home, new)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: old.path), [], "Nothing of the live data shows in Files")
        let after = TrackStore(directory: home)
        XCTAssertEqual(after.state.sessions.map(\.id), before.state.sessions.map(\.id))
        XCTAssertNil(after.storageError)
    }
}

/// The live data moves out of the folder the Files app shows.
final class MoveDataTests: XCTestCase {
    private var old: URL!, new: URL!
    private let live = "track-neon-live.lzfse", sessions = "track-neon-sessions.lzfse"

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("move-\(UUID().uuidString)")
        old = root.appendingPathComponent("old")
        new = root.appendingPathComponent("support/Track")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: old.appendingPathComponent(sessions).path)
        try? FileManager.default.removeItem(at: old.deletingLastPathComponent())
    }

    private func put(_ text: String, _ name: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    private func contents(_ folder: URL) -> [String: String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Dictionary(uniqueKeysWithValues: names.map { ($0, (try? String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8)) ?? "?") })
    }

    func testMovesOnlyTheLiveData() throws {
        try put("L", live, in: old); try put("S", sessions, in: old)
        try put("B", "track-auto-2026-12-31-120000.json", in: old)
        XCTAssertEqual(TrackStore.moveData(from: old, to: new), new)
        XCTAssertEqual(contents(new), [live: "L", sessions: "S"])
        XCTAssertEqual(contents(old), ["track-auto-2026-12-31-120000.json": "B"])
        XCTAssertEqual(TrackStore.moveData(from: old, to: new), new, "Every later start changes nothing")
        XCTAssertEqual(contents(new), [live: "L", sessions: "S"])
    }

    func testAMoveStoppedHalfwayGoesOn() throws {
        try put("S", sessions, in: new); try put("L", live, in: old)
        XCTAssertEqual(TrackStore.moveData(from: old, to: new), new)
        XCTAssertEqual(contents(new), [live: "L", sessions: "S"])
    }

    func testNeverOverwritesTheDataInUse() throws {
        try put("now", live, in: new); try put("older", live, in: old)
        XCTAssertEqual(TrackStore.moveData(from: old, to: new), new)
        XCTAssertEqual(contents(new), [live: "now"])
        XCTAssertEqual(contents(old), [live: "older"])
    }

    func testAFileThatCannotMoveKeepsAllDataTogether() throws {
        try put("L", live, in: new) // moved by an earlier start
        try put("S", sessions, in: old)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: old.appendingPathComponent(sessions).path)
        XCTAssertEqual(TrackStore.moveData(from: old, to: new), old)
        XCTAssertEqual(contents(old), [live: "L", sessions: "S"])
    }

    func testAnUnreadableOldFolderStillOpensTheHistory() throws {
        try put("L", live, in: new); try put("S", sessions, in: new)
        try FileManager.default.removeItem(at: old)
        XCTAssertEqual(TrackStore.moveData(from: old, to: new), new)
        XCTAssertEqual(contents(new), [live: "L", sessions: "S"])
    }

    func testNoRoomForTheNewFolderKeepsTheOldOne() throws {
        try put("L", live, in: old)
        try put("in the way", "support", in: old.deletingLastPathComponent())
        XCTAssertEqual(TrackStore.moveData(from: old, to: new), old)
        XCTAssertEqual(contents(old), [live: "L"])
    }
}
