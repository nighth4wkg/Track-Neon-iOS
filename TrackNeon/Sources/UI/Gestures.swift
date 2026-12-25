import UIKit

enum GestureTag {
    static let noSwipeBack = 9001
}

/// Attaches left-swipe (and optional 500ms hold) to arm delete in place on any row or card,
/// matching `pwa/src/ui/swipe.ts` without moving the row itself.
@MainActor
final class SwipeArmHandler: NSObject, UIGestureRecognizerDelegate {
    private weak var view: UIView?
    private let getArmed: () -> Bool
    private let setArmed: (Bool) -> Void
    private let allowHold: Bool
    private var pan: UIPanGestureRecognizer!
    private var didTriggerInPan = false

    init(view: UIView, allowHold: Bool = true, armed: @escaping () -> Bool, setArmed: @escaping (Bool) -> Void) {
        self.view = view
        self.allowHold = allowHold
        self.getArmed = armed
        self.setArmed = setArmed
        super.init()

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        pan.cancelsTouchesInView = true
        self.pan = pan
        view.addGestureRecognizer(pan)

        if allowHold {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
            hold.minimumPressDuration = Motion.hold
            hold.delegate = self
            view.addGestureRecognizer(hold)
        }
    }

    var isCurrentlyArmed: Bool { getArmed() }

    static func hasArmedAncestor(_ view: UIView) -> Bool {
        var cur: UIView? = view
        while let v = cur {
            if let grs = v.gestureRecognizers {
                for gr in grs {
                    if let handler = gr.delegate as? SwipeArmHandler, handler.isCurrentlyArmed {
                        return true
                    }
                }
            }
            cur = v.superview
        }
        return false
    }

    func gestureRecognizerShouldBegin(_ gr: UIGestureRecognizer) -> Bool {
        if let pan = gr as? UIPanGestureRecognizer {
            let v = pan.velocity(in: view)
            // Claim horizontal swipes (left to arm, or right when already armed to disarm)
            guard abs(v.x) > abs(v.y) else { return false }
            return v.x < 0 || getArmed()
        }
        if gr is UILongPressGestureRecognizer {
            // Don't arm on text fields
            let pt = gr.location(in: view)
            if view?.hitTest(pt, with: nil) is UITextField { return false }
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // Ensure ancestor UIScrollView pan & swipe-back wait for our horizontal swipe-to-arm decision;
        // vertical drags fail immediately in gestureRecognizerShouldBegin with zero scroll lag.
        gestureRecognizer === pan && otherGestureRecognizer is UIPanGestureRecognizer
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    @objc private func handlePan(_ gr: UIPanGestureRecognizer) {
        let tx = gr.translation(in: view).x
        let vx = gr.velocity(in: view).x
        switch gr.state {
        case .began:
            didTriggerInPan = false
        case .changed:
            guard !didTriggerInPan else { return }
            if tx <= -Tokens.Drag.armDistance && !getArmed() {
                didTriggerInPan = true
                Haptics.tap()
                setArmed(true)
            } else if tx >= Tokens.Drag.armDistance && getArmed() {
                didTriggerInPan = true
                Haptics.tap()
                setArmed(false)
            }
        case .ended:
            if !didTriggerInPan {
                let shouldArm = abs(vx) > Tokens.Drag.armVelocity ? vx < 0 : (tx <= -Tokens.Drag.armSettle ? true : tx >= Tokens.Drag.armSettle ? false : getArmed())
                if shouldArm != getArmed() {
                    Haptics.tap()
                    setArmed(shouldArm)
                }
            }
            didTriggerInPan = false
        case .cancelled, .failed:
            didTriggerInPan = false
        default: break
        }
    }

    @objc private func handleHold(_ gr: UILongPressGestureRecognizer) {
        guard gr.state == .began else { return }
        Haptics.tap()
        setArmed(!getArmed())
    }
}

/// Arrange row card with drag handle (`grip`) that follows the finger and slides siblings aside.
final class ArrangeRowView: GradientSurfaceView {
    let itemId: String
    let gripButton = ControlButton(icon: Tokens.symbol("line.3.horizontal", size: Tokens.IconSize.medium), flat: true)
    let onDragEvent: ((ArrangeRowView, UIPanGestureRecognizer) -> Void)?

    init(id: String, lead: UIView? = nil, name: String, detail: String, extraTrailing: UIView? = nil, onDrag: ((ArrangeRowView, UIPanGestureRecognizer) -> Void)? = nil) {
        self.itemId = id
        self.onDragEvent = onDrag
        super.init(kind: .card, radius: Tokens.Radius.card)
        translatesAutoresizingMaskIntoConstraints = false
        gripButton.tag = GestureTag.noSwipeBack
        gripButton.accessibilityLabel = "Move \(name)"

        let nameLbl = makeLabel(name, font: Tokens.Font.t16, color: Tokens.Color.text)
        let detLbl = makeLabel(detail, font: Tokens.Font.t14, color: Tokens.Color.muted, lines: 1)
        let titles = UIStackView(arrangedSubviews: [nameLbl, detLbl])
        titles.axis = .vertical
        titles.spacing = Tokens.Space.tight
        titles.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Tokens.Space.s3
        row.translatesAutoresizingMaskIntoConstraints = false
        if let lead { row.addArrangedSubview(lead) }
        row.addArrangedSubview(titles)
        row.addArrangedSubview(gripButton)
        if let extraTrailing { row.addArrangedSubview(extraTrailing) }
        addSubview(row)

        // A lone grip sits where the row's arrow was; its tap area is wider than the arrow.
        let gripOverhang = extraTrailing == nil ? (Tokens.Size.control - Tokens.IconSize.small) / 2 : 0
        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.control + 2 * Tokens.Space.s3),
            row.topAnchor.constraint(equalTo: topAnchor, constant: Tokens.Space.s3),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Tokens.Space.s3),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.Space.s4),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: gripOverhang - Tokens.Space.s4),
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleGripPan(_:)))
        pan.cancelsTouchesInView = true
        gripButton.addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func handleGripPan(_ gr: UIPanGestureRecognizer) {
        onDragEvent?(self, gr)
    }
}

/// Manages drag-to-reorder inside any vertical UIStackView of ArrangeRowViews,
/// supporting both grip-handle drags and continuous hold-to-drag handoff with edge auto-scroll.
@MainActor
final class StackReorderController {
    weak var stackView: UIStackView?
    weak var scrollView: UIScrollView?
    var onMove: ((Int, Int) -> Void)? // (fromIndex, steps)

    private var rows: [ArrangeRowView] = []
    private weak var activeRow: ArrangeRowView?
    /// A dropped row is still gliding into place; the list is rebuilt after it, so no new drag starts.
    private var settling = false
    private var fromIndex = 0
    private var toIndex = 0
    private var tops: [CGFloat] = []
    private var heights: [CGFloat] = []
    private var gap: CGFloat = Tokens.Space.s3

    private var startFingerWindowY: CGFloat = 0
    private var currentFingerWindowY: CGFloat = 0
    private var startScrollY: CGFloat = 0
    private var initialLiftOffset: CGFloat = 0
    private var displayLink: CADisplayLink?

    init(stack: UIStackView, scrollView: UIScrollView? = nil, onMove: @escaping (Int, Int) -> Void) {
        self.stackView = stack
        self.scrollView = scrollView ?? Self.findScrollView(for: stack)
        self.onMove = onMove
    }

    private static func findScrollView(for view: UIView) -> UIScrollView? {
        var cur = view.superview
        while let v = cur {
            if let sv = v as? UIScrollView { return sv }
            cur = v.superview
        }
        return nil
    }

    func handlePan(row: ArrangeRowView, gr: UIPanGestureRecognizer) {
        let fingerY = gr.location(in: nil).y
        switch gr.state {
        case .began:
            beginDrag(row: row, fingerWindowY: fingerY, initialLift: 0)
        case .changed where row === activeRow:
            updateDrag(fingerWindowY: fingerY)
        case .ended, .cancelled:
            // Also for a row that has left the page, or the page could not scroll again.
            if row === activeRow { endDrag(onSettled: nil) }
        default: break
        }
    }

    /// Seamless handoff from a 500ms card hold directly into dragging its ArrangeRowView.
    func beginExternalDrag(row: ArrangeRowView, fingerWindowY: CGFloat, initialLift: CGFloat = 0) {
        beginDrag(row: row, fingerWindowY: fingerWindowY, initialLift: initialLift)
    }

    func updateExternalDrag(fingerWindowY: CGFloat) {
        updateDrag(fingerWindowY: fingerWindowY)
    }

    func endExternalDrag(onSettled: (() -> Void)?) {
        endDrag(onSettled: onSettled)
    }

    private func beginDrag(row: ArrangeRowView, fingerWindowY: CGFloat, initialLift: CGFloat) {
        guard let stack = stackView, activeRow == nil, !settling else { return }
        rows = stack.arrangedSubviews.compactMap { $0 as? ArrangeRowView }
        guard let idx = rows.firstIndex(of: row) else { return }
        activeRow = row
        fromIndex = idx
        toIndex = idx
        // Use untransformed layout geometry (center/bounds), never `.frame` which includes active glide transforms
        tops = rows.map { $0.center.y - $0.bounds.height / 2 }
        heights = rows.map(\.bounds.height)
        gap = rows.count > 1 ? tops[1] - tops[0] - heights[0] : Tokens.Space.s3

        startFingerWindowY = fingerWindowY
        currentFingerWindowY = fingerWindowY
        startScrollY = scrollView?.contentOffset.y ?? 0
        initialLiftOffset = initialLift

        scrollView?.isScrollEnabled = false
        row.surfaceKind = .float
        row.layer.zPosition = Tokens.Shadow.liftZ
        row.layer.shadowColor = UIColor.black.cgColor
        row.layer.shadowOpacity = Tokens.Shadow.liftOpacity
        row.layer.shadowRadius = Tokens.Shadow.liftRadius
        row.layer.shadowOffset = Tokens.Shadow.liftOffset
        row.layer.shadowPath = UIBezierPath(roundedRect: row.bounds, cornerRadius: Tokens.Radius.card).cgPath
        Haptics.tap()

        startEdgeScroll()
        applyFollow()
    }

    private func updateDrag(fingerWindowY: CGFloat) {
        currentFingerWindowY = fingerWindowY
        applyFollow()
    }

    private func applyFollow() {
        guard let row = activeRow, !rows.isEmpty else { return }
        let scrollDelta = (scrollView?.contentOffset.y ?? 0) - startScrollY
        let raw = initialLiftOffset + (currentFingerWindowY - startFingerWindowY) + scrollDelta
        let minAllowed = min(offset(to: 0), initialLiftOffset)
        let maxAllowed = max(offset(to: rows.count - 1), initialLiftOffset)
        let visualY = min(maxAllowed, max(minAllowed, raw))
        row.transform = CGAffineTransform(translationX: 0, y: visualY)

        var next = fromIndex
        for i in rows.indices {
            if abs(visualY - offset(to: i)) < abs(visualY - offset(to: next)) { next = i }
        }
        if next != toIndex {
            toIndex = next
            Haptics.tap()
            let room = heights[fromIndex] + gap
            Motion.animate(Motion.fast) {
                for (i, other) in self.rows.enumerated() where other !== row {
                    let shift: CGFloat = (i > self.fromIndex && i <= self.toIndex) ? -room : (i < self.fromIndex && i >= self.toIndex) ? room : 0
                    other.transform = shift == 0 ? .identity : CGAffineTransform(translationX: 0, y: shift)
                }
            }
        }
    }

    private func endDrag(onSettled: (() -> Void)?) {
        stopEdgeScroll()
        scrollView?.isScrollEnabled = true
        guard let row = activeRow else { onSettled?(); return }
        let finalTo = toIndex
        let finalFrom = fromIndex
        let targetY = offset(to: finalTo)
        activeRow = nil
        settling = true

        Motion.animate(Motion.fast) {
            row.transform = CGAffineTransform(translationX: 0, y: targetY)
        } completion: {
            self.settling = false
            for r in self.rows { r.transform = .identity }
            row.surfaceKind = .card
            row.layer.zPosition = 0
            row.layer.shadowOpacity = 0
            row.layer.shadowPath = nil
            if finalTo != finalFrom {
                self.onMove?(finalFrom, finalTo - finalFrom)
            }
            onSettled?()
        }
    }

    private func startEdgeScroll() {
        stopEdgeScroll()
        let dl = CADisplayLink(target: self, selector: #selector(edgeTick))
        dl.add(to: .main, forMode: .common)
        displayLink = dl
    }

    private func stopEdgeScroll() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func edgeTick() {
        guard let sv = scrollView, let win = sv.window else {
            stopEdgeScroll()
            return
        }
        let svFrame = sv.convert(sv.bounds, to: win)
        let zone: CGFloat = Tokens.Size.row
        let topZone = svFrame.minY + sv.adjustedContentInset.top + zone
        let bottomZone = svFrame.maxY - Tokens.Size.nav - Tokens.Space.s4 - zone

        let dt = displayLink.map { max(1.0 / 120.0, min(0.05, $0.targetTimestamp - $0.timestamp)) } ?? (1.0 / 60.0)
        let frameScale = CGFloat(dt * 60.0)
        var push: CGFloat = 0
        if currentFingerWindowY > bottomZone && currentFingerWindowY - startFingerWindowY > zone * Tokens.Drag.edgeScrollStart {
            push = min(currentFingerWindowY - bottomZone, zone) * Tokens.Drag.edgeScrollRate * frameScale
        } else if currentFingerWindowY < topZone && startFingerWindowY - currentFingerWindowY > zone * Tokens.Drag.edgeScrollStart {
            push = -min(topZone - currentFingerWindowY, zone) * Tokens.Drag.edgeScrollRate * frameScale
        }
        guard abs(push) > 0.5 else { return }
        let minY = -sv.adjustedContentInset.top
        let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
        let nextY = min(maxY, max(minY, sv.contentOffset.y + push))
        if abs(nextY - sv.contentOffset.y) > 0.5 {
            sv.contentOffset.y = nextY
            applyFollow()
        }
    }

    private func offset(to: Int) -> CGFloat {
        to > fromIndex ? (tops[to] + heights[to] - tops[fromIndex] - heights[fromIndex]) : (tops[to] - tops[fromIndex])
    }
}
