import UIKit

/// What every share picture is drawn with: one frame, one mark, one way to lay out text.
/// Dark and Clear are the same picture; only what is behind it changes.
enum ShareCanvas {
    typealias Block = (size: CGSize, draw: (CGPoint) -> Void)

    static let scale: CGFloat = 3
    static let pad: CGFloat = 24 * scale
    // Story apps cover the top and bottom of the picture with their own bars.
    static let storySafe: CGFloat = 56 * scale
    static let markSize: CGFloat = 28 * scale
    static let capsTrack: CGFloat = 0.08
    static let quietAlpha: CGFloat = 0.72
    private static let markAlpha: CGFloat = 0.80
    private static let markShadowBlur: CGFloat = 6 * scale
    private static let softShadowOffset = CGSize(width: 0, height: 1 * scale)
    private static let softShadowBlur: CGFloat = 4 * scale
    private static let shadowAlpha: CGFloat = 0.45
    private static let topAlpha: CGFloat = 0.78
    private static let topSize: CGFloat = 11 * scale
    private static let labelSize: CGFloat = 10 * scale
    private static let numberSize: CGFloat = 44 * scale
    private static let unitSize: CGFloat = 20 * scale
    private static let labelGap: CGFloat = 8 * scale
    private static let numberGap: CGFloat = 3 * scale
    private static let unitGap: CGFloat = 6 * scale
    private static let numberTrack: CGFloat = -0.03
    private static let opticalShift: CGFloat = 3 * scale

    /// `shade` darkens a photo so the words read. `soft` puts a faint shadow behind everything, for a clear picture laid over a bright photo.
    static func image(_ size: CGSize, transparent: Bool, photo: UIImage?, soft: Bool, shade: (CGContext) -> Void, draw: () -> Void) -> UIImage {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = !transparent || photo != nil
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let cg = ctx.cgContext
            if let photo {
                photo.draw(in: fillRect(photo.size, in: size))
                shade(cg)
            } else if !transparent {
                Tokens.Color.bg.setFill()
                cg.fill(CGRect(origin: .zero, size: size))
            }
            guard soft else { draw(); return }
            cg.setShadow(offset: softShadowOffset, blur: softShadowBlur, color: UIColor.black.withAlphaComponent(shadowAlpha).cgColor)
            cg.beginTransparencyLayer(auxiliaryInfo: nil) // one shadow for the whole picture, not one per word
            draw()
            cg.endTransparencyLayer()
        }
    }

    static func fillRect(_ image: CGSize, in box: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0 else { return CGRect(origin: .zero, size: box) }
        let ratio = max(box.width / image.width, box.height / image.height)
        let w = image.width * ratio
        let h = image.height * ratio
        return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
    }

    /// The mark in the top right corner. Placed by its drawn shape, not its box, so its gaps equal the text's.
    static func drawMark(in canvas: CGSize, top: CGFloat, color: UIColor = .white, shadow: Bool = false) {
        guard let cg = UIGraphicsGetCurrentContext() else { return }
        let path = TrackMarkView.markPath(side: markSize)
        let ink = path.bounds
        path.apply(CGAffineTransform(translationX: canvas.width - pad - ink.maxX, y: top - ink.minY))
        path.usesEvenOddFillRule = true
        cg.saveGState()
        if shadow { cg.setShadow(offset: .zero, blur: markShadowBlur, color: UIColor.black.withAlphaComponent(shadowAlpha).cgColor) }
        color.withAlphaComponent(markAlpha).setFill()
        path.fill()
        cg.restoreGState()
    }

    static func text(_ s: String, size: CGFloat, weight: UIFont.Weight = .regular, digits: Bool = false, color: UIColor, track: CGFloat = 0) -> NSAttributedString {
        let font = digits ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
        return NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: track * size])
    }

    /// Texts under each other, each with the gap above it; a long one wraps instead of being cut.
    static func column(_ texts: [(NSAttributedString, CGFloat)], width: CGFloat) -> Block {
        var y: CGFloat = 0
        var widest: CGFloat = 0
        var placed: [(NSAttributedString, CGRect)] = []
        for (text, gap) in texts {
            y += placed.isEmpty ? 0 : gap
            let box = text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, context: nil)
            placed.append((text, CGRect(x: 0, y: y, width: width, height: ceil(box.height))))
            widest = max(widest, ceil(box.width))
            y += ceil(box.height)
        }
        return (CGSize(width: widest, height: y), { o in
            for (text, box) in placed {
                text.draw(with: box.offsetBy(dx: o.x, dy: o.y), options: .usesLineFragmentOrigin, context: nil)
            }
        })
    }

    static func grid(columns: Int, width: CGFloat, columnGap: CGFloat, rowGap: CGFloat, cells: [(CGFloat) -> Block]) -> Block {
        let cellWidth = (width - columnGap * CGFloat(columns - 1)) / CGFloat(columns)
        let blocks = cells.map { $0(cellWidth) }
        var y: CGFloat = 0
        var origins: [CGPoint] = []
        for start in stride(from: 0, to: blocks.count, by: columns) {
            let row = blocks[start..<min(start + columns, blocks.count)]
            y += start == 0 ? 0 : rowGap
            for i in row.indices { origins.append(CGPoint(x: CGFloat(i - start) * (cellWidth + columnGap), y: y)) }
            y += row.map(\.size.height).max() ?? 0
        }
        return (CGSize(width: width, height: y), { o in
            for (block, at) in zip(blocks, origins) { block.draw(CGPoint(x: o.x + at.x, y: o.y + at.y)) }
        })
    }

    static func topLine(_ s: String, color: UIColor) -> NSAttributedString {
        text(s, size: topSize, weight: .semibold, color: color.withAlphaComponent(topAlpha), track: capsTrack)
    }

    static func capsLabel(_ s: String, color: UIColor) -> NSAttributedString {
        text(s, size: labelSize, weight: .semibold, color: color.withAlphaComponent(quietAlpha), track: capsTrack)
    }

    /// Top line and small VOLUME label over the big number.
    static func volumeHead(top: String, label: String, volume: String, unit: String, color: UIColor, width: CGFloat) -> Block {
        let head = column([(topLine(top, color: color), 0), (capsLabel(label, color: color), labelGap)], width: width)
        let number = NSMutableAttributedString(attributedString: text(volume, size: numberSize, weight: .semibold, digits: true, color: color, track: numberTrack))
        // Tracking after the last digit would eat the gap before the unit.
        if number.length > 0 { number.removeAttribute(.kern, range: NSRange(location: number.length - 1, length: 1)) }
        let unitText = text(unit, size: unitSize, color: color.withAlphaComponent(topAlpha))
        let numberSizeDrawn = number.size()
        let numberY = head.size.height + numberGap
        let drop = UIFont.monospacedDigitSystemFont(ofSize: numberSize, weight: .semibold).ascender - UIFont.systemFont(ofSize: unitSize).ascender
        return (CGSize(width: width, height: numberY + ceil(numberSizeDrawn.height)), { o in
            head.draw(o)
            // Big digits carry side bearing; nudge left so they line up with the small text.
            number.draw(at: CGPoint(x: o.x - opticalShift, y: o.y + numberY))
            unitText.draw(at: CGPoint(x: o.x - opticalShift + numberSizeDrawn.width + unitGap, y: o.y + numberY + drop))
        })
    }
}
