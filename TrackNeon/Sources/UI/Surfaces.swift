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
}

/// Sunk well container with inner top shadow look and 1px hairline border.
class SunkWellView: UIView {
    private let topShade = CAGradientLayer()

    init(radius: CGFloat = Tokens.Radius.inner, circular: Bool = false) {
        super.init(frame: .zero)
        backgroundColor = Tokens.Color.well
        layer.cornerRadius = radius
        layer.cornerCurve = circular ? .circular : .continuous
        layer.borderWidth = 1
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
        topShade.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 3)
    }
}

/// Full-width or compact pill button with raised gradient and 0.97 press dip.
final class PillButton: UIControl {
    enum Style { case primary, secondary, discard, primaryCompact }

    private let bgView: GradientSurfaceView
    private let stack = UIStackView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private var style: Style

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
        didSet { applyStyle() }
    }

    override var isHighlighted: Bool {
        didSet {
            guard isEnabled else { return }
            let s: CGFloat = isHighlighted ? Tokens.Size.pressScale : 1
            Motion.animate(Motion.fast) {
                self.transform = CGAffineTransform(scaleX: s, y: s)
            }
        }
    }

    init(style: Style, title: String, icon: UIImage? = nil, wide: Bool = false) {
        self.style = style
        self.bgView = GradientSurfaceView(kind: style == .primary || style == .primaryCompact ? .green : .control, circular: true)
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
        stack.spacing = Tokens.Space.s2
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        iconView.contentMode = .scaleAspectFit
        iconView.isHidden = icon == nil
        iconView.image = icon
        stack.addArrangedSubview(iconView)

        titleLabel.text = title
        titleLabel.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(titleLabel)

        let isPrimaryHeight = (style == .primary || style == .discard || (style == .secondary && wide))
        let h: CGFloat = isPrimaryHeight ? Tokens.Size.primary : Tokens.Size.control
        let pad: CGFloat = (style == .primary || style == .primaryCompact || style == .discard) ? Tokens.Size.padPrimary : Tokens.Size.padSecondary
        let isCompact = (style == .primaryCompact || (style == .secondary && !wide))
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

    func setStyle(_ newStyle: Style) {
        self.style = newStyle
        applyStyle()
    }

    private func applyStyle() {
        switch style {
        case .primary, .primaryCompact:
            bgView.surfaceKind = isEnabled ? .green : .control
            let fg = isEnabled ? Tokens.Color.onGreen : Tokens.Color.muted
            titleLabel.font = Tokens.Font.t16Bold
            titleLabel.textColor = fg
            iconView.tintColor = fg
        case .secondary:
            bgView.surfaceKind = .control
            let fg = isEnabled ? Tokens.Color.text : Tokens.Color.muted
            titleLabel.font = Tokens.Font.t16
            titleLabel.textColor = fg
            iconView.tintColor = fg
        case .discard:
            bgView.surfaceKind = .control
            let fg = isEnabled ? Tokens.Color.red : Tokens.Color.muted
            titleLabel.font = Tokens.Font.t16Bold
            titleLabel.textColor = fg
            iconView.tintColor = fg
        }
    }
}

/// 44x44 circular icon or short-label control button.
final class ControlButton: UIControl {
    private let bgView: GradientSurfaceView
    private let iconView = UIImageView()
    private let textLabel = UILabel()
    private let isFlat: Bool

    var iconColor: UIColor {
        didSet { updateColors() }
    }

    var surfaceKind: SurfaceKind {
        didSet { bgView.surfaceKind = surfaceKind }
    }

    override var isEnabled: Bool {
        didSet { updateColors() }
    }

    override var isHighlighted: Bool {
        didSet {
            guard isEnabled else { return }
            let s: CGFloat = isHighlighted ? Tokens.Size.pressScale : 1
            Motion.animate(Motion.fast) {
                self.transform = CGAffineTransform(scaleX: s, y: s)
            }
        }
    }

    init(icon: UIImage? = nil, label: String? = nil, flat: Bool = false, surface: SurfaceKind = .control, color: UIColor? = nil, roundedSquare: Bool = false) {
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
        iconView.contentMode = .center
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.isHidden = icon == nil
        addSubview(iconView)

        textLabel.text = label
        textLabel.font = Tokens.Font.t14Strong
        textLabel.textAlignment = .center
        textLabel.isUserInteractionEnabled = false
        textLabel.translatesAutoresizingMaskIntoConstraints = false
        textLabel.isHidden = label == nil
        addSubview(textLabel)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Tokens.Size.control),
            heightAnchor.constraint(equalToConstant: Tokens.Size.control),
            bgView.topAnchor.constraint(equalTo: topAnchor),
            bgView.bottomAnchor.constraint(equalTo: bottomAnchor),
            bgView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bgView.trailingAnchor.constraint(equalTo: trailingAnchor),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            textLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            textLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func setIcon(_ image: UIImage?) {
        iconView.image = image
        iconView.isHidden = image == nil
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
    private let xView = UIImageView(image: Tokens.symbol("xmark", size: 13, weight: .bold))

    override var isHighlighted: Bool {
        didSet {
            let s: CGFloat = isHighlighted ? Tokens.Size.pressScale : 1
            Motion.animate(Motion.fast) { self.transform = CGAffineTransform(scaleX: s, y: s) }
        }
    }

    init(accessibilityLabel: String = "Close") {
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
        backgroundColor = plain ? Tokens.Color.wash : Tokens.Color.greenWash
        layer.cornerCurve = .circular

        label.text = text
        label.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        label.textColor = plain ? Tokens.Color.muted : Tokens.Color.green
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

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
        backgroundColor = plain ? Tokens.Color.wash : Tokens.Color.greenWash
        label.textColor = plain ? Tokens.Color.muted : Tokens.Color.green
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
    private let track = SunkWellView(radius: 16, circular: true)
    private let knob = UIView()
    private var knobLeading: NSLayoutConstraint!

    var isOn: Bool = false {
        didSet { updateState(animated: false) }
    }

    init(isOn: Bool = false) {
        self.isOn = isOn
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        track.isUserInteractionEnabled = false
        track.translatesAutoresizingMaskIntoConstraints = false
        addSubview(track)

        knob.backgroundColor = Tokens.Color.text
        knob.layer.cornerRadius = 14
        knob.layer.cornerCurve = .circular
        knob.isUserInteractionEnabled = false
        knob.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(knob)

        knobLeading = knob.leadingAnchor.constraint(equalTo: track.leadingAnchor, constant: isOn ? 22 : 2)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 52),
            heightAnchor.constraint(equalToConstant: Tokens.Size.control),
            track.widthAnchor.constraint(equalToConstant: 52),
            track.heightAnchor.constraint(equalToConstant: Tokens.Size.compact),
            track.centerXAnchor.constraint(equalTo: centerXAnchor),
            track.centerYAnchor.constraint(equalTo: centerYAnchor),
            knob.widthAnchor.constraint(equalToConstant: 28),
            knob.heightAnchor.constraint(equalToConstant: 28),
            knob.centerYAnchor.constraint(equalTo: track.centerYAnchor),
            knobLeading,
        ])
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        updateState(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped() {
        isOn.toggle()
        Haptics.tap()
        updateState(animated: true)
        sendActions(for: .valueChanged)
    }

    func setOn(_ on: Bool, animated: Bool) {
        isOn = on
        updateState(animated: animated)
    }

    private func updateState(animated: Bool) {
        knobLeading.constant = isOn ? 22 : 2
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

/// Sunk input field with focus green ring, invalid red ring + shake, and auto-select on numeric focus.
final class SunkField: UITextField {
    var horizontalPadding: CGFloat = Tokens.Size.padField
    var isInvalid: Bool = false {
        didSet { updateBorder() }
    }
    var selectAllOnBegin: Bool = false
    /// Optional action for the "Next" button on the numeric keyboard bar.
    var onNextField: (() -> Void)? {
        didSet { rebuildAccessoryIfNeeded() }
    }
    private let topShade = CAGradientLayer()
    private var nextAccessoryBtn: UIButton?

    init(placeholder: String = "", keyboard: UIKeyboardType = .default, centered: Bool = false) {
        super.init(frame: .zero)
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
        selectAllOnBegin = (keyboard == .decimalPad || keyboard == .numberPad)

        attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: Tokens.Color.placeholder]
        )

        topShade.colors = [Tokens.Color.scrim.cgColor, UIColor.clear.cgColor]
        topShade.startPoint = CGPoint(x: 0.5, y: 0)
        topShade.endPoint = CGPoint(x: 0.5, y: 1)
        layer.addSublayer(topShade)

        heightAnchor.constraint(equalToConstant: Tokens.Size.control).isActive = true
        addTarget(self, action: #selector(onBegin), for: .editingDidBegin)
        addTarget(self, action: #selector(onEnd), for: .editingDidEnd)
        addTarget(self, action: #selector(onChanged), for: .editingChanged)
        if keyboard == .decimalPad || keyboard == .numberPad {
            installKeyboardBar()
        }
        updateBorder()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func installKeyboardBar() {
        let bar = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 48))
        bar.backgroundColor = Tokens.Color.sheetBot
        bar.autoresizingMask = [.flexibleWidth]

        let topLine = UIView()
        topLine.backgroundColor = Tokens.Color.line
        topLine.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(topLine)

        let nextBtn = UIButton(type: .system)
        nextBtn.setTitle("Next", for: .normal)
        nextBtn.setTitleColor(Tokens.Color.onGreen, for: .normal)
        nextBtn.titleLabel?.font = Tokens.Font.t14Strong
        nextBtn.backgroundColor = Tokens.Color.green
        nextBtn.layer.cornerRadius = 16
        nextBtn.layer.cornerCurve = .continuous
        nextBtn.contentEdgeInsets = UIEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)
        nextBtn.translatesAutoresizingMaskIntoConstraints = false
        nextBtn.addTarget(self, action: #selector(handleNextKey), for: .touchUpInside)
        nextBtn.isHidden = (onNextField == nil)
        self.nextAccessoryBtn = nextBtn

        let doneBtn = UIButton(type: .system)
        doneBtn.setTitle("Done", for: .normal)
        doneBtn.setTitleColor(Tokens.Color.text, for: .normal)
        doneBtn.titleLabel?.font = Tokens.Font.t14Strong
        doneBtn.backgroundColor = Tokens.Color.controlTop
        doneBtn.layer.cornerRadius = 16
        doneBtn.layer.cornerCurve = .continuous
        doneBtn.contentEdgeInsets = UIEdgeInsets(top: 6, left: 16, bottom: 6, right: 16)
        doneBtn.translatesAutoresizingMaskIntoConstraints = false
        doneBtn.addTarget(self, action: #selector(handleDoneKey), for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [UIView(), nextBtn, doneBtn])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s2
        row.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(row)

        NSLayoutConstraint.activate([
            topLine.topAnchor.constraint(equalTo: bar.topAnchor),
            topLine.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            topLine.heightAnchor.constraint(equalToConstant: 1),

            row.topAnchor.constraint(equalTo: bar.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -6),
            row.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: Tokens.Space.s4),
            row.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -Tokens.Space.s4),
        ])
        inputAccessoryView = bar
    }

    private func rebuildAccessoryIfNeeded() {
        nextAccessoryBtn?.isHidden = (onNextField == nil)
    }

    @objc private func handleNextKey() {
        Haptics.tap()
        onNextField?()
    }

    @objc private func handleDoneKey() {
        Haptics.tap()
        resignFirstResponder()
    }

    func setPlaceholder(_ text: String) {
        attributedPlaceholder = NSAttributedString(
            string: text,
            attributes: [.foregroundColor: Tokens.Color.placeholder]
        )
    }

    func cueInvalid() {
        isInvalid = true
        Motion.shake(self)
    }

    @objc private func onBegin() {
        updateBorder()
        NotificationCenter.default.post(name: .trackTypingChanged, object: nil, userInfo: ["typing": true])
        if selectAllOnBegin {
            DispatchQueue.main.async { [weak self] in
                self?.selectAll(nil)
            }
        }
    }

    @objc private func onEnd() {
        updateBorder()
        NotificationCenter.default.post(name: .trackTypingChanged, object: nil, userInfo: ["typing": false])
    }

    @objc private func onChanged() {
        if isInvalid { isInvalid = false }
    }

    private func updateBorder() {
        if isInvalid {
            layer.borderWidth = 2
            layer.borderColor = Tokens.Color.red.cgColor
        } else if isFirstResponder {
            layer.borderWidth = 2
            layer.borderColor = Tokens.Color.green.cgColor
        } else {
            layer.borderWidth = 1
            layer.borderColor = Tokens.Color.wellBorder.cgColor
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        topShade.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 3)
    }

    override func textRect(forBounds bounds: CGRect) -> CGRect {
        bounds.insetBy(dx: horizontalPadding, dy: 0)
    }

    override func editingRect(forBounds bounds: CGRect) -> CGRect {
        bounds.insetBy(dx: horizontalPadding, dy: 0)
    }
}

extension Notification.Name {
    static let trackTypingChanged = Notification.Name("track.neon.typingChanged")
}
