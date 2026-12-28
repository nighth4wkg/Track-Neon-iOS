import Foundation

enum Limits {
    static let kg: Double = 5000
    static let reps: Int = 1000
    static let rir: Int = 9
    static let name: Int = 100
    static let notes: Int = 500
    static let cue: Int = 120
    static let sets: Int = 100
    static let exercises: Int = 200
    static let splits: Int = 100
    /// Far above anything one workout or badge can earn; a bigger number is a broken file.
    static let xp: Int = 100_000
    static let bodyweightMin: Double = 20
    static let bodyweightMax: Double = 400
    static let restMin: Int = 15
    static let restMax: Int = 600
    static let weeklyGoalMin: Int = 1
    static let weeklyGoalMax: Int = 7
    static let repGoalMin: Int = 1
    static let repGoalMax: Int = 30
    static let repGoalDefault: Int = 12
    static let lbPerKg: Double = 2.2046226218
    static let minTimestamp: Int64 = -8_640_000_000_000_000
    static let maxTimestamp: Int64 = 8_640_000_000_000_000
    /// About 14,000 workouts in a backup.
    static let fileMB: Int = 50

    /// Call before reading a picked file: a giant one would use up the phone's memory.
    static func checkFileSize(_ url: URL) throws {
        // Asked of the disk: a URL remembers the first size it saw.
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
        guard size <= fileMB * 1024 * 1024 else { throw TrackError.message("Choose a file up to \(fileMB) MB.") }
    }
}

enum WeightUnit: String, Codable, Equatable {
    case kg, lb
}

enum LogSetsMode: String, Codable, Equatable {
    case auto, manual
}

enum Side: String, Codable, Equatable {
    case left, right
    var other: Side { self == .left ? .right : .left }
}

enum SidesMode: Equatable {
    case both, left, right
    var label: String {
        switch self {
        case .both: return "Both"
        case .left: return "Left first"
        case .right: return "Right first"
        }
    }
}

enum ImportApp: String, Codable, CaseIterable, Equatable {
    case strong = "Strong"
    case hevy = "Hevy"
}

struct TrainingSet: Codable, Equatable, Identifiable {
    var id: String
    var kg: Double?
    var reps: Int?
    var rir: Int?
    var done: Bool
    var side: Side?

    init(id: String = UUID().uuidString.lowercased(), kg: Double? = nil, reps: Int? = nil, rir: Int? = nil, done: Bool = false, side: Side? = nil) {
        self.id = id
        self.kg = kg
        self.reps = reps
        self.rir = rir
        self.done = done
        self.side = side
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kg = try c.decodeIfPresent(Double.self, forKey: .kg)
        reps = try c.decodeIfPresent(Int.self, forKey: .reps)
        let rawRir = try c.decodeIfPresent(Int.self, forKey: .rir)
        rir = rawRir.map { min($0, Limits.rir) }
        done = try c.decode(Bool.self, forKey: .done)
        side = try c.decodeIfPresent(Side.self, forKey: .side)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kg, forKey: .kg)
        try c.encode(reps, forKey: .reps)
        try c.encode(rir, forKey: .rir)
        try c.encode(done, forKey: .done)
        try c.encodeIfPresent(side, forKey: .side)
    }

    enum CodingKeys: String, CodingKey {
        case id, kg, reps, rir, done, side
    }
}

struct Exercise: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var was: String?
    var keptFrom: String?
    var sets: [TrainingSet]

    init(id: String = UUID().uuidString.lowercased(), name: String, was: String? = nil, keptFrom: String? = nil, sets: [TrainingSet]) {
        self.id = id
        self.name = name
        self.was = was
        self.keptFrom = keptFrom
        self.sets = sets
    }
}

struct Split: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var exercises: [Exercise]

    init(id: String = UUID().uuidString.lowercased(), name: String, exercises: [Exercise] = []) {
        self.id = id
        self.name = name
        self.exercises = exercises
    }
}

struct QuestAward: Codable, Equatable {
    var questId: String
    var earnedAt: Int64
    var xp: Int
}

struct Session: Codable, Equatable, Identifiable {
    var id: String
    var splitId: String
    var name: String
    var exercises: [Exercise]
    var startedAt: Int64
    var finishedAt: Int64?
    var xpEarned: Int?
    var xpBase: Int?
    var xpBonus: Int?
    var questAwards: [QuestAward]?
    var notes: String?
    var from: ImportApp?
    /// A past workout done again: it never changes the split. Only on the workout under way.
    var repeats: Bool?
    /// When the last set was ticked, so a workout left open doesn't count the hours after it. Only on the workout under way.
    var lastLoggedAt: Int64?

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(splitId, forKey: .splitId)
        try c.encode(name, forKey: .name)
        try c.encode(exercises, forKey: .exercises)
        try c.encode(startedAt, forKey: .startedAt)
        try c.encode(finishedAt, forKey: .finishedAt)
        try c.encodeIfPresent(xpEarned, forKey: .xpEarned)
        try c.encodeIfPresent(xpBase, forKey: .xpBase)
        try c.encodeIfPresent(xpBonus, forKey: .xpBonus)
        try c.encodeIfPresent(questAwards, forKey: .questAwards)
        try c.encodeIfPresent(notes, forKey: .notes)
        try c.encodeIfPresent(from, forKey: .from)
        try c.encodeIfPresent(repeats, forKey: .repeats)
        try c.encodeIfPresent(lastLoggedAt, forKey: .lastLoggedAt)
    }

    enum CodingKeys: String, CodingKey {
        case id, splitId, name, exercises, startedAt, finishedAt, xpEarned, xpBase, xpBonus, questAwards, notes, from, repeats, lastLoggedAt
    }
}

struct Settings: Codable, Equatable {
    var unit: WeightUnit
    var weeklyGoal: Int
    var restSeconds: Int
    var theme: String
    var bodyweight: Double?
    var logSets: LogSetsMode?
    var lifts: [String: String]?
    var suggest: Bool?
    var adapt: Bool?
    var repGoal: Int?
    var steps: [String: Double]?
    var notes: [String: String]?

    /// Weight suggestions are the app's core feature, so they start ON until the user turns them off.
    var resolvedSuggest: Bool { suggest ?? true }

    /// The weight step the user picked for this exercise; older data has it under the plain name.
    func pickedStep(for exercise: String) -> Double? {
        steps?[LiftDetection.shared.exerciseKey(exercise)] ?? steps?[LiftDetection.shared.nameKey(exercise)]
    }

    var resolvedRepGoal: Int {
        min(Limits.repGoalMax, max(Limits.repGoalMin, repGoal ?? Limits.repGoalDefault))
    }

    static let `default` = Settings(
        unit: .kg,
        weeklyGoal: 3,
        restSeconds: 90,
        theme: "dark"
    )
}

struct Training: Codable, Equatable {
    var version: Int
    var splits: [Split]
    var sessions: [Session]
    var questVersion: Int
    var active: Session?
    var settings: Settings
    var restUntil: Int64?
    var editedAt: Int64?

    static let initial = Training()

    init(version: Int = 1, splits: [Split] = [], sessions: [Session] = [], questVersion: Int = 1, active: Session? = nil, settings: Settings = .default, restUntil: Int64? = nil, editedAt: Int64? = nil) {
        self.version = version
        self.splits = splits
        self.sessions = sessions
        self.questVersion = questVersion
        self.active = active
        self.settings = settings
        self.restUntil = restUntil
        self.editedAt = editedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        splits = try c.decode([Split].self, forKey: .splits)
        sessions = try c.decode([Session].self, forKey: .sessions)
        questVersion = try c.decodeIfPresent(Int.self, forKey: .questVersion) ?? 0
        active = try c.decodeIfPresent(Session.self, forKey: .active)
        settings = try c.decode(Settings.self, forKey: .settings)
        restUntil = try c.decodeIfPresent(Int64.self, forKey: .restUntil)
        editedAt = try c.decodeIfPresent(Int64.self, forKey: .editedAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(splits, forKey: .splits)
        try c.encode(sessions, forKey: .sessions)
        try c.encode(questVersion, forKey: .questVersion)
        try c.encode(active, forKey: .active)
        try c.encode(settings, forKey: .settings)
        try c.encode(restUntil, forKey: .restUntil)
        try c.encodeIfPresent(editedAt, forKey: .editedAt)
    }

    enum CodingKeys: String, CodingKey {
        case version, splits, sessions, questVersion, active, settings, restUntil, editedAt
    }
}

enum TrackError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let s): return s }
    }
}

func nowMs() -> Int64 {
    Int64(Date().timeIntervalSince1970 * 1000)
}

func newId() -> String {
    UUID().uuidString.lowercased()
}

func validateTraining(_ state: Training) throws {
    guard state.version == 1 else { throw TrackError.message("Unsupported backup version.") }
    guard state.settings.weeklyGoal >= Limits.weeklyGoalMin && state.settings.weeklyGoal <= Limits.weeklyGoalMax,
          state.settings.restSeconds >= Limits.restMin && state.settings.restSeconds <= Limits.restMax else {
        throw TrackError.message("Settings are out of range.")
    }
    if let bw = state.settings.bodyweight, bw < Limits.bodyweightMin || bw > Limits.bodyweightMax {
        throw TrackError.message("Bodyweight is out of range.")
    }
    if let rg = state.settings.repGoal, rg < Limits.repGoalMin || rg > Limits.repGoalMax {
        throw TrackError.message("Rep goal is out of range.")
    }
    if let cues = state.settings.notes, cues.values.contains(where: { $0.count > Limits.cue }) {
        throw TrackError.message("Setup note is too long.")
    }

    func validateExercises(_ exercises: [Exercise]) throws {
        var exIds = Set<String>()
        for ex in exercises {
            guard !ex.id.isEmpty, exIds.insert(ex.id).inserted else {
                throw TrackError.message("This backup is damaged.")
            }
            let name = ex.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, ex.name.count <= Limits.name else {
                throw TrackError.message("Exercise name is invalid.")
            }
            var setIds = Set<String>()
            for set in ex.sets {
                guard !set.id.isEmpty, setIds.insert(set.id).inserted else {
                    throw TrackError.message("This backup is damaged.")
                }
                if let kg = set.kg, !kg.isFinite || kg < 0 || kg > Limits.kg {
                    throw TrackError.message("Set weight is out of range.")
                }
                if let reps = set.reps, reps < 0 || reps > Limits.reps {
                    throw TrackError.message("Set reps are out of range.")
                }
                if let rir = set.rir, rir < 0 || rir > Limits.rir {
                    throw TrackError.message("Set RIR is out of range.")
                }
            }
        }
    }

    let splitIds = Set(state.splits.map(\.id))
    guard splitIds.count == state.splits.count else { throw TrackError.message("This backup is damaged.") }
    for sp in state.splits {
        let name = sp.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, sp.name.count <= Limits.name else { throw TrackError.message("Split name is invalid.") }
        try validateExercises(sp.exercises)
    }

    let validTs: (Int64) -> Bool = { $0 >= Limits.minTimestamp && $0 <= Limits.maxTimestamp }
    if let until = state.restUntil, !validTs(until) {
        throw TrackError.message("Rest timer date is invalid.")
    }
    let sessionIds = Set(state.sessions.map(\.id))
    guard sessionIds.count == state.sessions.count else { throw TrackError.message("This backup is damaged.") }
    if let active = state.active {
        guard validTs(active.startedAt) else { throw TrackError.message("Session dates are invalid.") }
        guard active.finishedAt == nil else { throw TrackError.message("This backup is damaged.") }
        guard !sessionIds.contains(active.id) else { throw TrackError.message("This backup is damaged.") }
        if let notes = active.notes, notes.count > Limits.notes { throw TrackError.message("Workout notes are too long.") }
        try validateExercises(active.exercises)
    }
    for s in state.sessions {
        guard validTs(s.startedAt), let fin = s.finishedAt, validTs(fin), fin >= s.startedAt else {
            throw TrackError.message("Session dates are invalid.")
        }
        let xp = [s.xpEarned, s.xpBase, s.xpBonus].compactMap { $0 } + (s.questAwards ?? []).map(\.xp)
        guard xp.allSatisfy({ (0...Limits.xp).contains($0) }) else { throw TrackError.message("Workout XP is out of range.") }
        guard s.exercises.contains(where: { $0.sets.contains(where: \.done) }) else {
            throw TrackError.message("A finished workout needs a done set.")
        }
        if let notes = s.notes, notes.count > Limits.notes { throw TrackError.message("Workout notes are too long.") }
        try validateExercises(s.exercises)
    }
}
