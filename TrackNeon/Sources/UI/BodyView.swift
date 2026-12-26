import UIKit

/// Track's own body figure, front or back. Shapes sit in `BodyShapes`; gaps between muscles are strokes in the skin colour.
final class BodyView: UIView {
    enum Side { case front, back }
    private var shapes: [(layer: CAShapeLayer, path: UIBezierPath)] = []

    /// `colors`: a colour per muscle name; muscles without one stay grey.
    init(side: Side, colors: [String: UIColor] = [:]) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        translatesAutoresizingMaskIntoConstraints = false
        let parts = side == .front ? BodyShapes.front : BodyShapes.back
        add(BodyShapes.whole(side == .front ? BodyShapes.skinFront : BodyShapes.skinBack), Tokens.Color.bodySkin)
        add(BodyShapes.pair(parts.filter { $0.muscle == nil }), Tokens.Color.bodyPlain)
        for muscle in MuscleRanks.muscles {
            add(BodyShapes.pair(parts.filter { $0.muscle == muscle }), colors[muscle] ?? Tokens.Color.bodyMuscle)
        }
        add(BodyShapes.whole(side == .front ? BodyShapes.headFront : BodyShapes.headBack), Tokens.Color.bodyPlain)
        widthAnchor.constraint(equalTo: heightAnchor, multiplier: BodyShapes.box.width / BodyShapes.box.height).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    private func add(_ path: UIBezierPath, _ color: UIColor) {
        let shape = CAShapeLayer()
        shape.fillColor = color.cgColor
        shape.strokeColor = Tokens.Color.bodySkin.cgColor
        shape.lineJoin = .round
        layer.addSublayer(shape)
        shapes.append((shape, path))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = bounds.height / BodyShapes.box.height
        let fit = CGAffineTransform(translationX: bounds.midX, y: 0).scaledBy(x: scale, y: scale)
        for shape in shapes {
            guard let path = shape.path.copy() as? UIBezierPath else { continue }
            path.apply(fit)
            shape.layer.lineWidth = BodyShapes.gap * scale
            shape.layer.path = path.cgPath
        }
    }
}

/// A round close-up of one muscle on the body, green; "All" colours every muscle.
final class BodyPartView: UIView {
    init(muscle: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.cornerRadius = Tokens.Size.control / 2

        let shown = muscle == "All" ? MuscleRanks.muscles : [muscle]
        let body = BodyView(side: muscle == "Back" ? .back : .front, colors: Dictionary(uniqueKeysWithValues: shown.map { ($0, Tokens.Color.green) }))
        addSubview(body)
        let closeUp = BodyShapes.closeUps[muscle] ?? BodyShapes.upperBody
        let scale = Tokens.Size.control / closeUp.size
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Tokens.Size.control),
            heightAnchor.constraint(equalToConstant: Tokens.Size.control),
            body.heightAnchor.constraint(equalToConstant: BodyShapes.box.height * scale),
            body.centerXAnchor.constraint(equalTo: centerXAnchor),
            body.topAnchor.constraint(equalTo: topAnchor, constant: -closeUp.top * scale),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// The figure's right half: x = 0 is the centre line, y runs head to toe, 8 heads tall.
/// An outline is a closed smooth curve through its "x,y" points; "!" marks a sharp corner.
enum BodyShapes {
    /// `muscle` is a `MuscleRanks.muscles` name, or nil for parts Track does not rank.
    struct Part {
        let muscle: String?
        let outline: String
    }
    typealias Point = (at: CGPoint, corner: Bool)

    static let box = CGSize(width: 200, height: 400)
    static let gap: CGFloat = 1.7

    /// The square of the figure that shows a muscle best: where it starts, and how big it is. Every square is centred.
    typealias CloseUp = (top: CGFloat, size: CGFloat)
    static let upperBody: CloseUp = (40, 144)
    static let closeUps: [String: CloseUp] = ["Chest": (45, 124), "Arms": (58, 160), "Legs": (166, 120), "Core": (94, 108)]

    static func points(_ outline: String) -> [Point] {
        outline.split(separator: " ").map { token in
            let xy = token.split(separator: ",").map { CGFloat(Double($0.filter { $0 != "!" }) ?? 0) }
            return (CGPoint(x: xy[0], y: xy[1]), token.hasSuffix("!"))
        }
    }

    static func curve(_ points: [Point]) -> UIBezierPath {
        let n = points.count
        // Catmull-Rom handle: a sixth of the way between the two neighbours, none at a corner.
        func handle(_ i: Int) -> CGVector {
            if points[i % n].corner { return .zero }
            let before = points[(i + n - 1) % n].at, after = points[(i + 1) % n].at
            return CGVector(dx: (after.x - before.x) / 6, dy: (after.y - before.y) / 6)
        }
        let path = UIBezierPath()
        path.move(to: points[0].at)
        for i in 0..<n {
            let from = points[i].at, to = points[(i + 1) % n].at
            let out = handle(i), into = handle(i + 1)
            path.addCurve(
                to: to,
                controlPoint1: CGPoint(x: from.x + out.dx, y: from.y + out.dy),
                controlPoint2: CGPoint(x: to.x - into.dx, y: to.y - into.dy)
            )
        }
        path.close()
        return path
    }

    /// One shape across the centre line (skin, head).
    static func whole(_ outline: String) -> UIBezierPath {
        let right = points(outline)
        let left: [Point] = right.filter { $0.at.x > 0 }.reversed().map { (CGPoint(x: -$0.at.x, y: $0.at.y), $0.corner) }
        return curve(right + left)
    }

    /// Every part on both sides of the body.
    static func pair(_ parts: [Part]) -> UIBezierPath {
        let path = UIBezierPath()
        for part in parts {
            let side = curve(points(part.outline))
            path.append(side)
            side.apply(CGAffineTransform(scaleX: -1, y: 1))
            path.append(side)
        }
        return path
    }

    static let headFront = "0,1.5 8,3.4 14,10.5 15.6,20.5 17.3,22.6 17.4,27 15.4,31.6 13.2,39 8.8,45.6 4,49.2 0,50"
    static let headBack = "0,1.5 8,3.4 14,10.5 15.6,20.5 17.3,22.6 17.4,27 15.4,31.6 13,38.5 9.6,43 0,45"
    static let skinFront = "0,36 9.4,38 10,51 17,58 30,63 43,65.6 54,70 61.6,80 64.4,94 64,106 67,118 70.6,129 73.6,138 79.6,147 84.6,160 87.6,174 89.4,187 91.8,194 96.2,202 98.4,212 98.6,222 96.8,230.4 93.4,234 89.6,232 87.4,224.6 85.6,217.6 83.4,219.6 80.4,219.8 78.8,215.4 78.8,207 79.6,199 78.8,190 74.6,179 67.4,165 61.2,153 58,143 54,132 50,121 47.2,110 46.6,117 43.5,130 38.8,142 36.4,152 37.4,164 40.4,178 43.4,192 45,206 45.4,222 44.4,238 41.8,254 37.9,270 35.2,281 35,293 37.9,307 39,321 36.6,339 32.2,356 29.6,368 30,376 33.6,384 38.4,391.5 37.2,396 31,398 23,397.6 18.6,393.4 17.4,386 17.6,376 18,365 16.2,350 12.6,336 10.8,320 11.4,306 13,294 12,283 9.2,270 6.4,254 3.8,238 2,221 0,207"
    static let skinBack = "0,36 9.4,38 10,51 17,58 30,63 43,65.6 54,70 61.6,80 64.4,94 64,106 67,118 70.6,129 73.6,138 79.6,147 84.6,160 87.6,174 89.4,187 91.8,194 96.2,202 98.4,212 98.6,222 96.8,230.4 93.4,234 89.6,232 87.4,224.6 85.6,217.6 83.4,219.6 80.4,219.8 78.8,215.4 78.8,207 79.6,199 78.8,190 74.6,179 67.4,165 61.2,153 58,143 54,132 50,121 47.2,110 46.6,117 43.5,130 38.8,142 36.4,152 37.4,164 40.4,178 43.4,192 45,206 45.4,222 44.4,238 41.8,254 37.9,270 35.2,281 35,293 37.9,307 39,321 36.6,339 32.2,356 29.6,368 30.4,376 32.6,385 35.4,391.6 33.4,396 25,398 18.4,396 16.8,390 17.2,383 17.8,375 18,365 16.2,350 12.6,336 10.8,320 11.4,306 13,294 12,283 9.2,270 6.4,254 3.8,238 2,221 0,207"

    static let front: [Part] = [
        Part(muscle: nil, outline: "24.4,370! 28.6,376 32.4,384.6 36.8,391.8 35.8,395 31,396.6 23.4,396.2 19.9,392.6 18.8,385 19.4,376"),
        Part(muscle: nil, outline: "80.4,190.4 85.6,189 90.4,191.6 94.8,201.6 97,212 97.2,222 95.6,229.4 93.4,232.4 90.6,230.8 88.6,224 86.4,215.6 84.4,207 81.6,199"),
        Part(muscle: nil, outline: "80,197.4! 82.8,206 84.6,214.4 83,218 81,218.2 80,214.6 80,206.6"),
        Part(muscle: nil, outline: "9,44 9.4,52 7.4,62.5 2,69.5! 2.6,62 6,52"),
        Part(muscle: "Back", outline: "11.4,53.4! 18,59.8 29,64.3 42,66.8! 26,68.6 9.4,67.6! 11.2,61"),
        Part(muscle: "Chest", outline: "0.9,74 4,71.6 19,70.6 36.6,69.4! 41,78 45.8,89! 32,87 16,83 0.9,80!"),
        Part(muscle: "Chest", outline: "0.9,80! 16,83 32,87 45.8,89! 48,97! 43.6,106 33,112.4 19,114 7.5,111.6 1.4,104.6"),
        Part(muscle: "Shoulders", outline: "36.6,69.4! 43,67.4 49.4,69! 55.4,87 57.6,109! 49.6,99 42.4,82"),
        Part(muscle: "Shoulders", outline: "49.4,69! 56.6,73.6 62,83 63,95 57.6,109! 55.4,87"),
        Part(muscle: "Arms", outline: "49,99! 57.6,109! 62.6,119 65.4,129 65.6,139! 60,133.4 54,122.6 49.2,110"),
        Part(muscle: "Arms", outline: "57.6,109! 62.8,100! 65.2,113 69,127 67,137! 65.4,129 62.6,119"),
        Part(muscle: "Arms", outline: "67.6,129.4! 72.6,138.6 78.6,148.6 83,161 86,174 87.4,184! 82,172 76.8,158 71.6,148 66.2,139.6!"),
        Part(muscle: "Arms", outline: "66,139.8! 71.6,148 76.8,158 82,172 87.2,186! 83.6,187! 76.4,170 69.4,155.6 62.2,142!"),
        Part(muscle: "Arms", outline: "62,142! 69.4,155.6 76.4,170 83.4,187! 79.8,187! 73.6,175.6 67.6,163 62.2,152 59.6,143.4!"),
        Part(muscle: "Core", outline: "0.7,118.8 2.6,116.6 10.12,116.04 16,115.2 18,118.2 18.7,122 18.6,125.4 16.4,127.2 10.45,127.4 2.6,127.4 0.7,125.2 0.6,122"),
        Part(muscle: "Core", outline: "0.7,130.2 2.6,128 10.45,127.68 16.6,127.2 18.6,129.6 18.8,133.7 18.2,137.4 16,139.2 10.23,139.4 2.6,139.4 0.7,137.2 0.6,133.7"),
        Part(muscle: "Core", outline: "0.7,142.2 2.6,140 10.23,139.88 16.2,139.7 18.2,141.6 17.9,146.3 16.8,150.6 14.6,152.4 9.46,152.6 2.6,152.6 0.7,150.4 0.6,146.3"),
        Part(muscle: "Core", outline: "0.7,155.6 2.6,153.4 9,153.4 15,153 16.8,155 15.8,168 11.6,184 5,198 1.4,200.4 0.7,196 0.6,176"),
        Part(muscle: "Core", outline: "19.4,116 26,114.6 35,112.6 45,107! 45.6,117 43,127 40.4,136 36.8,147 35.4,158 38,171! 28,178 13,188.6! 17,169 18.4,152 19.8,138 20,126"),
        Part(muscle: "Legs", outline: "36.8,176! 41,187 43.8,203 43.8,220! 39.2,203"),
        Part(muscle: "Legs", outline: "33.4,178! 36.6,176.6! 33.2,197 24.2,221 16.8,246 15,266 16.8,288! 13,282 11.4,266 12.6,246 20,219 28.6,197"),
        Part(muscle: "Legs", outline: "32,180! 28.4,197 20,219 13,241! 9,222 6.4,203.4! 18.6,192"),
        Part(muscle: "Legs", outline: "5.6,204.4! 8.6,222 12.6,243! 11.2,257 10.4,269! 7.2,252 4.6,236 2.8,220 2.4,207.4!"),
        Part(muscle: "Legs", outline: "36,184! 39,204 38.4,228 33.6,252 27.2,273! 23,254 22.6,236 28,213"),
        Part(muscle: "Legs", outline: "39.4,204! 43.6,222 42.8,238 40.2,253 36.4,268 32.2,279.4! 27.6,273! 33.6,252 38.4,228"),
        Part(muscle: "Legs", outline: "22.2,236! 23,254 26.8,273.4! 23.4,281 18.4,284.4 15.2,268 17,248"),
        Part(muscle: nil, outline: "25,277.6 30,281.4 30.4,288.6 25.4,295.6 20,290.6 19.8,283"),
        Part(muscle: "Legs", outline: "27,297! 31.6,307 33,321 30.4,341 24.6,366! 23.8,343 24,318"),
        Part(muscle: "Legs", outline: "32,294! 36.6,308 37.6,321 35.2,339 29.2,364! 30.4,341 33,321 31.6,307"),
        Part(muscle: "Legs", outline: "17,296! 20.6,309 21.4,326 19,352! 14.2,336 12.2,320 13,305"),
    ]

    static let back: [Part] = [
        Part(muscle: "Back", outline: "0.7,46.4! 7.4,46.4 10.4,53 18,60.4 30,64.8 45,68! 32,72.4 20,78.6! 10,78 0.7,75.6!"),
        Part(muscle: "Back", outline: "0.7,75.6! 10,78 20,78.6! 17,90 10,112 0.7,136!"),
        Part(muscle: "Shoulders", outline: "30.6,73.6! 39,69.8 49.4,69! 55.4,87 57.6,109! 49.6,99 41,85"),
        Part(muscle: "Shoulders", outline: "49.4,69! 56.6,73.6 62,83 63,95 57.6,109! 55.4,87"),
        Part(muscle: "Back", outline: "20.4,79! 30.4,73.8! 41,85 49,98.4! 36,98.4 19.8,103.4! 17.4,92"),
        Part(muscle: "Back", outline: "19.8,103.6! 36,98.6 49,98.6! 47.4,107.4! 37,111.4 25,109.6"),
        Part(muscle: "Back", outline: "16.4,95! 19.8,104 27,110.6 38,111.4 47.2,107.8! 46,119 42,132 36.2,145! 30,155 22.4,163! 12,150 1.6,136! 10,113"),
        Part(muscle: "Back", outline: "0.8,137.6! 11.6,150.6 22,163.6! 17.6,177 0.8,190!"),
        Part(muscle: "Core", outline: "37.2,145.4! 35.6,156 38.2,169.6! 30.4,168 23,163.4! 31,155"),
        Part(muscle: "Legs", outline: "22.6,164! 30.4,168.6 38.6,170.4! 42.8,188 44,205! 33,189 18,178.4!"),
        Part(muscle: "Legs", outline: "0.8,191.6 8,184.4 18,179.4 32,188 42,202 43.2,213 35,219.6 20,221.6 7,218 0.9,209"),
        Part(muscle: "Legs", outline: "22.6,222! 33,220.8 42.6,215! 42,232 39.4,250 34.8,286! 29.6,272 25.2,250"),
        Part(muscle: "Legs", outline: "12,220.6! 22.6,222! 25.2,250 24,270 14.8,288! 13.8,268 12.8,245"),
        Part(muscle: "Legs", outline: "3,217! 12,220.6! 12.8,245 13.4,276! 9.2,260 5.6,240"),
        Part(muscle: "Legs", outline: "17.6,290! 24.4,293! 24.8,312 24.4,335! 19.6,341 14.4,332 12.2,316 13.4,301"),
        Part(muscle: "Legs", outline: "24.4,293! 31.4,289! 36.4,302 37.6,315 34.6,328 29.6,334 24.4,330! 24.8,312"),
        Part(muscle: "Legs", outline: "13.4,331! 19.6,341.6 24.4,336! 24.2,350 22.6,368! 18.2,352"),
        Part(muscle: "Legs", outline: "24.6,331! 30,334.6 37.4,322! 35,340 26.4,368! 25.2,350"),
        Part(muscle: nil, outline: "24.4,346! 25.8,362 28,374 31.2,385 33.4,391.4 31,395 25,396.4 19.8,394.8 18.2,390 19.6,381 21.8,370 23.4,360"),
        Part(muscle: nil, outline: "80.4,190.4 85.6,189 90.4,191.6 94.8,201.6 97,212 97.2,222 95.6,229.4 93.4,232.4 90.6,230.8 88.6,224 86.4,215.6 84.4,207 81.6,199"),
        Part(muscle: nil, outline: "80,197.4! 82.8,206 84.6,214.4 83,218 81,218.2 80,214.6 80,206.6"),
        Part(muscle: "Arms", outline: "49,99! 57.6,109! 61.4,118 63.6,128 61.6,133 58,130 54,122.6 49.2,110"),
        Part(muscle: "Arms", outline: "57.6,109! 62.8,100! 65.2,113 69,127 67,134.4! 64.2,128 61.4,118"),
        Part(muscle: nil, outline: "62,133 66,134 67.4,139 64.4,143 60.4,140"),
        Part(muscle: "Arms", outline: "67.6,129.4! 72.6,138.6 78.6,148.6 83,161 86,174 87.4,184! 82,172 76.8,158 71.6,148 66.2,139.6!"),
        Part(muscle: "Arms", outline: "67.6,141.4! 71.6,148 76.8,158 82,172 87.2,186! 83.6,187! 76.4,170 69.4,155.6 64.6,144.6!"),
        Part(muscle: "Arms", outline: "62,142! 69.4,155.6 76.4,170 83.4,187! 79.8,187! 73.6,175.6 67.6,163 62.2,152 59.6,143.4!"),
    ]
}
