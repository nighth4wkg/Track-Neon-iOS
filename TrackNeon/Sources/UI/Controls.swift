import UIKit

/// Sliding, finger-draggable segmented control matching `.seg` (single row or 3-column wrap).
final class SegControl: UIView, UIGestureRecognizerDelegate {
    private let well: SunkWellView
    private let knob = GradientSurfaceView(kind: .control, circular: true)
    private var buttons: [UIButton] = []
    private let columns: Int
    private let compact: Bool

    var selectedIndex: Int = 0
    var onChange: ((Int) -> Void)?

    private var dragStartX: CGFloat = 0
    private var isDraggingKnob = false
    private var nearIndex: Int?
    private var knobAnimator: UIViewPropertyAnimator?
    private var knobTargetFrame: CGRect = .zero

    init(options: [String], selected: Int = 0, columns: Int = 0, compact: Bool = false) {
        self.columns = columns
        self.compact = compact
        self.selectedIndex = selected
        let wrap = columns > 0
        self.well = SunkWellView(radius: wrap ? Tokens.Radius.wrap : 0, circular: !wrap)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        well.translatesAutoresizingMaskIntoConstraints = false
        addSubview(well)
        NSLayoutConstraint.activate([
            well.topAnchor.constraint(equalTo: topAnchor),
            well.bottomAnchor.constraint(equalTo: bottomAnchor),
            well.leadingAnchor.constraint(equalTo: leadingAnchor),
            well.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        knob.isUserInteractionEnabled = false
        well.addSubview(knob)

        for (i, title) in options.enumerated() {
            let btn = UIButton(type: .system)
            btn.setTitle(title, for: .normal)
            btn.titleLabel?.font = Tokens.Font.t14Strong
            btn.tag = i
            btn.addTarget(self, action: #selector(pressedDown(_:)), for: .touchDown)
            btn.addTarget(self, action: #selector(pressCancelled(_:)), for: [.touchCancel, .touchUpOutside])
            btn.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
            well.addSubview(btn)
            buttons.append(btn)
        }

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        pan.cancelsTouchesInView = true
        addGestureRecognizer(pan)
        if compact {
            setContentHuggingPriority(.required, for: .horizontal)
            setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        let rows = columns > 0 ? Int(ceil(Double(buttons.count) / Double(columns))) : 1
        let pad = Tokens.Space.s1
        if compact && columns == 0 {
            let maxLabelW = buttons.map { btn -> CGFloat in
                let title = btn.title(for: .normal) ?? ""
                return (title as NSString).size(withAttributes: [.font: Tokens.Font.t14Strong]).width
            }.max() ?? 0
            let cellW = max(Tokens.Size.cell, ceil(maxLabelW) + 2 * Tokens.Space.s3)
            let w = CGFloat(buttons.count) * cellW + CGFloat(max(0, buttons.count - 1)) * pad + 2 * pad
            let h = Tokens.Size.compact + 2 * pad
            return CGSize(width: w, height: h)
        }
        let h = CGFloat(rows) * Tokens.Size.control + CGFloat(max(0, rows - 1)) * pad + 2 * pad
        return CGSize(width: UIView.noIntrinsicMetric, height: h)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pad = Tokens.Space.s1
        let cols = columns > 0 ? columns : max(1, buttons.count)
        let rows = columns > 0 ? Int(ceil(Double(buttons.count) / Double(cols))) : 1
        let cellW = (bounds.width - 2 * pad - CGFloat(cols - 1) * pad) / CGFloat(cols)
        let cellH = (bounds.height - 2 * pad - CGFloat(rows - 1) * pad) / CGFloat(rows)
        for (i, btn) in buttons.enumerated() {
            let r = i / cols, c = i % cols
            btn.frame = CGRect(
                x: pad + CGFloat(c) * (cellW + pad),
                y: pad + CGFloat(r) * (cellH + pad),
                width: cellW,
                height: cellH
            )
        }
        if !isDraggingKnob && knobAnimator?.isRunning != true, selectedIndex < buttons.count {
            knob.frame = buttons[selectedIndex].frame
        }
    }

    @objc private func pressedDown(_ sender: UIButton) {
        guard !isDraggingKnob, sender.tag < buttons.count else { return }
        updateColors(highlight: sender.tag)
        animateKnob(to: buttons[sender.tag].frame, animated: true)
    }

    @objc private func pressCancelled(_ sender: UIButton) {
        guard !isDraggingKnob else { return }
        updateSelection(animated: true)
    }

    @objc private func tapped(_ sender: UIButton) {
        let changed = sender.tag != selectedIndex
        selectedIndex = sender.tag
        if changed { Haptics.tap() }
        updateSelection(animated: true)
        if changed { onChange?(selectedIndex) }
    }

    @objc private func handlePan(_ gr: UIPanGestureRecognizer) {
        guard !buttons.isEmpty else { return }
        let loc = gr.location(in: well)
        switch gr.state {
        case .began:
            knobAnimator?.stopAnimation(true)
            knobAnimator = nil
            isDraggingKnob = true
            dragStartX = loc.x
            nearIndex = selectedIndex
        case .changed:
            let minX = buttons.map(\.frame.minX).min() ?? 0
            let maxX = buttons.map(\.frame.minX).max() ?? 0
            let minY = buttons.map(\.frame.minY).min() ?? 0
            let maxY = buttons.map(\.frame.minY).max() ?? 0
            let x = min(max(loc.x - knob.bounds.width / 2, minX), maxX)
            let y = min(max(loc.y - knob.bounds.height / 2, minY), maxY)
            knob.frame.origin = CGPoint(x: x, y: y)
            let center = CGPoint(x: x + knob.bounds.width / 2, y: y + knob.bounds.height / 2)
            let nearest = buttons.enumerated().min { a, b in
                hypot(a.element.center.x - center.x, a.element.center.y - center.y) <
                hypot(b.element.center.x - center.x, b.element.center.y - center.y)
            }?.offset ?? selectedIndex
            if nearest != nearIndex {
                nearIndex = nearest
                Haptics.tap()
                updateColors(highlight: nearest)
            }
        case .ended, .cancelled:
            isDraggingKnob = false
            let target = nearIndex ?? selectedIndex
            nearIndex = nil
            let changed = target != selectedIndex
            selectedIndex = target
            updateSelection(animated: true)
            if changed { onChange?(selectedIndex) }
        default: break
        }
    }

    func setSelected(_ index: Int, animated: Bool) {
        selectedIndex = index
        updateSelection(animated: animated)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let pan = gestureRecognizer as? UIPanGestureRecognizer {
            let v = pan.velocity(in: self)
            if columns > 0 { return abs(v.x) > 0 || abs(v.y) > 0 }
            return abs(v.x) > abs(v.y)
        }
        return true
    }

    private func animateKnob(to target: CGRect, animated: Bool) {
        guard target.width > 0 else { return }
        if animated && knobAnimator?.isRunning == true && knobTargetFrame == target {
            return
        }
        if let live = knob.layer.presentation()?.frame, knobAnimator?.isRunning == true {
            knobAnimator?.stopAnimation(true)
            knob.frame = live
        } else {
            knobAnimator?.stopAnimation(true)
        }
        knobAnimator = nil
        knobTargetFrame = target
        if animated {
            knobAnimator = Motion.animate(Motion.fast) { self.knob.frame = target }
        } else {
            knob.frame = target
        }
    }

    private func updateSelection(animated: Bool) {
        updateColors()
        guard selectedIndex < buttons.count else { return }
        animateKnob(to: buttons[selectedIndex].frame, animated: animated)
    }

    private func updateColors(highlight: Int? = nil) {
        let active = highlight ?? selectedIndex
        for (i, btn) in buttons.enumerated() {
            btn.setTitleColor(i == active ? Tokens.Color.text : Tokens.Color.muted, for: .normal)
        }
    }
}

/// Floating nav pill (4 tabs) or Settings tab pill (3 tabs) with sliding/draggable raised knob.
final class NavPillView: UIView, UIGestureRecognizerDelegate {
    struct Item {
        let label: String
        let icon: UIImage?
        let customIconView: UIView?
        init(label: String, icon: UIImage?, customIconView: UIView? = nil) {
            self.label = label; self.icon = icon; self.customIconView = customIconView
        }
    }

    private let bg = GradientSurfaceView(kind: .nav, circular: true)
    private let knob = GradientSurfaceView(kind: .control, circular: true)
    private var tabViews: [(button: UIControl, icon: UIImageView?, custom: UIView?, label: UILabel)] = []
    var selectedIndex: Int = 0
    var onSelect: ((Int) -> Void)?

    private var isDragging = false
    private var nearIndex: Int?
    private var knobAnimator: UIViewPropertyAnimator?
    private var knobTargetFrame: CGRect = .zero

    init(items: [Item], selected: Int = 0) {
        self.selectedIndex = selected
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        bg.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bg)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Tokens.Size.nav),
            bg.topAnchor.constraint(equalTo: topAnchor),
            bg.bottomAnchor.constraint(equalTo: bottomAnchor),
            bg.leadingAnchor.constraint(equalTo: leadingAnchor),
            bg.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        knob.isUserInteractionEnabled = false
        bg.addSubview(knob)

        for (i, item) in items.enumerated() {
            let btn = UIControl()
            btn.tag = i
            btn.isAccessibilityElement = true
            btn.accessibilityTraits = .button
            btn.accessibilityLabel = item.label
            btn.addTarget(self, action: #selector(tabDown(_:)), for: .touchDown)
            btn.addTarget(self, action: #selector(tabCancel(_:)), for: [.touchCancel, .touchUpOutside])
            btn.addTarget(self, action: #selector(tabTapped(_:)), for: .touchUpInside)

            let stack = UIStackView()
            stack.axis = .vertical
            stack.alignment = .center
            stack.spacing = Tokens.Size.gapTab
            stack.isUserInteractionEnabled = false
            stack.translatesAutoresizingMaskIntoConstraints = false
            btn.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: btn.centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: btn.centerYAnchor),
            ])

            var imgView: UIImageView? = nil
            if let custom = item.customIconView {
                custom.isUserInteractionEnabled = false
                stack.addArrangedSubview(custom)
            } else {
                let iv = UIImageView(image: item.icon)
                iv.contentMode = .scaleAspectFit
                iv.translatesAutoresizingMaskIntoConstraints = false
                iv.widthAnchor.constraint(equalToConstant: Tokens.IconSize.tab).isActive = true
                iv.heightAnchor.constraint(equalToConstant: Tokens.IconSize.tab).isActive = true
                stack.addArrangedSubview(iv)
                imgView = iv
            }

            let lbl = UILabel()
            lbl.text = item.label
            lbl.font = Tokens.Font.t12
            stack.addArrangedSubview(lbl)

            bg.addSubview(btn)
            tabViews.append((btn, imgView, item.customIconView, lbl))
        }

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        pan.cancelsTouchesInView = true
        addGestureRecognizer(pan)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pad = Tokens.Space.s1
        let count = max(1, tabViews.count)
        let w = (bounds.width - 2 * pad - CGFloat(count - 1) * pad) / CGFloat(count)
        let h = bounds.height - 2 * pad
        for (i, tv) in tabViews.enumerated() {
            tv.button.frame = CGRect(x: pad + CGFloat(i) * (w + pad), y: pad, width: w, height: h)
        }
        if !isDragging && knobAnimator?.isRunning != true, selectedIndex < tabViews.count {
            knob.frame = tabViews[selectedIndex].button.frame
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let pan = gestureRecognizer as? UIPanGestureRecognizer {
            let v = pan.velocity(in: self)
            return abs(v.x) > abs(v.y)
        }
        return true
    }

    private func animateKnob(to target: CGRect, animated: Bool) {
        guard target.width > 0 else { return }
        if animated && knobAnimator?.isRunning == true && knobTargetFrame == target {
            return
        }
        if let live = knob.layer.presentation()?.frame, knobAnimator?.isRunning == true {
            knobAnimator?.stopAnimation(true)
            knob.frame = live
        } else {
            knobAnimator?.stopAnimation(true)
        }
        knobAnimator = nil
        knobTargetFrame = target
        if animated {
            knobAnimator = Motion.animate(Motion.fast) { self.knob.frame = target }
        } else {
            knob.frame = target
        }
    }

    func setSelected(_ index: Int, animated: Bool) {
        selectedIndex = index
        applyColors()
        guard index < tabViews.count else { return }
        animateKnob(to: tabViews[index].button.frame, animated: animated)
    }

    @objc private func tabDown(_ sender: UIControl) {
        guard !isDragging, sender.tag < tabViews.count else { return }
        applyColors(highlight: sender.tag)
        animateKnob(to: tabViews[sender.tag].button.frame, animated: true)
    }

    @objc private func tabCancel(_ sender: UIControl) {
        guard !isDragging else { return }
        setSelected(selectedIndex, animated: true)
    }

    @objc private func tabTapped(_ sender: UIControl) {
        let idx = sender.tag
        if idx != selectedIndex {
            selectedIndex = idx
            Haptics.tap()
        }
        setSelected(idx, animated: true)
        onSelect?(idx)
    }

    @objc private func handlePan(_ gr: UIPanGestureRecognizer) {
        guard !tabViews.isEmpty else { return }
        let loc = gr.location(in: bg)
        switch gr.state {
        case .began:
            knobAnimator?.stopAnimation(true)
            knobAnimator = nil
            isDragging = true
            nearIndex = selectedIndex
        case .changed:
            let minX = tabViews.first!.button.frame.minX
            let maxX = tabViews.last!.button.frame.minX
            let x = min(max(loc.x - knob.bounds.width / 2, minX), maxX)
            knob.frame.origin.x = x
            let centerX = x + knob.bounds.width / 2
            let nearest = tabViews.enumerated().min {
                abs($0.element.button.center.x - centerX) < abs($1.element.button.center.x - centerX)
            }?.offset ?? selectedIndex
            if nearest != nearIndex {
                nearIndex = nearest
                Haptics.tap()
                applyColors(highlight: nearest)
            }
        case .ended, .cancelled:
            isDragging = false
            let target = nearIndex ?? selectedIndex
            nearIndex = nil
            let changed = target != selectedIndex
            selectedIndex = target
            setSelected(target, animated: true)
            if changed { onSelect?(target) }
        default: break
        }
    }

    private func applyColors(highlight: Int? = nil) {
        let active = highlight ?? selectedIndex
        for (i, tv) in tabViews.enumerated() {
            let color = i == active ? Tokens.Color.green : Tokens.Color.muted
            tv.label.textColor = color
            tv.icon?.tintColor = color
            if let mark = tv.custom as? TrackMarkView { mark.tint = color }
        }
    }
}

/// Circular progress ring (week ring, level ring, rest ring).
final class RingView: UIView {
    private let trackLayer = CAShapeLayer()
    private let fillLayer = CAShapeLayer()
    private let ringSize: CGFloat
    private let strokeWidth: CGFloat

    var value: CGFloat = 0 {
        didSet { updateProgress(animated: false) }
    }

    init(size: CGFloat, stroke: CGFloat, value: CGFloat = 0) {
        self.ringSize = size
        self.strokeWidth = stroke
        self.value = value
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
        ])

        for l in [trackLayer, fillLayer] {
            l.fillColor = UIColor.clear.cgColor
            l.lineWidth = stroke
            l.lineCap = .round
            layer.addSublayer(l)
        }
        trackLayer.strokeColor = Tokens.Color.well.cgColor
        fillLayer.strokeColor = Tokens.Color.green.cgColor
        updateProgress(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let r = (ringSize - strokeWidth) / 2
        let center = CGPoint(x: ringSize / 2, y: ringSize / 2)
        let path = UIBezierPath(arcCenter: center, radius: r, startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true)
        trackLayer.path = path.cgPath
        fillLayer.path = path.cgPath
    }

    func setValue(_ v: CGFloat, animated: Bool, duration: TimeInterval? = nil, linear: Bool = false) {
        let clamped = min(1, max(0, v))
        let from = fillLayer.presentation()?.strokeEnd ?? fillLayer.strokeEnd
        fillLayer.isHidden = clamped <= 0 && from <= 0
        if animated && !Motion.isReduced && abs(clamped - from) > 0.001 {
            let anim = CABasicAnimation(keyPath: "strokeEnd")
            anim.fromValue = from
            anim.toValue = clamped
            anim.duration = duration ?? Motion.standard
            anim.timingFunction = linear ? CAMediaTimingFunction(name: .linear) : Motion.caTiming
            fillLayer.add(anim, forKey: "stroke")
        } else {
            fillLayer.removeAnimation(forKey: "stroke")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.strokeEnd = clamped
        CATransaction.commit()
    }

    private func updateProgress(animated: Bool) {
        setValue(value, animated: animated)
    }
}

/// 40x40 tile with rounded-rect progress stroke around its border (matches PWA TileRing: transparent fill, green stroke when progress > 0).
final class TileRingView: UIView {
    private let strokeLayer = CAShapeLayer()
    private let label = UILabel()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Tokens.Size.tile),
            heightAnchor.constraint(equalToConstant: Tokens.Size.tile),
        ])

        strokeLayer.fillColor = UIColor.clear.cgColor
        strokeLayer.strokeColor = Tokens.Color.green.cgColor
        strokeLayer.lineWidth = Tokens.RingSpec.cardStroke
        strokeLayer.lineCap = .round
        layer.addSublayer(strokeLayer)

        label.font = Tokens.Font.t16Num
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = Tokens.Size.tile
        let inset = Tokens.RingSpec.cardStroke / 2
        let r = Tokens.Radius.inner - inset
        // Start from top-center, clockwise around rounded rect
        let p = UIBezierPath()
        let minX = inset, maxX = s - inset, minY = inset, maxY = s - inset
        p.move(to: CGPoint(x: s / 2, y: minY))
        p.addLine(to: CGPoint(x: maxX - r, y: minY))
        p.addArc(withCenter: CGPoint(x: maxX - r, y: minY + r), radius: r, startAngle: -.pi / 2, endAngle: 0, clockwise: true)
        p.addLine(to: CGPoint(x: maxX, y: maxY - r))
        p.addArc(withCenter: CGPoint(x: maxX - r, y: maxY - r), radius: r, startAngle: 0, endAngle: .pi / 2, clockwise: true)
        p.addLine(to: CGPoint(x: minX + r, y: maxY))
        p.addArc(withCenter: CGPoint(x: minX + r, y: maxY - r), radius: r, startAngle: .pi / 2, endAngle: .pi, clockwise: true)
        p.addLine(to: CGPoint(x: minX, y: minY + r))
        p.addArc(withCenter: CGPoint(x: minX + r, y: minY + r), radius: r, startAngle: .pi, endAngle: 1.5 * .pi, clockwise: true)
        p.close()
        strokeLayer.path = p.cgPath
    }

    func configure(number: Int, progress: CGFloat, isCurrent: Bool) {
        label.text = "\(number)"
        label.textColor = isCurrent ? Tokens.Color.green : Tokens.Color.text
        let clamped = min(1, max(0, progress))
        strokeLayer.isHidden = clamped <= 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strokeLayer.strokeEnd = clamped
        CATransaction.commit()
    }
}

/// Horizontal progress bar (sunk track + rounded fill, using --raised-green when green).
final class BarView: UIView {
    private let track = SunkWellView(radius: Tokens.Size.bar / 2, circular: true)
    private let fill = GradientSurfaceView(kind: .green, radius: Tokens.Size.bar / 2, circular: true)
    private var fillWidthConstraint: NSLayoutConstraint?

    var value: CGFloat = 0 {
        didSet { updateWidth(animated: false) }
    }
    var fillColor: UIColor = Tokens.Color.green {
        didSet { applyFillColor() }
    }

    init(value: CGFloat = 0, color: UIColor = Tokens.Color.green, height: CGFloat = Tokens.Size.bar) {
        self.value = value
        self.fillColor = color
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        track.translatesAutoresizingMaskIntoConstraints = false
        addSubview(track)

        fill.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(fill)
        applyFillColor()

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            track.topAnchor.constraint(equalTo: topAnchor),
            track.bottomAnchor.constraint(equalTo: bottomAnchor),
            track.leadingAnchor.constraint(equalTo: leadingAnchor),
            track.trailingAnchor.constraint(equalTo: trailingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
        ])
        updateWidth(animated: false)
    }

    private func applyFillColor() {
        if fillColor == Tokens.Color.green {
            fill.gradientLayer.colors = [Tokens.Color.greenTop.cgColor, Tokens.Color.greenBot.cgColor]
        } else {
            fill.gradientLayer.colors = [fillColor.cgColor, fillColor.cgColor]
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func setValue(_ v: CGFloat, animated: Bool) {
        value = v
        updateWidth(animated: animated)
    }

    private func updateWidth(animated: Bool) {
        let clamped = min(1, max(0, value))
        fillWidthConstraint?.isActive = false
        fillWidthConstraint = fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: max(0.0001, clamped))
        fillWidthConstraint?.isActive = true
        fill.isHidden = clamped <= 0
        if animated {
            Motion.animate(Motion.standard) { self.layoutIfNeeded() }
        }
    }
}

/// Rolling digit counter (each digit slides vertically inside a 1-line clipped window).
final class RollNumberView: UIView {
    private let stack = UIStackView()
    private let font: UIFont
    private let color: UIColor
    private let lineHeight: CGFloat
    private var currentText: String = ""
    private var columns: [(container: UIView, strip: UIStackView?)] = []

    init(font: UIFont = Tokens.Font.t14Num, color: UIColor = Tokens.Color.muted) {
        self.font = font
        self.color = color
        self.lineHeight = ceil(font.lineHeight)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: lineHeight),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func setText(_ text: String, animated: Bool = true) {
        guard text != currentText else { return }
        let chars = Array(text)
        let needsRebuild = chars.count != columns.count || zip(chars, columns).contains { ch, col in
            ch.isNumber != (col.strip != nil)
        }
        if needsRebuild {
            columns.forEach { $0.container.removeFromSuperview() }
            columns = []
            for ch in chars {
                if let digit = ch.wholeNumberValue {
                    let window = UIView()
                    window.clipsToBounds = true
                    window.translatesAutoresizingMaskIntoConstraints = false
                    let strip = UIStackView()
                    strip.axis = .vertical
                    strip.spacing = 0
                    strip.translatesAutoresizingMaskIntoConstraints = false
                    for d in 0...9 {
                        let l = UILabel()
                        l.text = "\(d)"
                        l.font = font
                        l.textColor = color
                        l.textAlignment = .center
                        l.heightAnchor.constraint(equalToConstant: lineHeight).isActive = true
                        strip.addArrangedSubview(l)
                    }
                    window.addSubview(strip)
                    NSLayoutConstraint.activate([
                        window.heightAnchor.constraint(equalToConstant: lineHeight),
                        strip.topAnchor.constraint(equalTo: window.topAnchor),
                        strip.leadingAnchor.constraint(equalTo: window.leadingAnchor),
                        strip.trailingAnchor.constraint(equalTo: window.trailingAnchor),
                    ])
                    strip.transform = CGAffineTransform(translationX: 0, y: -CGFloat(digit) * lineHeight)
                    stack.addArrangedSubview(window)
                    columns.append((window, strip))
                } else {
                    let l = UILabel()
                    l.text = String(ch)
                    l.font = font
                    l.textColor = color
                    stack.addArrangedSubview(l)
                    columns.append((l, nil))
                }
            }
        } else {
            let apply = {
                for (i, ch) in chars.enumerated() {
                    if let digit = ch.wholeNumberValue, let strip = self.columns[i].strip {
                        strip.transform = CGAffineTransform(translationX: 0, y: -CGFloat(digit) * self.lineHeight)
                    } else if let l = self.columns[i].container as? UILabel {
                        l.text = String(ch)
                    }
                }
            }
            if animated && !Motion.isReduced {
                Motion.animate(Motion.standard, animations: apply)
            } else {
                apply()
            }
        }
        currentText = text
    }
}

/// Search field with leading magnifier and animated clear button that keeps the keyboard up.
final class SearchFieldView: UIView {
    let field = SunkField(placeholder: "Search")
    private let icon = UIImageView(image: Tokens.symbol("magnifyingglass", size: Tokens.IconSize.medium))
    private let clearBtn = UIButton(type: .system)
    var onInput: ((String) -> Void)?

    var text: String {
        get { field.text ?? "" }
        set {
            field.text = newValue
            clearBtn.isHidden = newValue.isEmpty
        }
    }

    init(accessibilityLabel: String = "Search") {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        field.accessibilityLabel = accessibilityLabel
        field.returnKeyType = .search
        field.horizontalPadding = Tokens.Size.padSearch
        addSubview(field)

        icon.tintColor = Tokens.Color.muted
        icon.isUserInteractionEnabled = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)

        clearBtn.setImage(Tokens.symbol("xmark", size: Tokens.IconSize.medium), for: .normal)
        clearBtn.tintColor = Tokens.Color.muted
        clearBtn.isHidden = true
        clearBtn.accessibilityLabel = "Clear search"
        clearBtn.translatesAutoresizingMaskIntoConstraints = false
        clearBtn.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)
        addSubview(clearBtn)

        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: topAnchor),
            field.bottomAnchor.constraint(equalTo: bottomAnchor),
            field.leadingAnchor.constraint(equalTo: leadingAnchor),
            field.trailingAnchor.constraint(equalTo: trailingAnchor),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.Size.padField),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearBtn.trailingAnchor.constraint(equalTo: trailingAnchor),
            clearBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearBtn.widthAnchor.constraint(equalToConstant: Tokens.Size.control),
            clearBtn.heightAnchor.constraint(equalToConstant: Tokens.Size.control),
        ])
        field.addTarget(self, action: #selector(changed), for: .editingChanged)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func changed() {
        let value = field.text ?? ""
        clearBtn.isHidden = value.isEmpty
        onInput?(value)
    }

    @objc private func clearTapped() {
        field.text = ""
        clearBtn.isHidden = true
        onInput?("")
        field.becomeFirstResponder()
    }
}
