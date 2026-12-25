import Foundation

struct Lift: Equatable {
    let id: String
    let name: String
    let part: String
    let group: String?
    let groups: [String]
    let helps: [String]
    let also: [String]
    let at: [Double]?
    let perSide: Bool
    let machine: Bool
    let cable: Bool
    let gear: String?
    let pair: Double?
    let bodyweight: Double?
    let defaultName: String?
    let match: NSRegularExpression

    static func == (lhs: Lift, rhs: Lift) -> Bool { lhs.id == rhs.id }
}

enum Detection: Equatable {
    case lift(Lift)
    case ignore
    case unknown
}

struct LoadRule {
    let oneSided: Bool
    let sign: Double
    let scale: Double
    let side: Double
}

struct BodyweightScale: Decodable {
    let reference: Double
    let power: Double
    let from: Double
    let to: Double
}

private struct RawLiftsTable: Decodable {
    let maxReps: Int
    let bodyweightMaxReps: Int
    let machineLoad: Double
    let sideLoad: Double
    let machineSideLoad: Double
    let bodyweightScale: BodyweightScale
    let ignore: String
    let bodyOnly: RawBodyOnly
    let gear: [String: String]
    let parts: [[String?]]
    let standards: [String: String]
    let phrases: [[String]]
    let words: [String: String]
    let lifts: [RawLift]

    struct RawBodyOnly: Decodable {
        let match: String
        let unless: String
    }

    struct RawLift: Decodable {
        let id: String
        let name: String
        let part: String
        let helps: [String]?
        let also: [String]?
        let at: [Double]?
        let perSide: Bool?
        let machine: Bool?
        let cable: Bool?
        let gear: String?
        let pair: Double?
        let bodyweight: Double?
        let `default`: String?
        let match: String
    }
}

final class LiftDetection: @unchecked Sendable {
    static let shared = LiftDetection()
    static let noneChoice = "none"

    let maxReps: Int
    let bodyweightMaxReps: Int
    let machineLoad: Double
    let sideLoad: Double
    let machineSideLoad: Double
    let bodyweightScale: BodyweightScale
    let groups: [String]
    let lifts: [Lift]
    let gear: [String: NSRegularExpression]
    let exerciseNames: [String]

    private let ignoreRegex: NSRegularExpression
    private let bodyOnlyRegex: NSRegularExpression
    private let bodyGearRegex: NSRegularExpression
    private let standards: [String: Lift]
    private let phrases: [(String, String)]
    private let words: [String: String]

    private let lock = NSLock()
    private var nameKeyCache: [String: String] = [:]
    private var exerciseKeyCache: [String: String] = [:]
    private var matchKeyCache: [String: String] = [:]
    private var detectCache: [String: Detection] = [:]
    private var assistedCache: [String: Bool] = [:]

    private static let nonAlphaNum = try! NSRegularExpression(pattern: #"[^\p{L}\p{M}\p{N}]+"#)
    private static let latinToOther = try! NSRegularExpression(pattern: #"([a-z0-9])([^\u0000-\u007F\p{Latin}])"#)
    private static let otherToLatin = try! NSRegularExpression(pattern: #"([^\u0000-\u007F\p{Latin}])([a-z0-9])"#)
    private static let combiningMarks = try! NSRegularExpression(pattern: #"[\u0300-\u036f]"#)

    private init() {
        let bundle = Bundle(for: LiftDetection.self)
        let url = bundle.url(forResource: "lifts", withExtension: "json")
            ?? Bundle.main.url(forResource: "lifts", withExtension: "json")!
        let data = try! Data(contentsOf: url)
        let table = try! JSONDecoder().decode(RawLiftsTable.self, from: data)

        self.maxReps = table.maxReps
        self.bodyweightMaxReps = table.bodyweightMaxReps
        self.machineLoad = table.machineLoad
        self.sideLoad = table.sideLoad
        self.machineSideLoad = table.machineSideLoad
        self.bodyweightScale = table.bodyweightScale
        self.ignoreRegex = try! NSRegularExpression(pattern: table.ignore)
        self.bodyOnlyRegex = try! NSRegularExpression(pattern: table.bodyOnly.match)
        self.bodyGearRegex = try! NSRegularExpression(pattern: table.bodyOnly.unless)
        self.gear = table.gear.mapValues { try! NSRegularExpression(pattern: $0) }
        self.words = table.words

        var partMap: [String: String?] = [:]
        var orderedGroups: [String] = []
        for pair in table.parts {
            guard let part = pair.first ?? nil else { continue }
            let grp = pair.count > 1 ? pair[1] : nil
            partMap[part] = grp
            if let grp, !orderedGroups.contains(grp) { orderedGroups.append(grp) }
        }
        self.groups = orderedGroups

        func groupsOf(_ names: [String]) -> [String] {
            orderedGroups.filter { grp in names.contains { partMap[$0] == grp } }
        }

        let builtLifts: [Lift] = table.lifts.map { raw in
            let allParts = [raw.part] + (raw.also ?? [])
            return Lift(
                id: raw.id,
                name: raw.name,
                part: raw.part,
                group: partMap[raw.part] ?? nil,
                groups: groupsOf(allParts),
                helps: raw.helps ?? [],
                also: raw.also ?? [],
                at: raw.at,
                perSide: raw.perSide ?? false,
                machine: raw.machine ?? false,
                cable: raw.cable ?? false,
                gear: raw.gear,
                pair: raw.pair,
                bodyweight: raw.bodyweight,
                defaultName: raw.default,
                match: try! NSRegularExpression(pattern: raw.match)
            )
        }
        self.lifts = builtLifts
        let byId = Dictionary(uniqueKeysWithValues: builtLifts.map { ($0.id, $0) })
        var std: [String: Lift] = [:]
        for (grp, id) in table.standards {
            if let l = byId[id] { std[grp] = l }
        }
        self.standards = std

        // Build phrases using raw nameKey computation (cannot call self before init completes)
        self.phrases = table.phrases.compactMap { pair in
            guard pair.count == 2 else { return nil }
            return (LiftDetection.computeNameKey(pair[0]), pair[1])
        }

        if let exUrl = bundle.url(forResource: "exercises", withExtension: "json")
            ?? Bundle.main.url(forResource: "exercises", withExtension: "json"),
           let exData = try? Data(contentsOf: exUrl),
           let names = try? JSONDecoder().decode([String].self, from: exData) {
            self.exerciseNames = names
        } else {
            self.exerciseNames = []
        }
    }

    private static func computeNameKey(_ name: String) -> String {
        var s = name.decomposedStringWithCompatibilityMapping.lowercased()
        s = combiningMarks.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        s = s.replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
            .replacingOccurrences(of: "`", with: "")
        s = nonAlphaNum.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
        s = latinToOther.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1 $2")
        s = otherToLatin.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1 $2")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func nameKey(_ name: String) -> String {
        lock.lock()
        if let hit = nameKeyCache[name] { lock.unlock(); return hit }
        lock.unlock()
        let key = Self.computeNameKey(name)
        lock.lock()
        if nameKeyCache.count >= 5000 { nameKeyCache.removeAll() }
        nameKeyCache[name] = key
        lock.unlock()
        return key
    }

    func exerciseKey(_ name: String) -> String {
        lock.lock()
        if let hit = exerciseKeyCache[name] { lock.unlock(); return hit }
        lock.unlock()
        let compact = nameKey(name).replacingOccurrences(of: " ", with: "")
        let key = compact.isEmpty ? name.trimmingCharacters(in: .whitespacesAndNewlines) : compact
        lock.lock()
        if exerciseKeyCache.count >= 5000 { exerciseKeyCache.removeAll() }
        exerciseKeyCache[name] = key
        lock.unlock()
        return key
    }

    func matchKey(_ name: String) -> String {
        lock.lock()
        if let hit = matchKeyCache[name] { lock.unlock(); return hit }
        lock.unlock()
        var text = " \(nameKey(name)) "
        for (from, to) in phrases {
            if !from.isEmpty {
                text = text.replacingOccurrences(of: from, with: " \(to) ")
            }
        }
        let mapped = text.split(separator: " ").map { token -> String in
            let s = String(token)
            return words[s] ?? s
        }.joined(separator: " ")
        lock.lock()
        if matchKeyCache.count >= 5000 { matchKeyCache.removeAll() }
        matchKeyCache[name] = mapped
        lock.unlock()
        return mapped
    }

    private func test(_ regex: NSRegularExpression?, _ text: String) -> Bool {
        guard let regex else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    func detectLift(_ name: String) -> Detection {
        lock.lock()
        if let hit = detectCache[name] { lock.unlock(); return hit }
        lock.unlock()
        let key = matchKey(name)
        let result: Detection
        if test(ignoreRegex, key) {
            result = .ignore
        } else {
            let dumbbell = test(gear["dumbbell"], key)
            if let found = lifts.first(where: { ($0.gear == nil || dumbbell) && test($0.match, key) }) {
                result = .lift(found)
            } else {
                result = .unknown
            }
        }
        lock.lock()
        if detectCache.count >= 5000 { detectCache.removeAll() }
        detectCache[name] = result
        lock.unlock()
        return result
    }

    func isBodyOnly(_ name: String) -> Bool {
        let key = matchKey(name)
        return test(bodyOnlyRegex, key) && !test(bodyGearRegex, key)
    }

    func isBodyweight(_ name: String) -> Bool {
        if isBodyOnly(name) { return true }
        if case .lift(let lift) = detectLift(name), lift.bodyweight != nil { return true }
        return false
    }

    func choiceFor(_ name: String, choices: [String: String]) -> String? {
        let target = exerciseKey(name)
        guard let choice = choices[target] ?? choices[nameKey(name)] ?? choices.first(where: { exerciseKey($0.key) == target })?.value else { return nil }
        return (choice == Self.noneChoice || standards[choice] != nil) ? choice : nil
    }

    func rankingFor(_ name: String, choices: [String: String] = [:]) -> (lift: Lift, groups: [String])? {
        let choice = choiceFor(name, choices: choices)
        if choice == Self.noneChoice { return nil }
        let found: Lift? = {
            if case .lift(let l) = detectLift(name), l.at != nil, !l.groups.isEmpty { return l }
            return nil
        }()
        if choice == nil {
            return found.map { ($0, $0.groups) }
        }
        let standard = found ?? standards[choice!]
        return standard.map { ($0, [choice!]) }
    }

    func musclesFor(_ name: String, choices: [String: String] = [:]) -> [String] {
        if choiceFor(name, choices: choices) == Self.noneChoice { return [] }
        if let ranked = rankingFor(name, choices: choices) { return ranked.groups }
        if case .lift(let lift) = detectLift(name) { return lift.groups }
        return []
    }

    /// An assisted pull-up or dip: the weight is help, so less of it is the harder set.
    func isAssisted(_ name: String) -> Bool {
        lock.lock()
        if let hit = assistedCache[name] { lock.unlock(); return hit }
        lock.unlock()
        var result = false
        if case .lift(let lift) = detectLift(name) { result = isAssisted(lift, key: matchKey(name)) }
        lock.lock()
        if assistedCache.count >= 5000 { assistedCache.removeAll() }
        assistedCache[name] = result
        lock.unlock()
        return result
    }

    private func isAssisted(_ lift: Lift, key: String) -> Bool {
        lift.bodyweight != nil && test(gear["assisted"], key)
    }

    func loadFor(_ lift: Lift, name: String) -> LoadRule {
        let key = matchKey(name)
        let oneSided = Sets.isOneSidedName(key)
        let machine = !test(gear["free"], key) && (lift.machine || test(gear["machine"], key))
        let sign: Double = isAssisted(lift, key: key) ? -1 : 1
        let baseScale: Double
        if lift.perSide && !oneSided && test(gear["shared"], key) && !test(gear["dumbbell"], key) {
            baseScale = 0.5
        } else if let pair = lift.pair, !oneSided && test(gear["pair"], key) {
            baseScale = 2 * pair
        } else {
            baseScale = 1
        }
        let scale = baseScale * (machine && lift.bodyweight == nil ? machineLoad : 1)
        let side = (machine && !lift.cable && !test(gear["cable"], key)) ? machineSideLoad : sideLoad
        return LoadRule(oneSided: oneSided, sign: sign, scale: scale, side: side)
    }

    func withOwnNames(_ data: Training) -> [String] {
        var map: [String: String] = [:]
        var order: [String] = []
        func insert(_ name: String) {
            let k = exerciseKey(name)
            if map[k] == nil { order.append(k) }
            map[k] = name
        }
        for name in exerciseNames { insert(name) }
        for session in data.sessions.reversed() {
            for ex in session.exercises { insert(ex.name) }
        }
        for split in data.splits {
            for ex in split.exercises { insert(ex.name) }
        }
        return order.compactMap { map[$0] }
    }
}
