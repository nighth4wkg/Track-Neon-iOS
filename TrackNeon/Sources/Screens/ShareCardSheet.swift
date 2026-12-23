import UIKit
import PhotosUI

enum ShareShape: Int {
    case story = 0
    case square = 1
    var size: CGSize { self == .story ? CGSize(width: 1080, height: 1920) : CGSize(width: 1080, height: 1080) }
    var suffix: String { self == .story ? "story" : "square" }
}

struct ShareCardRow {
    let name: String
    let detail: String?
    let value: String
    let color: UIColor
    let from: (value: String, color: UIColor)?
}

struct ShareCardStat {
    let label: String
    let color: UIColor
    let value: String
    let detail: String
}

enum ShareBlock {
    case hero(emblem: UIColor?, label: String, word: String, color: UIColor, detail: String?, plain: Bool, side: Bool)
    case ladder(names: [String], colors: [UIColor], rank: Int, part: Double, labels: Bool)
    case progress(value: Double, color: UIColor, line: String)
    case lines([(String, UIFont, UIColor)])
    case tiles([(label: String, value: String, unit: String?)])
    case best(label: String, value: String, badge: String?, detail: String)
    case stats([ShareCardStat])
    case rows([ShareCardRow])
    case foot(String)
}

struct ShareCardSpec {
    let accent: UIColor
    let blocks: [ShareBlock]
}

enum ShareCardRenderer {
    private static let scale: CGFloat = 3
    private static let pad: CGFloat = 24 * scale
    private static let gap: CGFloat = 12 * scale

    static func drawPhotoBackground(_ photo: UIImage, in size: CGSize, cg: CGContext) {
        let scale = max(size.width / max(1, photo.size.width), size.height / max(1, photo.size.height))
        let w = photo.size.width * scale
        let h = photo.size.height * scale
        photo.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
        UIColor.black.withAlphaComponent(0.45).setFill()
        cg.fill(CGRect(origin: .zero, size: size))
    }

    static func render(shape: ShareShape, stamp: String, spec: ShareCardSpec, transparent: Bool = false, photo: UIImage? = nil) -> UIImage {
        let size = shape.size
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = !transparent || photo != nil
        let renderer = UIGraphicsImageRenderer(size: size, format: fmt)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            if !transparent {
                Tokens.Color.bg.setFill()
                cg.fill(CGRect(origin: .zero, size: size))
            } else if let photo {
                drawPhotoBackground(photo, in: size, cg: cg)
            }

            let innerW = size.width - 2 * pad
            var y = pad

            // Brand header: Track Neon mark (icon-only) + stamp
            let markSide: CGFloat = 24 * scale
            let markPath = TrackMarkView.markPath(side: markSide)
            markPath.apply(CGAffineTransform(translationX: pad, y: y))
            markPath.usesEvenOddFillRule = true
            Tokens.Color.text.withAlphaComponent(0.85).setFill()
            markPath.fill()
            drawText(stamp, at: CGPoint(x: size.width - pad, y: y + 3 * scale), font: .systemFont(ofSize: 15 * scale, weight: .regular), color: Tokens.Color.muted, align: .right)
            y += 28 * scale + gap

            var footText: String? = nil
            var mainBlocks: [ShareBlock] = []
            for b in spec.blocks {
                if case .foot(let t) = b { footText = t } else { mainBlocks.append(b) }
            }
            let footReserve: CGFloat = footText != nil ? (20 * scale + gap) : 0
            let maxY = size.height - pad - footReserve

            for block in mainBlocks {
                let h = drawBlock(block, cg: cg, y: y, width: size.width, innerW: innerW, maxBottom: maxY)
                if h > 0 { y += h + gap }
            }

            if let footText {
                drawText(footText, at: CGPoint(x: size.width / 2, y: size.height - pad - 16 * scale), font: .systemFont(ofSize: 12 * scale, weight: .semibold), color: Tokens.Color.muted, align: .center)
            }
        }
    }

    private static func drawBlock(_ block: ShareBlock, cg: CGContext, y: CGFloat, width: CGFloat, innerW: CGFloat, maxBottom: CGFloat) -> CGFloat {
        switch block {
        case .hero(_, let label, let word, let color, let detail, let plain, let side):
            if side {
                var top = y
                drawText(label, at: CGPoint(x: pad, y: top), font: .systemFont(ofSize: 15 * scale), color: Tokens.Color.muted)
                top += 22 * scale
                drawText(word, at: CGPoint(x: pad, y: top), font: .systemFont(ofSize: 28 * scale, weight: .bold), color: color)
                top += 36 * scale
                if let detail {
                    drawText(detail, at: CGPoint(x: pad, y: top), font: .systemFont(ofSize: (plain ? 17 : 15) * scale, weight: plain ? .semibold : .regular), color: plain ? Tokens.Color.text : Tokens.Color.muted)
                    top += 22 * scale
                }
                return top - y
            } else {
                var top = y + 12 * scale
                let mid = width / 2
                drawText(label, at: CGPoint(x: mid, y: top), font: .systemFont(ofSize: 15 * scale), color: Tokens.Color.muted, align: .center)
                top += 24 * scale
                drawText(word, at: CGPoint(x: mid, y: top), font: .systemFont(ofSize: 56 * scale, weight: .bold), color: color, align: .center)
                top += 66 * scale
                if let detail {
                    drawText(detail, at: CGPoint(x: mid, y: top), font: .systemFont(ofSize: (plain ? 17 : 15) * scale, weight: plain ? .semibold : .regular), color: plain ? Tokens.Color.text : Tokens.Color.muted, align: .center)
                    top += 24 * scale
                }
                return top - y
            }

        case .ladder(let names, let colors, let rank, let part, let labels):
            let barH: CGFloat = 8 * scale
            let g: CGFloat = 4 * scale
            let step = (innerW - CGFloat(names.count - 1) * g) / CGFloat(names.count)
            for (i, name) in names.enumerated() {
                let x = pad + CGFloat(i) * (step + g)
                let fill: Double = i < rank ? 1 : (i == rank ? part : 0)
                drawBar(cg: cg, rect: CGRect(x: x, y: y, width: step, height: barH), value: fill, color: colors[i])
                if labels {
                    drawText(name, at: CGPoint(x: x + step / 2, y: y + barH + 8 * scale), font: .systemFont(ofSize: 12 * scale, weight: .semibold), color: i == rank ? colors[i] : Tokens.Color.muted, align: .center)
                }
            }
            return barH + (labels ? 26 * scale : 0)

        case .progress(let value, let color, let line):
            let barH: CGFloat = 8 * scale
            drawBar(cg: cg, rect: CGRect(x: pad, y: y, width: innerW, height: barH), value: value, color: color)
            drawText(line, at: CGPoint(x: width / 2, y: y + barH + 8 * scale), font: .systemFont(ofSize: 15 * scale), color: Tokens.Color.muted, align: .center)
            return barH + 28 * scale

        case .lines(let items):
            var top = y
            for (text, font, color) in items {
                let scaledFont = font.withSize(font.pointSize * scale)
                drawText(text, at: CGPoint(x: pad, y: top), font: scaledFont, color: color)
                top += ceil(scaledFont.lineHeight) + 2 * scale
            }
            return top - y

        case .tiles(let tiles):
            let tileGap: CGFloat = 12 * scale
            let tileW = (innerW - tileGap) / 2
            let tileH: CGFloat = 68 * scale
            let rows = Int(ceil(Double(tiles.count) / 2.0))
            for (i, t) in tiles.enumerated() {
                let x = pad + CGFloat(i % 2) * (tileW + tileGap)
                let top = y + CGFloat(i / 2) * (tileH + tileGap)
                drawCard(cg: cg, rect: CGRect(x: x, y: top, width: tileW, height: tileH))
                drawText(t.label, at: CGPoint(x: x + 12 * scale, y: top + 12 * scale), font: .systemFont(ofSize: 12 * scale, weight: .semibold), color: Tokens.Color.muted)
                let attr = NSMutableAttributedString(string: t.value, attributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: 20 * scale, weight: .bold), .foregroundColor: Tokens.Color.text])
                if let u = t.unit, !u.isEmpty {
                    attr.append(NSAttributedString(string: " \(u)", attributes: [.font: UIFont.systemFont(ofSize: 15 * scale), .foregroundColor: Tokens.Color.muted]))
                }
                attr.draw(at: CGPoint(x: x + 12 * scale, y: top + 32 * scale))
            }
            return CGFloat(rows) * tileH + CGFloat(max(0, rows - 1)) * tileGap

        case .best(let label, let value, let badge, let detail):
            let h: CGFloat = 92 * scale
            drawCard(cg: cg, rect: CGRect(x: pad, y: y, width: innerW, height: h))
            drawText(label, at: CGPoint(x: pad + 16 * scale, y: y + 14 * scale), font: .systemFont(ofSize: 12 * scale, weight: .semibold), color: Tokens.Color.muted)
            let valText = badge != nil ? "\(value)  •  \(badge!)" : value
            drawText(valText, at: CGPoint(x: pad + 16 * scale, y: y + 34 * scale), font: .monospacedDigitSystemFont(ofSize: 20 * scale, weight: .bold), color: Tokens.Color.text)
            drawText(detail, at: CGPoint(x: pad + 16 * scale, y: y + 62 * scale), font: .systemFont(ofSize: 15 * scale), color: Tokens.Color.muted)
            return h

        case .stats(let stats):
            let h: CGFloat = 96 * scale
            drawCard(cg: cg, rect: CGRect(x: pad, y: y, width: innerW, height: h))
            let alone = stats.count == 1
            let colW = alone ? innerW - 32 * scale : (innerW - 44 * scale) / 2
            for (i, st) in stats.enumerated() {
                let x = alone ? width / 2 : pad + 16 * scale + CGFloat(i) * (colW + 12 * scale)
                let align: NSTextAlignment = alone ? .center : .left
                drawText(st.label, at: CGPoint(x: x, y: y + 16 * scale), font: .systemFont(ofSize: 12 * scale, weight: .semibold), color: st.color, align: align)
                drawText(st.value, at: CGPoint(x: x, y: y + 38 * scale), font: .monospacedDigitSystemFont(ofSize: 17 * scale, weight: .semibold), color: Tokens.Color.text, align: align)
                drawText(st.detail, at: CGPoint(x: x, y: y + 64 * scale), font: .systemFont(ofSize: 12 * scale, weight: .semibold), color: Tokens.Color.muted, align: align)
            }
            return h

        case .rows(let allRows):
            let room = max(0, maxBottom - y)
            guard !allRows.isEmpty, room > 0 else { return 0 }
            let defaultH: (ShareCardRow) -> CGFloat = { ($0.detail != nil ? 56 : 44) * scale }
            let totalDefault = allRows.reduce(CGFloat(0)) { $0 + defaultH($1) }
            // Every muscle fits in Square mode: rows shrink first, then lose their second line, before any row is dropped.
            let compact: Bool = totalDefault > room && allRows.count <= MuscleRanks.muscles.count && room >= CGFloat(allRows.count) * 20 * scale
            let compactH: CGFloat = compact ? floor(room / CGFloat(allRows.count)) : 0
            let oneLine: Bool = compact && compactH < 36 * scale
            let rowH: (ShareCardRow) -> CGFloat = { compact ? compactH : defaultH($0) }

            var kept: [ShareCardRow] = []
            var used: CGFloat = 0
            for r in allRows {
                let h = rowH(r)
                if used + h <= room + 1 { kept.append(r); used += h } else { break }
            }
            if kept.isEmpty { return 0 }
            drawCard(cg: cg, rect: CGRect(x: pad, y: y, width: innerW, height: used))
            var top = y
            for (i, r) in kept.enumerated() {
                let h = rowH(r)
                let detail = oneLine ? nil : r.detail
                if i > 0 {
                    Tokens.Color.line.setFill()
                    cg.fill(CGRect(x: pad, y: top, width: innerW, height: scale))
                }
                let tight = h < 48 * scale
                let titleSize: CGFloat = (tight ? 14 : 17) * scale
                let detailSize: CGFloat = (tight ? 10.5 : 12) * scale
                let valSize: CGFloat = (tight ? 13.5 : 15) * scale
                let valFont = UIFont.systemFont(ofSize: valSize, weight: .semibold)
                let valStr = r.from.map { "\($0.value) › \(r.value)" } ?? r.value
                let valW = (valStr as NSString).size(withAttributes: [.font: valFont]).width
                let maxLeftW = max(80 * scale, innerW - 32 * scale - valW - 12 * scale)

                let midY = top + (h - valFont.lineHeight) / 2
                drawText(valStr, at: CGPoint(x: pad + innerW - 16 * scale, y: midY), font: valFont, color: r.color, align: .right)
                let nameTop = detail != nil ? top + (tight ? 5 * scale : 10 * scale) : top + (h - UIFont.systemFont(ofSize: titleSize, weight: .semibold).lineHeight) / 2
                drawText(r.name, at: CGPoint(x: pad + 16 * scale, y: nameTop), font: .systemFont(ofSize: titleSize, weight: .semibold), color: Tokens.Color.text, maxWidth: maxLeftW)
                if let d = detail {
                    drawText(d, at: CGPoint(x: pad + 16 * scale, y: nameTop + (tight ? 17 * scale : 22 * scale)), font: .systemFont(ofSize: detailSize, weight: .semibold), color: Tokens.Color.muted, maxWidth: maxLeftW)
                }
                top += h
            }
            return used

        case .foot:
            return 0
        }
    }

    private static func drawCard(cg: CGContext, rect: CGRect) {
        let path = UIBezierPath(roundedRect: rect, cornerRadius: 12 * scale)
        cg.saveGState()
        path.addClip()
        let colors = [Tokens.Color.cardTop.cgColor, Tokens.Color.cardBot.cgColor] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors, locations: [0, 1]) {
            cg.drawLinearGradient(grad, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
        }
        cg.restoreGState()
    }

    private static func drawBar(cg: CGContext, rect: CGRect, value: Double, color: UIColor) {
        Tokens.Color.well.setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2).fill()
        if value > 0 {
            let w = max(rect.height, rect.width * CGFloat(min(1, value)))
            color.setFill()
            UIBezierPath(roundedRect: CGRect(x: rect.minX, y: rect.minY, width: w, height: rect.height), cornerRadius: rect.height / 2).fill()
        }
    }

    private static func drawText(_ text: String, at point: CGPoint, font: UIFont, color: UIColor, align: NSTextAlignment = .left, maxWidth: CGFloat? = nil) {
        var useFont = font
        let ns = text as NSString
        var size = ns.size(withAttributes: [.font: useFont])
        if let maxWidth, size.width > maxWidth, maxWidth > 0 {
            let ratio = max(0.65, maxWidth / size.width)
            useFont = font.withSize(font.pointSize * ratio)
            size = ns.size(withAttributes: [.font: useFont])
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: useFont, .foregroundColor: color]
        var x = point.x
        if align == .center { x -= size.width / 2 }
        else if align == .right { x -= size.width }
        if let maxWidth, size.width > maxWidth {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            style.alignment = align
            var clipAttrs = attrs
            clipAttrs[.paragraphStyle] = style
            ns.draw(in: CGRect(x: align == .left ? point.x : x, y: point.y, width: maxWidth, height: size.height), withAttributes: clipAttrs)
        } else {
            ns.draw(at: CGPoint(x: x, y: point.y), withAttributes: attrs)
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
    private let stamp: String
    private let buildSpec: (ShareShape) -> ShareCardSpec
    private let extraRow: UIView?
    private let extraSeg: UIView?
    private var previewSquareAspect: NSLayoutConstraint!
    private var previewStoryAspect: NSLayoutConstraint!
    private var shape: ShareShape = .story

    override var shareFileName: String {
        let suffix = isClearNoPhoto ? "\(shape.suffix)-clear" : shape.suffix
        return "track-card-\(suffix).png"
    }

    init(title: String, subtitle: String, stamp: String? = nil, extraRow: UIView? = nil, extraSeg: UIView? = nil, build: @escaping (ShareShape) -> ShareCardSpec) {
        self.stamp = stamp ?? Format.shortDayYear(nowMs())
        self.extraRow = extraRow
        self.extraSeg = extraSeg
        self.buildSpec = build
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
        let currentStamp = stamp
        let transparent = isTransparent
        let photo = transparent ? pickedPhoto : nil
        setSettingsRowsVisible([(photoRowWrap, transparent)], animated: true)
        previewImage.backgroundColor = (transparent && photo == nil) ? Self.checker() : Tokens.Color.bg
        let spec = buildSpec(currentShape)
        let token = beginRender()
        Self.renderOffMain(shape: currentShape, stamp: currentStamp, spec: spec, transparent: transparent, photo: photo) { [weak self] img in
            Task { @MainActor in
                self?.finishRender(img, token: token)
            }
        }
    }

    nonisolated private static func renderOffMain(shape: ShareShape, stamp: String, spec: ShareCardSpec, transparent: Bool, photo: UIImage?, completion: @escaping @Sendable (UIImage) -> Void) {
        Task.detached(priority: .userInitiated) {
            let img = ShareCardRenderer.render(shape: shape, stamp: stamp, spec: spec, transparent: transparent, photo: photo)
            completion(img)
        }
    }
}
