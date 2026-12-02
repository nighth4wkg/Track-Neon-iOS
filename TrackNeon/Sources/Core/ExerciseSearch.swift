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

    private static func tokenScore(_ queryToken: String, _ candidateToken: String) -> Double {
        if candidateToken == queryToken { return 0 }
        if candidateToken.hasPrefix(queryToken) { return 1 }
        if queryToken.count < 4 { return .infinity }
        let tol = queryToken.count >= 8 ? 2 : 1
        if abs(candidateToken.count - queryToken.count) <= tol &&
            editDistance(Array(candidateToken), Array(queryToken)) <= tol {
            return 3
        }
        let qSkel = letterSkeleton(queryToken)
        if qSkel.count >= 4 && letterSkeleton(candidateToken) == qSkel { return 3.4 }
        return .infinity
    }

    struct SearchMatch {
        let score: Double
        let strong: Bool
    }

    static func match(name: String, input: String) -> SearchMatch? {
        let ld = LiftDetection.shared
        let options = [ld.nameKey(input), ld.matchKey(input)].map { $0.split(separator: " ").map(String.init) }
        let compacts = options.map { $0.joined() }
        guard let firstCompact = compacts.first, !firstCompact.isEmpty else { return nil }
        let rawQuery = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let rawName = name.lowercased()
        if rawName.hasPrefix(rawQuery) { return SearchMatch(score: 0, strong: true) }

        let nameWords = ld.nameKey(name).split(separator: " ").map(String.init)
        let tails = nameWords.indices.map { nameWords[$0...].joined() }
        if let firstTail = tails.first, compacts.contains(where: { firstTail.hasPrefix($0) }) {
            return SearchMatch(score: 1, strong: true)
        }

        let allNameWords = Array(Set(nameWords + ld.matchKey(name).split(separator: " ").map(String.init)))
        var bestScore = Double.infinity
        var bestStrong = false
        for qWords in options where !qWords.isEmpty {
            let scores = qWords.map { qw in allNameWords.map { tokenScore(qw, $0) }.min() ?? .infinity }
            let sum = scores.reduce(0, +)
            let score = 2 + sum / 10
            if score < bestScore {
                bestScore = score
                bestStrong = scores.allSatisfy { $0 <= 1 }
            }
        }
        if bestScore.isFinite { return SearchMatch(score: bestScore, strong: bestStrong) }

        if tails.contains(where: { tail in compacts.contains { tail.hasPrefix($0) } }) {
            return SearchMatch(score: 3, strong: false)
        }

        if let compactName = tails.first {
            let tol = firstCompact.count >= 9 ? 2 : firstCompact.count >= 5 ? 1 : 0
            if tol > 0 && abs(compactName.count - firstCompact.count) <= tol &&
                editDistance(Array(compactName), Array(firstCompact)) <= tol {
                return SearchMatch(score: 4, strong: false)
            }
            let qSkel = letterSkeleton(firstCompact)
            if qSkel.count >= 4 && letterSkeleton(compactName) == qSkel {
                return SearchMatch(score: 4.3, strong: false)
            }
        }

        if case .lift(let lift) = ld.detectLift(name) {
            let muscles = ([lift.part] + lift.groups).map { $0.lowercased() }
            if options[0].allSatisfy({ w in
                allNameWords.contains { $0.hasPrefix(w) } || (w.count >= 3 && muscles.contains { $0.hasPrefix(w) })
            }) {
                return SearchMatch(score: 5, strong: false)
            }
        }
        return nil
    }

    static func rankedExercises(names: [String], query: String, usage: [String: Int]) -> [String] {
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let exact = LiftDetection.shared.exerciseKey(query)
        struct RankedItem {
            let name: String
            let group: Int
            let score: Double
            let used: Int
            let popular: Int
        }
        let items: [RankedItem] = names.compactMap { name in
            let key = LiftDetection.shared.exerciseKey(name)
            let found = searching ? match(name: name, input: query) : SearchMatch(score: 0, strong: true)
            guard let found else { return nil }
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
