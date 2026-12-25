import UIKit

/// Draws the post-workout share picture: the mark top right, the words bottom left.
enum WorkoutShareRenderer {
    enum Layout: Int, CaseIterable, Sendable {
        case summary
        case topLifts
    }

    static let size = CGSize(width: 1080, height: 1920)
    private static let scale = ShareCanvas.scale
    private static let labelGap: CGFloat = 8 * scale
    private static let bottomGap: CGFloat = 5 * scale
    private static let bottomSize: CGFloat = 13 * scale
    private static let bottomAlpha: CGFloat = 0.80
    private static let liftNameSize: CGFloat = 15 * scale
    private static let liftDetailSize: CGFloat = 14 * scale
    private static let liftDetailAlpha: CGFloat = 0.78
    private static let liftRowGap: CGFloat = 7 * scale
    private static let liftColGap: CGFloat = 14 * scale
    private static let trophySize: CGFloat = 13 * scale
    private static let trophyGap: CGFloat = 5 * scale
    private static let fadeStart: CGFloat = 0.45
    private static let fadeAlpha: CGFloat = 0.8

    static func image(_ lines: WorkoutShare.Lines, transparent: Bool = false, photo: UIImage? = nil, blackInk: Bool = false, layout: Layout = .summary) -> UIImage {
        let ink: UIColor = blackInk ? .black : .white
        let width = size.width - 2 * ShareCanvas.pad
        let block = layout == .topLifts && !lines.topLifts.isEmpty
            ? topLifts(lines, color: ink, width: width)
            : summary(lines, color: ink, width: width)
        return ShareCanvas.image(size, transparent: transparent, photo: photo, soft: transparent && photo == nil && !blackInk, shade: shade) {
            ShareCanvas.drawMark(in: size, top: ShareCanvas.storySafe, color: ink, shadow: photo != nil)
            block.draw(CGPoint(x: ShareCanvas.pad, y: size.height - ShareCanvas.storySafe - block.size.height))
        }
    }

    /// Clear at the middle, darkening to the bottom so white text reads on any photo.
    private static func shade(_ cg: CGContext) {
        let colors = [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.withAlphaComponent(fadeAlpha).cgColor] as CFArray
        guard let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors, locations: [0, 1]) else { return }
        cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: size.height * fadeStart), end: CGPoint(x: 0, y: size.height), options: [])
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

    private static func bottomText(_ s: String, color: UIColor) -> NSAttributedString {
        ShareCanvas.text(s, size: bottomSize, color: color.withAlphaComponent(bottomAlpha))
    }

    private static func summary(_ lines: WorkoutShare.Lines, color: UIColor, width: CGFloat) -> ShareCanvas.Block {
        let head = ShareCanvas.volumeHead(top: lines.top, label: lines.label, volume: lines.volume, unit: lines.unit, color: color, width: width)
        let bottom = ShareCanvas.column([(bottomText(lines.bottom, color: color), 0)], width: width)
        let bottomY = head.size.height + bottomGap
        return (CGSize(width: width, height: bottomY + bottom.size.height), { o in
            head.draw(o)
            bottom.draw(CGPoint(x: o.x, y: o.y + bottomY))
        })
    }

    private static func topLifts(_ lines: WorkoutShare.Lines, color: UIColor, width: CGFloat) -> ShareCanvas.Block {
        let head = ShareCanvas.column([(ShareCanvas.topLine(lines.top, color: color), 0), (ShareCanvas.capsLabel("TOP LIFTS", color: color), labelGap)], width: width)
        let bottom = ShareCanvas.column([(bottomText("\(lines.volume) \(lines.unit)\(Format.dot)\(lines.bottom)", color: color), 0)], width: width)
        let trophy = UIImage(systemName: "trophy.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: trophySize, weight: .semibold))?
            .withTintColor(Tokens.Color.gold, renderingMode: .alwaysOriginal)
        let trophyBox = trophy?.size ?? .zero

        let lineHeight = UIFont.systemFont(ofSize: liftNameSize, weight: .semibold).lineHeight
        let rows = lines.topLifts.map { lift in
            let detail = ShareCanvas.text(lift.detail, size: liftDetailSize, weight: .medium, digits: true, color: color.withAlphaComponent(liftDetailAlpha))
            // Room for the trophy is always kept free, so it follows the name's last word and never pushes the weight.
            let nameWidth = width - liftColGap - ceil(detail.size().width) - (lift.isPR ? trophyGap + trophyBox.width : 0)
            let nameText = ShareCanvas.text(lift.name, size: liftNameSize, weight: .semibold, color: color)
            return (name: ShareCanvas.column([(nameText, 0)], width: nameWidth), detail: detail, trophyX: lift.isPR ? lastLineWidth(nameText, width: nameWidth) + trophyGap : nil)
        }
        let rowsY = head.size.height + labelGap
        let rowsHeight = rows.reduce(0) { $0 + $1.name.size.height } + CGFloat(max(0, rows.count - 1)) * liftRowGap
        let bottomY = rowsY + rowsHeight + labelGap + bottomGap

        return (CGSize(width: width, height: bottomY + bottom.size.height), { o in
            head.draw(o)
            var y = o.y + rowsY
            for row in rows {
                row.name.draw(CGPoint(x: o.x, y: y))
                let detailSize = row.detail.size()
                row.detail.draw(at: CGPoint(x: o.x + width - detailSize.width, y: y + (lineHeight - detailSize.height) / 2))
                if let trophyX = row.trophyX {
                    trophy?.draw(at: CGPoint(x: o.x + trophyX, y: y + row.name.size.height - lineHeight + (lineHeight - trophyBox.height) / 2))
                }
                y += row.name.size.height + liftRowGap
            }
            bottom.draw(CGPoint(x: o.x, y: o.y + bottomY))
        })
    }

    private static func lastLineWidth(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
        let setter = CTTypesetterCreateWithAttributedString(text)
        var start = 0
        var last: CGFloat = 0
        while start < text.length {
            let count = max(1, CTTypesetterSuggestLineBreak(setter, start, Double(width)))
            let line = CTTypesetterCreateLine(setter, CFRange(location: start, length: count))
            last = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
            start += count
        }
        return last
    }
}

/// Share a finished workout: Dark, or Clear to lay over a photo (their own app's, or one picked here).
final class WorkoutShareSheetController: BaseShareSheetController {
    private let sessionId: String
    private let inkSeg = SegControl(options: ["White", "Black"], selected: 0, compact: true)
    var inkRowWrap: UIView!
    private var cachedLines: WorkoutShare.Lines?
    private var selectedLayout: WorkoutShareRenderer.Layout { topSeg.selectedIndex == 1 ? .topLifts : .summary }

    override var shareFileName: String { isClearNoPhoto ? "track-sticker.png" : "track-workout.png" }

    init(sessionId: String, showPhotoRowOnDark: Bool = false) {
        self.sessionId = sessionId
        let state = TrackStore.shared.state
        let sub: String? = state.sessions.first(where: { $0.id == sessionId }).map { s in
            let fin = s.finishedAt ?? s.startedAt
            return "\(s.name)\(Format.dot)\(Format.shortDay(fin))"
        }
        super.init(title: "Share workout", subtitle: sub, topOptions: ["Summary", "Top lifts"], showPhotoRowOnDark: showPhotoRowOnDark)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        topSeg.onChange = { [weak self] _ in self?.refresh() }
        inkSeg.onChange = { [weak self] _ in self?.refresh() }

        previewImage.contentMode = .scaleAspectFill
        let storyAspect = previewImage.widthAnchor.constraint(equalTo: previewImage.heightAnchor, multiplier: WorkoutShareRenderer.size.width / WorkoutShareRenderer.size.height)
        storyAspect.priority = .defaultHigh
        storyAspect.isActive = true

        let state = TrackStore.shared.state
        if let session = state.sessions.first(where: { $0.id == sessionId }) {
            cachedLines = WorkoutShare.lines(state.sessions, session: session, unit: state.settings.unit)
        }
        if cachedLines?.topLifts.isEmpty == true {
            topSeg.isHidden = true
        }

        let inkWrap = UIStackView(arrangedSubviews: [HairlineView(), ListRowButton(title: "Ink", trailingView: inkSeg, minHeight: Tokens.Size.row)])
        inkWrap.axis = .vertical
        inkWrap.spacing = 0
        inkWrap.isHidden = true
        inkWrap.alpha = 0
        self.inkRowWrap = inkWrap

        configureBackgroundCard(extraInlineRows: [inkWrap], alignedSegs: [inkSeg])
        refresh()
    }

    override func backgroundDidChange() { refresh() }
    override func photoDidChange() { refresh() }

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

        let transparent = isTransparent
        let photo = transparent ? pickedPhoto : nil
        let seeThrough = transparent && photo == nil
        let layout = lines.topLifts.isEmpty ? .summary : selectedLayout
        let blackInk = seeThrough && inkSeg.selectedIndex == 1

        let showPhoto = showPhotoRowOnDark || transparent
        setSettingsRowsVisible([(photoRowWrap, showPhoto), (inkRowWrap, seeThrough)], animated: true)
        previewImage.backgroundColor = seeThrough ? Self.checker(light: blackInk) : Tokens.Color.bg

        let token = beginRender()
        Self.renderOffMain(lines: lines, transparent: transparent, photo: photo, blackInk: blackInk, layout: layout) { [weak self] img in
            Task { @MainActor in
                self?.finishRender(img, token: token)
            }
        }
    }

    nonisolated private static func renderOffMain(
        lines: WorkoutShare.Lines,
        transparent: Bool,
        photo: UIImage?,
        blackInk: Bool,
        layout: WorkoutShareRenderer.Layout,
        completion: @escaping @Sendable (UIImage) -> Void
    ) {
        Task.detached(priority: .userInitiated) {
            completion(WorkoutShareRenderer.image(lines, transparent: transparent, photo: photo, blackInk: blackInk, layout: layout))
        }
    }
}
