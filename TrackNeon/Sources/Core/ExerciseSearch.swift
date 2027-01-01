import Foundation

enum ExerciseSearch {
    static let popularExercises = [
        "Bench press", "Back squat", "Deadlift", "Lat pulldown", "Overhead press", "Barbell row",
        "Leg press", "Leg extension", "Dumbbell lateral raise", "Barbell curl", "Triceps pushdown", "Hip thrust"
    ]

    private static let popularRank: [String: Int] = {
        var map: [String: Int] = [:]
        for (i, name) in popularExercises.enumerated() {
            map[LiftDetection.shared.exerciseKey(name)] = i
        }
        return map
    }()

    static func usageScores(splits: [Split], sessions: [Session]) -> [String: Int] {
        var scores: [String: Int] = [:]
        for split in splits {
            for ex in split.exercises {
                let k = LiftDetection.shared.exerciseKey(ex.name)
                scores[k, default: 0] += 1
            }
        }
        for session in sessions {
            for ex in session.exercises {
                let k = LiftDetection.shared.exerciseKey(ex.name)
                scores[k, default: 0] += ex.sets.filter(\.done).count + 2
            }
        }
        return scores
    }

    private static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        var prevPrev = [Int]()
        var prev = Array(0...b.count)
        for i in 1...max(1, a.count) {
            if a.isEmpty { break }
            var curr = [i]
            curr.reserveCapacity(b.count + 1)
            for j in 1...max(1, b.count) {
                if b.isEmpty { break }
                var val = min(curr[j - 1] + 1, prev[j] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                    val = min(val, prevPrev[j - 2] + 1)
                }
                curr.append(val)
            }
            prevPrev = prev
            prev = curr
        }
        return prev[b.count]
    }

    private static func letterSkeleton(_ value: String) -> String {
        guard value.count > 2 else { return value }
        let first = value.first!
        let rest = value.dropFirst().filter { !"aeiou".contains($0) }
        return String(first) + String(rest)
    }

    private struct Token {
        let word: String
        let chars: [Character]
        let skeleton: String

        init(_ word: String) {
            self.word = word
            self.chars = Array(word)
            self.skeleton = ExerciseSearch.letterSkeleton(word)
        }
    }

    private static func tokenScore(_ queryToken: Token, _ candidateToken: Token) -> Double {
        if candidateToken.word == queryToken.word { return 0 }
        if candidateToken.word.hasPrefix(queryToken.word) { return 1 }
        if queryToken.chars.count < 4 { return .infinity }
        let tol = queryToken.chars.count >= 8 ? 2 : 1
        if abs(candidateToken.chars.count - queryToken.chars.count) <= tol &&
            editDistance(candidateToken.chars, queryToken.chars) <= tol {
            return 3
        }
        if queryToken.skeleton.count >= 4 && candidateToken.skeleton == queryToken.skeleton { return 3.4 }
        return .infinity
    }

    struct SearchMatch {
        let score: Double
        let strong: Bool
    }

    private struct PreparedQuery {
        let options: [[Token]]
        let rawOptionWords: [String]
        let compacts: [String]
        let firstCompact: String
        let rawQuery: String
        let firstCompactChars: [Character]
        let firstCompactSkeleton: String
    }

    private struct IndexedName {
        let exerciseKey: String
        let rawName: String
        let tails: [String]
        let allNameTokens: [Token]
        let compactNameChars: [Character]
        let compactNameSkeleton: String
        let muscles: [String]?
    }

    private final class IndexCache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String: IndexedName] = [:]

        func entry(for name: String) -> IndexedName {
            lock.lock()
            if let hit = entries[name] { lock.unlock(); return hit }
            lock.unlock()

            let ld = LiftDetection.shared
            let nameWords = ld.nameKey(name).split(separator: " ").map(String.init)
            let tails = nameWords.indices.map { nameWords[$0...].joined() }
            let allNameWords = Array(Set(nameWords + ld.matchKey(name).split(separator: " ").map(String.init)))
            let compactName = tails.first ?? ""
            let muscles: [String]?
            if case .lift(let lift) = ld.detectLift(name) {
                muscles = ([lift.part] + lift.groups).map { $0.lowercased() }
            } else {
                muscles = nil
            }
            let built = IndexedName(
                exerciseKey: ld.exerciseKey(name),
                rawName: name.lowercased(),
                tails: tails,
                allNameTokens: allNameWords.map(Token.init),
                compactNameChars: Array(compactName),
                compactNameSkeleton: ExerciseSearch.letterSkeleton(compactName),
                muscles: muscles
            )

            lock.lock()
            if entries.count >= 5000 { entries.removeAll() }
            entries[name] = built
            lock.unlock()
            return built
        }
    }

    private static let indexCache = IndexCache()

    /// Pre-warms cached exercise keys and tokens off the main thread so the first search is instant.
    static func warm(_ names: [String]) {
        for name in names { _ = indexCache.entry(for: name) }
    }

    private static func prepareQuery(_ input: String) -> PreparedQuery? {
        let ld = LiftDetection.shared
        let rawOptions = [ld.nameKey(input), ld.matchKey(input)].map { $0.split(separator: " ").map(String.init) }
        let compacts = rawOptions.map { $0.joined() }
        guard let firstCompact = compacts.first, !firstCompact.isEmpty else { return nil }
        return PreparedQuery(
            options: rawOptions.map { $0.map(Token.init) },
            rawOptionWords: rawOptions[0],
            compacts: compacts,
            firstCompact: firstCompact,
            rawQuery: input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            firstCompactChars: Array(firstCompact),
            firstCompactSkeleton: letterSkeleton(firstCompact)
        )
    }

    static func match(name: String, input: String) -> SearchMatch? {
        guard let query = prepareQuery(input) else { return nil }
        return match(entry: indexCache.entry(for: name), query: query)
    }

    private static func match(entry: IndexedName, query: PreparedQuery) -> SearchMatch? {
        if entry.rawName.hasPrefix(query.rawQuery) { return SearchMatch(score: 0, strong: true) }

        if let firstTail = entry.tails.first, query.compacts.contains(where: { firstTail.hasPrefix($0) }) {
            return SearchMatch(score: 1, strong: true)
        }

        var bestScore = Double.infinity
        var bestStrong = false
        for qWords in query.options where !qWords.isEmpty {
            var sum = 0.0
            var strong = true
            var matched = true
            for qw in qWords {
                var best = Double.infinity
                for candidate in entry.allNameTokens {
                    let s = tokenScore(qw, candidate)
                    if s < best {
                        best = s
                        if best == 0 { break }
                    }
                }
                guard best.isFinite else {
                    matched = false
                    break
                }
                sum += best
                if best > 1 { strong = false }
            }
            guard matched else { continue }
            let score = 2 + sum / 10
            if score < bestScore {
                bestScore = score
                bestStrong = strong
            }
        }
        if bestScore.isFinite { return SearchMatch(score: bestScore, strong: bestStrong) }

        if entry.tails.contains(where: { tail in query.compacts.contains { tail.hasPrefix($0) } }) {
            return SearchMatch(score: 3, strong: false)
        }

        if let compactName = entry.tails.first {
            let tol = query.firstCompact.count >= 9 ? 2 : query.firstCompact.count >= 5 ? 1 : 0
            if tol > 0 && abs(compactName.count - query.firstCompact.count) <= tol &&
                editDistance(entry.compactNameChars, query.firstCompactChars) <= tol {
                return SearchMatch(score: 4, strong: false)
            }
            if query.firstCompactSkeleton.count >= 4 && entry.compactNameSkeleton == query.firstCompactSkeleton {
                return SearchMatch(score: 4.3, strong: false)
            }
        }

        if let muscles = entry.muscles {
            if query.rawOptionWords.allSatisfy({ w in
                entry.allNameTokens.contains { $0.word.hasPrefix(w) } || (w.count >= 3 && muscles.contains { $0.hasPrefix(w) })
            }) {
                return SearchMatch(score: 5, strong: false)
            }
        }
        return nil
    }

    static func rankedExercises(names: [String], query: String, usage: [String: Int]) -> [String] {
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let prepared = searching ? prepareQuery(query) : nil
        if searching && prepared == nil { return [] }
        let exact = LiftDetection.shared.exerciseKey(query)
        struct RankedItem {
            let name: String
            let group: Int
            let score: Double
            let used: Int
            let popular: Int
        }
        let items: [RankedItem] = names.compactMap { name in
            let entry = indexCache.entry(for: name)
            let found = prepared.map { match(entry: entry, query: $0) } ?? SearchMatch(score: 0, strong: true)
            guard let found else { return nil }
            let key = entry.exerciseKey
            let group = key == exact ? 0 : (found.strong ? 1 : 2)
            return RankedItem(name: name, group: group, score: found.score, used: usage[key] ?? 0, popular: popularRank[key] ?? 1000)
        }
        return items.sorted { a, b in
            if a.group != b.group { return a.group < b.group }
            if a.group == 2 {
                if a.score != b.score { return a.score < b.score }
                if a.used != b.used { return a.used > b.used }
            } else {
                if a.used != b.used { return a.used > b.used }
                if a.score != b.score { return a.score < b.score }
            }
            if a.popular != b.popular { return a.popular < b.popular }
            return a.name.localizedCompare(b.name) == .orderedAscending
        }.map(\.name)
    }
}
