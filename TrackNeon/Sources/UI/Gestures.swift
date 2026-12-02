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

    init(view: UIView, allowHold: Bool = true, armed: @escaping () -> Bool, setArmed: @escaping (Bool) -> Void) {
        self.view = view
        self.allowHold = allowHold
        self.getArmed = armed
        self.setArmed = setArmed
        super.init()

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        pan.cancelsTouchesInView = false
        view.addGestureRecognizer(pan)

        if allowHold {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
            hold.minimumPressDuration = Motion.hold
            hold.delegate = self
            view.addGestureRecognizer(hold)
        }
    }

    func gestureRecognizerShouldBegin(_ gr: UIGestureRecognizer) -> Bool {
        if let pan = gr as? UIPanGestureRecognizer {
            let v = pan.velocity(in: view)
            // Only claim horizontal swipes (left to arm, or right when already armed to disarm)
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

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    @objc private func handlePan(_ gr: UIPanGestureRecognizer) {
        guard gr.state == .ended else { return }
        let tx = gr.translation(in: view).x
        let vx = gr.velocity(in: view).x
        let shouldArm = abs(vx) > 300 ? vx < 0 : (tx <= -12 ? true : tx >= 12 ? false : getArmed())
        if shouldArm != getArmed() {
            Haptics.tap()
            setArmed(shouldArm)
        }
    }

    @objc private func handleHold(_ gr: UILongPressGestureRecognizer) {
        guard gr.state == .began, !getArmed() else { return }
        Haptics.tap()
        setArmed(true)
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
        titles.spacing = 2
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

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.Size.control + 2 * Tokens.Space.s3),
            row.topAnchor.constraint(equalTo: topAnchor, constant: Tokens.Space.s3),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Tokens.Space.s3),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.Space.s4),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Tokens.Space.s4),
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleGripPan(_:)))
        gripButton.addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func handleGripPan(_ gr: UIPanGestureRecognizer) {
        onDragEvent?(self, gr)
    }
}

/// Manages drag-to-reorder inside any vertical UIStackView of ArrangeRowViews.
@MainActor
final class StackReorderController {
    weak var stackView: UIStackView?
    var onMove: ((Int, Int) -> Void)? // (fromIndex, steps)

    private var rows: [ArrangeRowView] = []
    private var fromIndex = 0
    private var toIndex = 0
    private var tops: [CGFloat] = []
    private var heights: [CGFloat] = []
    private var gap: CGFloat = Tokens.Space.s3

    init(stack: UIStackView, onMove: @escaping (Int, Int) -> Void) {
        self.stackView = stack
        self.onMove = onMove
    }

    func handlePan(row: ArrangeRowView, gr: UIPanGestureRecognizer) {
        guard let stack = stackView else { return }
        switch gr.state {
        case .began:
            rows = stack.arrangedSubviews.compactMap { $0 as? ArrangeRowView }
            guard let idx = rows.firstIndex(of: row) else { return }
            fromIndex = idx
            toIndex = idx
            tops = rows.map(\.frame.minY)
            heights = rows.map(\.frame.height)
            gap = rows.count > 1 ? tops[1] - tops[0] - heights[0] : Tokens.Space.s3
            row.surfaceKind = .float
            row.layer.zPosition = 10
            Haptics.tap()
        case .changed:
            guard !rows.isEmpty else { return }
            let ty = gr.translation(in: stack).y
            let minOff = offset(to: 0)
            let maxOff = offset(to: rows.count - 1)
            let clamped = min(maxOff, max(minOff, ty))
            row.transform = CGAffineTransform(translationX: 0, y: clamped)

            var next = fromIndex
            for i in rows.indices {
                if abs(clamped - offset(to: i)) < abs(clamped - offset(to: next)) { next = i }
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
        case .ended, .cancelled:
            let finalTo = toIndex
            let finalFrom = fromIndex
            let targetY = offset(to: finalTo)
            Motion.animate(Motion.fast) {
                row.transform = CGAffineTransform(translationX: 0, y: targetY)
            } completion: {
                for r in self.rows { r.transform = .identity }
                row.surfaceKind = .card
                row.layer.zPosition = 0
                if finalTo != finalFrom {
                    self.onMove?(finalFrom, finalTo - finalFrom)
                }
            }
        default: break
        }
    }

    private func offset(to: Int) -> CGFloat {
        to > fromIndex ? (tops[to] + heights[to] - tops[fromIndex] - heights[fromIndex]) : (tops[to] - tops[fromIndex])
    }
}
