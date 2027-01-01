import UIKit

enum SurfaceKind {
    case card, sheet, nav, float, control, green

    var colors: [CGColor] {
        switch self {
        case .card:    return [Tokens.Color.cardTop.cgColor, Tokens.Color.cardBot.cgColor]
        case .sheet:   return [Tokens.Color.sheetTop.cgColor, Tokens.Color.sheetBot.cgColor]
        case .nav:     return [Tokens.Color.navTop.cgColor, Tokens.Color.navBot.cgColor]
        case .float:   return [Tokens.Color.floatTop.cgColor, Tokens.Color.floatBot.cgColor]
        case .control: return [Tokens.Color.controlTop.cgColor, Tokens.Color.controlBot.cgColor]
        case .green:   return [Tokens.Color.greenTop.cgColor, Tokens.Color.greenBot.cgColor]
        }
    }
}

/// Opaque raised surface backed directly by CAGradientLayer (zero extra sublayers, no shadows, no Liquid Glass).
class GradientSurfaceView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    var gradientLayer: CAGradientLayer { layer as! CAGradientLayer }

    var surfaceKind: SurfaceKind {
        didSet { gradientLayer.colors = surfaceKind.colors }
    }
    var isCircular: Bool = false {
        didSet { setNeedsLayout() }
    }

    init(kind: SurfaceKind, radius: CGFloat = Tokens.Radius.card, circular: Bool = false) {
        self.surfaceKind = kind
        self.isCircular = circular
        super.init(frame: .zero)
        isOpaque = false
        gradientLayer.colors = kind.colors
        gradientLayer.startPoint = CGPoint(x: 0.5, y: 0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 1)
        layer.cornerRadius = radius
        layer.cornerCurve = circular ? .circular : .continuous
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if isCircular {
            layer.cornerRadius = bounds.height / 2
            layer.cornerCurve = .circular
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit == nil || hit is UIControl || hit is UITextInput ? hit : smallControl(near: point) ?? hit
    }
}

extension UIView {
    /// A control drawn smaller than 44 points still takes taps up to 44 round its middle. Only for a tap beside it:
    /// one inside its box that didn't reach it is covered by something.
    func smallControl(near point: CGPoint) -> UIView? {
        for view in subviews.reversed() where !view.isHidden && view.alpha > 0.01 && view.isUserInteractionEnabled {
            let spot = view.convert(point, from: self)
            let box = view.bounds
            if let control = view as? UIControl, control.isEnabled, !(control is UITextField), !box.contains(spot),
               box.insetBy(dx: min(0, (box.width - Tokens.Size.control) / 2), dy: min(0, (box.height - Tokens.Size.control) / 2)).contains(spot) {
                return control
            }
            // What is clipped away can't be tapped; a well only clips its own drawing.
            if !view.clipsToBounds || view is SunkWellView || box.contains(spot), let found = view.smallControl(near: spot) { return found }
        }
        return nil
    }
}

/// Sunk well container with inner top shadow look and 1px hairline border.
class SunkWellView: UIView {
    private let topShade = CAGradientLayer()
    private let isCircular: Bool
    var isInvalid = false {
        didSet {
            layer.borderWidth = isInvalid ? Tokens.Size.border : Tokens.Size.hairline
            layer.borderColor = (isInvalid ? Tokens.Color.red : Tokens.Color.wellBorder).cgColor
        }
    }

    init(radius: CGFloat = Tokens.Radius.inner, circular: Bool = false) {
        self.isCircular = circular
        super.init(frame: .zero)
        backgroundColor = Tokens.Color.well
        layer.cornerRadius = radius
        layer.cornerCurve = circular ? .circular : .continuous
        layer.borderWidth = Tokens.Size.hairline
        layer.borderColor = Tokens.Color.wellBorder.cgColor
        clipsToBounds = true

        topShade.colors = [Tokens.Color.scrim.cgColor, UIColor.clear.cgColor]
        topShade.startPoint = CGPoint(x: 0.5, y: 0)
        topShade.endPoint = CGPoint(x: 0.5, y: 1)
        layer.addSublayer(topShade)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if isCircular {
            layer.cornerRadius = bounds.height / 2
        }
        topShade.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Tokens.Size.topShade)
    }
}

extension UIControl {
    /// Traits set by hand don't follow `isEnabled`, so VoiceOver would offer a greyed-out button as usable.
    func sayWhetherEnabled() {
        if isEnabled { accessibilityTraits.remove(.notEnabled) } else { accessibilityTraits.insert(.notEnabled) }
    }
}

/// Full-width or compact pill button with raised gradient and 0.97 press dip.
final class PillButton: UIControl {
    enum Style { case primary, secondary, discard, primaryCompact }

    let bgView: GradientSurfaceView
    let stack = UIStackView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private var style: Style
    var currentStyle: Style { style }

    func setStyle(_ next: Style) {
        guard style != next else { return }
        style = next
        applyStyle()
    }

    var title: String? {
        didSet {
            titleLabel.text = title
            accessibilityLabel = title
        }
    }

    var icon: UIImage? {
        didSet {
            iconView.image = icon
            iconView.isHidden = icon == nil
        }
    }

    override var isEnabled: Bool {
        didSet { applyStyle(); sayWhetherEnabled() }
    }

    override var isHighlighted: Bool {
        didSet {
            guard isEnabled else { return }
            showPress(isHighlighted)
        }
    }

    /// `slim` keeps a wide secondary at control height; `compact` fits elevated pills neatly inside a settings row.
    init(style: Style, title: String, icon: UIImage? = nil, wide: Bool = false, slim: Bool = false, compact: Bool = false) {
        self.style = style
        self.title = title
        let surfaceKind: SurfaceKind = (style == .primary || style == .primaryCompact) ? .green : .control
        self.bgView = GradientSurfaceView(kind: surfaceKind, circular: true)
        if compact && style == .secondary {
            self.bgView.layer.borderWidth = Tokens.Size.hairline
            self.bgView.layer.borderColor = Tokens.Color.line.cgColor
        }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = title
        bgView.isUserInteractionEnabled = false
        bgView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bgView)

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = compact ? Tokens.Space.s1 + 2 : Tokens.Space.s2
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        iconView.contentMode = .scaleAspectFit
        iconView.isHidden = icon == nil
        iconView.image = icon
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(iconView)

        titleLabel.text = title
        titleLabel.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(titleLabel)

        let isPrimaryHeight = (style == .primary || style == .discard || (style == .secondary && wide && !slim))
        let h: CGFloat = compact ? Tokens.Size.compact + 2 * Tokens.Space.s1 : (isPrimaryHeight ? Tokens.Size.primary : Tokens.Size.control)
        let pad: CGFloat = compact ? Tokens.Space.s3 : ((style == .primary || style == .primaryCompact || style == .discard) ? Tokens.Size.padPrimary : Tokens.Size.padSecondary)
        let isCompact = (compact || style == .primaryCompact || (style == .secondary && !wide))
        if isCompact {
            setContentHuggingPriority(.required, for: .horizontal)
            setContentCompressionResistancePriority(.required, for: .horizontal)
            stack.setContentHuggingPriority(.required, for: .horizontal)
            stack.setContentCompressionResistancePriority(.required, for: .horizontal)
            titleLabel.setContentHuggingPriority(.required, for: .horizontal)
            titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        }

        var constraints: [NSLayoutConstraint] = [
            heightAnchor.constraint(equalToConstant: h),
            bgView.topAnchor.constraint(equalTo: topAnchor),
            bgView.bottomAnchor.constraint(equalTo: bottomAnchor),
            bgView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bgView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ]
        if isCompact {
            // Exact hug around label + horizontal padding (matches CSS width: auto; padding: 0 var(--pad-*))
            constraints.append(stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad))
            constraints.append(stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad))
        } else {
            constraints.append(stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: pad))
            constraints.append(stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -pad))
        }
        NSLayoutConstraint.activate(constraints)
        applyStyle()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func applyStyle() {
        switch style {
        case .primary, .primaryCompact:
            bgView.surfaceKind = isEnabled ? .green : .control
            let fg = isEnabled ? Tokens.Color.onGreen : Tokens.Color.muted
            titleLabel.font = Tokens.Font.t16Bold
            titleLabel.textColor = fg
            iconView.tintColor = fg
            alpha = 1
        case .secondary:
            bgView.surfaceKind = .control
            let fg = isEnabled ? Tokens.Color.text : Tokens.Color.muted
            titleLabel.font = Tokens.Font.t16
            titleLabel.textColor = fg
            iconView.tintColor = fg
            alpha = 1
        case .discard:
            bgView.surfaceKind = .control
            let fg = isEnabled ? Tokens.Color.red : Tokens.Color.muted
            titleLabel.font = Tokens.Font.t16Bold
            titleLabel.textColor = fg
            iconView.tintColor = fg
            alpha = 1
        }
    }
}

/// 44x44 circular icon or short-label control button.
final class ControlButton: UIControl {
    let bgView: GradientSurfaceView
    private var iconView = UIImageView()
    /// The symbol before this one; it stays unseen under the new one and takes the next.
    private var lastIcon: UIImageView?
    private var symbolMoves: [UIViewPropertyAnimator] = []
    private let textLabel = UILabel()
    private let isFlat: Bool

    var iconColor: UIColor {
        didSet { updateColors() }
    }

    var surfaceKind: SurfaceKind {
        didSet { bgView.surfaceKind = surfaceKind }
    }

    /// Fades from the colours on screen, so a fast second tap turns back without a jump.
    func changeSurface(to kind: SurfaceKind) {
        let layer = bgView.gradientLayer
        let shown = layer.presentation()?.colors ?? layer.colors
        surfaceKind = kind
        Motion.tween(layer, "colors", from: shown)
    }

    override var isEnabled: Bool {
        didSet { updateColors(); sayWhetherEnabled() }
    }

    override var isHighlighted: Bool {
        didSet {
            guard isEnabled else { return }
            showPress(isHighlighted)
        }
    }

    init(icon: UIImage? = nil, label: String? = nil, flat: Bool = false, surface: SurfaceKind = .control, color: UIColor? = nil, roundedSquare: Bool = false, size: CGFloat = Tokens.Size.control) {
        self.isFlat = flat
        self.surfaceKind = surface
        self.iconColor = color ?? (flat ? Tokens.Color.muted : Tokens.Color.text)
        self.bgView = GradientSurfaceView(kind: surface, radius: roundedSquare ? Tokens.Radius.inner : 0, circular: !roundedSquare)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = label
        bgView.isHidden = flat
        bgView.isUserInteractionEnabled = false
        bgView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bgView)

        iconView.image = icon
        iconView.isHidden = icon == nil
        place(iconView)

        textLabel.text = label
        textLabel.font = Tokens.Font.t14Strong
        textLabel.textAlignment = .center
        textLabel.isUserInteractionEnabled = false
        textLabel.translatesAutoresizingMaskIntoConstraints = false
        textLabel.isHidden = label == nil
        addSubview(textLabel)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            bgView.topAnchor.constraint(equalTo: topAnchor),
            bgView.bottomAnchor.constraint(equalTo: bottomAnchor),
            bgView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bgView.trailingAnchor.constraint(equalTo: trailingAnchor),
            textLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            textLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func place(_ icon: UIImageView) {
        icon.contentMode = .center
        icon.isUserInteractionEnabled = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    /// The old symbol shrinks away while the new one grows in its place.
    func changeSymbol(to image: UIImage) {
        symbolMoves.filter(\.isRunning).forEach { $0.stopAnimation(true) } // a fast second tap goes on from what is on screen
        let small = CGAffineTransform(scaleX: Tokens.Size.symbolHiddenScale, y: Tokens.Size.symbolHiddenScale)
        let old = iconView
        let new = lastIcon ?? UIImageView()
        if lastIcon == nil {
            place(new)
            new.transform = small
            new.alpha = 0
        }
        new.image = image
        iconView = new
        lastIcon = old
        updateColors()
        layoutIfNeeded()
        symbolMoves = [
            Motion.animate(Motion.standard) { new.transform = .identity; old.transform = small },
            Motion.fade(Motion.standard) { new.alpha = 1; old.alpha = 0 },
        ]
    }

    private func updateColors() {
        let fg: UIColor
        if isEnabled {
            fg = iconColor
        } else {
            fg = isFlat ? Tokens.Color.faint : Tokens.Color.muted
        }
        iconView.tintColor = fg
        textLabel.textColor = fg
    }
}

/// 32pt circular X close button inside a 44pt tap target (matches .control.close).
final class CloseButton: UIControl {
    private let circle = GradientSurfaceView(kind: .control, circular: true)
    private let xView: UIImageView

    override var isHighlighted: Bool {
        didSet { showPress(isHighlighted) }
    }

    init(accessibilityLabel: String = "Close", icon: String = "xmark") {
        xView = UIImageView(image: Tokens.symbol(icon, size: Tokens.IconSize.close, weight: .bold))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        self.accessibilityLabel = accessibilityLabel
        circle.isUserInteractionEnabled = false
        circle.translatesAutoresizingMaskIntoConstraints = false
        addSubview(circle)
        xView.tintColor = Tokens.Color.muted
        xView.isUserInteractionEnabled = false
        xView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(xView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Tokens.Size.control),
            heightAnchor.constraint(equalToConstant: Tokens.Size.control),
            circle.widthAnchor.constraint(equalToConstant: Tokens.Size.compact),
            circle.heightAnchor.constraint(equalToConstant: Tokens.Size.compact),
            circle.centerXAnchor.constraint(equalTo: centerXAnchor),
            circle.centerYAnchor.constraint(equalTo: centerYAnchor),
            xView.centerXAnchor.constraint(equalTo: centerXAnchor),
            xView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

final class BadgeLabel: UIView {
    private let label = UILabel()

    init(text: String, plain: Bool = false) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        layer.cornerCurve = .circular

        label.font = Tokens.Font.t12Bold
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(label)
        setText(text, plain: plain)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: Tokens.Size.padBadge),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Tokens.Size.padBadge),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.Space.s2),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Tokens.Space.s2),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    func setText(_ text: String, plain: Bool = false) {
        label.text = text
        backgroundColor = plain ? Tokens.Color.wash : Tokens.Color.goldWash
        label.textColor = plain ? Tokens.Color.muted : Tokens.Color.gold
        layer.borderWidth = plain ? 0 : Tokens.Size.hairline
        layer.borderColor = plain ? nil : Tokens.Color.gold.withAlphaComponent(0.22).cgColor
    }

    /// Bare metallic gold trophy icon for "New best" (no pill or background).
    static func makeTrophyIcon(size: CGFloat = 16) -> UIImageView {
        let iv = UIImageView(image: Tokens.symbol("trophy.fill", size: size, weight: .semibold))
        iv.tintColor = Tokens.Color.gold
        iv.contentMode = .scaleAspectFit
        iv.isAccessibilityElement = true
        iv.accessibilityLabel = "New best"
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.setContentHuggingPriority(.required, for: .horizontal)
        iv.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            iv.widthAnchor.constraint(equalToConstant: size),
            iv.heightAnchor.constraint(equalToConstant: size),
        ])
        return iv
    }

    /// Circular green Level up badge with dark UP arrow, designed to dock at the bottom-right of the level ring.
    static func makeLevelUpBadge(size: CGFloat = Tokens.Size.levelBadge) -> UIView {
        let badge = UIView()
        badge.backgroundColor = Tokens.Color.green
        badge.layer.cornerRadius = size / 2
        badge.layer.borderWidth = Tokens.Size.border
        badge.layer.borderColor = Tokens.Color.cardBot.cgColor
        badge.clipsToBounds = true
        badge.isAccessibilityElement = true
        badge.accessibilityLabel = "Level up"
        badge.translatesAutoresizingMaskIntoConstraints = false

        let arrow = UIImageView(image: Tokens.symbol("arrow.up", size: round(size * 0.52), weight: .bold))
        arrow.tintColor = Tokens.Color.onGreen
        arrow.contentMode = .scaleAspectFit
        arrow.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(arrow)

        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: size),
            badge.heightAnchor.constraint(equalToConstant: size),
            arrow.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            arrow.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
        ])
        return badge
    }
}

final class HairlineView: UIView {
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = Tokens.Color.line
        heightAnchor.constraint(equalToConstant: Tokens.Size.hairline).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Sunk-track toggle switch matching `.switch` (52x32 track, 28pt circular white knob).
final class TrackSwitch: UIControl {
    private let track = SunkWellView(radius: Tokens.Size.compact / 2, circular: true)
    private let knob = UIView()
    private var knobLeading: NSLayoutConstraint!

    private var _isOn: Bool = false
    var isOn: Bool {
        get { _isOn }
        set { setOn(newValue, animated: false) }
    }

    init(isOn: Bool = false) {
        self._isOn = isOn
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityValue = isOn ? "On" : "Off"

        track.isUserInteractionEnabled = false
        track.translatesAutoresizingMaskIntoConstraints = false
        addSubview(track)

        knob.backgroundColor = Tokens.Color.text
        knob.layer.cornerRadius = Tokens.Size.switchKnob / 2
        knob.layer.cornerCurve = .circular
        knob.isUserInteractionEnabled = false
        knob.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(knob)

        knobLeading = knob.leadingAnchor.constraint(equalTo: track.leadingAnchor, constant: isOn ? Tokens.Size.switchWidth - Tokens.Size.switchKnob - Tokens.Space.tight : Tokens.Space.tight)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Tokens.Size.switchWidth),
            heightAnchor.constraint(equalToConstant: Tokens.Size.control),
            track.widthAnchor.constraint(equalToConstant: Tokens.Size.switchWidth),
            track.heightAnchor.constraint(equalToConstant: Tokens.Size.compact),
            track.centerXAnchor.constraint(equalTo: centerXAnchor),
            track.centerYAnchor.constraint(equalTo: centerYAnchor),
            knob.widthAnchor.constraint(equalToConstant: Tokens.Size.switchKnob),
            knob.heightAnchor.constraint(equalToConstant: Tokens.Size.switchKnob),
            knob.centerYAnchor.constraint(equalTo: track.centerYAnchor),
            knobLeading,
        ])
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        updateState(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped() {
        setOn(!_isOn, animated: true)
        Haptics.tap()
        sendActions(for: .valueChanged)
    }

    func setOn(_ on: Bool, animated: Bool) {
        _isOn = on
        accessibilityValue = on ? "On" : "Off"
        updateState(animated: animated)
    }

    private func updateState(animated: Bool) {
        knobLeading.constant = isOn ? Tokens.Size.switchWidth - Tokens.Size.switchKnob - Tokens.Space.tight : Tokens.Space.tight
        let apply = {
            self.track.backgroundColor = self.isOn ? Tokens.Color.green : Tokens.Color.well
            self.track.layer.sublayers?.first?.isHidden = self.isOn
            self.track.layoutIfNeeded()
        }
        if animated {
            Motion.animate(Motion.standard, animations: apply)
        } else {
            apply()
        }
    }
}

/// Sunk input field with focus green ring, invalid red ring + shake, and replace-on-first-keystroke for numeric fields (no highlight).
final class SunkField: UITextField, UITextFieldDelegate {
    static weak var activeField: SunkField?
    var horizontalPadding: CGFloat = Tokens.Size.padField
    var isInvalid: Bool = false {
        didSet { updateBorder() }
    }
    /// Optional action for the floating "Next" button in WorkoutViewController.
    var onNextField: (() -> Void)?
    private let topShade = CAGradientLayer()
    private let replaceOnFirstType: Bool
    private var armedReplace = false

    init(placeholder: String = "", keyboard: UIKeyboardType = .default, centered: Bool = false) {
        self.replaceOnFirstType = (keyboard == .numberPad || keyboard == .decimalPad)
        super.init(frame: .zero)
        delegate = self
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = Tokens.Color.well
        textColor = Tokens.Color.text
        tintColor = Tokens.Color.green
        font = centered ? Tokens.Font.t16Num : Tokens.Font.t16
        textAlignment = centered ? .center : .natural
        keyboardType = keyboard
        keyboardAppearance = .dark
        autocorrectionType = .no
        spellCheckingType = .no
        layer.cornerRadius = Tokens.Radius.inner
        layer.cornerCurve = .continuous
        clipsToBounds = true
        horizontalPadding = centered ? 0 : Tokens.Size.padField

        setPlaceholder(placeholder)

        topShade.colors = [Tokens.Color.scrim.cgColor, UIColor.clear.cgColor]
        topShade.startPoint = CGPoint(x: 0.5, y: 0)
        topShade.endPoint = CGPoint(x: 0.5, y: 1)
        layer.addSublayer(topShade)

        heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
        addTarget(self, action: #selector(onBegin), for: .editingDidBegin)
        addTarget(self, action: #selector(onEnd), for: .editingDidEnd)
        addTarget(self, action: #selector(onChanged), for: .editingChanged)
        updateBorder()
    }

    required init?(coder: NSCoder) { fatalError() }

    func setPlaceholder(_ text: String) {
        attributedPlaceholder = NSAttributedString(
            string: text,
            attributes: [.foregroundColor: Tokens.Color.placeholder]
        )
    }

    /// Red at once; the shake waits until `opening` ends, or it plays on a box still fading in.
    func cueInvalid(after opening: UIViewPropertyAnimator? = nil) {
        isInvalid = true
        guard let opening else { Motion.shake(self); return }
        opening.addCompletion { [weak self] _ in
            if let self, self.isInvalid { Motion.shake(self) }
        }
    }

    @objc private func onBegin() {
        Self.activeField = self
        armedReplace = replaceOnFirstType && !(text ?? "").isEmpty
        updateBorder()
        NotificationCenter.default.post(name: .trackTypingChanged, object: self, userInfo: ["typing": true])
    }

    @objc private func onEnd() {
        if Self.activeField === self { Self.activeField = nil }
        armedReplace = false
        updateBorder()
        NotificationCenter.default.post(name: .trackTypingChanged, object: self, userInfo: ["typing": false])
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        guard armedReplace else { return true }
        armedReplace = false
        if !string.isEmpty {
            text = string
            sendActions(for: .editingChanged)
            return false
        }
        return true
    }

    @objc private func onChanged() {
        if isInvalid { isInvalid = false }
    }

    private func updateBorder() {
        if isInvalid {
            layer.borderWidth = Tokens.Size.border
            layer.borderColor = Tokens.Color.red.cgColor
        } else if isFirstResponder {
            layer.borderWidth = Tokens.Size.border
            layer.borderColor = Tokens.Color.green.cgColor
        } else {
            layer.borderWidth = Tokens.Size.hairline
            layer.borderColor = Tokens.Color.wellBorder.cgColor
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        topShade.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Tokens.Size.topShade)
    }

    override func textRect(forBounds bounds: CGRect) -> CGRect {
        let rightPad = rightView != nil ? Tokens.Size.control : horizontalPadding
        return bounds.inset(by: UIEdgeInsets(top: 0, left: horizontalPadding, bottom: 0, right: rightPad))
    }

    override func editingRect(forBounds bounds: CGRect) -> CGRect {
        textRect(forBounds: bounds)
    }

    override func rightViewRect(forBounds bounds: CGRect) -> CGRect {
        let side = min(Tokens.Size.control, bounds.height)
        return CGRect(x: bounds.width - side, y: (bounds.height - side) / 2, width: side, height: side)
    }
}

extension Notification.Name {
    static let trackTypingChanged = Notification.Name("track.neon.typingChanged")
    /// The app is being left: save what is half typed, the box stays open.
    static let trackKeepTyping = Notification.Name("track.neon.keepTyping")
}
