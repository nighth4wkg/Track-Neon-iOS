import SwiftUI
import UniformTypeIdentifiers

/// Throwaway: does an app installed through SideStore keep access to a picked folder after a restart and a refresh?
/// It saves on every open, so each open is one answer. It never touches Track or its data.
@main
struct FolderTestApp: App {
    @Environment(\.scenePhase) private var phase
    @AppStorage("log") private var log = ""
    @AppStorage("bookmark") private var bookmark = Data()
    @State private var picking = false

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List {
                    Button(bookmark.isEmpty ? "Choose folder" : "Choose another folder") { picking = true }
                    if !bookmark.isEmpty { Button("Save now") { save("Button") } }
                    Section("Newest first") { Text(log.isEmpty ? "Nothing saved yet" : log).textSelection(.enabled) }
                }
                .navigationTitle("Backup test")
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { picked in
                do {
                    let folder = try picked.get()
                    let open = folder.startAccessingSecurityScopedResource()
                    defer { if open { folder.stopAccessingSecurityScopedResource() } }
                    bookmark = try folder.bookmarkData()
                    save("Folder chosen")
                } catch { add("Folder chosen: FAILED, \(error.localizedDescription)") }
            }
            .onChange(of: phase, initial: true) { if phase == .active && !bookmark.isEmpty && !picking { save("Opened") } }
        }
    }

    private func add(_ line: String) { log = "\(Date.now.formatted(date: .abbreviated, time: .standard))\n\(line)\n\n" + log }

    private func save(_ why: String) {
        let mark = bookmark
        Task {
            // Off the main thread: iCloud may keep a file waiting.
            let (text, fresh) = await Task.detached { FolderSave.run(mark) }.value
            if let fresh { bookmark = fresh }
            add("\(why): \(text)\n\(FolderSave.proof())")
        }
    }
}

enum FolderSave {
    static let prefix = "backup-test-"
    static let keep = 3

    /// Writes a dated file, reads it back, then removes its own oldest files, as the real backup would.
    static func run(_ mark: Data) -> (String, Data?) {
        do {
            var stale = false
            let folder = try URL(resolvingBookmarkData: mark, bookmarkDataIsStale: &stale)
            let open = folder.startAccessingSecurityScopedResource()
            defer { if open { folder.stopAccessingSecurityScopedResource() } }
            let before = try own(in: folder)
            let uploaded = try before.last.map {
                try $0.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey]).ubiquitousItemIsUploaded
            }

            let body = Data("Saved \(Date.now.ISO8601Format())".utf8)
            let file = folder.appending(path: "\(prefix)\(Int(Date.now.timeIntervalSince1970)).txt")
            try coordinated(file, .forReplacing) { try body.write(to: $0, options: .atomic) }
            guard try Data(contentsOf: file) == body else { return ("FAILED, the file reads back wrong", nil) }
            for old in try own(in: folder).dropLast(keep) {
                try coordinated(old, .forDeleting) { try FileManager.default.removeItem(at: $0) }
            }

            let cloud = switch uploaded { case .some(.some(true)): "yes"; case .some(.some(false)): "not yet"; default: "unknown" }
            let left = try own(in: folder).count
            return ("SAVED in \(folder.lastPathComponent)\nFiles there: \(left). File before this one is in iCloud: \(cloud). Access opened: \(open). Bookmark renewed: \(stale)",
                    stale ? try folder.bookmarkData() : nil)
        } catch { return ("FAILED, \(error.localizedDescription) (\((error as NSError).domain) \((error as NSError).code))", nil) }
    }

    /// The phone's last start and the signature's end date: they show that a restart or a refresh really happened.
    static func proof() -> String {
        var boot = timeval()
        var size = MemoryLayout<timeval>.stride
        sysctlbyname("kern.boottime", &boot, &size, nil, 0)
        let started = Date(timeIntervalSince1970: TimeInterval(boot.tv_sec))
        var signed = "unknown"
        if let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let raw = try? Data(contentsOf: url),
           let from = raw.range(of: Data("<?xml".utf8)), let to = raw.range(of: Data("</plist>".utf8)),
           let list = try? PropertyListSerialization.propertyList(from: raw[from.lowerBound..<to.upperBound], format: nil) as? [String: Any],
           let end = list["ExpirationDate"] as? Date { signed = end.formatted(date: .abbreviated, time: .shortened) }
        return "Phone started \(started.formatted(date: .abbreviated, time: .shortened)). Signed until \(signed)"
    }

    private static func own(in folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(prefix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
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
