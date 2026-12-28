import UIKit

/// A badge as a medal: the shape says what you did, the metal how hard it was, the number how many.
/// Not earned yet, it is an empty dark slot with a thin outline in the metal's colour.
final class MedalView: UIImageView {
    init(quest: QuestDef, earned: Bool, size: CGFloat) {
        super.init(image: MedalView.draw(quest, earned: earned, size: size))
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func draw(_ quest: QuestDef, earned: Bool, size: CGFloat) -> UIImage {
        let metal = Tokens.Color.metal(quest.difficulty)
        let shape = MedalShapes.path(quest.metric).cgPath
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { renderer in
            let ctx = renderer.cgContext
            let scale = size / MedalShapes.box.width
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -MedalShapes.box.minX, y: -MedalShapes.box.minY)
            ctx.setLineJoin(.round)

            func stroke(_ color: UIColor, _ width: CGFloat) {
                ctx.addPath(shape)
                ctx.setLineWidth(width)
                ctx.setStrokeColor(color.cgColor)
                ctx.strokePath()
            }
            /// Fills the shape, or only its edge when a width is given.
            func shine(_ colors: [UIColor], edge: CGFloat? = nil) {
                ctx.saveGState()
                ctx.addPath(shape)
                if let edge {
                    ctx.setLineWidth(edge)
                    ctx.replacePathWithStrokedPath()
                }
                ctx.clip()
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: nil) {
                    ctx.drawLinearGradient(
                        gradient, start: MedalShapes.lightFrom, end: MedalShapes.lightTo,
                        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                    )
                }
                ctx.restoreGState()
            }

            if earned {
                ctx.saveGState()
                ctx.translateBy(x: 0, y: MedalShapes.shadowDrop)
                stroke(Tokens.Color.medalShadow, MedalShapes.rim)
                ctx.restoreGState()
                shine([metal.light, metal.mid, metal.dark], edge: MedalShapes.rim)
                shine([metal.faceDark, metal.faceLight])
                // The inner edge is lit from the other side, which reads as a step down to the face.
                shine([metal.dark, metal.mid, metal.light], edge: MedalShapes.bevel)
            } else {
                stroke(Tokens.Color.medalSlotRim, MedalShapes.rim)
                ctx.addPath(shape)
                ctx.setFillColor(Tokens.Color.medalSlot.cgColor)
                ctx.fillPath()
                stroke(metal.outline, MedalShapes.outline)
            }
            drawNumber(quest, color: earned ? metal.light : Tokens.Color.medalSlotNumber)
        }
    }

    private static func drawNumber(_ quest: QuestDef, color: UIColor) {
        let digits = String(quest.threshold)
        let font = MedalShapes.font(digits: digits.count)
        let number = NSAttributedString(string: digits, attributes: [.font: font, .foregroundColor: color, .kern: MedalShapes.kern])
        // The kern also follows the last digit, so it is taken back out of the width.
        let x = MedalShapes.center.x - (number.size().width - MedalShapes.kern) / 2
        let baseline = MedalShapes.center.y + MedalShapes.numberShift(quest.metric) + font.capHeight / 2
        number.draw(at: CGPoint(x: x, y: baseline - font.ascender))
    }
}

/// Medal outlines on a 96-point drawing; `box` is the part a medal fills, so its image has no empty border.
private enum MedalShapes {
    static let box = CGRect(x: 8, y: 8, width: 80, height: 80)
    static let center = CGPoint(x: 48, y: 48)
    static let lightFrom = CGPoint(x: 26, y: 10)
    static let lightTo = CGPoint(x: 62, y: 88)
    static let rim: CGFloat = 10
    static let bevel: CGFloat = 3
    static let outline: CGFloat = 1.6
    static let shadowDrop: CGFloat = 2
    static let kern: CGFloat = -0.8

    static func font(digits: Int) -> UIFont {
        .systemFont(ofSize: digits == 1 ? 32 : digits == 2 ? 30 : 24, weight: .bold)
    }

    /// Shields and pentagons carry their weight off centre.
    static func numberShift(_ metric: QuestDef.Metric) -> CGFloat {
        switch metric {
        case .streak: return -3.5
        case .exercises: return 1
        default: return 0
        }
    }

    static func path(_ metric: QuestDef.Metric) -> UIBezierPath {
        switch metric {
        case .sessions:
            return rounded(polygon(6, radius: 34), by: 3)
        case .sets:
            return UIBezierPath(arcCenter: center, radius: 31.5, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
        case .days:
            return rounded(polygon(4, radius: 39.5, turn: .pi / 4), by: 4)
        case .weeklySessions:
            return rounded(polygon(8, radius: 33, turn: .pi / 8), by: 3)
        case .exercises:
            return rounded(polygon(5, radius: 35, drop: 2), by: 3)
        case .records, .recordSessions, .weeklyRecordSessions:
            return scallops(12, radius: 31.8, depth: 0.045)
        case .streak:
            return rounded([
                CGPoint(x: 48, y: 14.5), CGPoint(x: 77.5, y: 24), CGPoint(x: 75.5, y: 54.5),
                CGPoint(x: 48, y: 82), CGPoint(x: 20.5, y: 54.5), CGPoint(x: 18.5, y: 24),
            ], by: 3)
        }
    }

    private static func polygon(_ sides: Int, radius: CGFloat, turn: CGFloat = 0, drop: CGFloat = 0) -> [CGPoint] {
        (0..<sides).map { i in
            let angle = turn + CGFloat(i) * 2 * .pi / CGFloat(sides) - .pi / 2
            return CGPoint(x: center.x + radius * cos(angle), y: center.y + drop + radius * sin(angle))
        }
    }

    private static func rounded(_ points: [CGPoint], by corner: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        for (i, point) in points.enumerated() {
            func toward(_ other: CGPoint) -> CGPoint {
                let share = corner / hypot(other.x - point.x, other.y - point.y)
                return CGPoint(x: point.x + (other.x - point.x) * share, y: point.y + (other.y - point.y) * share)
            }
            let start = toward(points[(i + points.count - 1) % points.count])
            if i == 0 { path.move(to: start) } else { path.addLine(to: start) }
            path.addQuadCurve(to: toward(points[(i + 1) % points.count]), controlPoint: point)
        }
        path.close()
        return path
    }

    private static func scallops(_ count: Int, radius: CGFloat, depth: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        let steps = count * 20
        for i in 0..<steps {
            let angle = CGFloat(i) * 2 * .pi / CGFloat(steps)
            let reach = radius * (1 + depth * cos(CGFloat(count) * angle))
            let point = CGPoint(x: center.x + reach * sin(angle), y: center.y - reach * cos(angle))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.close()
        return path
    }
}
