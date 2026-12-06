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
    private static let pad: CGFloat = 28 * scale
    private static let storySafe: CGFloat = 60 * scale
    private static let markSize: CGFloat = 24 * scale

    static func render(_ data: CalendarShareData, shape: ShareShape) -> UIImage {
        switch shape {
        case .story: return renderStory(data)
        case .square: return renderSquare(data)
        }
    }

    private static func renderStory(_ data: CalendarShareData) -> UIImage {
        let size = storySize
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let cg = ctx.cgContext
            Tokens.Color.bg.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            let innerW = size.width - 2 * pad

            // Top row: month on left, icon-only Track mark on right (matches WorkoutShareRenderer)
            let ink = TrackMarkView.markPath(side: markSize).bounds
            drawMark(
                in: CGRect(x: size.width - pad - ink.maxX, y: storySafe - ink.minY, width: markSize, height: markSize),
                color: UIColor.white.withAlphaComponent(0.75)
            )
            drawText(
                data.monthUpper,
                at: CGPoint(x: pad, y: storySafe + 4 * scale),
                font: .systemFont(ofSize: 12 * scale, weight: .semibold),
                color: UIColor.white.withAlphaComponent(0.6),
                track: 0.08
            )

            // Calendar grid anchored cleanly in the lower half, breathing directly on the charcoal canvas
            let wdH: CGFloat = 20 * scale
            let wdGap: CGFloat = 18 * scale
            let cellH: CGFloat = 54 * scale
            let gridH = wdH + wdGap + CGFloat(data.weekCount) * cellH
            let gridTop = size.height - storySafe - gridH

            // Hairline rule separating hero from calendar
            let ruleY = gridTop - 32 * scale
            UIColor.white.withAlphaComponent(0.08).setFill()
            cg.fill(CGRect(x: pad, y: ruleY, width: innerW, height: 1.5))

            // Hero lockup (tight number-to-label contrast matching WorkoutShareRenderer)
            let statsFont = UIFont.systemFont(ofSize: 15 * scale, weight: .regular)
            let statsY = ruleY - 30 * scale - ceil(statsFont.lineHeight)

            let numFont = UIFont.monospacedDigitSystemFont(ofSize: 56 * scale, weight: .semibold)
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
            let numY = statsY - 14 * scale - ceil(numSize.height)

            let labelFont = UIFont.systemFont(ofSize: 11 * scale, weight: .semibold)
            let labelY = numY - 6 * scale - ceil(labelFont.lineHeight)

            drawText("GYM DAYS", at: CGPoint(x: pad, y: labelY), font: labelFont, color: UIColor.white.withAlphaComponent(0.48), track: 0.08)
            numAttr.draw(at: CGPoint(x: pad - 1 * scale, y: numY))
            drawText(
                dayWord,
                at: CGPoint(x: pad - 1 * scale + numSize.width + 8 * scale, y: numY + numFont.ascender - unitFont.ascender),
                font: unitFont,
                color: UIColor.white.withAlphaComponent(0.62)
            )
            drawText(data.summaryLine, at: CGPoint(x: pad, y: statsY), font: statsFont, color: UIColor.white.withAlphaComponent(0.68))

            // Calendar directly on background with solid mint circles on trained days
            drawCalendarGrid(
                data,
                in: CGRect(x: pad, y: gridTop, width: innerW, height: gridH),
                cg: cg,
                wdH: wdH,
                wdGap: wdGap,
                cellH: cellH,
                dayFontSize: 17 * scale,
                style: .solidCircle
            )
        }
    }

    private static func renderSquare(_ data: CalendarShareData) -> UIImage {
        let size = squareSize
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let cg = ctx.cgContext
            Tokens.Color.bg.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            let innerW = size.width - 2 * pad
            let topY = pad + 4 * scale

            // Header: Month Year on left, icon-only Track mark on right
            drawText(
                data.monthTitle,
                at: CGPoint(x: pad, y: topY),
                font: .systemFont(ofSize: 26 * scale, weight: .bold),
                color: Tokens.Color.text,
                track: -0.02
            )
            let sqMark: CGFloat = 22 * scale
            let ink = TrackMarkView.markPath(side: sqMark).bounds
            drawMark(
                in: CGRect(x: size.width - pad - ink.maxX, y: topY + 4 * scale - ink.minY, width: sqMark, height: sqMark),
                color: UIColor.white.withAlphaComponent(0.72)
            )

            // Quiet single-line footer at bottom
            let footFont = UIFont.systemFont(ofSize: 14 * scale, weight: .regular)
            let footY = size.height - pad - ceil(footFont.lineHeight)
            drawText(data.summaryLine, at: CGPoint(x: pad, y: footY), font: footFont, color: Tokens.Color.muted)

            // Calendar grid breathes directly between header and footer
            let gridTop = topY + 54 * scale
            let gridBottom = footY - 24 * scale
            let wdH: CGFloat = 20 * scale
            let wdGap: CGFloat = 14 * scale
            let cellH = (gridBottom - gridTop - wdH - wdGap) / CGFloat(data.weekCount)

            drawCalendarGrid(
                data,
                in: CGRect(x: pad, y: gridTop, width: innerW, height: gridBottom - gridTop),
                cg: cg,
                wdH: wdH,
                wdGap: wdGap,
                cellH: cellH,
                dayFontSize: 18 * scale,
                style: .dot
            )
        }
    }

    private enum DayStyle { case solidCircle, dot }

    private static func drawCalendarGrid(
        _ data: CalendarShareData,
        in rect: CGRect,
        cg: CGContext,
        wdH: CGFloat,
        wdGap: CGFloat,
        cellH: CGFloat,
        dayFontSize: CGFloat,
        style: DayStyle
    ) {
        let colW = rect.width / 7.0
        let wdFont = UIFont.systemFont(ofSize: 12 * scale, weight: .semibold)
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
        let hitFont = UIFont.monospacedDigitSystemFont(ofSize: dayFontSize, weight: .bold)
        let restFont = UIFont.monospacedDigitSystemFont(ofSize: dayFontSize, weight: .regular)

        for day in 1...data.daysInMonth {
            let idx = data.leadingBlanks + day - 1
            let row = idx / 7
            let col = idx % 7
            let cx = rect.minX + colW * (CGFloat(col) + 0.5)
            let cy = gridTop + CGFloat(row) * cellH + cellH * 0.5
            let hit = data.trainedDays.contains(day)

            switch style {
            case .solidCircle:
                if hit {
                    let d = min(colW - 10 * scale, cellH - 10 * scale, 38 * scale)
                    Tokens.Color.green.setFill()
                    cg.fillEllipse(in: CGRect(x: cx - d / 2, y: cy - d / 2, width: d, height: d))
                }
                let font = hit ? hitFont : restFont
                let color = hit ? Tokens.Color.bg : Tokens.Color.muted.withAlphaComponent(0.65)
                drawText("\(day)", at: CGPoint(x: cx, y: cy - font.lineHeight * 0.5), font: font, color: color, align: .center)

            case .dot:
                let font = hit ? hitFont : restFont
                let color = hit ? UIColor.white : Tokens.Color.muted.withAlphaComponent(0.65)
                let dotR: CGFloat = 3.2 * scale
                let dotGap: CGFloat = 7 * scale
                let numY = cy - font.lineHeight * 0.5 - 3 * scale
                drawText("\(day)", at: CGPoint(x: cx, y: numY), font: font, color: color, align: .center)
                if hit {
                    let dotY = numY + font.lineHeight + dotGap
                    Tokens.Color.green.setFill()
                    cg.fillEllipse(in: CGRect(x: cx - dotR, y: dotY - dotR, width: dotR * 2, height: dotR * 2))
                }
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

/// Share a monthly gym calendar as a crisp flat Story or Square card.
final class CalendarShareSheetController: TrackSheetController {
    private let data: CalendarShareData
    private let shapeSeg = SegControl(options: ["Story", "Square"], selected: 0)
    private let previewBox = UIView()
    private let previewImage = UIImageView()
    private var previewHeightConstraint: NSLayoutConstraint!
    private var aspectConstraint: NSLayoutConstraint?
    private var rendered: UIImage?
    private var renderToken = 0

    private var shape: ShareShape { ShareShape(rawValue: shapeSeg.selectedIndex) ?? .story }

    init(data: CalendarShareData) {
        self.data = data
        super.init(title: "Share calendar", subtitle: data.monthTitle, tall: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        pinnedContainer.addArrangedSubview(spacer(Tokens.Space.s3))
        pinnedContainer.addArrangedSubview(shapeSeg)
        shapeSeg.onChange = { [weak self] _ in self?.refresh() }

        previewBox.translatesAutoresizingMaskIntoConstraints = false
        previewImage.contentMode = .scaleAspectFit
        previewImage.layer.cornerRadius = Tokens.Radius.card
        previewImage.layer.cornerCurve = .continuous
        previewImage.clipsToBounds = true
        previewImage.backgroundColor = Tokens.Color.bg
        previewImage.translatesAutoresizingMaskIntoConstraints = false
        previewImage.setContentHuggingPriority(.defaultLow, for: .vertical)
        previewImage.setContentHuggingPriority(.defaultLow, for: .horizontal)
        previewImage.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        previewImage.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        previewBox.addSubview(previewImage)

        previewHeightConstraint = previewBox.heightAnchor.constraint(equalToConstant: Tokens.Size.sharePreview)
        let hFill = previewImage.heightAnchor.constraint(equalTo: previewBox.heightAnchor)
        hFill.priority = .defaultHigh
        NSLayoutConstraint.activate([
            previewHeightConstraint,
            previewImage.centerXAnchor.constraint(equalTo: previewBox.centerXAnchor),
            previewImage.centerYAnchor.constraint(equalTo: previewBox.centerYAnchor),
            previewImage.heightAnchor.constraint(lessThanOrEqualTo: previewBox.heightAnchor),
            previewImage.widthAnchor.constraint(lessThanOrEqualTo: previewBox.widthAnchor),
            hFill,
        ])

        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(previewBox)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))

        let shareBtn = PillButton(style: .primary, title: "Share", icon: Tokens.symbol("square.and.arrow.up", size: Tokens.IconSize.small, weight: .bold))
        shareBtn.addAction(UIAction { [weak self] _ in self?.share() }, for: .touchUpInside)
        footContainer.addArrangedSubview(shareBtn)

        refresh()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if view.bounds.height > 0 {
            let targetH = max(Tokens.Size.shareMin, min(Tokens.Size.sharePreviewMax, view.bounds.height * Tokens.Size.sharePreviewShare))
            if abs(previewHeightConstraint.constant - targetH) > 1 {
                previewHeightConstraint.constant = targetH
            }
        }
    }

    private func refresh() {
        let currentShape = shape
        aspectConstraint?.isActive = false
        let ratio = currentShape.size.width / currentShape.size.height
        let nextAspect = previewImage.widthAnchor.constraint(equalTo: previewImage.heightAnchor, multiplier: ratio)
        nextAspect.priority = .defaultHigh
        nextAspect.isActive = true
        aspectConstraint = nextAspect

        renderToken += 1
        let token = renderToken
        let dataCopy = data
        Self.renderOffMain(data: dataCopy, shape: currentShape) { [weak self] img in
            Task { @MainActor in
                guard let self, self.renderToken == token else { return }
                self.rendered = img
                UIView.transition(with: self.previewImage, duration: Motion.fast, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                    self.previewImage.image = img
                }
            }
        }
    }

    nonisolated private static func renderOffMain(
        data: CalendarShareData,
        shape: ShareShape,
        completion: @escaping @Sendable (UIImage) -> Void
    ) {
        Task.detached(priority: .userInitiated) {
            completion(CalendarShareRenderer.render(data, shape: shape))
        }
    }

    private func share() {
        guard let img = rendered else {
            ToastManager.shared.error("Could not make the picture. Try again.")
            return
        }
        let fileName = "track-calendar-\(shape.suffix).png"
        Self.writePngOffMain(image: img, fileName: fileName) { [weak self] url in
            Task { @MainActor in
                guard let self else { return }
                guard let url else {
                    ToastManager.shared.error("Could not make the picture. Try again.")
                    return
                }
                let act = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                self.present(act, animated: true)
            }
        }
    }

    nonisolated private static func writePngOffMain(image: UIImage, fileName: String, completion: @escaping @Sendable (URL?) -> Void) {
        Task.detached(priority: .userInitiated) {
            guard let data = image.pngData() else { completion(nil); return }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
            do {
                try data.write(to: url, options: .atomic)
                completion(url)
            } catch {
                completion(nil)
            }
        }
    }
}
