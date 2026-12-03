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
    static let bg       = Color(red: 0x12 / 255.0, green: 0x14 / 255.0, blue: 0x18 / 255.0)
    static let cardTop  = Color(red: 0x22 / 255.0, green: 0x25 / 255.0, blue: 0x2B / 255.0)
    static let cardBot  = Color(red: 0x1A / 255.0, green: 0x1D / 255.0, blue: 0x22 / 255.0)
    static let ctrlTop  = Color(red: 0x33 / 255.0, green: 0x38 / 255.0, blue: 0x40 / 255.0)
    static let ctrlBot  = Color(red: 0x26 / 255.0, green: 0x2A / 255.0, blue: 0x31 / 255.0)
    static let greenTop = Color(red: 0x5A / 255.0, green: 0xEE / 255.0, blue: 0x9A / 255.0)
    static let greenBot = Color(red: 0x44 / 255.0, green: 0xDC / 255.0, blue: 0x87 / 255.0)
    static let onGreen  = Color(red: 0x0B / 255.0, green: 0x2A / 255.0, blue: 0x18 / 255.0)
    static let well     = Color(red: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x13 / 255.0)
    static let green    = Color(red: 0x48 / 255.0, green: 0xE5 / 255.0, blue: 0x8D / 255.0)
    static let text     = Color(red: 0xF7 / 255.0, green: 0xF8 / 255.0, blue: 0xF6 / 255.0)
    static let muted    = Color(red: 0xA9 / 255.0, green: 0xB0 / 255.0, blue: 0xB6 / 255.0)
    static let hairline = Color.white.opacity(0.11)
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
                            } else {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(WidgetPalette.green)
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(activeRest ? "REST" : "READY")
                                    .font(.system(size: 11, weight: .bold))
                                    .tracking(0.8)
                                    .foregroundStyle(WidgetPalette.green)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(WidgetPalette.green.opacity(0.15)))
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
                        } else {
                            Text("Go")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(WidgetPalette.green)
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
                            } else {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(WidgetPalette.green)
                            }
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(activeRest ? "Rest" : "Ready")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(activeRest ? WidgetPalette.text : WidgetPalette.green)
                                .lineLimit(1)
                            Text(context.attributes.workout)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(WidgetPalette.muted)
                                .lineLimit(1)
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
                        } else {
                            Text("Go")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(WidgetPalette.green)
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
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(WidgetPalette.green)
                }
            } compactTrailing: {
                if activeRest {
                    Text(timerInterval: remainingRange(context.state), countsDown: true)
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(WidgetPalette.green)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 46)
                } else {
                    Text("Go")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(WidgetPalette.green)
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
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(WidgetPalette.green)
                }
            }
            .keylineTint(WidgetPalette.green)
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
