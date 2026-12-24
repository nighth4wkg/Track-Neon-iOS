import UIKit
import PhotosUI

enum ShareShape: Int {
    case story = 0
    case square = 1
    var size: CGSize { self == .story ? CGSize(width: 1080, height: 1920) : CGSize(width: 1080, height: 1080) }
    var suffix: String { self == .story ? "story" : "square" }
}

/// The two pictures that come in Story and Square.
enum ShareCard: Sendable {
    case month(MonthShare.Lines)
    case rank(RankShare)
}

enum ShareCardRenderer {
    private static let scale = ShareCanvas.scale
    private static let pad = ShareCanvas.pad
    private static let washAlpha: CGFloat = 0.45
    private static let barHeight = 8 * scale
    private static let barNameGap = 7 * scale
    private static let quiet = UIColor.white.withAlphaComponent(ShareCanvas.quietAlpha)
    private static let hairline = UIColor.white.withAlphaComponent(0.12)
    private static let emptyBar = UIColor.white.withAlphaComponent(0.15)

    static func drawPhotoBackground(_ photo: UIImage, in size: CGSize, cg: CGContext) {
        photo.draw(in: ShareCanvas.fillRect(photo.size, in: size))
        drawWash(cg, size: size)
    }

    private static func drawWash(_ cg: CGContext, size: CGSize) {
        UIColor.black.withAlphaComponent(washAlpha).setFill()
        cg.fill(CGRect(origin: .zero, size: size))
    }

    static func render(_ card: ShareCard, shape: ShareShape, transparent: Bool = false, photo: UIImage? = nil) -> UIImage {
        let size = shape.size
        return ShareCanvas.image(size, transparent: transparent, photo: photo, soft: transparent && photo == nil, shade: { drawWash($0, size: size) }) {
            switch card {
            case .month(let lines): drawMonth(lines, shape: shape)
            case .rank(let rank): drawRank(rank, shape: shape)
            }
        }
    }

    // MARK: Month

    /// Share workout's card, with the month's facts in two columns under the volume.
    private static func drawMonth(_ lines: MonthShare.Lines, shape: ShareShape) {
        let story = shape == .story
        let edge = story ? ShareCanvas.storySafe : pad
        let width = shape.size.width - 2 * pad
        let head = ShareCanvas.volumeHead(top: lines.top, label: lines.label, volume: lines.volume, unit: lines.unit, color: .white, width: width)
        let facts = ShareCanvas.grid(columns: 2, width: width, columnGap: 16 * scale, rowGap: (story ? 16 : 10) * scale, cells: lines.facts.map { fact in
            { cellWidth in
                var texts = [
                    (ShareCanvas.text(fact.label, size: 13 * scale, color: quiet), CGFloat(0)),
                    (ShareCanvas.text(fact.value, size: 17 * scale, weight: .semibold, digits: true, color: fact.rank.map { Tokens.Color.rank[$0] } ?? .white), 2 * scale),
                ]
                if let detail = fact.detail { texts.append((ShareCanvas.text(detail, size: 13 * scale, color: quiet), 2 * scale)) }
                return ShareCanvas.column(texts, width: cellWidth)
            }
        })
        let factsY = shape.size.height - edge - facts.size.height
        ShareCanvas.drawMark(in: shape.size, top: edge)
        head.draw(CGPoint(x: pad, y: factsY - (story ? 20 : 12) * scale - head.size.height))
        facts.draw(CGPoint(x: pad, y: factsY))
    }

    // MARK: Rank

    private static func drawRank(_ share: RankShare, shape: ShareShape) {
        let story = shape == .story
        let edge = story ? ShareCanvas.storySafe : pad
        let bottom = shape.size.height - edge
        let width = shape.size.width - 2 * pad
        let color = Tokens.Color.rank[share.rank]

        let title = ShareCanvas.text(share.title, size: 12 * scale, weight: .semibold, color: quiet, track: ShareCanvas.capsTrack)
        let markHeight = TrackMarkView.markPath(side: ShareCanvas.markSize).bounds.height
        let word = ShareCanvas.text(MuscleRanks.ranks[share.rank], size: 60 * scale, weight: .semibold, color: color, track: -0.03)
        let line = ShareCanvas.column([(ShareCanvas.text(share.line, size: 15 * scale, digits: true, color: quiet), 0)], width: width)

        ShareCanvas.drawMark(in: shape.size, top: edge)
        var y = edge + markHeight + 16 * scale
        var titleY = edge + (markHeight - title.size().height) / 2
        // One muscle can't fill a story: its card sits at the foot, like Share workout's.
        if story, case .lift(let exercise, let facts) = share.body {
            let foot = liftBlock(exercise, facts, width: width)
            foot.draw(CGPoint(x: pad, y: bottom - foot.size.height))
            y = bottom - foot.size.height - 24 * scale - ladderHeight(names: true) - 18 * scale - line.size.height - 2 * scale - ceil(word.size().height)
            titleY = y - ceil(title.size().height)
        }
        title.draw(at: CGPoint(x: pad, y: titleY))

        // Big letters carry side bearing; nudge left so they line up with the small text.
        word.draw(at: CGPoint(x: pad - 3 * scale, y: y))
        y += ceil(word.size().height) + 2 * scale

        line.draw(CGPoint(x: pad, y: y))
        y += line.size.height + 18 * scale

        drawLadder(rank: share.rank, part: share.progress, names: story, y: y, width: width)
        y += ladderHeight(names: story)

        switch share.body {
        case .muscles(let rows) where story:
            drawRows(rows, top: y + 14 * scale, bottom: bottom, width: width)
        case .muscles(let rows):
            let grid = factGrid(rows.map { ($0.muscle, $0.word, $0.rank) }, columns: 3, width: width)
            grid.draw(CGPoint(x: pad, y: bottom - grid.size.height))
        case .lift where story: break
        case .lift(let exercise, let facts):
            let foot = liftBlock(exercise, facts, width: width)
            foot.draw(CGPoint(x: pad, y: bottom - foot.size.height))
        }
    }

    /// Best and next goal, with the lift's name under them.
    private static func liftBlock(_ exercise: String, _ facts: [RankShare.Fact], width: CGFloat) -> ShareCanvas.Block {
        let grid = factGrid(facts.map { ($0.label, $0.value, nil) }, columns: 2, width: width)
        let name = ShareCanvas.column([(ShareCanvas.text(exercise, size: 15 * scale, color: quiet), 0)], width: width)
        let nameY = grid.size.height + 8 * scale
        return (CGSize(width: width, height: nameY + name.size.height), { o in
            grid.draw(o)
            name.draw(CGPoint(x: o.x, y: o.y + nameY))
        })
    }

    private static func rankColor(_ rank: Int?) -> UIColor { rank.map { Tokens.Color.rank[$0] } ?? quiet }

    private static func factGrid(_ facts: [(label: String, value: String, rank: Int?)], columns: Int, width: CGFloat) -> ShareCanvas.Block {
        ShareCanvas.grid(columns: columns, width: width, columnGap: 12 * scale, rowGap: 14 * scale, cells: facts.map { fact in
            { cellWidth in
                ShareCanvas.column([
                    (ShareCanvas.text(fact.label, size: 15 * scale, color: quiet), 0),
                    (ShareCanvas.text(fact.value, size: 20 * scale, weight: .semibold, digits: true, color: columns == 2 ? .white : rankColor(fact.rank), track: -0.02), 0),
                ], width: cellWidth)
            }
        })
    }

    private static func ladderHeight(names: Bool) -> CGFloat {
        names ? barHeight + barNameGap + ceil(ShareCanvas.text(MuscleRanks.ranks[0], size: 12 * scale, weight: .semibold, color: quiet).size().height) : barHeight
    }

    private static func drawLadder(rank: Int, part: Double, names: Bool, y: CGFloat, width: CGFloat) {
        let count = MuscleRanks.ranks.count
        let height = barHeight
        let gap: CGFloat = 4 * scale
        let step = (width - CGFloat(count - 1) * gap) / CGFloat(count)
        for (i, name) in MuscleRanks.ranks.enumerated() {
            let bar = CGRect(x: pad + CGFloat(i) * (step + gap), y: y, width: step, height: height)
            emptyBar.setFill()
            UIBezierPath(roundedRect: bar, cornerRadius: height / 2).fill()
            let fill: Double = i < rank ? 1 : (i == rank ? min(1, max(0, part)) : 0)
            if fill > 0 {
                Tokens.Color.rank[i].setFill()
                let filled = CGRect(origin: bar.origin, size: CGSize(width: max(height, step * CGFloat(fill)), height: height))
                UIBezierPath(roundedRect: filled, cornerRadius: height / 2).fill()
            }
            guard names else { continue }
            let label = ShareCanvas.text(name, size: 12 * scale, weight: .semibold, color: i == rank ? Tokens.Color.rank[i] : quiet)
            let box = label.size()
            label.draw(at: CGPoint(x: bar.midX - box.width / 2, y: bar.maxY + barNameGap))
        }
    }

    /// One line per muscle, spread evenly over the room; a long lift name wraps and its row grows.
    private static func drawRows(_ rows: [RankShare.Row], top: CGFloat, bottom: CGFloat, width: CGFloat) {
        guard !rows.isEmpty else { return }
        let blocks = rows.map { row in
            let set = row.set.map { ShareCanvas.text($0, size: 13 * scale, digits: true, color: quiet) }
            let word = ShareCanvas.text(row.word, size: 17 * scale, weight: .semibold, color: rankColor(row.rank))
            let rightWidth = ceil(max(word.size().width, set?.size().width ?? 0))
            var left = [(ShareCanvas.text(row.muscle, size: 17 * scale, weight: .semibold, color: .white), CGFloat(0))]
            if let detail = row.detail { left.append((ShareCanvas.text(detail, size: 13 * scale, color: quiet), 1 * scale)) }
            return (left: ShareCanvas.column(left, width: width - rightWidth - 16 * scale), word: word, set: set)
        }
        let spare = bottom - top - blocks.reduce(0) { $0 + $1.left.size.height }
        let air = max(0, spare / CGFloat(2 * rows.count))
        var y = top
        for block in blocks {
            hairline.setFill()
            UIRectFillUsingBlendMode(CGRect(x: pad, y: y, width: width, height: scale), .normal)
            y += air
            block.left.draw(CGPoint(x: pad, y: y))
            let wordSize = block.word.size()
            block.word.draw(at: CGPoint(x: pad + width - wordSize.width, y: y))
            if let set = block.set {
                set.draw(at: CGPoint(x: pad + width - set.size().width, y: y + ceil(wordSize.height) + scale))
            }
            y += block.left.size.height + air
        }
    }
}

/// Shared chrome for all share sheets (Calendar, Workout, Rank, Recap):
/// 1 top toggle → live preview → optional settings card → unified [Copy] [Save] [Share] footer.
class BaseShareSheetController: TrackSheetController, PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let topSeg: SegControl
    let bgSeg = SegControl(options: ["Dark", "Clear"], selected: 0, compact: true)
    let previewBox = UIView()
    let previewImage = UIImageView()
    let settingsHost = UIStackView()
    let copyBtn = ControlButton(icon: Tokens.symbol("doc.on.doc", size: Tokens.IconSize.regular, weight: .semibold), size: Tokens.Size.primary)
    let saveBtn = ControlButton(icon: Tokens.symbol("arrow.down.to.line", size: Tokens.IconSize.regular, weight: .semibold), size: Tokens.Size.primary)
    let shareBtn = PillButton(style: .primary, title: "Share", icon: Tokens.symbol("square.and.arrow.up", size: Tokens.IconSize.small, weight: .bold), wide: true)
    var previewHeightConstraint: NSLayoutConstraint!
    var photoRowWrap: UIView!
    private var clearPhotoBtn: ControlButton?
    var rendered: UIImage?
    var pickedPhoto: UIImage?
    var renderToken = 0
    private var hasRenderedOnce = false
    let showPhotoRowOnDark: Bool
    private var photoPickedFromDark = false

    var isTransparent: Bool { bgSeg.selectedIndex == 1 }
    var isClearNoPhoto: Bool { isTransparent && pickedPhoto == nil }
    var shareFileName: String { "track-share.png" }
    var copyToastMessage: String { isClearNoPhoto ? "Sticker copied to clipboard." : "Copied to clipboard." }

    init(title: String, subtitle: String? = nil, topOptions: [String], showPhotoRowOnDark: Bool = false) {
        self.topSeg = SegControl(options: topOptions, selected: 0)
        self.showPhotoRowOnDark = showPhotoRowOnDark
        super.init(title: title, subtitle: subtitle, tall: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        pinnedContainer.addArrangedSubview(spacer(0))
        pinnedContainer.addArrangedSubview(topSeg)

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
        previewHeightConstraint.priority = .required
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

        settingsHost.axis = .vertical
        settingsHost.spacing = 0
        settingsHost.isHidden = true

        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))
        bodyStack.addArrangedSubview(previewBox)
        bodyStack.addArrangedSubview(settingsHost)
        bodyStack.addArrangedSubview(spacer(Tokens.Space.s3))

        copyBtn.accessibilityLabel = "Copy image"
        copyBtn.isEnabled = false
        copyBtn.addAction(UIAction { [weak self] _ in self?.copyImage() }, for: .touchUpInside)

        saveBtn.accessibilityLabel = "Save image"
        saveBtn.isEnabled = false
        saveBtn.addAction(UIAction { [weak self] _ in self?.saveImage() }, for: .touchUpInside)

        shareBtn.isEnabled = false
        shareBtn.addAction(UIAction { [weak self] _ in self?.shareImage() }, for: .touchUpInside)

        let footRow = UIStackView(arrangedSubviews: [copyBtn, saveBtn, shareBtn])
        footRow.axis = .horizontal
        footRow.alignment = .center
        footRow.spacing = Tokens.Space.s2
        footContainer.addArrangedSubview(footRow)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        syncPreviewHeight()
    }

    func syncPreviewHeight() {
        guard view.bounds.height > 0 else { return }
        let maxSide = max(Tokens.Size.shareMin, min(Tokens.Size.sharePreviewMax, view.bounds.height * Tokens.Size.sharePreviewShare))
        let w = previewBox.bounds.width > 0 ? previewBox.bounds.width : max(200, view.bounds.width - 2 * Tokens.Space.s4)
        let settingsH: CGFloat = settingsHost.isHidden ? 0 : settingsHost.systemLayoutSizeFitting(
            CGSize(width: w, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        let grabH = grabZone.bounds.height > 0 ? grabZone.bounds.height : 64
        let pinnedH = pinnedContainer.bounds.height > 0 ? pinnedContainer.bounds.height : 64
        let footH = footContainer.bounds.height > 0 ? footContainer.bounds.height : (Tokens.Size.primary + Tokens.Space.s4)
        let maxSheetH = view.bounds.height * 0.90
        let chromeH = grabH + pinnedH + footH + view.safeAreaInsets.bottom + settingsH + Tokens.Space.s3 * 2 + Tokens.Space.s4 * 2
        let avail = max(Tokens.Size.shareMin, maxSheetH - chromeH)
        let targetH = min(maxSide, min(avail, w))
        if abs(previewHeightConstraint.constant - targetH) > 1 {
            previewHeightConstraint.constant = targetH
        }
    }

    func setSettingsRowsVisible(_ changes: [(view: UIView, visible: Bool)], animated: Bool) {
        let changed = changes.contains { $0.view.isHidden == $0.visible }
        guard changed else { return }
        let apply = {
            for item in changes {
                item.view.isHidden = !item.visible
                item.view.alpha = item.visible ? 1 : 0
            }
            self.syncPreviewHeight()
            self.view.layoutIfNeeded()
        }
        if animated && !Motion.isReduced && view.window != nil {
            Motion.animate(Motion.standard, animations: apply)
        } else {
            apply()
        }
    }

    func setSettingsView(_ view: UIView?) {
        settingsHost.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if let view {
            settingsHost.addArrangedSubview(spacer(Tokens.Space.s3))
            settingsHost.addArrangedSubview(view)
            settingsHost.isHidden = false
        } else {
            settingsHost.isHidden = true
        }
    }

    func beginRender() -> Int {
        if !hasRenderedOnce {
            rendered = nil
            copyBtn.isEnabled = false
            saveBtn.isEnabled = false
            shareBtn.isEnabled = false
        }
        renderToken += 1
        return renderToken
    }

    func finishRender(_ img: UIImage, token: Int) {
        guard renderToken == token else { return }
        rendered = img
        if !hasRenderedOnce {
            hasRenderedOnce = true
            copyBtn.isEnabled = true
            saveBtn.isEnabled = true
            shareBtn.isEnabled = true
        }
        Motion.crossFade(previewImage, animated: true) {
            self.previewImage.image = img
        }
    }

    private func copyImage() {
        guard let img = rendered else {
            ToastManager.shared.error("Couldn’t make the picture. Try again.")
            return
        }
        let message = copyToastMessage
        Self.encodePngOffMain(image: img) { [weak self] data in
            Task { @MainActor in
                guard self != nil else { return }
                guard let data else {
                    ToastManager.shared.error("Couldn’t copy picture. Try again.")
                    return
                }
                UIPasteboard.general.setData(data, forPasteboardType: "public.png")
                Haptics.tap()
                ToastManager.shared.toast(message)
            }
        }
    }

    private func saveImage() {
        guard let img = rendered else {
            ToastManager.shared.error("Couldn’t make the picture. Try again.")
            return
        }
        UIImageWriteToSavedPhotosAlbum(img, self, #selector(handleImageSaved(_:didFinishSavingWithError:contextInfo:)), nil)
    }

    @objc private func handleImageSaved(_ image: UIImage, didFinishSavingWithError error: Error?, contextInfo: UnsafeRawPointer?) {
        if let nsErr = error as NSError? {
            if nsErr.code == 3311 {
                ToastManager.shared.error("Allow Photos access in Settings to save pictures.")
            } else {
                ToastManager.shared.error("Couldn’t save picture. Try again.")
            }
        } else {
            Haptics.tap()
            ToastManager.shared.toast("Picture saved.")
        }
    }

    private func shareImage() {
        guard let img = rendered else {
            ToastManager.shared.error("Couldn’t make the picture. Try again.")
            return
        }
        Self.writePngOffMain(image: img, fileName: shareFileName) { [weak self] url in
            Task { @MainActor in
                guard let self else { return }
                guard let url else {
                    ToastManager.shared.error("Couldn’t make the picture. Try again.")
                    return
                }
                let act = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                act.completionWithItemsHandler = { _, _, _, _ in
                    try? FileManager.default.removeItem(at: url)
                }
                self.present(act, animated: true)
            }
        }
    }

    private static let checkerTint: CGFloat = 0.3

    static func checker(light: Bool = false) -> UIColor {
        let cell = Tokens.Size.checker
        let base = light ? Tokens.Color.text : Tokens.Color.well
        let tint = light ? Tokens.Color.muted.withAlphaComponent(checkerTint) : Tokens.Color.line
        let tile = UIGraphicsImageRenderer(size: CGSize(width: cell * 2, height: cell * 2)).image { ctx in
            base.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: cell * 2, height: cell * 2))
            tint.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: cell, height: cell))
            ctx.fill(CGRect(x: cell, y: cell, width: cell, height: cell))
        }
        return UIColor(patternImage: tile)
    }

    nonisolated static func encodePngOffMain(image: UIImage, completion: @escaping @Sendable (Data?) -> Void) {
        Task.detached(priority: .userInitiated) {
            completion(image.pngData())
        }
    }

    /// Builds the unified Background (Dark | Clear) + Photo (Camera | Photos | ×) settings card once for every share sheet.
    func configureBackgroundCard(
        extraInlineRows: [UIView] = [],
        extraCardRows: [UIView] = [],
        alignedSegs: [UIView] = []
    ) {
        bgSeg.onChange = { [weak self] _ in
            guard let self else { return }
            self.photoPickedFromDark = false
            if !self.isTransparent {
                self.pickedPhoto = nil
                self.clearPhotoBtn?.isHidden = true
            }
            self.backgroundDidChange()
        }

        let card = CardGroupView(inSheet: true)
        let bgRow = ListRowButton(title: "Background", trailingView: bgSeg, minHeight: Tokens.Size.row)
        let photoWrap = UIStackView(arrangedSubviews: [HairlineView(), makePhotoRow()])
        photoWrap.axis = .vertical
        photoWrap.spacing = 0
        photoWrap.isHidden = !showPhotoRowOnDark
        photoWrap.alpha = showPhotoRowOnDark ? 1 : 0
        self.photoRowWrap = photoWrap

        let bgSlot = UIStackView(arrangedSubviews: [bgRow, photoWrap] + extraInlineRows)
        bgSlot.axis = .vertical
        bgSlot.spacing = 0
        card.addRow(bgSlot)
        for row in extraCardRows { card.addRow(row) }
        for seg in alignedSegs {
            bgSeg.widthAnchor.constraint(equalTo: seg.widthAnchor).isActive = true
        }
        setSettingsView(card)
    }

    func backgroundDidChange() {}

    func makePhotoRow() -> UIView {
        let photoBtns = UIStackView()
        photoBtns.axis = .horizontal
        photoBtns.alignment = .center
        photoBtns.spacing = Tokens.Space.s1 + 2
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

        let clearBtn = ControlButton(icon: Tokens.symbol("xmark", size: Tokens.IconSize.close, weight: .bold), size: Tokens.Size.compact)
        clearBtn.accessibilityLabel = "Remove photo"
        clearBtn.isHidden = pickedPhoto == nil
        clearBtn.addAction(UIAction { [weak self] _ in
            self?.setPickedPhoto(nil)
        }, for: .touchUpInside)
        self.clearPhotoBtn = clearBtn
        photoBtns.addArrangedSubview(clearBtn)

        let row = ListRowButton(title: "Photo", trailingView: photoBtns, minHeight: Tokens.Size.row)
        row.titleLabel.numberOfLines = 1
        row.titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        return row
    }

    func photoDidChange() {}

    func setPickedPhoto(_ img: UIImage?) {
        if let img {
            if !isTransparent {
                photoPickedFromDark = true
                bgSeg.setSelected(1, animated: true)
            }
            pickedPhoto = img
            clearPhotoBtn?.isHidden = false
        } else {
            pickedPhoto = nil
            clearPhotoBtn?.isHidden = true
            if photoPickedFromDark {
                photoPickedFromDark = false
                bgSeg.setSelected(0, animated: true)
            }
        }
        photoDidChange()
    }

    func takePhoto() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = self
        present(picker, animated: true)
    }

    func pickPhoto() {
        var cfg = PHPickerConfiguration()
        cfg.filter = .images
        cfg.selectionLimit = 1
        let picker = PHPickerViewController(configuration: cfg)
        picker.delegate = self
        present(picker, animated: true)
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        guard let img = info[.originalImage] as? UIImage else { return }
        Self.fitPhotoOffMain(img) { [weak self] fitted in
            Task { @MainActor in
                self?.setPickedPhoto(fitted)
            }
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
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
                self.setPickedPhoto(img)
            }
        }
    }

    nonisolated static func fitPhotoOffMain(_ image: UIImage, completion: @escaping @Sendable (UIImage) -> Void) {
        Task.detached(priority: .userInitiated) {
            completion(WorkoutShareRenderer.fitted(image))
        }
    }

    /// Runs `NSItemProvider.loadObject` outside `@MainActor` so Swift 6 never traps on its background callback queue.
    nonisolated static func loadPhoto(from item: NSItemProvider, completion: @escaping @Sendable (UIImage?) -> Void) {
        item.loadObject(ofClass: UIImage.self) { obj, _ in
            completion((obj as? UIImage).map(WorkoutShareRenderer.fitted))
        }
    }

    nonisolated static func writePngOffMain(image: UIImage, fileName: String, completion: @escaping @Sendable (URL?) -> Void) {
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

final class ShareSheetController: BaseShareSheetController {
    private let makeCard: () -> ShareCard?
    private let extraRow: UIView?
    private let extraSeg: UIView?
    private var previewSquareAspect: NSLayoutConstraint!
    private var previewStoryAspect: NSLayoutConstraint!
    private var shape: ShareShape = .story

    override var shareFileName: String {
        let suffix = isClearNoPhoto ? "\(shape.suffix)-clear" : shape.suffix
        return "track-card-\(suffix).png"
    }

    init(title: String, subtitle: String, extraRow: UIView? = nil, extraSeg: UIView? = nil, card: @escaping () -> ShareCard?) {
        self.extraRow = extraRow
        self.extraSeg = extraSeg
        self.makeCard = card
        super.init(title: title, subtitle: subtitle, topOptions: ["Story", "Square"])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        previewImage.contentMode = .scaleAspectFill
        topSeg.onChange = { [weak self] idx in
            guard let self else { return }
            self.shape = idx == 0 ? .story : .square
            self.updateShapeLayout(animated: true)
            self.refreshPreview()
        }

        previewStoryAspect = previewImage.widthAnchor.constraint(equalTo: previewImage.heightAnchor, multiplier: 9.0 / 16.0)
        previewStoryAspect.priority = .defaultHigh
        previewSquareAspect = previewImage.widthAnchor.constraint(equalTo: previewImage.heightAnchor, multiplier: 1.0)
        previewSquareAspect.priority = .defaultHigh
        previewStoryAspect.isActive = true

        configureBackgroundCard(
            extraCardRows: extraRow.map { [$0] } ?? [],
            alignedSegs: extraSeg.map { [$0] } ?? []
        )

        updateShapeLayout(animated: false)
        refreshPreview()
    }

    override func backgroundDidChange() { refreshPreview() }
    override func photoDidChange() { refreshPreview() }

    private func updateShapeLayout(animated: Bool) {
        let isSquare = shape == .square
        previewStoryAspect.isActive = !isSquare
        previewSquareAspect.isActive = isSquare
        if animated && !Motion.isReduced {
            Motion.animate(Motion.standard) {
                self.previewBox.layoutIfNeeded()
            }
        } else {
            previewBox.layoutIfNeeded()
        }
    }

    func refreshPreview() {
        let currentShape = shape
        let transparent = isTransparent
        let photo = transparent ? pickedPhoto : nil
        setSettingsRowsVisible([(photoRowWrap, transparent)], animated: true)
        previewImage.backgroundColor = (transparent && photo == nil) ? Self.checker() : Tokens.Color.bg
        guard let card = makeCard() else { return }
        let token = beginRender()
        Self.renderOffMain(card, shape: currentShape, transparent: transparent, photo: photo) { [weak self] img in
            Task { @MainActor in
                self?.finishRender(img, token: token)
            }
        }
    }

    nonisolated private static func renderOffMain(_ card: ShareCard, shape: ShareShape, transparent: Bool, photo: UIImage?, completion: @escaping @Sendable (UIImage) -> Void) {
        Task.detached(priority: .userInitiated) {
            completion(ShareCardRenderer.render(card, shape: shape, transparent: transparent, photo: photo))
        }
    }
}
