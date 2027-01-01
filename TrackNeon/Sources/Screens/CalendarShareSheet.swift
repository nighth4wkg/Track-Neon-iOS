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
    private static let scale: CGFloat = 3
    private static let pad: CGFloat = 26 * scale
    private static let storySafe: CGFloat = 58 * scale

    static func render(_ data: CalendarShareData, shape: ShareShape, transparent: Bool = false, photo: UIImage? = nil) -> UIImage {
        switch shape {
        case .story: return renderStory(data, transparent: transparent, photo: photo)
        case .square: return renderSquare(data, transparent: transparent, photo: photo)
        }
    }

    /// A weekday letter or a day of the picture. Used to draw it, and by the calendar that flies into it.
    struct Mark {
        let text: String
        let top: CGPoint // the middle of its upper edge
        let font: UIFont
        let color: UIColor
        var dot: CGRect?

        var center: CGPoint { CGPoint(x: top.x, y: top.y + font.lineHeight / 2) }
    }

    struct Grid {
        let rect: CGRect
        let wdH: CGFloat
        let wdGap: CGFloat
        let cellH: CGFloat
        let dayFontSize: CGFloat
        let dotRadius: CGFloat
        let dotGap: CGFloat
    }

    /// Top-down layout so 4-, 5-, and 6-week months never collide with the header
    private struct StoryHead {
        let monthFont = UIFont.systemFont(ofSize: 13 * scale, weight: .semibold)
        let numFont = UIFont.monospacedDigitSystemFont(ofSize: 54 * scale, weight: .semibold)
        let statsFont = UIFont.systemFont(ofSize: 14 * scale, weight: .regular)
        let numY: CGFloat
        let statsY: CGFloat
        let ruleY: CGFloat

        init() {
            numY = storySafe + ceil(monthFont.lineHeight) + 26 * scale
            statsY = numY + ceil(NSAttributedString(string: "0", attributes: [.font: numFont]).size().height) + 10 * scale
            ruleY = statsY + ceil(statsFont.lineHeight) + 24 * scale
        }
    }

    private static let sqPad: CGFloat = 24 * scale
    private static var sqTitleFont: UIFont { .systemFont(ofSize: 24 * scale, weight: .bold) }
    private static var sqFootFont: UIFont { .systemFont(ofSize: 13 * scale, weight: .regular) }
    private static var sqFootY: CGFloat { ShareShape.square.size.height - sqPad - ceil(sqFootFont.lineHeight) }

    static func grid(_ data: CalendarShareData, shape: ShareShape) -> Grid {
        let size = shape.size, weeks = CGFloat(data.weekCount)
        switch shape {
        case .story:
            // Tight weekday rhythm and generous row height
            let top = StoryHead().ruleY + 24 * scale
            let wdH: CGFloat = 15 * scale
            let wdGap: CGFloat = 10 * scale
            let cellH = min(52 * scale, (size.height - storySafe - top - wdH - wdGap) / weeks)
            return Grid(
                rect: CGRect(x: pad, y: top, width: size.width - 2 * pad, height: wdH + wdGap + cellH * weeks),
                wdH: wdH, wdGap: wdGap, cellH: cellH, dayFontSize: 17 * scale, dotRadius: 2.8 * scale, dotGap: 5 * scale
            )
        case .square:
            // Tight weekday gap and collision-free 6-row spacing
            let top = sqPad + ceil(sqTitleFont.lineHeight) + 18 * scale
            let bottom = sqFootY - 14 * scale
            let wdH: CGFloat = 14 * scale
            let wdGap: CGFloat = 6 * scale
            return Grid(
                rect: CGRect(x: sqPad, y: top, width: size.width - 2 * sqPad, height: bottom - top),
                wdH: wdH, wdGap: wdGap, cellH: (bottom - top - wdH - wdGap) / weeks, dayFontSize: 15 * scale, dotRadius: 2.3 * scale, dotGap: 3.5 * scale
            )
        }
    }

    /// The seven weekday letters, then every day of the month.
    static func marks(_ data: CalendarShareData, in grid: Grid) -> [Mark] {
        let rect = grid.rect
        let colW = rect.width / 7.0
        let wdFont = UIFont.systemFont(ofSize: 11 * scale, weight: .semibold)
        let letters = ["M", "T", "W", "T", "F", "S", "S"].enumerated().map { i, letter in
            Mark(text: letter, top: CGPoint(x: rect.minX + colW * (CGFloat(i) + 0.5), y: rect.minY), font: wdFont, color: Tokens.Color.muted.withAlphaComponent(0.75))
        }

        let gridTop = rect.minY + grid.wdH + grid.wdGap
        let hitFont = UIFont.monospacedDigitSystemFont(ofSize: grid.dayFontSize, weight: .semibold)
        let restFont = UIFont.monospacedDigitSystemFont(ofSize: grid.dayFontSize, weight: .regular)
        let contentH = hitFont.lineHeight + grid.dotGap + grid.dotRadius * 2
        let days = (1...data.daysInMonth).map { day in
            let idx = data.leadingBlanks + day - 1
            let cx = rect.minX + colW * (CGFloat(idx % 7) + 0.5)
            let hit = data.trainedDays.contains(day)
            let font = hit ? hitFont : restFont
            let numY = gridTop + CGFloat(idx / 7) * grid.cellH + (grid.cellH - contentH) / 2
            var mark = Mark(text: "\(day)", top: CGPoint(x: cx, y: numY), font: font, color: hit ? .white : Tokens.Color.muted.withAlphaComponent(0.62))
            if hit {
                mark.dot = CGRect(x: cx - grid.dotRadius, y: numY + font.lineHeight + grid.dotGap, width: grid.dotRadius * 2, height: grid.dotRadius * 2)
            }
            return mark
        }
        return letters + days
    }

    private static func canvas(_ shape: ShareShape, transparent: Bool, photo: UIImage?, draw: (CGContext, CGSize) -> Void) -> UIImage {
        let size = shape.size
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
            draw(cg, size)
        }
    }

    private static func renderStory(_ data: CalendarShareData, transparent: Bool, photo: UIImage?) -> UIImage {
        canvas(.story, transparent: transparent, photo: photo) { cg, size in
            let innerW = size.width - 2 * pad
            let head = StoryHead()
            let monthFont = head.monthFont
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
            let numFont = head.numFont, numY = head.numY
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
            numAttr.draw(at: CGPoint(x: pad - 1 * scale, y: numY))
            drawText(
                dayWord,
                at: CGPoint(x: pad - 1 * scale + numSize.width + 8 * scale, y: numY + numFont.ascender - unitFont.ascender),
                font: unitFont,
                color: UIColor.white.withAlphaComponent(0.62)
            )

            drawText(data.summaryLine, at: CGPoint(x: pad, y: head.statsY), font: head.statsFont, color: UIColor.white.withAlphaComponent(0.65))

            // Hairline divider
            UIColor.white.withAlphaComponent(0.08).setFill()
            cg.fill(CGRect(x: pad, y: head.ruleY, width: innerW, height: 1.5))

            drawCalendarGrid(data, in: grid(data, shape: .story), cg: cg)
        }
    }

    private static func renderSquare(_ data: CalendarShareData, transparent: Bool, photo: UIImage?) -> UIImage {
        canvas(.square, transparent: transparent, photo: photo) { cg, size in
            let topY = sqPad

            // Header: Month Year on left, icon-only Track mark aligned on right
            let titleFont = sqTitleFont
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
            drawText(data.summaryLine, at: CGPoint(x: sqPad, y: sqFootY), font: sqFootFont, color: Tokens.Color.muted)

            drawCalendarGrid(data, in: grid(data, shape: .square), cg: cg)
        }
    }

    private static func drawCalendarGrid(_ data: CalendarShareData, in grid: Grid, cg: CGContext) {
        for mark in marks(data, in: grid) {
            drawText(mark.text, at: mark.top, font: mark.font, color: mark.color, centered: true)
            if let dot = mark.dot {
                Tokens.Color.green.setFill()
                cg.fillEllipse(in: dot)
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

    private static func drawText(_ text: String, at point: CGPoint, font: UIFont, color: UIColor, track: CGFloat = 0, centered: Bool = false) {
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if track != 0 { attrs[.kern] = track * font.pointSize }
        let s = NSAttributedString(string: text, attributes: attrs)
        s.draw(at: CGPoint(x: centered ? point.x - s.size().width / 2 : point.x, y: point.y))
    }
}

/// History's calendar card, with what flies into the picture that shares it.
final class CalendarCardView: GradientSurfaceView {
    var weekdayLabels: [UILabel] = []
    /// The month's own days, in order.
    var dayLabels: [UILabel] = []
    var dots: [Int: UIView] = [:]
}

/// History's calendar turning into the picture that shares it, and back: each letter, day and dot goes to its own place.
private final class CalendarFlight: HeroFlight {
    private struct Spot {
        let center: CGPoint
        let scale: CGFloat
    }
    private struct Piece {
        let view: UIView
        let home: Spot
        let end: Spot
    }
    private var pieces: [Piece] = []
    /// Only on the page: the month's name, its buttons, other months' days and today's square.
    private var pageOnly: [UIView] = []
    private var pageWords: [UIView] = []
    private var pictureWords: [UIView] = []
    /// Only in the picture: what is over and under the days.
    private var pictureOnly: [UIView] = []
    private let flat = UIView()
    private let opening: Bool

    init?(_ sheet: TrackSheetController, in container: UIView, opening: Bool, card: CalendarCardView, data: CalendarShareData, shape: ShareShape) {
        let grid = CalendarShareRenderer.grid(data, shape: shape)
        let marks = CalendarShareRenderer.marks(data, in: grid)
        let labels = card.weekdayLabels + card.dayLabels
        guard let picture = sheet.hero?.image, picture.size == shape.size, labels.count == marks.count else { return nil }
        self.opening = opening
        super.init(sheet, in: container, flyer: GradientSurfaceView(kind: .card, radius: Tokens.Radius.card))

        card.alpha = 1 // hidden while it is away, and its picture is taken here
        let movers: [UIView] = (labels as [UIView]) + Array(card.dots.values)
        movers.forEach { $0.alpha = 0 }
        let rest = card.picture()
        movers.forEach { $0.alpha = 1 }
        card.alpha = 0
        pageOnly = [rest]
        flat.backgroundColor = Tokens.Color.bg
        flyer.addSubview(rest)
        flyer.addSubview(flat)

        let fit = end.width / shape.size.width
        let room = card.weekdayLabels[0].convert(card.weekdayLabels[0].bounds, to: card).minY
        let head = CGRect(x: 0, y: 0, width: shape.size.width, height: grid.rect.minY)
        let foot = CGRect(x: 0, y: grid.rect.maxY, width: shape.size.width, height: shape.size.height - grid.rect.maxY)
        for (part, isHead) in [(head, true), (foot, false)] {
            guard let cut = picture.cgImage?.cropping(to: part) else { continue }
            let view = UIImageView(image: UIImage(cgImage: cut))
            view.bounds.size = CGSize(width: part.width * fit, height: part.height * fit)
            let small = isHead ? min(home.width / view.bounds.width, room / view.bounds.height) : 1
            let y = isHead ? view.bounds.height * small / 2 : home.height - view.bounds.height / 2
            let x = isHead ? view.bounds.width * small / 2 : home.width / 2
            pictureOnly.append(view)
            add(view, home: Spot(center: CGPoint(x: x, y: y), scale: small), end: Spot(center: CGPoint(x: part.midX * fit, y: part.midY * fit), scale: 1))
        }

        for (i, (label, mark)) in zip(labels, marks).enumerated() {
            let from = Self.middle(of: label, in: card)
            let to = CGPoint(x: mark.center.x * fit, y: mark.center.y * fit)
            let shrink = mark.font.pointSize * fit / label.font.pointSize
            let now = Self.word(mark.text, font: label.font, color: label.textColor)
            let then = Self.word(mark.text, font: mark.font.withSize(mark.font.pointSize * fit), color: mark.color)
            pageWords.append(now)
            pictureWords.append(then)
            add(now, home: Spot(center: from, scale: 1), end: Spot(center: to, scale: shrink))
            add(then, home: Spot(center: from, scale: 1 / shrink), end: Spot(center: to, scale: 1))

            if let spot = mark.dot, let old = card.dots[i - card.weekdayLabels.count + 1] {
                let dot = UIView(frame: old.bounds)
                dot.backgroundColor = Tokens.Color.green
                dot.layer.cornerRadius = old.bounds.height / 2
                add(dot, home: Spot(center: Self.middle(of: old, in: card), scale: 1),
                    end: Spot(center: CGPoint(x: spot.midX * fit, y: spot.midY * fit), scale: spot.width * fit / old.bounds.width))
            }
        }

        let hidden = opening ? pictureOnly + pictureWords + [flat] : pageOnly + pageWords
        hidden.forEach { $0.alpha = 0 }
        if !opening { goToSheet() }
    }

    private static func middle(of view: UIView, in card: UIView) -> CGPoint {
        view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: card)
    }

    private static func word(_ text: String, font: UIFont, color: UIColor) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font
        label.textColor = color
        label.sizeToFit()
        return label
    }

    private func add(_ view: UIView, home: Spot, end: Spot) {
        pieces.append(Piece(view: view, home: home, end: end))
        flyer.addSubview(view)
    }

    override func goHome() { move(to: home, \.home) }
    override func goToSheet() { move(to: end, \.end) }

    private func move(to frame: CGRect, _ spot: KeyPath<Piece, Spot>) {
        flyer.frame = frame
        flat.frame = flyer.bounds
        for piece in pieces {
            let place = piece[keyPath: spot]
            piece.view.center = place.center
            piece.view.transform = CGAffineTransform(scaleX: place.scale, y: place.scale)
        }
    }

    /// What belongs to one end only leaves before the other end's words come. A day's two looks overlap, so it never dims.
    override func changeWords(over duration: TimeInterval) {
        let (leaving, coming) = opening ? (pageOnly, pictureOnly) : (pictureOnly, pageOnly)
        let (old, new) = opening ? (pageWords, pictureWords) : (pictureWords, pageWords)
        let beat = duration / 5
        Motion.fade(beat) { leaving.forEach { $0.alpha = 0 } }
        Motion.fade(beat * 2, after: beat) { coming.forEach { $0.alpha = 1 } }
        Motion.fade(beat * 2) {
            new.forEach { $0.alpha = 1 }
            self.flat.alpha = self.opening ? 1 : 0
        }
        Motion.fade(beat, after: beat) { old.forEach { $0.alpha = 0 } }
    }
}

/// Share a monthly gym calendar as a crisp flat Story or Square card (dark background or transparent PNG).
final class CalendarShareSheetController: BaseShareSheetController {
    private let data: CalendarShareData
    private var aspectConstraint: NSLayoutConstraint?

    private var shape: ShareShape { ShareShape(rawValue: topSeg.selectedIndex) ?? .story }

    override var shareFileName: String {
        let suffix = isClearNoPhoto ? "\(shape.suffix)-clear" : shape.suffix
        return "track-calendar-\(suffix).png"
    }

    /// Grows out of `card`, when all of it is in sight.
    init(data: CalendarShareData, from card: CalendarCardView? = nil) {
        self.data = data
        super.init(title: "Share calendar", subtitle: data.monthTitle, topOptions: ["Story", "Square"])
        heroSource = card
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        hero = previewImage
        topSeg.onChange = { [weak self] _ in self?.refresh() }
        configureBackgroundCard()
        refresh()
    }

    /// The page's calendar is dark, so a clear or photo picture just slides away.
    override func makeHeroFlight(in container: UIView, opening: Bool) -> HeroFlight? {
        guard !isTransparent, let card = heroSource as? CalendarCardView else { return nil }
        syncPreviewHeight() // the first layout measures the sheet with guessed heights
        view.layoutIfNeeded()
        return CalendarFlight(self, in: container, opening: opening, card: card, data: data, shape: shape)
    }

    override func backgroundDidChange() { refresh() }
    override func photoDidChange() { refresh() }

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
        if view.window != nil && !Motion.isReduced {
            Motion.animate(Motion.standard) { self.previewBox.layoutIfNeeded() }
        }

        let token = beginRender()
        if rendered == nil { // the calendar flies into the first picture, so it has to be there before the sheet moves
            finishRender(CalendarShareRenderer.render(data, shape: currentShape, transparent: transparent, photo: photo), token: token)
            return
        }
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
