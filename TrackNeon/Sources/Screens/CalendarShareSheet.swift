import UIKit
import PhotosUI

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
    private static let storySafe: CGFloat = 58 * scale

    static func render(_ data: CalendarShareData, shape: ShareShape, photo: UIImage?) -> UIImage {
        switch shape {
        case .story: return renderStory(data, photo: photo)
        case .square: return renderSquare(data)
        }
    }

    private static func renderStory(_ data: CalendarShareData, photo: UIImage?) -> UIImage {
        let size = storySize
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let cg = ctx.cgContext
            drawBackground(in: size, cg: cg, photo: photo, story: true)

            let innerW = size.width - 2 * pad

            // Top brand mark + month
            let topY = storySafe
            drawBrandLockup(at: CGPoint(x: pad, y: topY), scale: 1.0, alpha: photo != nil ? 0.92 : 0.88, cg: cg)
            drawText(
                data.monthUpper,
                at: CGPoint(x: size.width - pad, y: topY + 5 * scale),
                font: .systemFont(ofSize: 13 * scale, weight: .semibold),
                color: UIColor.white.withAlphaComponent(0.68),
                track: 0.08,
                align: .right
            )

            // Calendar card anchored in the lower-middle so top & bottom stay Story-safe
            let cardPadX: CGFloat = 22 * scale
            let cardPadY: CGFloat = 24 * scale
            let rowCount = CGFloat(data.weekCount)
            let cellH: CGFloat = 48 * scale
            let wdH: CGFloat = 24 * scale
            let cardH = cardPadY * 2 + wdH + 14 * scale + rowCount * cellH
            let bottomSafe = size.height - storySafe
            let cardY = bottomSafe - cardH

            // Hero stat block just above the calendar card
            let heroBottom = cardY - 28 * scale
            var statsParts: [String] = []
            if data.workoutCount > 0 { statsParts.append(Format.plural(data.workoutCount, "workout")) }
            if data.totalMinutes > 0 { statsParts.append(Format.hoursMinutes(data.totalMinutes)) }
            if data.totalVolume > 0 { statsParts.append("\(Format.total(data.totalVolume, unit: data.unit)) \(data.unit.rawValue)") }
            let statsLine = statsParts.isEmpty ? "Ready for session one" : statsParts.joined(separator: Format.dot)

            let statsFont = UIFont.systemFont(ofSize: 14 * scale, weight: .medium)
            let statsH = ceil(statsFont.lineHeight)
            let statsY = heroBottom - statsH

            let numFont = UIFont.monospacedDigitSystemFont(ofSize: 64 * scale, weight: .bold)
            let unitFont = UIFont.systemFont(ofSize: 20 * scale, weight: .semibold)
            let numStr = "\(data.gymDayCount)"
            let dayWord = data.gymDayCount == 1 ? "day in the gym" : "days in the gym"
            let numAttr = NSAttributedString(string: numStr, attributes: [
                .font: numFont,
                .foregroundColor: Tokens.Color.green,
                .kern: -0.03 * numFont.pointSize,
            ])
            let numSize = numAttr.size()
            let numY = statsY - 12 * scale - ceil(numSize.height)

            cg.saveGState()
            cg.setShadow(offset: .zero, blur: 18 * scale, color: Tokens.Color.green.withAlphaComponent(0.28).cgColor)
            numAttr.draw(at: CGPoint(x: pad - 2 * scale, y: numY))
            cg.restoreGState()

            drawText(
                dayWord,
                at: CGPoint(x: pad + numSize.width + 12 * scale, y: numY + numFont.ascender - unitFont.ascender),
                font: unitFont,
                color: UIColor.white.withAlphaComponent(0.9)
            )
            drawText(
                statsLine,
                at: CGPoint(x: pad, y: statsY),
                font: statsFont,
                color: UIColor.white.withAlphaComponent(0.65)
            )

            // Calendar glass card
            let cardRect = CGRect(x: pad, y: cardY, width: innerW, height: cardH)
            drawCalendarCard(
                data,
                in: cardRect,
                cg: cg,
                overPhoto: photo != nil,
                cardPadX: cardPadX,
                cardPadY: cardPadY,
                wdH: wdH,
                cellH: cellH,
                dayFontSize: 16 * scale,
                dotRadius: 3.6 * scale,
                pillHighlight: true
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
            drawBackground(in: size, cg: cg, photo: nil, story: false)

            let innerW = size.width - 2 * pad
            let topY = pad + 4 * scale

            // Minimal header: Month Year on left, clean Track logo on right
            drawText(
                data.monthTitle,
                at: CGPoint(x: pad, y: topY),
                font: .systemFont(ofSize: 26 * scale, weight: .bold),
                color: Tokens.Color.text,
                track: -0.02
            )
            let brandW = measureBrandWidth(scale: 0.92)
            drawBrandLockup(at: CGPoint(x: size.width - pad - brandW, y: topY + 6 * scale), scale: 0.92, alpha: 0.72, cg: cg)

            // Calendar card fills the remaining square cleanly
            let cardTop = topY + 48 * scale
            let cardRect = CGRect(x: pad, y: cardTop, width: innerW, height: size.height - cardTop - pad)
            let cardPadX: CGFloat = 22 * scale
            let cardPadY: CGFloat = 24 * scale
            let wdH: CGFloat = 22 * scale
            let gridAvailH = cardRect.height - cardPadY * 2 - wdH - 14 * scale
            let cellH = gridAvailH / CGFloat(data.weekCount)

            drawCalendarCard(
                data,
                in: cardRect,
                cg: cg,
                overPhoto: false,
                cardPadX: cardPadX,
                cardPadY: cardPadY,
                wdH: wdH,
                cellH: cellH,
                dayFontSize: 18 * scale,
                dotRadius: 4.0 * scale,
                pillHighlight: false
            )
        }
    }

    private static func drawBackground(in size: CGSize, cg: CGContext, photo: UIImage?, story: Bool) {
        Tokens.Color.bg.setFill()
        cg.fill(CGRect(origin: .zero, size: size))

        if let photo {
            photo.draw(in: WorkoutShareRenderer.fillRect(photo.size, in: size))
            // Soft top scrim for logo + stronger lower scrim for hero & calendar card
            let topColors = [UIColor.black.withAlphaComponent(0.55).cgColor, UIColor.black.withAlphaComponent(0).cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: topColors, locations: [0, 1]) {
                cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: size.height * 0.24), options: [])
            }
            let botColors = [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.withAlphaComponent(0.86).cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: botColors, locations: [0, 1]) {
                cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: size.height * 0.28), end: CGPoint(x: 0, y: size.height), options: [])
            }
            return
        }

        // Built-in polished Track Neon studio background
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        cg.saveGState()
        let topGlow = [Tokens.Color.green.withAlphaComponent(story ? 0.24 : 0.17).cgColor, UIColor.clear.cgColor] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: topGlow, locations: [0, 1]) {
            cg.translateBy(x: size.width * 0.5, y: size.height * (story ? 0.08 : 0.0))
            cg.scaleBy(x: size.width * 0.95, y: size.height * (story ? 0.42 : 0.55))
            cg.drawRadialGradient(grad, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
        }
        cg.restoreGState()

        if story {
            cg.saveGState()
            let botGlow = [Tokens.Color.green.withAlphaComponent(0.11).cgColor, UIColor.clear.cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: cs, colors: botGlow, locations: [0, 1]) {
                cg.translateBy(x: size.width * 0.85, y: size.height * 0.92)
                cg.scaleBy(x: size.width * 0.75, y: size.height * 0.35)
                cg.drawRadialGradient(grad, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
            }
            cg.restoreGState()
        }
    }

    private static func drawCalendarCard(
        _ data: CalendarShareData,
        in rect: CGRect,
        cg: CGContext,
        overPhoto: Bool,
        cardPadX: CGFloat,
        cardPadY: CGFloat,
        wdH: CGFloat,
        cellH: CGFloat,
        dayFontSize: CGFloat,
        dotRadius: CGFloat,
        pillHighlight: Bool
    ) {
        let radius = Tokens.Radius.card * scale
        let cardPath = UIBezierPath(roundedRect: rect, cornerRadius: radius)

        // Elevated Track Neon dark glass gradient fill
        cg.saveGState()
        cardPath.addClip()
        let alpha: CGFloat = overPhoto ? 0.84 : 1.0
        let fillColors = [
            Tokens.Color.cardTop.withAlphaComponent(alpha).cgColor,
            Tokens.Color.cardBot.withAlphaComponent(alpha).cgColor,
        ] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: fillColors, locations: [0, 1]) {
            cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: rect.minY), end: CGPoint(x: 0, y: rect.maxY), options: [])
        }
        cg.restoreGState()

        // Crisp 1pt border
        cg.saveGState()
        UIColor.white.withAlphaComponent(overPhoto ? 0.14 : 0.08).setStroke()
        cardPath.lineWidth = 1.5
        cardPath.stroke()
        cg.restoreGState()

        let innerX = rect.minX + cardPadX
        let innerW = rect.width - 2 * cardPadX
        let colW = innerW / 7.0
        let wdY = rect.minY + cardPadY

        let wdFont = UIFont.systemFont(ofSize: 12 * scale, weight: .semibold)
        let letters = ["M", "T", "W", "T", "F", "S", "S"]
        for (i, letter) in letters.enumerated() {
            drawText(
                letter,
                at: CGPoint(x: innerX + colW * (CGFloat(i) + 0.5), y: wdY),
                font: wdFont,
                color: Tokens.Color.muted.withAlphaComponent(0.8),
                align: .center
            )
        }

        let gridTop = wdY + wdH + 14 * scale
        let trainedFont = UIFont.monospacedDigitSystemFont(ofSize: dayFontSize, weight: .semibold)
        let restFont = UIFont.monospacedDigitSystemFont(ofSize: dayFontSize, weight: .regular)

        for day in 1...data.daysInMonth {
            let idx = data.leadingBlanks + day - 1
            let row = idx / 7
            let col = idx % 7
            let cx = innerX + colW * (CGFloat(col) + 0.5)
            let cy = gridTop + CGFloat(row) * cellH + cellH * 0.5
            let hit = data.trainedDays.contains(day)

            if hit && pillHighlight {
                let side = min(colW - 6 * scale, cellH - 6 * scale)
                let pillRect = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
                let pill = UIBezierPath(roundedRect: pillRect, cornerRadius: Tokens.Radius.inner * scale)
                Tokens.Color.green.withAlphaComponent(0.16).setFill()
                pill.fill()
            }

            let font = hit ? trainedFont : restFont
            let textColor = hit ? UIColor.white : Tokens.Color.muted.withAlphaComponent(0.68)
            let numY = cy - font.lineHeight * 0.5 - (hit ? 4 * scale : 0)
            drawText("\(day)", at: CGPoint(x: cx, y: numY), font: font, color: textColor, align: .center)

            if hit {
                let dotY = cy + font.lineHeight * 0.36
                cg.saveGState()
                cg.setShadow(offset: .zero, blur: 6 * scale, color: Tokens.Color.green.withAlphaComponent(0.75).cgColor)
                Tokens.Color.green.setFill()
                cg.fillEllipse(in: CGRect(x: cx - dotRadius, y: dotY - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
                cg.restoreGState()
            }
        }
    }

    private static func measureBrandWidth(scale factor: CGFloat) -> CGFloat {
        let markSide = 22 * scale * factor
        let gap = 7 * scale * factor
        let font = UIFont.systemFont(ofSize: 18 * scale * factor, weight: .bold)
        let wordW = ("track" as NSString).size(withAttributes: [.font: font]).width
        return markSide + gap + wordW
    }

    private static func drawBrandLockup(at origin: CGPoint, scale factor: CGFloat, alpha: CGFloat, cg: CGContext) {
        let markSide = 22 * scale * factor
        let gap = 7 * scale * factor
        let font = UIFont.systemFont(ofSize: 18 * scale * factor, weight: .bold)
        let color = UIColor.white.withAlphaComponent(alpha)

        cg.saveGState()
        cg.setShadow(offset: .zero, blur: 5 * scale, color: UIColor.black.withAlphaComponent(0.35).cgColor)
        let path = TrackMarkView.markPath(side: markSide)
        path.apply(CGAffineTransform(translationX: origin.x, y: origin.y + 1 * scale * factor))
        path.usesEvenOddFillRule = true
        color.setFill()
        path.fill()

        let textY = origin.y + (markSide - font.lineHeight) / 2
        drawText("track", at: CGPoint(x: origin.x + markSide + gap, y: textY), font: font, color: color)
        cg.restoreGState()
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

/// Share a monthly gym calendar as a Story (optional photo or built-in dark neon canvas) or minimalist Square.
final class CalendarShareSheetController: TrackSheetController, PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private let data: CalendarShareData
    private let shapeSeg = SegControl(options: ["Story", "Square"], selected: 0)
    private let previewBox = UIView()
    private let previewImage = UIImageView()
    private let photoRow = UIStackView()
    private let clearPhotoBtn = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.small))
    private var previewHeightConstraint: NSLayoutConstraint!
    private var aspectConstraint: NSLayoutConstraint?
    private var photo: UIImage?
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

        photoRow.axis = .horizontal
        photoRow.alignment = .center
        photoRow.spacing = Tokens.Space.s3
        let buttons = UIStackView()
        buttons.axis = .horizontal
        buttons.distribution = .fillEqually
        buttons.spacing = Tokens.Space.s3
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            let cameraBtn = PillButton(style: .secondary, title: "Camera", icon: Tokens.symbol("camera", size: Tokens.IconSize.small, weight: .bold), wide: true, slim: true)
            cameraBtn.addAction(UIAction { [weak self] _ in self?.takePhoto() }, for: .touchUpInside)
            buttons.addArrangedSubview(cameraBtn)
        }
        let libraryBtn = PillButton(style: .secondary, title: "Photos", icon: Tokens.symbol("photo", size: Tokens.IconSize.small, weight: .bold), wide: true, slim: true)
        libraryBtn.addAction(UIAction { [weak self] _ in self?.pickPhoto() }, for: .touchUpInside)
        buttons.addArrangedSubview(libraryBtn)
        photoRow.addArrangedSubview(buttons)

        clearPhotoBtn.accessibilityLabel = "Remove photo"
        clearPhotoBtn.addAction(UIAction { [weak self] _ in
            Haptics.tap()
            self?.photo = nil
            self?.refresh()
        }, for: .touchUpInside)
        clearPhotoBtn.isHidden = true
        photoRow.addArrangedSubview(clearPhotoBtn)

        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(previewBox)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(photoRow)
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
        let pickedPhoto = currentShape == .story ? photo : nil

        photoRow.isHidden = currentShape != .story
        clearPhotoBtn.isHidden = photo == nil

        aspectConstraint?.isActive = false
        let ratio = currentShape.size.width / currentShape.size.height
        let nextAspect = previewImage.widthAnchor.constraint(equalTo: previewImage.heightAnchor, multiplier: ratio)
        nextAspect.priority = .defaultHigh
        nextAspect.isActive = true
        aspectConstraint = nextAspect

        renderToken += 1
        let token = renderToken
        let dataCopy = data
        Self.renderOffMain(data: dataCopy, shape: currentShape, photo: pickedPhoto) { [weak self] img in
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
        photo: UIImage?,
        completion: @escaping @Sendable (UIImage) -> Void
    ) {
        Task.detached(priority: .userInitiated) {
            completion(CalendarShareRenderer.render(data, shape: shape, photo: photo))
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

    private func takePhoto() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = self
        present(picker, animated: true)
    }

    private func pickPhoto() {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else { return }
        Self.loadImage(from: provider) { [weak self] fitted in
            Task { @MainActor in
                guard let self, let fitted else { return }
                self.photo = fitted
                self.refresh()
            }
        }
    }

    nonisolated private static func loadImage(from provider: NSItemProvider, done: @escaping @Sendable (UIImage?) -> Void) {
        provider.loadObject(ofClass: UIImage.self) { object, _ in
            let fitted = (object as? UIImage).map { WorkoutShareRenderer.fitted($0) }
            done(fitted)
        }
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        guard let image = info[.originalImage] as? UIImage else { return }
        photo = WorkoutShareRenderer.fitted(image)
        refresh()
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
    }
}
