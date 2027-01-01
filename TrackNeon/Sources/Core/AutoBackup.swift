import UIKit
import UniformTypeIdentifiers

/// Saves a copy after every workout, to Track's own folder or a picked one. Kept outside Training: the folder belongs to this iPhone.
@MainActor
final class AutoBackup: NSObject, UIDocumentPickerDelegate {
    static let shared = AutoBackup()
    static let askedKey = "track.neon.autoBackupAsked"
    /// Workouts done in Track before Home asks.
    static let askAfter = 3
    private static let key = "track.neon.autoBackup"
    /// As the Files app shows it: On My iPhone > Track.
    private nonisolated static let ownName = "Track"

    typealias Write = @Sendable (_ training: Training, _ bookmark: Data?, _ own: URL) throws -> (bookmark: Data?, name: String)

    private struct Saved: Codable {
        /// Nil for Track's own folder, whose address can change with an update.
        var bookmark: Data?
        var folderName: String
        var savedAt: Int64?
        var failed = false
        /// A copy was started and never finished, as when the app is closed meanwhile. Optional: older versions did not save it.
        var due: Bool?
    }

    private let defaults: UserDefaults
    private let ownFolder: URL
    private let patience: Duration
    private let write: Write
    private var attempt = 0
    private var saved: Saved? {
        didSet {
            defaults.set(try? JSONEncoder().encode(saved), forKey: Self.key)
            onChange?()
        }
    }
    private var running: Task<Void, Never>?
    /// iCloud can take a while: until then the row must not pass off the last copy as the newest.
    private var saving = false { didSet { onChange?() } }
    private var extraTime = UIBackgroundTaskIdentifier.invalid
    var onChange: (() -> Void)?

    init(defaults: UserDefaults = .standard, ownFolder: URL = .documentsDirectory, patience: Duration = .seconds(20), write: @escaping Write = AutoBackup.write) {
        self.defaults = defaults
        self.ownFolder = ownFolder
        self.patience = patience
        self.write = write
        super.init()
        saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }

    var isOn: Bool { saved != nil }
    var failed: Bool { !saving && saved?.failed == true }
    var folderText: String { failed ? "Choose again" : saved?.folderName ?? "" }
    var status: String {
        if saving && isOn { return "Saving…" }
        if failed { return "Last backup failed" }
        return saved?.savedAt.map { "Saved \(Format.savedWhen($0))" } ?? "After every workout"
    }

    /// Starts in Track's own folder; the Folder row changes it.
    func turnOn() {
        saved = Saved(folderName: Self.ownName)
        save(TrackStore.shared.forBackup)
    }

    func pickFolder(from vc: UIViewController) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = self
        vc.topMostPresenter.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let folder = urls.first else { return }
        do {
            try choose(folder)
            save(TrackStore.shared.forBackup)
        } catch {
            ToastManager.shared.error("Couldn’t use that folder.")
        }
    }

    func choose(_ folder: URL) throws {
        if folder.resolvingSymlinksInPath().path == ownFolder.resolvingSymlinksInPath().path {
            saved = Saved(folderName: Self.ownName)
            return
        }
        let secured = folder.startAccessingSecurityScopedResource()
        defer { if secured { folder.stopAccessingSecurityScopedResource() } }
        saved = Saved(bookmark: try folder.bookmarkData(), folderName: Self.name(of: folder))
    }

    /// The copies in the folder stay.
    func turnOff() { saved = nil }

    @discardableResult
    func save(_ training: Training?) -> Task<Void, Never>? {
        guard let training, !training.sessions.isEmpty, isOn else { return nil }
        // Many people lock the phone right after a workout.
        if extraTime == .invalid {
            extraTime = UIApplication.shared.beginBackgroundTask { [weak self] in self?.endExtraTime() }
        }
        attempt += 1
        saving = true
        saved?.due = true
        let before = running, mine = attempt
        let task = Task {
            await before?.value
            defer {
                saving = false
                endExtraTime()
            }
            guard let target = saved else { return }
            saving = true // the save before this one has just switched it off
            // A save to iCloud may never end (phone, 1.0.267). It must not hold the ones after it, or a thread that tasks share.
            let (results, out) = AsyncStream.makeStream(of: Result<(bookmark: Data?, name: String), Error>?.self)
            DispatchQueue.global(qos: .utility).async { [ownFolder, write] in
                out.yield(Result { try write(training, target.bookmark, ownFolder) })
                out.finish()
            }
            let limit = Task { [patience] in
                try? await Task.sleep(for: patience)
                out.yield(nil)
            }
            for await result in results {
                if let result {
                    limit.cancel()
                    settle(result, for: target, isNewest: mine == attempt)
                } else {
                    if saved?.bookmark == target.bookmark { saved?.failed = true }
                    Task {
                        for await case let late? in results where mine == attempt { settle(late, for: target, isNewest: true) }
                    }
                }
                return
            }
        }
        running = task
        return task
    }

    private func settle(_ result: Result<(bookmark: Data?, name: String), Error>, for target: Saved, isNewest: Bool) {
        guard let now = saved, now.bookmark == target.bookmark else { return } // switched off, or another folder, meanwhile
        switch result {
        case .success(let folder): saved = Saved(bookmark: folder.bookmark, folderName: folder.name, savedAt: nowMs(), due: isNewest ? nil : true)
        case .failure: saved?.failed = true
        }
    }

    /// The copy the last run of the app did not finish. Once per run: a stuck folder must not fill up with the same copy.
    @discardableResult
    func finishInterrupted(_ training: Training?) -> Task<Void, Never>? {
        attempt == 0 && saved?.due == true ? save(training) : nil
    }

    private func endExtraTime() {
        guard extraTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(extraTime)
        extraTime = .invalid
    }

    nonisolated static func write(_ training: Training, to bookmark: Data?, own: URL) throws -> (bookmark: Data?, name: String) {
        guard let bookmark else {
            try BackupFolder.save(TrackStore.json(training), in: own)
            return (nil, ownName)
        }
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        let secured = folder.startAccessingSecurityScopedResource()
        defer { if secured { folder.stopAccessingSecurityScopedResource() } }
        try BackupFolder.save(TrackStore.json(training), in: folder)
        return (stale ? (try? folder.bookmarkData()) ?? bookmark : bookmark, name(of: folder))
    }

    /// As the Files app shows it: "iCloud Drive" has another name on disk.
    private nonisolated static func name(of folder: URL) -> String {
        (try? folder.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? folder.lastPathComponent
    }

    // MARK: - The question on Home

    /// Asked once, on the way back Home from a finished workout.
    func askOnce(from home: UIViewController) {
        let store = TrackStore.shared
        guard !isOn, !store.isDemoMode, !defaults.bool(forKey: Self.askedKey), home.presentedViewController == nil,
              home.navigationController?.topViewController === home,
              store.state.sessions.lazy.filter({ $0.from == nil }).prefix(Self.askAfter).count == Self.askAfter else { return }
        defaults.set(true, forKey: Self.askedKey)
        presentAsk(from: home, title: "Back up your workouts?", message: "They’re only on this iPhone.", action: "Choose folder", cancel: "Not now") { [weak home] yes in
            guard yes, let home else { return }
            self.pickFolder(from: home)
        }
    }

    #if DEBUG
    /// Settings as it looks with a folder, without the phone's own picker.
    func showForShot(folder: String, failed: Bool) {
        saved = Saved(bookmark: Data(), folderName: folder, savedAt: nowMs(), failed: failed)
        defaults.removeObject(forKey: Self.key) // gone again at the next launch
    }
    #endif
}
