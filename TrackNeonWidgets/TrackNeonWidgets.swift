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

private enum WidgetMotion {
    static let step = 0.05
    static let settle = Animation.spring(duration: 0.3, bounce: 0)
    static let spring = Animation.spring(duration: 0.17, bounce: 0.2)
    /// The rest's ring and time leave before the tick and "Go" arrive.
    static let leave = Animation.easeOut(duration: 0.1)
    static var ring: AnyTransition { .asymmetric(insertion: .opacity.animation(settle), removal: .scale(scale: 0.6).combined(with: .opacity).animation(leave)) }
    static var time: AnyTransition { .asymmetric(insertion: .opacity.combined(with: .move(edge: .bottom)).animation(settle), removal: .opacity.animation(leave)) }
    static func pop(after steps: Int) -> AnyTransition {
        AnyTransition.scale(scale: 0.6).combined(with: .opacity).animation(spring.delay(step * Double(steps)))
    }
}

struct RestLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestAttributes.self) { context in
            let resting = isResting(context)
            ZStack {
                LinearGradient(colors: [WidgetPalette.cardTop, WidgetPalette.cardBot], startPoint: .top, endPoint: .bottom)
                RadialGradient(
                    colors: [WidgetPalette.green.opacity(resting ? 0.14 : 0.22), .clear],
                    center: .topTrailing,
                    startRadius: 8,
                    endRadius: 210
                )
                VStack(spacing: WidgetMetrics.stackGap) {
                    HStack(spacing: WidgetMetrics.rowGap) {
                        statusRing(state: context.state, resting: resting, wellSize: WidgetMetrics.wellLarge, ringSize: WidgetMetrics.ringLarge, checkSize: WidgetMetrics.checkLarge)

                        VStack(alignment: .leading, spacing: WidgetMetrics.microGap) {
                            HStack(spacing: WidgetMetrics.tightGap) {
                                if resting {
                                    Text("REST")
                                        .font(.system(size: WidgetMetrics.badgeFont, weight: .bold))
                                        .tracking(0.8)
                                        .foregroundStyle(WidgetPalette.green)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, WidgetMetrics.microGap)
                                        .background(Capsule().fill(WidgetPalette.green.opacity(0.15)))
                                }
                                setCount(context.state, size: WidgetMetrics.metaFont)
                            }
                            Text(context.attributes.workout)
                                .font(.system(size: WidgetMetrics.titleFont, weight: .bold))
                                .foregroundStyle(WidgetPalette.text)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)
                        trailingReadout(state: context.state, resting: resting, timerSize: WidgetMetrics.timerFont, goSize: WidgetMetrics.goFont)
                    }

                    controlsRow(context.state, resting: resting)
                }
                .padding(.horizontal, WidgetMetrics.padH)
                .padding(.vertical, WidgetMetrics.padV)
            }
            .widgetURL(link(context.state, resting: resting))
            .activityBackgroundTint(WidgetPalette.bg)
            .activitySystemActionForegroundColor(WidgetPalette.green)
        } dynamicIsland: { context in
            let resting = isResting(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 10) {
                        statusRing(state: context.state, resting: resting, wellSize: WidgetMetrics.wellCompact, ringSize: WidgetMetrics.ringCompact, checkSize: WidgetMetrics.checkCompact)
                        VStack(alignment: .leading, spacing: 1) {
                            let hasCount = (context.state.setsPlanned ?? 0) > 0
                            if resting {
                                Text("Rest")
                                    .font(.system(size: WidgetMetrics.bodyFont, weight: .bold))
                                    .foregroundStyle(WidgetPalette.text)
                                    .lineLimit(1)
                            }
                            if hasCount {
                                setCount(context.state, size: WidgetMetrics.metaFont)
                            }
                            if !resting || !hasCount {
                                Text(context.attributes.workout)
                                    .font(.system(size: resting ? WidgetMetrics.metaFont : WidgetMetrics.bodyFont, weight: resting ? .medium : .bold))
                                    .foregroundStyle(resting ? WidgetPalette.muted : WidgetPalette.text)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.leading, 4)
                    .frame(maxHeight: .infinity)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    trailingReadout(state: context.state, resting: resting, timerSize: 32, goSize: 28)
                        .padding(.trailing, 4)
                        .frame(maxHeight: .infinity)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    controlsRow(context.state, resting: resting)
                        .padding(.horizontal, 4)
                        .padding(.top, 8)
                }
            } compactLeading: {
                if resting {
                    ProgressView(timerInterval: safeRange(context.state), countsDown: true) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .progressViewStyle(.circular)
                    .tint(WidgetPalette.green)
                    .frame(width: 19, height: 19)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(WidgetPalette.green)
                }
            } compactTrailing: {
                if resting {
                    Text(timerInterval: remainingRange(context.state), countsDown: true)
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(WidgetPalette.green)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 46)
                        .contentTransition(.numericText(countsDown: true))
                } else {
                    Text("Go")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(WidgetPalette.green)
                }
            } minimal: {
                if resting {
                    ProgressView(timerInterval: safeRange(context.state), countsDown: true) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .progressViewStyle(.circular)
                    .tint(WidgetPalette.green)
                    .frame(width: 19, height: 19)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(WidgetPalette.green)
                }
            }
            .keylineTint(WidgetPalette.green)
        }
    }

    /// Triple-guarded rest check so an expired timer never renders `0:00` once `until` has passed or iOS marks it stale.
    private func isResting(_ context: ActivityViewContext<RestAttributes>) -> Bool {
        context.state.resting && !context.isStale && context.state.until > Date.now
    }

    @ViewBuilder
    private func statusRing(state: RestAttributes.ContentState, resting: Bool, wellSize: CGFloat, ringSize: CGFloat, checkSize: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(WidgetPalette.well)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
                .frame(width: wellSize, height: wellSize)
            if resting {
                ProgressView(timerInterval: safeRange(state), countsDown: true) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .progressViewStyle(.circular)
                .tint(WidgetPalette.green)
                .frame(width: ringSize, height: ringSize)
                .transition(WidgetMotion.ring)
            } else {
                Image(systemName: "checkmark")
                    .font(.system(size: checkSize, weight: .bold))
                    .foregroundStyle(WidgetPalette.green)
                    .transition(WidgetMotion.pop(after: 2))
            }
        }
    }

    private func trailingReadout(state: RestAttributes.ContentState, resting: Bool, timerSize: CGFloat, goSize: CGFloat) -> some View {
        ZStack(alignment: .trailing) {
            if resting {
                Text(timerInterval: remainingRange(state), countsDown: true)
                    .font(.system(size: timerSize, weight: .bold).monospacedDigit())
                    .foregroundStyle(WidgetPalette.text)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1)
                    .contentTransition(.numericText(countsDown: true))
                    .transition(WidgetMotion.time)
            } else {
                Text("Go")
                    .font(.system(size: goSize, weight: .bold))
                    .foregroundStyle(WidgetPalette.green)
                    .transition(WidgetMotion.pop(after: 2))
            }
        }
    }

    @ViewBuilder
    private func setCount(_ state: RestAttributes.ContentState, size: CGFloat) -> some View {
        if let done = state.setsDone, let planned = state.setsPlanned, planned > 0 {
            Text("\(done)/\(planned) sets")
                .font(.system(size: size, weight: .semibold).monospacedDigit())
                .foregroundStyle(WidgetPalette.muted)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .contentTransition(.numericText(value: Double(done)))
        }
    }

    private func safeRange(_ state: RestAttributes.ContentState) -> ClosedRange<Date> {
        min(state.startedAt, state.until)...max(state.startedAt, state.until)
    }

    private func remainingRange(_ state: RestAttributes.ContentState) -> ClosedRange<Date> {
        let now = Date.now
        return now...max(now, state.until)
    }

    /// Always one row, so the card keeps its height: when the rest ends, Skip grows over the other two into the next step.
    private func controlsRow(_ state: RestAttributes.ContentState, resting: Bool) -> some View {
        HStack(spacing: 8) {
            if resting {
                Button(intent: RestIntent(seconds: -RestIntent.step)) {
                    raisedPill("−\(RestIntent.step)s", primary: false)
                }
                .transition(.opacity.animation(WidgetMotion.leave))
                Button(intent: RestIntent(seconds: RestIntent.step)) {
                    raisedPill("+\(RestIntent.step)s", primary: false)
                }
                .transition(.opacity.animation(WidgetMotion.leave))
            }
            if resting || state.canLog {
                mainButton(state, resting: resting)
            } else if let url = link(state, resting: resting) {
                Link(destination: url) {
                    raisedPill(state.isFinished ? "Finish workout" : "Open workout", primary: true)
                }
            }
        }
        .buttonStyle(.plain)
        .animation(WidgetMotion.settle, value: resting)
    }

    /// Skip and Log are the same button to SwiftUI, so one becomes the other instead of being swapped.
    private func mainButton(_ state: RestAttributes.ContentState, resting: Bool) -> some View {
        let pill = raisedPill(resting ? "Skip" : "Log \(state.nextSetLabel ?? "")", primary: !resting)
        return resting
            ? Button(intent: RestIntent(seconds: 0)) { pill }
            : Button(intent: LogNextSetIntent(exercise: state.nextExercise)) { pill }
    }

    /// Where a tap on the card goes when there is no set to log: the app's Finish question, or the workout.
    private func link(_ state: RestAttributes.ContentState, resting: Bool) -> URL? {
        guard !resting, !state.canLog else { return nil }
        return state.isFinished ? WorkoutLink.finish : WorkoutLink.open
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
            )
            .overlay(
                Capsule()
                    .strokeBorder(primary ? Color.white.opacity(0.28) : WidgetPalette.hairline, lineWidth: 1)
            )
    }
}
