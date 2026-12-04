import AlarmKit
import Foundation
import SwiftUI
import UIKit
import UserNotifications

/// Empty: the rest alarm carries no data; the Live Activity reads RestAttributes.
struct RestAlarmData: AlarmMetadata {}

/// Rings when the rest timer finishes, even when locked. An AlarmKit alarm fires on time; its Done
/// runs the Skip intent, so the Live Activity turns to Go. Without alarm access it falls back to a notification.
enum RestAlert {
    private static let id = "track.neon.rest"
    /// One alarm for the rest timer; scheduling again replaces it.
    private static let alarmId = UUID(uuidString: "6E1D2F0A-3B7C-4C11-9E55-7A0B2C4D8E10")!
    nonisolated(unsafe) private static var pending: Task<Void, Never>?

    static func schedule(untilMs: Int64) {
        let fire = Date(timeIntervalSince1970: Double(untilMs) / 1000.0)
        enqueue {
            if await scheduleAlarm(at: fire) {
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
            } else {
                scheduleNotification(untilMs: untilMs)
            }
        }
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
        // Queued behind any schedule still running, so a quick +15s then Skip never leaves an alarm behind.
        enqueue { try? AlarmManager.shared.cancel(id: alarmId) }
    }

    private static func scheduleAlarm(at fire: Date) async -> Bool {
        if isTestRun { return false }
        let manager = AlarmManager.shared
        if manager.authorizationState == .notDetermined {
            _ = try? await manager.requestAuthorization()
        }
        guard manager.authorizationState == .authorized else { return false }
        try? manager.cancel(id: alarmId)
        let alert = AlarmPresentation.Alert(
            title: "Rest’s up",
            stopButton: AlarmButton(text: "Done", textColor: .white, systemImageName: "checkmark"),
            secondaryButton: nil,
            secondaryButtonBehavior: nil
        )
        let attributes = AlarmAttributes<RestAlarmData>(
            presentation: AlarmPresentation(alert: alert, countdown: nil, paused: nil),
            metadata: RestAlarmData(),
            tintColor: Color(uiColor: Tokens.Color.green)
        )
        let configuration = AlarmManager.AlarmConfiguration<RestAlarmData>(
            countdownDuration: nil,
            schedule: .fixed(fire),
            attributes: attributes,
            stopIntent: RestIntent(seconds: 0),
            secondaryIntent: nil
        )
        do {
            _ = try await manager.schedule(id: alarmId, configuration: configuration)
            return true
        } catch {
            return false
        }
    }

    private static func scheduleNotification(untilMs: Int64) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            if settings.authorizationStatus == .notDetermined {
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { scheduleNotification(untilMs: untilMs) }
                }
                return
            }
            guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
            let seconds = max(1, Double(untilMs) / 1000.0 - Date().timeIntervalSince1970)
            let content = UNMutableNotificationContent()
            content.title = "Rest’s up"
            content.body = "Time for your next set."
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
            center.removePendingNotificationRequests(withIdentifiers: [id])
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    /// Unit tests and the screenshot tour never ask for alarm access (a prompt would stall the run).
    private static var isTestRun: Bool {
        let info = ProcessInfo.processInfo
        return info.environment["XCTestConfigurationFilePath"] != nil
            || info.arguments.contains("-demoData") || info.arguments.contains("-emptyData")
    }

    private static func enqueue(_ work: @escaping @Sendable () async -> Void) {
        let prev = pending
        pending = Task.detached(priority: .userInitiated) {
            await prev?.value
            await work()
        }
    }
}
