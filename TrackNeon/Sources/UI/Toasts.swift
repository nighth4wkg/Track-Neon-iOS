import UIKit

/// Pass-through window above everything (including sheets and keyboard) that only intercepts touches inside the toast pill.
final class ToastWindow: UIWindow {
    weak var pillView: UIView?

    /// A tap on Undo must not take the keyboard away from the app's own boxes.
    override var canBecomeKey: Bool { false }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let pill = pillView, !pill.isHidden, pill.alpha > 0.01 else { return nil }
        let local = convert(point, to: pill)
        return pill.point(inside: local, with: event) ? pill.hitTest(local, with: event) : nil
    }
}

@MainActor
final class ToastManager {
    static let shared = ToastManager()

    enum Kind {
        case done(String)
        case problem(String)
        case undo(message: String, restore: () -> Bool, parts: [() -> Bool]?)
    }

    private var window: ToastWindow?
    private let rootVC = UIViewController()
    private var currentPill: ToastPillView?
    private var currentKind: Kind?
    private var timer: Timer?
    private var shownAt: TimeInterval = 0
    private var expiresAt: TimeInterval = 0
    private var setAsideUndo: (message: String, restore: () -> Bool, parts: [() -> Bool]?, remaining: TimeInterval)?

    private var isTyping = false
    private var bottomAnchorOffset: CGFloat = Tokens.Size.nav + Tokens.Space.s3
    private var sheetTopY: CGFloat? = nil

    private init() {
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardDidHide), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func keyboardWillShow() {
        if !isTyping {
            isTyping = true
            repositionPill(animated: true)
        }
    }

    @objc private func keyboardDidHide() {
        if isTyping {
            isTyping = false
            repositionPill(animated: true)
        }
    }

    func attach(to scene: UIWindowScene) {
        let w = ToastWindow(windowScene: scene)
        w.windowLevel = .alert + 1
        w.backgroundColor = .clear
        rootVC.view.backgroundColor = .clear
        w.rootViewController = rootVC
        w.isHidden = false
        window = w
    }

    func setBottomBarHeight(_ height: CGFloat) {
        let next = height > 0 ? height + Tokens.Space.s3 : 0
        guard abs(next - bottomAnchorOffset) > 0.5 else { return }
        bottomAnchorOffset = next
        repositionPill(animated: currentPill != nil)
    }

    func updateSheetTop(_ topY: CGFloat?, animated: Bool = true) {
        if let a = sheetTopY, let b = topY, abs(a - b) < 0.5 { return }
        if sheetTopY == nil && topY == nil { return }
        sheetTopY = topY
        repositionPill(animated: animated && currentPill != nil)
    }

    func onScreenChanged() {
        // Pills shown before navigation leave cleanly; pills posted right after navigation stay.
        if currentPill != nil && CACurrentMediaTime() - shownAt > 0.05 {
            setAsideUndo = nil
            dismissCurrent(replaced: false)
        }
    }

    func toast(_ message: String) {
        stashUndoIfLive()
        present(.done(message), duration: 3.0)
    }

    func error(_ message: String) {
        stashUndoIfLive()
        present(.problem(message), duration: 4.0)
    }

    func offerUndo(_ message: String, restore: @escaping () -> Bool) {
        if TrackStore.shared.isDemoMode { return }
        Haptics.tap()
        var mergedParts: [() -> Bool]? = nil
        if case .undo(_, let oldRestore, let oldParts) = currentKind {
            mergedParts = [restore] + (oldParts ?? [oldRestore])
        } else if let aside = setAsideUndo {
            mergedParts = [restore] + (aside.parts ?? [aside.restore])
            setAsideUndo = nil
        }
        if let parts = mergedParts {
            present(.undo(message: message, restore: { parts.reduce(true) { ok, fn in fn() && ok } }, parts: parts), duration: 6.0)
        } else {
            present(.undo(message: message, restore: restore, parts: nil), duration: 6.0)
        }
    }

    private func stashUndoIfLive() {
        if case .undo(let msg, let restore, let parts) = currentKind {
            let left = max(0, expiresAt - CACurrentMediaTime())
            setAsideUndo = (msg, restore, parts, left)
        }
    }

    private func present(_ kind: Kind, duration: TimeInterval) {
        timer?.invalidate()
        let hadOld = currentPill != nil
        if hadOld { dismissCurrent(replaced: true) }

        let pill = ToastPillView(kind: kind)
        pill.onDismiss = { [weak self] in self?.endCurrent() }
        pill.onUndo = { [weak self] restore in
            guard let self else { return }
            let ok = restore()
            self.timer?.invalidate()
            self.dismissCurrent(replaced: false)
            if !ok { self.error("Can’t undo now.") }
        }
        pill.onDragAway = { [weak self] in self?.endCurrent() }

        rootVC.view.addSubview(pill)
        pill.translatesAutoresizingMaskIntoConstraints = false
        let maxW = min(Tokens.Size.toastMax, rootVC.view.bounds.width - 2 * Tokens.Space.s4)
        NSLayoutConstraint.activate([
            pill.centerXAnchor.constraint(equalTo: rootVC.view.centerXAnchor),
            pill.widthAnchor.constraint(lessThanOrEqualToConstant: maxW),
        ])
        currentPill = pill
        currentKind = kind
        window?.pillView = pill
        shownAt = CACurrentMediaTime()
        expiresAt = shownAt + duration

        position(pill)
        rootVC.view.layoutIfNeeded()

        let startY: CGFloat = isTyping ? -(pill.bounds.height + Tokens.ToastTravel.enterAbove) : (pill.bounds.height + Tokens.ToastTravel.enterBelow)
        pill.transform = CGAffineTransform(translationX: 0, y: startY)
        pill.alpha = 0
        Motion.animate(Motion.standard) { pill.transform = .identity }
        Motion.fade(Motion.standard) { pill.alpha = 1 }

        timer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.endCurrent() }
        }
    }

    private func position(_ pill: ToastPillView) {
        if isTyping {
            if pill.isTopPositioned, let c = pill.positionConstraint, c.isActive {
                c.constant = Tokens.Space.s2
                return
            }
            pill.positionConstraint?.isActive = false
            let c = pill.topAnchor.constraint(equalTo: rootVC.view.safeAreaLayoutGuide.topAnchor, constant: Tokens.Space.s2)
            c.isActive = true
            pill.positionConstraint = c
            pill.isTopPositioned = true
        } else {
            let basePad: CGFloat = bottomAnchorOffset > 0 ? 20 : max(Tokens.Space.s4, rootVC.view.safeAreaInsets.bottom + Tokens.Space.s2)
            var offset = basePad + bottomAnchorOffset
            if let sheetTop = sheetTopY {
                let overSheet = rootVC.view.bounds.height - sheetTop + Tokens.Space.s2
                offset = max(offset, overSheet)
            }
            let maxOffset = rootVC.view.bounds.height - rootVC.view.safeAreaInsets.top - Tokens.Space.s2 - Tokens.Size.row
            offset = min(offset, max(Tokens.Space.s4, maxOffset))
            if !pill.isTopPositioned, let c = pill.positionConstraint, c.isActive {
                c.constant = -offset
                return
            }
            pill.positionConstraint?.isActive = false
            let c = pill.bottomAnchor.constraint(equalTo: rootVC.view.bottomAnchor, constant: -offset)
            c.isActive = true
            pill.positionConstraint = c
            pill.isTopPositioned = false
        }
    }

    private func repositionPill(animated: Bool) {
        guard let pill = currentPill else { return }
        let wasTop = pill.isTopPositioned
        let willBeTop = isTyping

        // Switching edges (bottom <-> top when keyboard opens/closes): hide off the old edge and pop in from the new edge.
        if wasTop != willBeTop && animated && !Motion.isReduced {
            let exitDy: CGFloat = wasTop ? -(pill.bounds.height + Tokens.ToastTravel.leaveAbove) : (pill.bounds.height + Tokens.ToastTravel.leaveBelow)
            Motion.animate(Motion.fast) {
                pill.transform = CGAffineTransform(translationX: 0, y: exitDy)
            }
            Motion.fade(Motion.fast) {
                pill.alpha = 0
            } completion: { [weak self, weak pill] in
                guard let self, let pill, self.currentPill === pill else { return }
                pill.transform = .identity
                self.position(pill)
                self.rootVC.view.layoutIfNeeded()
                let enterDy: CGFloat = self.isTyping ? -(pill.bounds.height + Tokens.ToastTravel.swapAbove) : (pill.bounds.height + Tokens.ToastTravel.swapBelow)
                pill.transform = CGAffineTransform(translationX: 0, y: enterDy)
                Motion.animate(Motion.standard) { pill.transform = .identity }
                Motion.fade(Motion.standard) { pill.alpha = 1 }
            }
            return
        }

        position(pill)
        if animated && !Motion.isReduced {
            Motion.animate(Motion.standard) { self.rootVC.view.layoutIfNeeded() }
        } else {
            rootVC.view.layoutIfNeeded()
        }
    }

    private func endCurrent() {
        timer?.invalidate()
        timer = nil
        dismissCurrent(replaced: false)
        if let aside = setAsideUndo {
            setAsideUndo = nil
            present(.undo(message: aside.message, restore: aside.restore, parts: aside.parts), duration: max(aside.remaining, 3.0))
        }
    }

    private func dismissCurrent(replaced: Bool) {
        guard let pill = currentPill else { return }
        currentPill = nil
        currentKind = nil
        if window?.pillView === pill { window?.pillView = nil }

        if replaced {
            // Fast, clean exit so replaced toasts never linger behind the new toast
            Motion.animate(Motion.fast) {
                pill.transform = CGAffineTransform(scaleX: Tokens.Size.exitScale, y: Tokens.Size.exitScale)
            }
            Motion.fade(Motion.fast) {
                pill.alpha = 0
            } completion: {
                pill.removeFromSuperview()
            }
            return
        }

        let dy: CGFloat = pill.isTopPositioned ? -(pill.bounds.height + Tokens.ToastTravel.leaveAbove) : (pill.bounds.height + Tokens.ToastTravel.leaveBelow)
        Motion.animate(Motion.standard) {
            pill.transform = CGAffineTransform(translationX: 0, y: dy)
        }
        Motion.fade(Motion.standard) {
            pill.alpha = 0
        } completion: {
            pill.removeFromSuperview()
        }
    }
}

private final class ToastPillView: GradientSurfaceView {
    var positionConstraint: NSLayoutConstraint?
    var isTopPositioned = false
    var onDismiss: (() -> Void)?
    var onUndo: ((() -> Bool) -> Void)?
    var onDragAway: (() -> Void)?
    private var undoAction: (() -> Bool)?

    init(kind: ToastManager.Kind) {
        super.init(kind: .float, circular: true)

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = Tokens.Space.s3
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let label = UILabel()
        label.font = Tokens.Font.t14Strong
        label.textColor = Tokens.Color.text
        label.numberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) // a long message wraps; Undo keeps its size

        switch kind {
        case .done(let msg):
            let iv = UIImageView(image: Tokens.symbol("checkmark", size: Tokens.IconSize.medium, weight: .bold))
            iv.tintColor = Tokens.Color.green
            iv.setContentHuggingPriority(.required, for: .horizontal)
            stack.addArrangedSubview(iv)
            label.text = msg
            stack.addArrangedSubview(label)
        case .problem(let msg):
            let iv = UIImageView(image: Tokens.symbol("exclamationmark.circle", size: Tokens.IconSize.medium, weight: .bold))
            iv.tintColor = Tokens.Color.red
            iv.setContentHuggingPriority(.required, for: .horizontal)
            stack.addArrangedSubview(iv)
            label.text = msg
            stack.addArrangedSubview(label)
        case .undo(let msg, let restore, let parts):
            self.undoAction = restore
            label.text = msg
            stack.addArrangedSubview(label)
            let btn = UIButton(type: .system)
            btn.setTitle(parts != nil ? "Undo all" : "Undo", for: .normal)
            btn.setTitleColor(Tokens.Color.green, for: .normal)
            btn.titleLabel?.font = Tokens.Font.t14Strong
            btn.backgroundColor = Tokens.Color.controlTop
            btn.layer.cornerRadius = Tokens.Size.tile / 2
            btn.layer.cornerCurve = .circular
            btn.contentEdgeInsets = UIEdgeInsets(top: 0, left: Tokens.Size.padField, bottom: 0, right: Tokens.Size.padField)
            btn.heightAnchor.constraint(equalToConstant: Tokens.Size.tile).isActive = true
            btn.setContentHuggingPriority(.required, for: .horizontal)
            btn.addTarget(self, action: #selector(undoTapped), for: .touchUpInside)
            stack.addArrangedSubview(btn)
        }

        let close = CloseButton(accessibilityLabel: "Dismiss")
        close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        stack.addArrangedSubview(close)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.row),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: Tokens.Space.s2),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Tokens.Space.s2),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.Size.padToast),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Tokens.Size.padToastEnd),
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func closeTapped() { onDismiss?() }
    @objc private func undoTapped() { if let a = undoAction { onUndo?(a) } }

    @objc private func dragged(_ gr: UIPanGestureRecognizer) {
        let way: CGFloat = isTopPositioned ? -1 : 1
        let dy = max(0, way * gr.translation(in: superview).y)
        let vy = way * gr.velocity(in: superview).y
        switch gr.state {
        case .changed:
            transform = CGAffineTransform(translationX: 0, y: way * dy)
        case .ended, .cancelled:
            if gr.state == .ended && (dy > bounds.height * Tokens.Drag.dismissFraction || vy > Tokens.Drag.dismissVelocity) {
                onDragAway?()
            } else {
                Motion.animate(Motion.fast) { self.transform = .identity }
            }
        default: break
        }
    }
}
