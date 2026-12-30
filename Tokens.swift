import UIKit

enum Tokens {
    enum Color {
        static let bg          = UIColor(hex: PaletteHex.bg)
        static let text        = UIColor(hex: PaletteHex.text)
        static let muted       = UIColor(hex: PaletteHex.muted)
        static let placeholder = UIColor(hex: PaletteHex.placeholder)
        static let faint       = UIColor(hex: PaletteHex.faint)
        static let green       = UIColor(hex: PaletteHex.green)
        static let greenPick   = UIColor(hex: PaletteHex.green, alpha: 38.0 / 255.0)
        static let onGreen     = UIColor(hex: PaletteHex.onGreen)
        static let gold        = UIColor(hex: PaletteHex.gold)
        static let goldWarm    = UIColor(hex: PaletteHex.goldWarm)
        static let goldBright  = UIColor(hex: PaletteHex.goldBright)
        static let goldWash    = UIColor(hex: PaletteHex.goldWarm, alpha: 36.0 / 255.0)
        static let red         = UIColor(hex: PaletteHex.red)
        static let well        = UIColor(hex: PaletteHex.well)
        static let handle      = UIColor(hex: PaletteHex.handle)
        static let previous    = UIColor(hex: PaletteHex.previous)
        static let line        = UIColor(white: 1, alpha: 31.0 / 255.0)
        static let wash        = UIColor(white: 1, alpha: 15.0 / 255.0)
        static let scrim       = UIColor(white: 0, alpha: 166.0 / 255.0)
        static let wellBorder  = UIColor(white: 1, alpha: 8.0 / 255.0)

        static let bodySkin    = UIColor(hex: PaletteHex.bodySkin)
        static let bodyPlain   = UIColor(hex: PaletteHex.bodyPlain)
        static let bodyMuscle  = UIColor(hex: PaletteHex.bodyMuscle)

        static let medalSlot       = UIColor(hex: PaletteHex.medalSlot)
        static let medalSlotRim    = UIColor(hex: PaletteHex.medalSlotRim)
        static let medalSlotNumber = UIColor(hex: PaletteHex.medalSlotNumber)
        static let medalShadow     = UIColor(white: 0, alpha: 0.4)

        struct Metal { let light, mid, dark, faceDark, faceLight, outline: UIColor }
        static func metal(_ difficulty: QuestDef.Difficulty) -> Metal {
            let hex: [UInt32]
            switch difficulty {
            case .easy: hex = PaletteHex.metalSilver
            case .medium: hex = PaletteHex.metalGreen
            case .hard: hex = PaletteHex.metalGold
            case .extreme: hex = PaletteHex.metalPurple
            }
            let c = hex.map { UIColor(hex: $0) }
            return Metal(light: c[0], mid: c[1], dark: c[2], faceDark: c[3], faceLight: c[4], outline: c[5])
        }

        static let rank: [UIColor] = [
            UIColor(hex: PaletteHex.muted),
            UIColor(hex: PaletteHex.rankNovice),
            UIColor(hex: PaletteHex.rankSolid),
            UIColor(hex: PaletteHex.rankStrong),
            UIColor(hex: PaletteHex.rankElite),
        ]
        /// Rank colours for the large body areas, a touch softer than the words.
        static let bodyRank = rank.map { $0.withAlphaComponent(0.92) }

        // Raised surface gradients (top -> bottom)
        static let cardTop      = UIColor(hex: PaletteHex.cardTop)
        static let cardBot      = UIColor(hex: PaletteHex.cardBot)
        static let sheetTop     = UIColor(hex: PaletteHex.sheetTop)
        static let sheetBot     = UIColor(hex: PaletteHex.sheetBot)
        static let navTop       = UIColor(hex: PaletteHex.navTop)
        static let navBot       = UIColor(hex: PaletteHex.navBot)
        static let floatTop     = UIColor(hex: PaletteHex.floatTop)
        static let floatBot     = UIColor(hex: PaletteHex.floatBot)
        static let controlTop   = UIColor(hex: PaletteHex.controlTop)
        static let controlBot   = UIColor(hex: PaletteHex.controlBot)
        static let greenTop     = UIColor(hex: PaletteHex.greenTop)
        static let greenBot     = UIColor(hex: PaletteHex.greenBot)
    }

    enum Space {
        static let s1: CGFloat = 4
        static let s2: CGFloat = 8
        static let s3: CGFloat = 12
        static let s4: CGFloat = 16
        static let s6: CGFloat = 24
        static let tight: CGFloat = 2
    }

    enum Size {
        static let control: CGFloat = 44
        static let primary: CGFloat = 48
        static let tile: CGFloat = 40
        static let cell: CGFloat = 48
        static let row: CGFloat = 56
        static let rowControl: CGFloat = 56
        static let nav: CGFloat = 64
        static let compact: CGFloat = 32
        static let bar: CGFloat = 8
        static let thinBar: CGFloat = 3.5
        static let chart: CGFloat = 96
        /// New user's sample bars as shares of `chart`; the last one is the bar their first workout fills.
        static let sampleBars: [CGFloat] = [0.23, 0.35, 0.44, 0.58, 0.71, 0.9]
        static let body: CGFloat = 280
        static let bodyHero: CGFloat = 228
        static let medal: CGFloat = 72
        static let medalSmall: CGFloat = 60
        static let medalHero: CGFloat = 120
        static let shareMin: CGFloat = 160
        static let navWidth: CGFloat = 360
        static let toastMax: CGFloat = 400
        static let handleWidth: CGFloat = 40
        static let handleHeight: CGFloat = 5
        static let handleTop: CGFloat = 10
        static let hairline: CGFloat = 1
        static let dot: CGFloat = 5
        static let activeDot: CGFloat = 7
        static let activeDotHiddenScale: CGFloat = 0.4
        static let symbolHiddenScale: CGFloat = 0.4
        static let levelBadge: CGFloat = 28
        static let pasteBox: CGFloat = 112
        static let copyResetDelay: TimeInterval = 2.0
        static let padPrimary: CGFloat = 20
        static let padSecondary: CGFloat = 18
        static let padField: CGFloat = 14
        static let padSearch: CGFloat = 42
        static let padToast: CGFloat = 20
        static let padToastEnd: CGFloat = 6
        static let padBadge: CGFloat = 3
        static let gapTab: CGFloat = 2
        static let gapDot: CGFloat = 3
        static let finishedAlpha: CGFloat = 0.6
        static let pressScale: CGFloat = 0.97
        static let backDepth: CGFloat = 0.3
        static let backShade: CGFloat = 0.4
        static let border: CGFloat = 2
        static let topShade: CGFloat = 3
        static let chartLine: CGFloat = 3
        static let dockBottom: CGFloat = 20
        static let navBottom: CGFloat = 18
        static let navFadeTail: CGFloat = 20
        static let scrollTail: CGFloat = 24
        static let sharePreviewMax: CGFloat = 380
        static let sharePreviewShare: CGFloat = 0.44
        static let checker: CGFloat = 8
        static let switchWidth: CGFloat = 52
        static let switchKnob: CGFloat = 28
        static let colSet: CGFloat = 24
        static let colLast: CGFloat = 48
        static let colDone: CGFloat = 44
        static let stepValue: CGFloat = 28
        static let chartBar: CGFloat = 10
        static let sharePreview: CGFloat = 360
        static let liftScale: CGFloat = 1.02
        static let exitScale: CGFloat = 0.94
        /// Starting sizes before the first layout pass replaces them.
        static let canvasSeed: CGFloat = 400
        static let cardSeed = CGSize(width: 361, height: 68)
    }

    /// Lifted (dragged) cards and the pushed screen's left edge.
    enum Shadow {
        static let liftOpacity: Float = 0.45
        static let liftRadius: CGFloat = 16
        static let liftOffset = CGSize(width: 0, height: 8)
        static let liftZ: CGFloat = 10
        /// Page colour round a floating bar, so what is behind it fades out.
        static let barRadius: CGFloat = 8
        static let barSpread: CGFloat = 6
        static let edgeOpacity: Float = 0.4
        static let edgeRadius: CGFloat = 24
        static let edgeOffset = CGSize(width: -8, height: 0)
    }

    /// How far a toast travels past its own height when it enters or leaves.
    enum ToastTravel {
        static let enterBelow: CGFloat = 80
        static let enterAbove: CGFloat = 60
        static let swapAbove: CGFloat = 50
        static let swapBelow: CGFloat = 60
        static let leaveBelow: CGFloat = 60
        static let leaveAbove: CGFloat = 40
    }

    /// Finger thresholds for swipe-to-arm, swipe-back, sheet and toast drag-to-dismiss.
    enum Drag {
        static let armDistance: CGFloat = 24
        static let armSettle: CGFloat = 12
        static let armVelocity: CGFloat = 250
        static let backFraction: CGFloat = 1.0 / 3.0
        static let backVelocity: CGFloat = 500
        // Parts of the way from the workout page (0) to Home's card (1)
        static let pageLeaves: ClosedRange<CGFloat> = 0.3...0.68
        static let cardComes: ClosedRange<CGFloat> = 0.62...1
        static let homeComes: ClosedRange<CGFloat> = 0.6...1
        static let partsMove: ClosedRange<CGFloat> = 0.3...1 // the name and the green button, from page to card
        static let finishLeaves: ClosedRange<CGFloat> = 0.4...0.65
        static let continueComes: ClosedRange<CGFloat> = 0.5...0.75
        static let dismissFraction: CGFloat = 0.4
        static let dismissVelocity: CGFloat = 1200
        static let dismissMinSpeed: CGFloat = 700
        static let dismissMinDuration: TimeInterval = 0.14
        static let offscreen: CGFloat = 60
        static let edgeScrollStart: CGFloat = 0.5
        static let edgeScrollRate: CGFloat = 0.25
    }

    enum Radius {
        static let small: CGFloat = 4
        static let inner: CGFloat = 12
        static let card: CGFloat = 12
        static let sheet: CGFloat = 28
    }

    enum RingSpec {
        static let levelSize: CGFloat = 96
        static let levelStroke: CGFloat = 8
        static let weekSize: CGFloat = 88
        static let weekStroke: CGFloat = 8
        static let restSize: CGFloat = 36
        static let restStroke: CGFloat = 4
        static let cardStroke: CGFloat = 3
    }

    enum IconSize {
        static let micro: CGFloat = 11
        static let chevron: CGFloat = 12
        static let close: CGFloat = 13
        static let compact: CGFloat = 14
        static let badge: CGFloat = 15
        static let small: CGFloat = 16
        static let medium: CGFloat = 18
        static let regular: CGFloat = 20
        static let logo: CGFloat = 22
        static let mark: CGFloat = 28
        static let tab: CGFloat = 22
    }

    enum LaunchIntro {
        static let markSize: CGFloat = 68
        static let beatDuration: TimeInterval = 0.48
        static let zoomDuration: TimeInterval = 0.34
        static let pauseDuration: TimeInterval = 0.02
        static let beatScales: [CGFloat] = [0.76, 1.12, 0.97, 1.08, 1.0]
        static let beatKeyTimes: [NSNumber] = [0, 0.30, 0.52, 0.74, 1.0]
        static let perspective: CGFloat = -1.0 / 700.0
        static let zoomScale: CGFloat = 1.65
        static let tiltRadians: CGFloat = -14 * .pi / 180
    }

    enum Font {
        private static func scaled(_ font: UIFont, style: UIFont.TextStyle, max: CGFloat) -> UIFont {
            UIFontMetrics(forTextStyle: style).scaledFont(for: font, maximumPointSize: max)
        }

        static let t12Regular = scaled(.systemFont(ofSize: 12, weight: .regular), style: .caption1, max: 16)
        static let t12        = scaled(.systemFont(ofSize: 12, weight: .semibold), style: .caption1, max: 16)
        static let t12Bold    = scaled(.systemFont(ofSize: 12, weight: .bold), style: .caption1, max: 16)
        static let t14        = scaled(.systemFont(ofSize: 15, weight: .regular), style: .subheadline, max: 20)
        static let t14Strong  = scaled(.systemFont(ofSize: 15, weight: .semibold), style: .subheadline, max: 20)
        static let t14Bold    = scaled(.systemFont(ofSize: 15, weight: .bold), style: .subheadline, max: 20)
        static let t16        = scaled(.systemFont(ofSize: 17, weight: .semibold), style: .body, max: 22)
        static let t16Bold    = scaled(.systemFont(ofSize: 17, weight: .bold), style: .body, max: 22)
        static let t20        = scaled(.systemFont(ofSize: 20, weight: .bold), style: .title3, max: 26)
        static let t28        = scaled(.monospacedDigitSystemFont(ofSize: 28, weight: .bold), style: .title1, max: 36)
        static let t32        = scaled(.systemFont(ofSize: 32, weight: .bold), style: .largeTitle, max: 40)
        static let t36        = scaled(.systemFont(ofSize: 36, weight: .heavy), style: .largeTitle, max: 44)

        static let t12Num     = scaled(.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), style: .caption1, max: 16)
        static let t14Num     = scaled(.monospacedDigitSystemFont(ofSize: 15, weight: .regular), style: .subheadline, max: 20)
        static let t14NumStr  = scaled(.monospacedDigitSystemFont(ofSize: 15, weight: .semibold), style: .subheadline, max: 20)
        static let t16Num     = scaled(.monospacedDigitSystemFont(ofSize: 17, weight: .semibold), style: .body, max: 22)
        static let t20Num     = scaled(.monospacedDigitSystemFont(ofSize: 20, weight: .bold), style: .title3, max: 26)
    }

    static var rowArrow: UIImage? { symbol("chevron.right", size: IconSize.small) }

    static func symbol(_ name: String, size: CGFloat = IconSize.regular, weight: UIImage.SymbolWeight = .medium) -> UIImage? {
        let cfg = UIImage.SymbolConfiguration(pointSize: size, weight: weight)
        return UIImage(systemName: name, withConfiguration: cfg)
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255
        let g = CGFloat((hex >> 8) & 0xFF) / 255
        let b = CGFloat(hex & 0xFF) / 255
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }
}

/// The Track hex dumbbell mark rotated -45 degrees, drawn crisply via CAShapeLayer.
final class TrackMarkView: UIView {
    private let shapeLayer = CAShapeLayer()
    var tint: UIColor = Tokens.Color.text {
        didSet { shapeLayer.fillColor = tint.cgColor }
    }

    init(size: CGFloat = Tokens.IconSize.logo, color: UIColor = Tokens.Color.text) {
        self.tint = color
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        isUserInteractionEnabled = false
        layer.addSublayer(shapeLayer)
        shapeLayer.fillColor = color.cgColor
        shapeLayer.fillRule = .evenOdd
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        shapeLayer.frame = bounds
        shapeLayer.path = Self.markPath(side: min(bounds.width, bounds.height)).cgPath
    }

    /// The mark's outline in a `side`-point square at the origin; share pictures draw it with the even-odd rule.
    nonisolated static func markPath(side: CGFloat) -> UIBezierPath {
        let s = side / 24.0
        let path = UIBezierPath()

        func hexPlate(x0: CGFloat) {
            path.move(to: CGPoint(x: x0, y: 8.2))
            path.addLine(to: CGPoint(x: x0 + 2.4, y: 5.8))
            path.addLine(to: CGPoint(x: x0 + 4.6, y: 5.8))
            path.addLine(to: CGPoint(x: x0 + 7.0, y: 8.2))
            path.addLine(to: CGPoint(x: x0 + 7.0, y: 15.8))
            path.addLine(to: CGPoint(x: x0 + 4.6, y: 18.2))
            path.addLine(to: CGPoint(x: x0 + 2.4, y: 18.2))
            path.addLine(to: CGPoint(x: x0, y: 15.8))
            path.close()
        }
        hexPlate(x0: 0.8)
        hexPlate(x0: 16.2)
        path.append(UIBezierPath(rect: CGRect(x: 4.65, y: 7.4, width: 0.9, height: 9.2)))
        path.append(UIBezierPath(rect: CGRect(x: 18.45, y: 7.4, width: 0.9, height: 9.2)))
        path.append(UIBezierPath(rect: CGRect(x: 8.2, y: 10.3, width: 7.6, height: 3.4)))
        path.append(UIBezierPath(rect: CGRect(x: 10.35, y: 10.9, width: 1.0, height: 2.2)))
        path.append(UIBezierPath(rect: CGRect(x: 12.65, y: 10.9, width: 1.0, height: 2.2)))
        path.append(UIBezierPath(roundedRect: CGRect(x: 7.2, y: 9.4, width: 1.4, height: 5.2), cornerRadius: 0.5))
        path.append(UIBezierPath(roundedRect: CGRect(x: 15.4, y: 9.4, width: 1.4, height: 5.2), cornerRadius: 0.5))

        var t = CGAffineTransform.identity
        t = t.scaledBy(x: s, y: s)
        t = t.translatedBy(x: 12, y: 12)
        t = t.rotated(by: -.pi / 4)
        t = t.translatedBy(x: -12, y: -12)
        path.apply(t)
        return path
    }
}
