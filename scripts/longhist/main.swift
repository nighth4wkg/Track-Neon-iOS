import Foundation
func ms(_ runs: Int = 5, _ f: () throws -> Void) rethrows -> Double {
    var t: [Double] = []
    for _ in 0..<runs { let a = DispatchTime.now().uptimeNanoseconds; try f(); t.append(Double(DispatchTime.now().uptimeNanoseconds - a) / 1e6) }
    return t.sorted()[runs / 2]
}
/// The saved list cut between workouts, or nil when it isn't one whole list.
func pieces(_ d: Data, into n: Int) -> [Data]? {
    guard d.count > 1, d.first == 91, d.last == 93 else { return nil }
    let size = max(1, d.count / n); var cuts: [Int] = [], next = size, depth = 0, text = false, whole = true
    d.withUnsafeBytes { b in
        var i = 0
        while i < b.count {
            let c = b[i]
            if text { if c == 92 { i += 1 } else if c == 34 { text = false } }
            else if c == 34 { text = true }
            else if c == 91 || c == 123 { depth += 1 }
            else if c == 93 || c == 125 { depth -= 1; if depth == 0 && i < b.count - 1 { whole = false } }
            else if c == 44, depth == 1, i >= next { cuts.append(i); next = i + size }
            i += 1
        }
    }
    guard whole, depth == 0, !text else { return nil }
    var from = 1
    return (cuts + [d.count - 1]).map { to in defer { from = to + 1 }; return Data([91]) + d[from..<to] + Data([93]) }
}
func parallel(_ d: Data, _ n: Int) throws -> [Session] {
    let ps = pieces(d, into: n)!; var res = [Result<[Session], Error>?](repeating: nil, count: ps.count)
    res.withUnsafeMutableBufferPointer { buf in
        nonisolated(unsafe) let b = buf
        DispatchQueue.concurrentPerform(iterations: ps.count) { i in b[i] = Result { try JSONDecoder().decode([Session].self, from: ps[i]) } }
    }
    return try res.flatMap { try $0!.get() }
}
let names = ["Bench Press", "Squat", "Deadlift", "Overhead Press", "Barbell Row", "Lat Pulldown", "Leg Press", "Bicep Curl", "Triceps Pushdown", "Lateral Raise"]
func made(_ n: Int) -> [Session] {
    let now: Int64 = 1_798_400_000_000
    return (0..<n).map { i in
        let start = now - Int64(i) * 151_200_000
        return Session(id: UUID().uuidString, splitId: "s\(i % 4)", name: "Day \(i % 4)", exercises: (0..<6).map { e in
            var ex = Sets.newExercise(names[(i + e) % names.count])
            ex.sets = (0..<4).map { k in
                var s = ex.sets[0]; s.id = UUID().uuidString; s.kg = Double(40 + e * 5) + Double(n - i) / 100; s.reps = 6 + k; s.rir = 2; s.done = true; return s }
            return ex }, startedAt: start, finishedAt: start + 3_600_000, xpEarned: 120)
    }
}
#if canImport(Darwin)
print("Apple, cores", ProcessInfo.processInfo.activeProcessorCount)
#endif
for n in [200, 1000, 2000, 5000] {
    let list = made(n); let json = try JSONEncoder().encode(list)
    var t = Training.initial; t.sessions = list
    let all = try ms { _ = try JSONDecoder().decode([Session].self, from: json) }
    let raw = try ms { _ = try JSONSerialization.jsonObject(with: json) }
    let cut = ms { _ = pieces(json, into: 4) }
    let p2 = try ms { _ = try parallel(json, 2) }, p4 = try ms { _ = try parallel(json, 4) }
    let ok = try parallel(json, 4) == list
    let many = try ms { _ = try parallel(json, ProcessInfo.processInfo.activeProcessorCount * 2) }
    let val = try ms { try validateTraining(t) }
    let prep = ms { _ = Metrics.prepareTraining(t) }
    var old = t; old.questVersion = 0
    let first = ms(1) { _ = Metrics.prepareTraining(old) }
    let home = ms { _ = Set(Metrics.weeklySessions(list, at: list[0].startedAt).compactMap { $0.finishedAt.map(Metrics.dayKey) }).count
        for k in 0..<4 { _ = TrainingEngine.latestSplitSession(list, splitId: "s\(k)") } }
    let enc = try ms { _ = try JSONEncoder().encode(list) }
    var unpack = 0.0
    #if canImport(Darwin)
    let packed = try (json as NSData).compressed(using: .lzfse) as Data
    unpack = try ms { _ = try (packed as NSData).decompressed(using: .lzfse) }
    #endif
    print(String(format: "%5d workouts %5.1f MB | unpack %.1f decode %.0f raw %.0f cut %.0f | 2 parts %.0f 4 parts %.0f many %.0f same=%@ | check %.0f awards %.1f (old data once %.0f) home %.1f | save %.0f ms", n, Double(json.count) / 1e6, unpack, all, raw, cut, p2, p4, many, "\(ok)", val, prep, first, home, enc))
}
