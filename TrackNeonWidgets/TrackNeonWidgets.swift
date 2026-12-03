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
    static let bg      = Color(red: 0x12 / 255.0, green: 0x14 / 255.0, blue: 0x18 / 255.0)
    static let cardTop = Color(red: 0x22 / 255.0, green: 0x25 / 255.0, blue: 0x2B / 255.0)
    static let cardBot = Color(red: 0x1C / 255.0, green: 0x1F / 255.0, blue: 0x24 / 255.0)
    static let ctrlTop = Color(red: 0x30 / 255.0, green: 0x34 / 255.0, blue: 0x3B / 255.0)
    static let well    = Color(red: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x13 / 255.0)
    static let green   = Color(red: 0x48 / 255.0, green: 0xE5 / 255.0, blue: 0x8D / 255.0)
    static let text    = Color(red: 0xF7 / 255.0, green: 0xF8 / 255.0, blue: 0xF6 / 255.0)
    static let muted   = Color(red: 0xA9 / 255.0, green: 0xB0 / 255.0, blue: 0xB6 / 255.0)
}

struct RestLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestAttributes.self) { context in
            let activeRest = isResting(context)
            // Lock Screen / Notification Center banner in Track's raised card theme + interactive −15s / +15s / Skip
            ZStack {
                LinearGradient(colors: [WidgetPalette.cardTop, WidgetPalette.cardBot], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [WidgetPalette.green.opacity(0.16), .clear], center: .topLeading, startRadius: 4, endRadius: 180)
                VStack(spacing: 12) {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(WidgetPalette.well)
                                .frame(width: 44, height: 44)
                            if activeRest {
                                ProgressView(timerInterval: safeRange(context.state), countsDown: true) {
                                    EmptyView()
                                } currentValueLabel: {
                                    EmptyView()
                                }
                                .progressViewStyle(.circular)
                                .tint(WidgetPalette.green)
                                .frame(width: 28, height: 28)
                            } else {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(WidgetPalette.green)
                            }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(context.attributes.workout)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(WidgetPalette.text)
                                .lineLimit(1)
                            Text(activeRest ? "Rest timer" : "Ready for next set")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(activeRest ? WidgetPalette.muted : WidgetPalette.green)
                        }
                        Spacer(minLength: 8)
                        if activeRest {
                            Text(timerInterval: remainingRange(context.state), countsDown: true)
                                .font(.system(size: 28, weight: .bold).monospacedDigit())
                                .foregroundStyle(WidgetPalette.text)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(1)
                        } else {
                            Text("Go")
                                .font(.system(size: 26, weight: .bold))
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
                    HStack(spacing: 8) {
                        if activeRest {
                            ProgressView(timerInterval: safeRange(context.state), countsDown: true) {
                                EmptyView()
                            } currentValueLabel: {
                                EmptyView()
                            }
                            .progressViewStyle(.circular)
                            .tint(WidgetPalette.green)
                            .frame(width: 28, height: 28)
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(WidgetPalette.green)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(activeRest ? "Rest" : "Ready")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(WidgetPalette.text)
                                .lineLimit(1)
                            Text(context.attributes.workout)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(WidgetPalette.muted)
                                .lineLimit(1)
                        }
                    }
                    .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if activeRest {
                        Text(timerInterval: remainingRange(context.state), countsDown: true)
                            .font(.system(size: 28, weight: .bold).monospacedDigit())
                            .foregroundStyle(WidgetPalette.green)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(1)
                            .padding(.trailing, 6)
                    } else {
                        Text("Go")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(WidgetPalette.green)
                            .padding(.trailing, 6)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if context.state.resting {
                        controlsRow(stale: context.isStale)
                            .padding(.horizontal, 6)
                            .padding(.top, 6)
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
                    .frame(width: 18, height: 18)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .bold))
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
                        .font(.system(size: 12, weight: .bold))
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
                    .frame(width: 18, height: 18)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .bold))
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
                    pillLabel("−\(RestIntent.step)s", primary: false)
                }
                Button(intent: RestIntent(seconds: RestIntent.step)) {
                    pillLabel("+\(RestIntent.step)s", primary: false)
                }
            }
            Button(intent: RestIntent(seconds: 0)) {
                pillLabel(stale ? "Done" : "Skip", primary: true)
            }
        }
        .buttonStyle(.plain)
    }

    private func pillLabel(_ title: String, primary: Bool) -> some View {
        Text(title)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(primary ? WidgetPalette.green : WidgetPalette.text)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(
                Capsule()
                    .fill(primary ? WidgetPalette.green.opacity(0.18) : WidgetPalette.ctrlTop)
            )
    }
}
