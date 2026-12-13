import UIKit
import PhotosUI

/// Draws the post-workout share picture: a story-size photo card, or a tight transparent sticker
/// to lay over the user's own photo in Instagram or any editor.
enum WorkoutShareRenderer {
    enum Layout: Int, CaseIterable, Sendable {
        case summary
        case topLifts
    }

    static let size = CGSize(width: 1080, height: 1920)
    private static let scale: CGFloat = 3
    private static let pad: CGFloat = 24 * scale
    // Story apps cover the top and bottom of the picture with their own bars; the mark and text share this inset.
    private static let storySafe: CGFloat = 56 * scale
    private static let stickerPad: CGFloat = 16 * scale
    private static let markSize: CGFloat = 28 * scale
    private static let markGap: CGFloat = 6 * scale
    private static let labelGap: CGFloat = 8 * scale
    private static let numberGap: CGFloat = 3 * scale
    private static let unitGap: CGFloat = 6 * scale
    private static let bottomGap: CGFloat = 5 * scale
    private static let opticalShift: CGFloat = 3 * scale
    private static let liftRowGap: CGFloat = 7 * scale
    private static let liftColGap: CGFloat = 14 * scale
    private static let liftStickerMinWidth: CGFloat = 276 * scale
    private static let trophySize: CGFloat = 13 * scale
    private static let trophyGap: CGFloat = 5 * scale
    private static let fadeStart: CGFloat = 0.45
    private static let fadeAlpha: CGFloat = 0.8
    private static let markShadowBlur: CGFloat = 6 * scale
    private static let markShadowAlpha: CGFloat = 0.45
    private static let stickerShadowOffset = CGSize(width: 0, height: 1 * scale)
    private static let stickerShadowBlur: CGFloat = 4 * scale
    private static let stickerShadowAlpha: CGFloat = 0.45
    private static let markAlpha: CGFloat = 0.80
    private static let inlineMarkAlpha: CGFloat = 0.78
    private static let topSize: CGFloat = 11 * scale
    private static let labelSize: CGFloat = 10 * scale
    private static let numberSize: CGFloat = 44 * scale
    private static let unitSize: CGFloat = 20 * scale
    private static let bottomSize: CGFloat = 13 * scale
    private static let liftNameSize: CGFloat = 15 * scale
    private static let liftDetailSize: CGFloat = 14 * scale
    private static let capsTrack: CGFloat = 0.08
    private static let numberTrack: CGFloat = -0.03
    private static let topAlpha: CGFloat = 0.78
    private static let labelAlpha: CGFloat = 0.72
    private static let unitAlpha: CGFloat = 0.78
    private static let bottomAlpha: CGFloat = 0.80

    static func photo(_ lines: WorkoutShare.Lines, photo: UIImage?, layout: Layout = .summary) -> UIImage {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let cg = ctx.cgContext
            Tokens.Color.bg.setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            if let photo { photo.draw(in: fillRect(photo.size, in: size)) }

            // Clear at the middle, darkening to the bottom so white text reads on any photo.
            let colors = [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.withAlphaComponent(fadeAlpha).cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: size.height * fadeStart), end: CGPoint(x: 0, y: size.height), options: [])
            }

            // A soft shadow keeps the white mark visible over bright walls and sky.
            cg.saveGState()
            cg.setShadow(offset: .zero, blur: markShadowBlur, color: UIColor.black.withAlphaComponent(markShadowAlpha).cgColor)
            // Place by the drawn shape, not its box, so its top/right gaps equal the text's bottom/left gaps.
            let ink = TrackMarkView.markPath(side: markSize).bounds
            drawMark(in: CGRect(x: size.width - pad - ink.maxX, y: storySafe - ink.minY, width: markSize, height: markSize), color: UIColor.white.withAlphaComponent(markAlpha))
            cg.restoreGState()
            let block = (layout == .topLifts && !lines.topLifts.isEmpty)
                ? topLiftsLockup(lines, color: .white, mark: false, targetWidth: size.width - 2 * pad)
                : lockup(lines, color: .white, mark: false)
            block.draw(CGPoint(x: pad, y: size.height - storySafe - block.size.height))
        }
    }

    static func sticker(_ lines: WorkoutShare.Lines, dark: Bool, layout: Layout = .summary) -> UIImage {
        let inkColor: UIColor = dark ? .black : .white
        let block = (layout == .topLifts && !lines.topLifts.isEmpty)
            ? topLiftsLockup(lines, color: inkColor, mark: true, targetWidth: liftStickerMinWidth)
            : lockup(lines, color: inkColor, mark: true)
        let canvas = CGSize(width: ceil(block.size.width + 2 * stickerPad), height: ceil(block.size.height + 2 * stickerPad))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        return UIGraphicsImageRenderer(size: canvas, format: fmt).image { ctx in
            let cg = ctx.cgContext
            // Barely-there drop shadow keeps transparent white stickers legible over bright gym photos.
            if !dark {
                cg.saveGState()
                cg.setShadow(offset: stickerShadowOffset, blur: stickerShadowBlur, color: UIColor.black.withAlphaComponent(stickerShadowAlpha).cgColor)
            }
            block.draw(CGPoint(x: stickerPad, y: stickerPad))
            if !dark { cg.restoreGState() }
        }
    }

    /// Shrinks a picked photo to the smallest size that still fills the card, so redraws stay quick.
    static func fitted(_ image: UIImage) -> UIImage {
        guard image.size.width > 0, image.size.height > 0 else { return image }
        let ratio = max(size.width / image.size.width, size.height / image.size.height)
        guard ratio < 1 else { return image }
        let target = CGSize(width: ceil(image.size.width * ratio), height: ceil(image.size.height * ratio))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: target, format: fmt).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    static func fillRect(_ image: CGSize, in box: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0 else { return CGRect(origin: .zero, size: box) }
        let ratio = max(box.width / image.width, box.height / image.height)
        let w = image.width * ratio
        let h = image.height * ratio
        return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
    }

    /// The three-line text block: top line, small VOLUME label over the number, and the counts line.
    private static func lockup(_ lines: WorkoutShare.Lines, color: UIColor, mark: Bool) -> (size: CGSize, draw: (CGPoint) -> Void) {
        let numFont = UIFont.monospacedDigitSystemFont(ofSize: numberSize, weight: .semibold)
        let unitFont = UIFont.systemFont(ofSize: unitSize, weight: .regular)
        let top = text(lines.top, font: .systemFont(ofSize: topSize, weight: .semibold), color: color.withAlphaComponent(topAlpha), track: capsTrack)
        let label = text(lines.label, font: .systemFont(ofSize: labelSize, weight: .semibold), color: color.withAlphaComponent(labelAlpha), track: capsTrack)
        let number = NSMutableAttributedString(attributedString: text(lines.volume, font: numFont, color: color, track: numberTrack))
        // Tracking after the last digit would eat the gap before the unit.
        if number.length > 0 { number.removeAttribute(.kern, range: NSRange(location: number.length - 1, length: 1)) }
        let unit = text(lines.unit, font: unitFont, color: color.withAlphaComponent(unitAlpha), track: 0)
        let bottom = text(lines.bottom, font: .systemFont(ofSize: bottomSize, weight: .regular), color: color.withAlphaComponent(bottomAlpha), track: 0)

        let topBox = top.size()
        let markSide = mark ? ceil(topBox.height) : 0
        let topIndent = mark ? markSide + markGap : 0
        let labelY = ceil(topBox.height) + labelGap
        let numberY = labelY + ceil(label.size().height) + numberGap
        let bottomY = numberY + ceil(number.size().height) + bottomGap
        let numberW = number.size().width
        let width = max(topIndent + topBox.width, label.size().width, numberW + unitGap + unit.size().width, bottom.size().width)
        let height = bottomY + ceil(bottom.size().height)

        return (CGSize(width: ceil(width), height: ceil(height)), { o in
            if mark {
                drawMark(in: CGRect(x: o.x, y: o.y, width: markSide, height: markSide), color: color.withAlphaComponent(inlineMarkAlpha))
            }
            top.draw(at: CGPoint(x: o.x + topIndent, y: o.y))
            label.draw(at: CGPoint(x: o.x, y: o.y + labelY))
            // Big digits carry side bearing; nudge left so they line up with the small text.
            number.draw(at: CGPoint(x: o.x - opticalShift, y: o.y + numberY))
            unit.draw(at: CGPoint(x: o.x - opticalShift + numberW + unitGap, y: o.y + numberY + numFont.ascender - unitFont.ascender))
            bottom.draw(at: CGPoint(x: o.x, y: o.y + bottomY))
        })
    }

    private static func topLiftsLockup(_ lines: WorkoutShare.Lines, color: UIColor, mark: Bool, targetWidth: CGFloat) -> (size: CGSize, draw: (CGPoint) -> Void) {
        let top = text(lines.top, font: .systemFont(ofSize: topSize, weight: .semibold), color: color.withAlphaComponent(topAlpha), track: capsTrack)
        let label = text("TOP LIFTS", font: .systemFont(ofSize: labelSize, weight: .semibold), color: color.withAlphaComponent(labelAlpha), track: capsTrack)
        let nameFont = UIFont.systemFont(ofSize: liftNameSize, weight: .semibold)
        let detailFont = UIFont.monospacedDigitSystemFont(ofSize: liftDetailSize, weight: .medium)
        let bottomText = "\(lines.volume) \(lines.unit)\(Format.dot)\(lines.bottom)"
        let bottom = text(bottomText, font: .systemFont(ofSize: bottomSize, weight: .regular), color: color.withAlphaComponent(bottomAlpha), track: 0)
        let trophyImg = UIImage(systemName: "trophy.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: trophySize, weight: .semibold))?
            .withTintColor(Tokens.Color.gold, renderingMode: .alwaysOriginal)

        let topBox = top.size()
        let markSide = mark ? ceil(topBox.height) : 0
        let topIndent = mark ? markSide + markGap : 0

        let rows: [(name: NSAttributedString, detail: NSAttributedString, isPR: Bool)] = lines.topLifts.map { lift in
            let p = NSMutableParagraphStyle()
            p.lineBreakMode = .byTruncatingTail
            let nameAttr = NSAttributedString(string: lift.name, attributes: [
                .font: nameFont,
                .foregroundColor: color,
                .paragraphStyle: p,
            ])
            let detailAttr = text(lift.detail, font: detailFont, color: color.withAlphaComponent(topAlpha), track: 0)
            return (nameAttr, detailAttr, lift.isPR)
        }

        let naturalRowMax = rows.map { r -> CGFloat in
            r.name.size().width + liftColGap + r.detail.size().width + (r.isPR ? trophyGap + trophySize : 0)
        }.max() ?? 0
        let width = max(targetWidth, topIndent + topBox.width, bottom.size().width, min(size.width - 2 * pad, naturalRowMax))

        let labelY = ceil(topBox.height) + labelGap
        let rowsStartY = labelY + ceil(label.size().height) + labelGap
        let rowHeight = ceil(max(nameFont.lineHeight, detailFont.lineHeight))
        let rowsTotalH = rows.isEmpty ? 0 : CGFloat(rows.count) * rowHeight + CGFloat(rows.count - 1) * liftRowGap
        let bottomY = rowsStartY + rowsTotalH + labelGap + bottomGap
        let height = bottomY + ceil(bottom.size().height)

        return (CGSize(width: ceil(width), height: ceil(height)), { o in
            if mark {
                drawMark(in: CGRect(x: o.x, y: o.y, width: markSide, height: markSide), color: color.withAlphaComponent(inlineMarkAlpha))
            }
            top.draw(at: CGPoint(x: o.x + topIndent, y: o.y))
            label.draw(at: CGPoint(x: o.x, y: o.y + labelY))

            var y = o.y + rowsStartY
            for row in rows {
                let dSize = row.detail.size()
                let trophySpace = row.isPR ? trophyGap + trophySize : 0
                let rightBlockW = dSize.width + trophySpace
                let maxNameW = max(40 * scale, width - rightBlockW - liftColGap)
                row.name.draw(in: CGRect(x: o.x, y: y + (rowHeight - nameFont.lineHeight) / 2, width: maxNameW, height: nameFont.lineHeight))
                let detailX = o.x + width - rightBlockW
                row.detail.draw(at: CGPoint(x: detailX, y: y + (rowHeight - dSize.height) / 2))
                if row.isPR, let trophyImg {
                    let tW = trophyImg.size.width
                    let tH = trophyImg.size.height
                    let tX = o.x + width - tW
                    let tY = y + (rowHeight - tH) / 2
                    trophyImg.draw(in: CGRect(x: tX, y: tY, width: tW, height: tH))
                }
                y += rowHeight + liftRowGap
            }
            bottom.draw(at: CGPoint(x: o.x, y: o.y + bottomY))
        })
    }

    private static func text(_ s: String, font: UIFont, color: UIColor, track: CGFloat) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: track * font.pointSize])
    }

    private static func drawMark(in rect: CGRect, color: UIColor) {
        let path = TrackMarkView.markPath(side: rect.width)
        path.apply(CGAffineTransform(translationX: rect.minX, y: rect.minY))
        path.usesEvenOddFillRule = true
        color.setFill()
        path.fill()
    }
}

/// Share a finished workout: a photo card (camera or library) or a transparent sticker.
final class WorkoutShareSheetController: BaseShareSheetController, PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private let sessionId: String
    private let layoutSeg = SegControl(options: ["Summary", "Top lifts"], selected: 0, compact: true)
    private let inkSeg = SegControl(options: ["White", "Black"], selected: 0, compact: true)
    private var photoRowView: UIView!
    private var inkRowView: UIView!
    private var storyAspect: NSLayoutConstraint!
    private var widthFill: NSLayoutConstraint!
    private var photo: UIImage?
    private var cachedLines: WorkoutShare.Lines?
    private var isSticker: Bool { topSeg.selectedIndex == 1 }
    private var selectedLayout: WorkoutShareRenderer.Layout { layoutSeg.selectedIndex == 1 ? .topLifts : .summary }

    override var shareFileName: String { isSticker ? "track-sticker.png" : "track-workout.png" }
    override var copyToastMessage: String { isSticker ? "Sticker copied to clipboard" : "Copied to clipboard" }

    init(sessionId: String) {
        self.sessionId = sessionId
        let state = TrackStore.shared.state
        let sub: String? = state.sessions.first(where: { $0.id == sessionId }).map { s in
            let fin = s.finishedAt ?? s.startedAt
            return "\(s.name)\(Format.dot)\(Format.shortDay(fin))"
        }
        super.init(title: "Share workout", subtitle: sub, topOptions: ["Photo", "Sticker"])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        topSeg.onChange = { [weak self] _ in self?.refresh() }
        layoutSeg.onChange = { [weak self] _ in self?.refresh() }
        inkSeg.onChange = { [weak self] _ in self?.refresh() }

        storyAspect = previewImage.widthAnchor.constraint(equalTo: previewImage.heightAnchor, multiplier: WorkoutShareRenderer.size.width / WorkoutShareRenderer.size.height)
        storyAspect.priority = .defaultHigh
        widthFill = previewImage.widthAnchor.constraint(equalTo: previewBox.widthAnchor)
        widthFill.priority = .defaultHigh

        let state = TrackStore.shared.state
        if let session = state.sessions.first(where: { $0.id == sessionId }) {
            cachedLines = WorkoutShare.lines(state.sessions, session: session, unit: state.settings.unit)
        }

        let photoBtns = UIStackView()
        photoBtns.axis = .horizontal
        photoBtns.spacing = Tokens.Space.s2
        photoBtns.setContentHuggingPriority(.required, for: .horizontal)
        photoBtns.setContentCompressionResistancePriority(.required, for: .horizontal)
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            let cameraBtn = PillButton(style: .secondary, title: "Camera", icon: Tokens.symbol("camera", size: Tokens.IconSize.small, weight: .semibold), compact: true)
            cameraBtn.addAction(UIAction { [weak self] _ in self?.takePhoto() }, for: .touchUpInside)
            photoBtns.addArrangedSubview(cameraBtn)
        }
        let libraryBtn = PillButton(style: .secondary, title: "Photos", icon: Tokens.symbol("photo", size: Tokens.IconSize.small, weight: .semibold), compact: true)
        libraryBtn.addAction(UIAction { [weak self] _ in self?.pickPhoto() }, for: .touchUpInside)
        photoBtns.addArrangedSubview(libraryBtn)

        let card = CardGroupView(inSheet: true)
        if let lines = cachedLines, !lines.topLifts.isEmpty {
            card.addRow(ListRowButton(title: "Layout", trailingView: layoutSeg, minHeight: Tokens.Size.row))
        }
        let photoRow = ListRowButton(title: "Photo", trailingView: photoBtns, minHeight: Tokens.Size.row)
        let inkRow = ListRowButton(title: "Ink", trailingView: inkSeg, minHeight: Tokens.Size.row)
        self.photoRowView = photoRow
        self.inkRowView = inkRow

        // Wrap photoRow + inkRow in one slot so switching Photo <-> Sticker keeps a single clean hairline above it.
        let modeSlot = UIStackView(arrangedSubviews: [photoRow, inkRow])
        modeSlot.axis = .vertical
        modeSlot.spacing = 0
        card.addRow(modeSlot)
        setSettingsView(card)

        refresh()
    }

    private func refresh() {
        let lines: WorkoutShare.Lines
        if let cached = cachedLines {
            lines = cached
        } else {
            let state = TrackStore.shared.state
            guard let session = state.sessions.first(where: { $0.id == sessionId }) else {
                dismiss(animated: true)
                return
            }
            lines = WorkoutShare.lines(state.sessions, session: session, unit: state.settings.unit)
            cachedLines = lines
        }

        let stickerMode = isSticker
        let layout = lines.topLifts.isEmpty ? .summary : selectedLayout
        let dark = inkSeg.selectedIndex == 1
        let pickedPhoto = photo

        photoRowView.isHidden = stickerMode
        inkRowView.isHidden = !stickerMode
        storyAspect.isActive = !stickerMode
        widthFill.isActive = stickerMode
        previewImage.contentMode = stickerMode ? .scaleAspectFit : .scaleAspectFill
        // Checks say "see-through" at a glance; light ones behind black text, dark ones behind white.
        previewImage.backgroundColor = stickerMode ? Self.checker(light: dark) : Tokens.Color.bg

        // Render off the main thread so presenting the sheet and switching modes never stalls.
        let token = beginRender()
        Self.renderOffMain(lines: lines, sticker: stickerMode, dark: dark, layout: layout, photo: pickedPhoto) { [weak self] img in
            Task { @MainActor in
                self?.finishRender(img, token: token)
            }
        }
    }

    nonisolated private static func renderOffMain(
        lines: WorkoutShare.Lines,
        sticker: Bool,
        dark: Bool,
        layout: WorkoutShareRenderer.Layout,
        photo: UIImage?,
        completion: @escaping @Sendable (UIImage) -> Void
    ) {
        Task.detached(priority: .userInitiated) {
            let img = sticker
                ? WorkoutShareRenderer.sticker(lines, dark: dark, layout: layout)
                : WorkoutShareRenderer.photo(lines, photo: photo, layout: layout)
            completion(img)
        }
    }

    private func takePhoto() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = self
        present(picker, animated: true)
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        guard let img = info[.originalImage] as? UIImage else { return }
        Self.fitPhotoOffMain(img) { [weak self] fitted in
            Task { @MainActor in
                guard let self else { return }
                self.photo = fitted
                self.refresh()
            }
        }
    }

    nonisolated private static func fitPhotoOffMain(_ image: UIImage, completion: @escaping @Sendable (UIImage) -> Void) {
        Task.detached(priority: .userInitiated) {
            completion(WorkoutShareRenderer.fitted(image))
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
    }

    private func pickPhoto() {
        var cfg = PHPickerConfiguration()
        cfg.filter = .images
        cfg.selectionLimit = 1
        let picker = PHPickerViewController(configuration: cfg)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let item = results.first?.itemProvider, item.canLoadObject(ofClass: UIImage.self) else { return }
        Self.loadPhoto(from: item) { [weak self] img in
            Task { @MainActor in
                guard let self else { return }
                guard let img else {
                    ToastManager.shared.error("Couldn’t load that photo. Try another picture.")
                    return
                }
                self.photo = img
                self.refresh()
            }
        }
    }

    /// Runs `NSItemProvider.loadObject` outside `@MainActor` so Swift 6 never traps on its background callback queue.
    nonisolated private static func loadPhoto(from item: NSItemProvider, completion: @escaping @Sendable (UIImage?) -> Void) {
        item.loadObject(ofClass: UIImage.self) { obj, _ in
            completion((obj as? UIImage).map(WorkoutShareRenderer.fitted))
        }
    }
}
