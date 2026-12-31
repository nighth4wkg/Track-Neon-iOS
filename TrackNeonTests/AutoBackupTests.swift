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
    private func training(_ count: Int) -> Training {
        var t = Training.initial
        t.sessions = (0..<count).map { Session(id: "s\($0)", splitId: "", name: "Push", exercises: [
            Exercise(id: "e\($0)", name: "Bench press", sets: [TrainingSet(kg: 60, reps: 8, rir: 2, done: true)]),
        ], startedAt: 1_750_000_000_000 + Int64($0), finishedAt: 1_750_003_600_000 + Int64($0)) }
        return t
    }

    private func setUpBackup() throws -> (backup: AutoBackup, folder: URL, defaults: UserDefaults) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picked-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let backup = AutoBackup(defaults: defaults)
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

    func testSwitchedOffWhileSavingStaysOff() async throws {
        let (backup, folder, defaults) = try setUpBackup()
        defer { try? FileManager.default.removeItem(at: folder) }
        let save = backup.save(training(1))
        backup.turnOff()
        await save?.value
        XCTAssertFalse(backup.isOn)
        XCTAssertFalse(AutoBackup(defaults: defaults).isOn)
    }
}
