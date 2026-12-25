import XCTest
@testable import TrackNeon

/// The share pictures: Dark and Clear are one card on two backgrounds, nothing leaves its margins, no boxes.
@MainActor
final class ShareCardTests: XCTestCase {
    private let shotDir = URL(fileURLWithPath: "/tmp/track-neon-shots")
    private let bg = SIMD4<Int>(0x12, 0x14, 0x18, 0xFF)

    private struct Pixels {
        let width: Int, height: Int
        let data: [UInt8]
        func at(_ x: Int, _ y: Int) -> SIMD4<Int> {
            let i = (y * width + x) * 4
            return SIMD4(Int(data[i]), Int(data[i + 1]), Int(data[i + 2]), Int(data[i + 3]))
        }
    }

    /// Reads a picture's pixels, and saves it so it can be looked at after the run.
    private func pixels(_ img: UIImage, _ name: String) throws -> Pixels {
        try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true)
        try img.pngData()?.write(to: shotDir.appendingPathComponent("card-\(name).png"))
        let cg = try XCTUnwrap(img.cgImage)
        var data = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        try data.withUnsafeMutableBytes { buf in
            let ctx = try XCTUnwrap(CGContext(data: buf.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        }
        return Pixels(width: cg.width, height: cg.height, data: data)
    }

    private func near(_ a: SIMD4<Int>, _ b: SIMD4<Int>) -> Bool {
        let d = a &- b
        return d.min() >= -2 && d.max() <= 2
    }

    /// Dark is one flat colour, Clear is see-through, and what Dark shows, Clear shows in the same place.
    private func checkPair(_ name: String, file: StaticString = #filePath, line: UInt = #line, _ draw: (Bool) -> UIImage) throws {
        let dark = try pixels(draw(false), "\(name)-dark")
        let clear = try pixels(draw(true), "\(name)-clear")
        XCTAssertEqual([dark.width, dark.height], [clear.width, clear.height], name, file: file, line: line)
        let margin = 60
        let faint = 40 // the soft shadow around the words
        var stained = 0, missing = 0, seeThrough = 0, seen = 0
        for y in stride(from: 0, to: dark.height, by: 3) {
            for x in stride(from: 0, to: dark.width, by: 3) {
                let d = dark.at(x, y), c = clear.at(x, y)
                let inMargin = x < margin || y < margin || x >= dark.width - margin || y >= dark.height - margin
                if inMargin && (!near(d, bg) || c[3] > faint) { stained += 1 }
                if max(d[0], d[1], d[2]) > 200 && c[3] < 150 { missing += 1 }
                if c[3] < faint { seeThrough += 1 }
                seen += 1
            }
        }
        XCTAssertEqual(stained, 0, "\(name): something is drawn in the margin, or Dark is not one flat colour", file: file, line: line)
        XCTAssertEqual(missing, 0, "\(name): Dark shows something Clear does not", file: file, line: line)
        XCTAssertGreaterThan(Double(seeThrough) / Double(seen), 0.6, "\(name): Clear still has a box behind the words", file: file, line: line)
    }

    private func workout(pr: Bool = true) -> WorkoutShare.Lines {
        WorkoutShare.Lines(top: "FBEOD · DEC 23 · 1h 29m", label: "VOLUME", volume: "9,833", unit: "kg", bottom: "22 exercises · 23 sets · 1 new best", topLifts: [
            .init(name: "Hip thrust", detail: "86 kg × 10", isPR: pr),
            .init(name: "Close-grip incline machine shoulder press, slow", detail: "187.5 kg × 10", isPR: true),
            .init(name: "Kelso shrug", detail: "109 kg × 10", isPR: false),
            .init(name: "Cable SLDL", detail: "125 kg × 4", isPR: false),
        ])
    }

    func testShareWorkoutIsOneCardOnTwoBackgrounds() throws {
        for layout in WorkoutShareRenderer.Layout.allCases {
            try checkPair("workout-\(layout)") { WorkoutShareRenderer.image(self.workout(), transparent: $0, layout: layout) }
        }
        let black = try pixels(WorkoutShareRenderer.image(workout(), transparent: true, blackInk: true), "workout-black")
        XCTAssertTrue(stride(from: 0, to: black.data.count, by: 4).allSatisfy { black.data[$0] == 0 && black.data[$0 + 1] == 0 && black.data[$0 + 2] == 0 }, "Black ink draws black only")
        XCTAssertTrue(stride(from: 3, to: black.data.count, by: 4).contains { black.data[$0] > 150 }, "Black ink must draw something")
    }

    func testTrophyNeverMovesTheWeights() throws {
        let with = try pixels(WorkoutShareRenderer.image(workout(), layout: .topLifts), "workout-trophies")
        let without = try pixels(WorkoutShareRenderer.image(workout(pr: false), layout: .topLifts), "workout-no-trophies")
        let weights = with.width - 230 // left of here is names and trophies
        var moved = 0
        for y in with.height / 2..<with.height {
            for x in weights..<with.width where !near(with.at(x, y), without.at(x, y)) { moved += 1 }
        }
        XCTAssertEqual(moved, 0)
    }

    private func month(_ facts: [MonthShare.Fact]) -> ShareCard {
        .month(.init(top: "NOVEMBER 2026", label: "VOLUME", volume: "1,165,013", unit: "kg", facts: facts))
    }

    func testShareRecapPictures() throws {
        let full = month([
            .init(label: "Workouts", value: "21"), .init(label: "Sets", value: "315"),
            .init(label: "New bests", value: "14"), .init(label: "Streak", value: "10 weeks"),
            .init(label: "Best lift", value: "180 kg × 10", detail: "Close-grip machine shoulder press"),
            .init(label: "Ranked up", value: "Strong", detail: "Chest, Shoulders, Back, Legs", rank: 3),
        ])
        let quiet = month([.init(label: "Workouts", value: "1"), .init(label: "Sets", value: "4")])
        for shape in [ShareShape.story, .square] {
            try checkPair("recap-\(shape.suffix)") { ShareCardRenderer.render(full, shape: shape, transparent: $0) }
            try checkPair("recap-quiet-\(shape.suffix)") { ShareCardRenderer.render(quiet, shape: shape, transparent: $0) }
        }
    }

    func testShareRankPictures() throws {
        func rank(_ body: RankShare.Body) -> ShareCard {
            .rank(RankShare(title: "OVERALL RANK · DEC 24", rank: 3, progress: 0.04, line: "96% left to Elite · 59 kg bodyweight", body: body))
        }
        let all = rank(.muscles([
            .init(muscle: "Core", rank: 3, detail: "Machine crunch", set: "77 kg × 8"),
            .init(muscle: "Arms", rank: 3, detail: "Machine bicep curl", set: "46 kg × 8"),
            .init(muscle: "Legs", rank: 4, detail: "Calf raise in leg press", set: "187 kg × 10"),
            .init(muscle: "Back", rank: 1, detail: "Close-grip chest-supported machine row, slow", set: "BW + 109 kg × 10"),
            .init(muscle: "Chest", rank: 0, detail: "Bench press", set: "77 kg × 8"),
            .init(muscle: "Shoulders", rank: nil, detail: "Do an overhead press", set: nil),
        ]))
        let one = rank(.lift(exercise: "Close-grip machine shoulder press", facts: [.init(label: "Best", value: "77 kg × 8"), .init(label: "For Elite", value: "92.5 kg × 8")]))
        for shape in [ShareShape.story, .square] {
            try checkPair("rank-\(shape.suffix)") { ShareCardRenderer.render(all, shape: shape, transparent: $0) }
            try checkPair("rank-one-\(shape.suffix)") { ShareCardRenderer.render(one, shape: shape, transparent: $0) }
        }
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400)).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        }
        _ = try pixels(ShareCardRenderer.render(all, shape: .story, transparent: true, photo: photo), "rank-photo")
        _ = try pixels(WorkoutShareRenderer.image(workout(), transparent: true, photo: photo), "workout-photo")
    }

    func testMonthFactsLeaveOutWhatIsEmpty() {
        let quiet = MonthRecapData(workouts: 2, minutes: 90, days: [], sets: 9, volume: 1200, before: 0, lift: nil, bests: [], streak: 0)
        XCTAssertEqual(MonthShare.lines(quiet, month: "October 2026", changes: [], unit: .kg).facts.map(\.label), ["Workouts", "Sets"])

        let lift = MonthRecapData.BestLift(exercise: "Leg press", kg: 180, reps: 10, time: 0, fresh: true)
        let full = MonthRecapData(workouts: 21, minutes: 1174, days: [], sets: 315, volume: 165_013, before: 0, lift: lift, bests: [], streak: 1)
        let lines = MonthShare.lines(full, month: "November 2026", changes: [("Chest", 2, 3), ("Legs", 1, 2), ("Back", 2, 3)], unit: .kg)
        XCTAssertEqual(lines.top, "NOVEMBER 2026")
        XCTAssertEqual(lines.volume, "165,013")
        XCTAssertEqual(lines.facts.map(\.value), ["21", "315", "1 week", "180 kg × 10", "Strong"])
        XCTAssertEqual(lines.facts.last?.detail, "Chest, Back", "Only the muscles that reached the rank on the card")
    }

    func testRankRowsPutTheBestFirstAndUnrankedLast() {
        func best(_ name: String) -> BestRankLift { BestRankLift(exercise: name, lift: name, kg: 80, reps: 5, kind: .weight) }
        let rows = RankShare.rows([
            MuscleRank(muscle: "Core", rank: 0, progress: 0, best: nil, next: nil),
            MuscleRank(muscle: "Chest", rank: 2, progress: 0.1, best: best("Bench press"), next: nil),
            MuscleRank(muscle: "Legs", rank: 2, progress: 0.6, best: best("Squat"), next: nil),
        ], unit: .kg)
        XCTAssertEqual(rows.map(\.muscle), ["Legs", "Chest", "Core"])
        XCTAssertEqual(rows.map(\.word), ["Solid", "Solid", "Unranked"])
        XCTAssertEqual(rows[0].set, "80 kg × 5")
        XCTAssertNil(rows[2].set)
    }

    /// The workout page redraws its rows on every tap: the bin may pop only when it really appears.
    func testBinPopsOnlyWhenItAppears() {
        let arrow = UIView(), bin = UIView()
        bin.isHidden = true
        Motion.swap(arrow, for: bin, on: false)
        XCTAssertTrue(bin.isHidden)
        XCTAssertNil(bin.layer.animation(forKey: Motion.popKey))
        Motion.swap(arrow, for: bin, on: true)
        XCTAssertFalse(bin.isHidden)
        XCTAssertEqual(arrow.alpha, 0)
        XCTAssertEqual(bin.layer.animation(forKey: Motion.popKey) == nil, Motion.isReduced)
        bin.layer.removeAllAnimations()
        Motion.swap(arrow, for: bin, on: true)
        XCTAssertNil(bin.layer.animation(forKey: Motion.popKey), "A redraw must not pop it again")
        Motion.swap(arrow, for: bin, on: false)
        XCTAssertTrue(bin.isHidden)
        XCTAssertEqual(arrow.alpha, 1)
    }
}
