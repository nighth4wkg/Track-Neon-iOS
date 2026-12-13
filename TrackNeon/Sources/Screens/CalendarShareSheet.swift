import UIKit

struct CalendarShareData: Sendable {
    let monthTitle: String
    let monthUpper: String
    let leadingBlanks: Int
    let daysInMonth: Int
    let trainedDays: Set<Int>
    let workoutCount: Int
    let totalMinutes: Int
    let totalVolume: Double
    let unit: WeightUnit

    var gymDayCount: Int { trainedDays.count }
    var weekCount: Int { Int(ceil(Double(leadingBlanks + daysInMonth) / 7.0)) }

    var summaryLine: String {
        var parts: [String] = []
        if workoutCount > 0 { parts.append(Format.plural(workoutCount, "workout")) }
        if totalMinutes > 0 { parts.append(Format.hoursMinutes(totalMinutes)) }
        if totalVolume > 0 { parts.append("\(Format.total(totalVolume, unit: unit)) \(unit.rawValue)") }
        return parts.isEmpty ? "No workouts logged yet" : parts.joined(separator: Format.dot)
    }

    static func build(sessions: [Session], month: Date, unit: WeightUnit) -> CalendarShareData {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month], from: month)
        let monthStart = cal.date(from: DateComponents(year: comps.year, month: comps.month, day: 1)) ?? month
        let weekday = cal.component(.weekday, from: monthStart) // 1=Sun, 2=Mon
        let leading = (weekday + 5) % 7
        let daysInMonth = cal.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        let targetYear = comps.year ?? 0
        let targetMonth = comps.month ?? 0

        var trained = Set<Int>()
        var workouts = 0
        var minutes = 0
        var volume = 0.0
        for s in sessions {
            guard let fin = s.finishedAt else { continue }
            let d = Date(timeIntervalSince1970: Double(fin) / 1000)
            let dc = cal.dateComponents([.year, .month, .day], from: d)
            guard dc.year == targetYear, dc.month == targetMonth, let day = dc.day else { continue }
            trained.insert(day)
            workouts += 1
            minutes += Metrics.sessionMinutes(s)
            volume += Metrics.volume(s)
        }

        let title = Format.monthYear(monthStart)
        return CalendarShareData(
            monthTitle: title,
            monthUpper: title.uppercased(),
            leadingBlanks: leading,
            daysInMonth: daysInMonth,
            trainedDays: trained,
            workoutCount: workouts,
            totalMinutes: minutes,
            totalVolume: volume,
            unit: unit
        )
    }
}

enum CalendarShareRenderer {
    static let storySize = CGSize(width: 1080, height: 1920)
    static let squareSize = CGSize(width: 1080, height: 1080)
    private static let scale: CGFloat = 3
    private static let pad: CGFloat = 26 * scale
    private static let storySafe: CGFloat = 58 * scale

    static func render(_ data: CalendarShareData, shape: ShareShape, transparent: Bool = false, photo: UIImage? = nil) -> UIImage {
        switch shape {
        case .story: return renderStory(data, transparent: transparent, photo: photo)
        case .square: return renderSquare(data, transparent: transparent, photo: photo)
        }
    }

    private static func renderStory(_ data: CalendarShareData, transparent: Bool, photo: UIImage?) -> UIImage {
        let size = storySize
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = !transparent || photo != nil
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let cg = ctx.cgContext
            if !transparent {
                Tokens.Color.bg.setFill()
                cg.fill(CGRect(origin: .zero, size: size))
            } else if let photo {
                ShareCardRenderer.drawPhotoBackground(photo, in: size, cg: cg)
            }

            let innerW = size.width - 2 * pad

            // Top-down layout so 4-, 5-, and 6-week months never collide with the header
            let monthFont = UIFont.systemFont(ofSize: 13 * scale, weight: .semibold)
            let topY = storySafe
            drawText(
                data.monthUpper,
                at: CGPoint(x: pad, y: topY),
                font: monthFont,
                color: UIColor.white.withAlphaComponent(0.62),
                track: 0.08
            )
            let markSide: CGFloat = 20 * scale
            let ink = TrackMarkView.markPath(side: markSide).bounds
            let markCenterY = topY + monthFont.lineHeight / 2
            drawMark(
                in: CGRect(x: size.width - pad - ink.maxX, y: markCenterY - ink.midY, width: markSide, height: markSide),
                color: UIColor.white.withAlphaComponent(0.75)
            )

            // Hero lockup cleanly below NOVEMBER 2026
            let numFont = UIFont.monospacedDigitSystemFont(ofSize: 54 * scale, weight: .semibold)
            let unitFont = UIFont.systemFont(ofSize: 22 * scale, weight: .regular)
            let numStr = "\(data.gymDayCount)"
            let dayWord = data.gymDayCount == 1 ? "day" : "days"
            let numAttr = NSMutableAttributedString(string: numStr, attributes: [
                .font: numFont,
                .foregroundColor: UIColor.white,
                .kern: -0.03 * numFont.pointSize,
            ])
            if numAttr.length > 0 { numAttr.removeAttribute(.kern, range: NSRange(location: numAttr.length - 1, length: 1)) }
            let numSize = numAttr.size()
            let numY = topY + ceil(monthFont.lineHeight) + 26 * scale
            numAttr.draw(at: CGPoint(x: pad - 1 * scale, y: numY))
            drawText(
                dayWord,
                at: CGPoint(x: pad - 1 * scale + numSize.width + 8 * scale, y: numY + numFont.ascender - unitFont.ascender),
                font: unitFont,
                color: UIColor.white.withAlphaComponent(0.62)
            )

            let statsFont = UIFont.systemFont(ofSize: 14 * scale, weight: .regular)
            let statsY = numY + ceil(numSize.height) + 10 * scale
            drawText(data.summaryLine, at: CGPoint(x: pad, y: statsY), font: statsFont, color: UIColor.white.withAlphaComponent(0.65))

            // Hairline divider
            let ruleY = statsY + ceil(statsFont.lineHeight) + 24 * scale
            UIColor.white.withAlphaComponent(0.08).setFill()
            cg.fill(CGRect(x: pad, y: ruleY, width: innerW, height: 1.5))

            // Calendar grid with tight weekday rhythm and generous row height
            let gridTop = ruleY + 24 * scale
            let gridBottom = size.height - storySafe
            let wdH: CGFloat = 15 * scale
            let wdGap: CGFloat = 10 * scale
            let cellH = min(52 * scale, (gridBottom - gridTop - wdH - wdGap) / CGFloat(data.weekCount))

            drawCalendarGrid(
                data,
                in: CGRect(x: pad, y: gridTop, width: innerW, height: wdH + wdGap + cellH * CGFloat(data.weekCount)),
                cg: cg,
                wdH: wdH,
                wdGap: wdGap,
                cellH: cellH,
                dayFontSize: 17 * scale,
                dotRadius: 2.8 * scale,
                dotGap: 5 * scale
            )
        }
    }

    private static func renderSquare(_ data: CalendarShareData, transparent: Bool, photo: UIImage?) -> UIImage {
        let size = squareSize
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = !transparent || photo != nil
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let cg = ctx.cgContext
            if !transparent {
                Tokens.Color.bg.setFill()
                cg.fill(CGRect(origin: .zero, size: size))
            } else if let photo {
                ShareCardRenderer.drawPhotoBackground(photo, in: size, cg: cg)
            }

            let sqPad: CGFloat = 24 * scale
            let innerW = size.width - 2 * sqPad
            let topY = sqPad

            // Header: Month Year on left, icon-only Track mark aligned on right
            let titleFont = UIFont.systemFont(ofSize: 24 * scale, weight: .bold)
            drawText(
                data.monthTitle,
                at: CGPoint(x: sqPad, y: topY),
                font: titleFont,
                color: Tokens.Color.text,
                track: -0.02
            )
            let sqMark: CGFloat = 20 * scale
            let ink = TrackMarkView.markPath(side: sqMark).bounds
            let markCenterY = topY + titleFont.lineHeight / 2
            drawMark(
                in: CGRect(x: size.width - sqPad - ink.maxX, y: markCenterY - ink.midY, width: sqMark, height: sqMark),
                color: UIColor.white.withAlphaComponent(0.72)
            )

            // Quiet single-line footer at bottom
            let footFont = UIFont.systemFont(ofSize: 13 * scale, weight: .regular)
            let footY = size.height - sqPad - ceil(footFont.lineHeight)
            drawText(data.summaryLine, at: CGPoint(x: sqPad, y: footY), font: footFont, color: Tokens.Color.muted)

            // Calendar grid with tight weekday gap and collision-free 6-row spacing
            let gridTop = topY + ceil(titleFont.lineHeight) + 18 * scale
            let gridBottom = footY - 14 * scale
            let wdH: CGFloat = 14 * scale
            let wdGap: CGFloat = 6 * scale
            let cellH = (gridBottom - gridTop - wdH - wdGap) / CGFloat(data.weekCount)

            drawCalendarGrid(
                data,
                in: CGRect(x: sqPad, y: gridTop, width: innerW, height: gridBottom - gridTop),
                cg: cg,
                wdH: wdH,
                wdGap: wdGap,
                cellH: cellH,
                dayFontSize: 15 * scale,
                dotRadius: 2.3 * scale,
                dotGap: 3.5 * scale
            )
        }
    }

    private static func drawCalendarGrid(
        _ data: CalendarShareData,
        in rect: CGRect,
        cg: CGContext,
        wdH: CGFloat,
        wdGap: CGFloat,
        cellH: CGFloat,
        dayFontSize: CGFloat,
        dotRadius: CGFloat,
        dotGap: CGFloat
    ) {
        let colW = rect.width / 7.0
        let wdFont = UIFont.systemFont(ofSize: 11 * scale, weight: .semibold)
        for (i, letter) in ["M", "T", "W", "T", "F", "S", "S"].enumerated() {
            drawText(
                letter,
                at: CGPoint(x: rect.minX + colW * (CGFloat(i) + 0.5), y: rect.minY),
                font: wdFont,
                color: Tokens.Color.muted.withAlphaComponent(0.75),
                align: .center
            )
        }

        let gridTop = rect.minY + wdH + wdGap
        let hitFont = UIFont.monospacedDigitSystemFont(ofSize: dayFontSize, weight: .semibold)
        let restFont = UIFont.monospacedDigitSystemFont(ofSize: dayFontSize, weight: .regular)
        let contentH = hitFont.lineHeight + dotGap + dotRadius * 2

        for day in 1...data.daysInMonth {
            let idx = data.leadingBlanks + day - 1
            let row = idx / 7
            let col = idx % 7
            let cx = rect.minX + colW * (CGFloat(col) + 0.5)
            let cellTop = gridTop + CGFloat(row) * cellH
            let hit = data.trainedDays.contains(day)

            let font = hit ? hitFont : restFont
            let color = hit ? UIColor.white : Tokens.Color.muted.withAlphaComponent(0.62)
            let numY = cellTop + (cellH - contentH) / 2
            drawText("\(day)", at: CGPoint(x: cx, y: numY), font: font, color: color, align: .center)

            if hit {
                let dotY = numY + font.lineHeight + dotGap + dotRadius
                Tokens.Color.green.setFill()
                cg.fillEllipse(in: CGRect(x: cx - dotRadius, y: dotY - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
            }
        }
    }

    private static func drawMark(in rect: CGRect, color: UIColor) {
        let path = TrackMarkView.markPath(side: rect.width)
        path.apply(CGAffineTransform(translationX: rect.minX, y: rect.minY))
        path.usesEvenOddFillRule = true
        color.setFill()
        path.fill()
    }

    private static func drawText(_ text: String, at point: CGPoint, font: UIFont, color: UIColor, track: CGFloat = 0, align: NSTextAlignment = .left) {
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if track != 0 { attrs[.kern] = track * font.pointSize }
        let s = NSAttributedString(string: text, attributes: attrs)
        let sz = s.size()
        var x = point.x
        if align == .center { x -= sz.width / 2 }
        else if align == .right { x -= sz.width }
        s.draw(at: CGPoint(x: x, y: point.y))
    }
}

/// Share a monthly gym calendar as a crisp flat Story or Square card (dark background or transparent PNG).
final class CalendarShareSheetController: BaseShareSheetController {
    private let data: CalendarShareData
    private let bgSeg = SegControl(options: ["Dark", "Clear"], selected: 0, compact: true)
    private var photoRowWrap: UIView!
    private var aspectConstraint: NSLayoutConstraint?

    private var shape: ShareShape { ShareShape(rawValue: topSeg.selectedIndex) ?? .story }
    private var isTransparent: Bool { bgSeg.selectedIndex == 1 }

    override var shareFileName: String {
        let suffix = (isTransparent && pickedPhoto == nil) ? "\(shape.suffix)-clear" : shape.suffix
        return "track-calendar-\(suffix).png"
    }
    override var copyToastMessage: String { (isTransparent && pickedPhoto == nil) ? "Sticker copied to clipboard" : "Copied to clipboard" }

    init(data: CalendarShareData) {
        self.data = data
        super.init(title: "Share calendar", subtitle: data.monthTitle, topOptions: ["Story", "Square"])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        topSeg.onChange = { [weak self] _ in self?.refresh() }
        bgSeg.onChange = { [weak self] _ in
            guard let self else { return }
            if !self.isTransparent { self.pickedPhoto = nil }
            self.refresh()
        }

        let card = CardGroupView(inSheet: true)
        let bgRow = ListRowButton(title: "Background", trailingView: bgSeg, minHeight: Tokens.Size.row)
        let photoWrap = UIStackView(arrangedSubviews: [HairlineView(), makePhotoRow()])
        photoWrap.axis = .vertical
        photoWrap.spacing = 0
        photoWrap.isHidden = true
        photoWrap.alpha = 0
        self.photoRowWrap = photoWrap
        let bgSlot = UIStackView(arrangedSubviews: [bgRow, photoWrap])
        bgSlot.axis = .vertical
        bgSlot.spacing = 0
        card.addRow(bgSlot)
        setSettingsView(card)

        refresh()
    }

    override func photoDidChange() {
        refresh()
    }

    private func refresh() {
        let currentShape = shape
        let transparent = isTransparent
        let photo = transparent ? pickedPhoto : nil
        setSettingsRowsVisible([(photoRowWrap, transparent)], animated: true)
        previewImage.backgroundColor = (transparent && photo == nil) ? Self.checker() : Tokens.Color.bg

        aspectConstraint?.isActive = false
        let ratio = currentShape.size.width / currentShape.size.height
        let nextAspect = previewImage.widthAnchor.constraint(equalTo: previewImage.heightAnchor, multiplier: ratio)
        nextAspect.priority = .defaultHigh
        nextAspect.isActive = true
        aspectConstraint = nextAspect

        let token = beginRender()
        let dataCopy = data
        Self.renderOffMain(data: dataCopy, shape: currentShape, transparent: transparent, photo: photo) { [weak self] img in
            Task { @MainActor in
                self?.finishRender(img, token: token)
            }
        }
    }

    nonisolated private static func renderOffMain(
        data: CalendarShareData,
        shape: ShareShape,
        transparent: Bool,
        photo: UIImage?,
        completion: @escaping @Sendable (UIImage) -> Void
    ) {
        Task.detached(priority: .userInitiated) {
            completion(CalendarShareRenderer.render(data, shape: shape, transparent: transparent, photo: photo))
        }
    }
}
