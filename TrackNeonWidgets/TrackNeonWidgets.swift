import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct TrackNeonWidgetBundle: WidgetBundle {
    var body: some Widget {
        RestLiveWidget()
    }
}

private enum WidgetPalette {
    private static func hex(_ value: UInt32) -> Color {
        Color(
            red: Double((value >> 16) & 0xFF) / 255.0,
            green: Double((value >> 8) & 0xFF) / 255.0,
            blue: Double(value & 0xFF) / 255.0
        )
    }
    static let bg       = hex(PaletteHex.bg)
    static let cardTop  = hex(PaletteHex.cardTop)
    static let cardBot  = hex(PaletteHex.cardBot)
    static let ctrlTop  = hex(PaletteHex.controlTop)
    static let ctrlBot  = hex(PaletteHex.controlBot)
    static let greenTop = hex(PaletteHex.greenTop)
    static let greenBot = hex(PaletteHex.greenBot)
    static let onGreen  = hex(PaletteHex.onGreen)
    static let well     = hex(PaletteHex.well)
    static let green    = hex(PaletteHex.green)
    static let text     = hex(PaletteHex.text)
    static let muted    = hex(PaletteHex.muted)
    static let hairline = Color.white.opacity(0.11)
}

/// Update motion, measured from a reference film: small things spring with a little overshoot,
/// big moves ease out with none, and each part follows the one before by a frame or two.
/// The system only animates on an update and caps each animation at 2 seconds.
private enum Motion {
    static let step = 0.05
    static let settle = Animation.spring(duration: 0.3, bounce: 0)
    static let spring = Animation.spring(duration: 0.17, bounce: 0.2)
    /// The timer and ring lead: they slide out first when rest ends.
    static var lead: AnyTransition { .push(from: .bottom).animation(settle) }
    /// "Go" and the checkmark pop in after the lead, `after` steps later.
    static func pop(after steps: Int) -> AnyTransition {
        AnyTransition.scale(scale: 0.6).combined(with: .opacity).animation(spring.delay(step * Double(steps)))
    }
}

struct RestLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestAttributes.self) { context in
            let activeRest = isResting(context)
            // Lock Screen / Notification Center banner — Track raised card with top specular edge, sunk ring well, and tactile pill buttons
            ZStack {
                LinearGradient(colors: [WidgetPalette.cardTop, WidgetPalette.cardBot], startPoint: .top, endPoint: .bottom)
                RadialGradient(
                    colors: [WidgetPalette.green.opacity(activeRest ? 0.14 : 0.22), .clear],
                    center: .topTrailing,
                    startRadius: 8,
                    endRadius: 210
                )
                VStack(spacing: 14) {
                    HStack(spacing: 12) {
                        // Sunk circular ring well
                        ZStack {
                            Circle()
                                .fill(WidgetPalette.well)
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
                                .frame(width: 46, height: 46)
                            if activeRest {
                                ProgressView(timerInterval: safeRange(context.state), countsDown: true) {
                                    EmptyView()
                                } currentValueLabel: {
                                    EmptyView()
                                }
                                .progressViewStyle(.circular)
                                .tint(WidgetPalette.green)
                                .frame(width: 30, height: 30)
                                .transition(Motion.lead)
                            } else {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(WidgetPalette.green)
                                    .transition(Motion.pop(after: 2))
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            // The set count sits above the name; REST joins it only while resting ("Go" already says ready).
                            HStack(spacing: 6) {
                                if activeRest {
                                    Text("REST")
                                        .font(.system(size: 11, weight: .bold))
                                        .tracking(0.8)
                                        .foregroundStyle(WidgetPalette.green)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(WidgetPalette.green.opacity(0.15)))
                                        .transition(Motion.lead)
                                }
                                setCount(context.state, size: 12)
                            }
                            Text(context.attributes.workout)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(WidgetPalette.text)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        if activeRest {
                            Text(timerInterval: remainingRange(context.state), countsDown: true)
                                .font(.system(size: 32, weight: .bold).monospacedDigit())
                                .foregroundStyle(WidgetPalette.text)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(1)
                                .transition(Motion.lead)
                        } else {
                            Text("Go")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(WidgetPalette.green)
                                .transition(Motion.pop(after: 1))
                        }
                    }

                    if context.state.resting {
                        controlsRow(stale: context.isStale)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .activityBackgroundTint(WidgetPalette.bg)
            .activitySystemActionForegroundColor(WidgetPalette.green)
        } dynamicIsland: { context in
            let activeRest = isResting(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(WidgetPalette.well)
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                                .frame(width: 38, height: 38)
                            if activeRest {
                                ProgressView(timerInterval: safeRange(context.state), countsDown: true) {
                                    EmptyView()
                                } currentValueLabel: {
                                    EmptyView()
                                }
                                .progressViewStyle(.circular)
                                .tint(WidgetPalette.green)
                                .frame(width: 24, height: 24)
                                .transition(Motion.lead)
                            } else {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(WidgetPalette.green)
                                    .transition(Motion.pop(after: 2))
                            }
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            // Two lines fit: Rest over the set count while resting, the set count over the name when ready.
                            let hasCount = context.state.setsPlanned ?? 0 > 0
                            if activeRest {
                                Text("Rest")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(WidgetPalette.text)
                                    .lineLimit(1)
                                    .transition(Motion.lead)
                            }
                            if hasCount {
                                setCount(context.state, size: 12)
                            }
                            if !activeRest || !hasCount {
                                Text(context.attributes.workout)
                                    .font(.system(size: activeRest ? 12 : 15, weight: activeRest ? .medium : .bold))
                                    .foregroundStyle(activeRest ? WidgetPalette.muted : WidgetPalette.text)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.leading, 4)
                    .frame(maxHeight: .infinity)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Group {
                        if activeRest {
                            Text(timerInterval: remainingRange(context.state), countsDown: true)
                                .font(.system(size: 32, weight: .bold).monospacedDigit())
                                .foregroundStyle(WidgetPalette.text)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(1)
                                .transition(Motion.lead)
                        } else {
                            Text("Go")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(WidgetPalette.green)
                                .transition(Motion.pop(after: 1))
                        }
                    }
                    .padding(.trailing, 4)
                    .frame(maxHeight: .infinity)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if context.state.resting {
                        controlsRow(stale: context.isStale)
                            .padding(.horizontal, 4)
                            .padding(.top, 8)
                    }
                }
            } compactLeading: {
                if activeRest {
                    ProgressView(timerInterval: safeRange(context.state), countsDown: true) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .progressViewStyle(.circular)
                    .tint(WidgetPalette.green)
                    .frame(width: 19, height: 19)
                    .transition(Motion.lead)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(WidgetPalette.green)
                        .transition(Motion.pop(after: 0))
                }
            } compactTrailing: {
                if activeRest {
                    Text(timerInterval: remainingRange(context.state), countsDown: true)
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(WidgetPalette.green)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 46)
                        .transition(Motion.lead)
                } else {
                    Text("Go")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(WidgetPalette.green)
                        .transition(Motion.pop(after: 1))
                }
            } minimal: {
                if activeRest {
                    ProgressView(timerInterval: safeRange(context.state), countsDown: true) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .progressViewStyle(.circular)
                    .tint(WidgetPalette.green)
                    .frame(width: 19, height: 19)
                    .transition(Motion.lead)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(WidgetPalette.green)
                        .transition(Motion.pop(after: 0))
                }
            }
            .keylineTint(WidgetPalette.green)
        }
    }

    /// "3 of 12 sets": the number rolls to the next digit each time a set is logged.
    @ViewBuilder
    private func setCount(_ state: RestAttributes.ContentState, size: CGFloat) -> some View {
        if let done = state.setsDone, let planned = state.setsPlanned, planned > 0 {
            Text("\(done) of \(planned) sets")
                .font(.system(size: size, weight: .semibold).monospacedDigit())
                .foregroundStyle(WidgetPalette.muted)
                .lineLimit(1)
                .contentTransition(.numericText(value: Double(done)))
                .animation(Motion.settle, value: done)
        }
    }

    private func isResting(_ context: ActivityViewContext<RestAttributes>) -> Bool {
        context.state.resting && !context.isStale
    }

    private func safeRange(_ state: RestAttributes.ContentState) -> ClosedRange<Date> {
        min(state.startedAt, state.until)...max(state.startedAt, state.until)
    }

    private func remainingRange(_ state: RestAttributes.ContentState) -> ClosedRange<Date> {
        let now = Date.now
        return now...max(now, state.until)
    }

    private func controlsRow(stale: Bool) -> some View {
        HStack(spacing: 8) {
            if !stale {
                Button(intent: RestIntent(seconds: -RestIntent.step)) {
                    raisedPill("−\(RestIntent.step)s", primary: false)
                }
                Button(intent: RestIntent(seconds: RestIntent.step)) {
                    raisedPill("+\(RestIntent.step)s", primary: false)
                }
            }
            Button(intent: RestIntent(seconds: 0)) {
                raisedPill(stale ? "Done" : "Skip", primary: true)
            }
        }
        .buttonStyle(.plain)
    }

    private func raisedPill(_ title: String, primary: Bool) -> some View {
        Text(title)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(primary ? WidgetPalette.onGreen : WidgetPalette.text)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: primary
                                ? [WidgetPalette.greenTop, WidgetPalette.greenBot]
                                : [WidgetPalette.ctrlTop, WidgetPalette.ctrlBot],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                primary ? Color.white.opacity(0.22) : WidgetPalette.hairline,
                                lineWidth: 1
                            )
                    )
            )
    }
}
