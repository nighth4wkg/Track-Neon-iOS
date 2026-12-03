import ActivityKit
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
    static let well    = Color(red: 0x0E / 255.0, green: 0x10 / 255.0, blue: 0x13 / 255.0)
    static let green   = Color(red: 0x48 / 255.0, green: 0xE5 / 255.0, blue: 0x8D / 255.0)
    static let text    = Color(red: 0xF7 / 255.0, green: 0xF8 / 255.0, blue: 0xF6 / 255.0)
    static let muted   = Color(red: 0xA9 / 255.0, green: 0xB0 / 255.0, blue: 0xB6 / 255.0)
}

struct RestLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestAttributes.self) { context in
            // Lock Screen / Notification Center banner in Track's raised card theme
            ZStack {
                LinearGradient(colors: [WidgetPalette.cardTop, WidgetPalette.cardBot], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [WidgetPalette.green.opacity(0.16), .clear], center: .topLeading, startRadius: 4, endRadius: 180)
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(WidgetPalette.well)
                            .frame(width: 44, height: 44)
                        Image(systemName: "dumbbell.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(WidgetPalette.green)
                            .rotationEffect(.degrees(-45))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.workout)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(WidgetPalette.text)
                            .lineLimit(1)
                        Text(context.state.resting ? "Rest timer" : "Ready for next set")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(context.state.resting ? WidgetPalette.muted : WidgetPalette.green)
                    }
                    Spacer(minLength: 8)
                    if context.state.resting {
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(timerInterval: context.state.startedAt...context.state.until, countsDown: true)
                                .font(.system(size: 24, weight: .bold).monospacedDigit())
                                .foregroundStyle(WidgetPalette.text)
                                .multilineTextAlignment(.trailing)
                            ProgressView(timerInterval: context.state.startedAt...context.state.until, countsDown: true) {
                                EmptyView()
                            } currentValueLabel: {
                                EmptyView()
                            }
                            .tint(WidgetPalette.green)
                            .frame(width: 84)
                        }
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(WidgetPalette.green)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .activityBackgroundTint(WidgetPalette.bg)
            .activitySystemActionForegroundColor(WidgetPalette.green)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        Image(systemName: "dumbbell.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(WidgetPalette.green)
                            .rotationEffect(.degrees(-45))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(context.attributes.workout)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(WidgetPalette.text)
                                .lineLimit(1)
                            Text(context.state.resting ? "Rest" : "Ready")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(context.state.resting ? WidgetPalette.muted : WidgetPalette.green)
                        }
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.resting {
                        Text(timerInterval: context.state.startedAt...context.state.until, countsDown: true)
                            .font(.system(size: 22, weight: .bold).monospacedDigit())
                            .foregroundStyle(WidgetPalette.green)
                            .multilineTextAlignment(.trailing)
                            .padding(.trailing, 4)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(WidgetPalette.green)
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if context.state.resting {
                        ProgressView(timerInterval: context.state.startedAt...context.state.until, countsDown: true) {
                            EmptyView()
                        } currentValueLabel: {
                            EmptyView()
                        }
                        .tint(WidgetPalette.green)
                        .padding(.horizontal, 8)
                        .padding(.top, 4)
                    }
                }
            } compactLeading: {
                Image(systemName: "dumbbell.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(WidgetPalette.green)
                    .rotationEffect(.degrees(-45))
            } compactTrailing: {
                if context.state.resting {
                    Text(timerInterval: context.state.startedAt...context.state.until, countsDown: true)
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(WidgetPalette.green)
                        .frame(maxWidth: 48)
                } else {
                    Text("Ready")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(WidgetPalette.green)
                }
            } minimal: {
                Image(systemName: "dumbbell.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(WidgetPalette.green)
                    .rotationEffect(.degrees(-45))
            }
            .keylineTint(WidgetPalette.green)
        }
    }
}
