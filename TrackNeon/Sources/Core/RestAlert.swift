import Foundation
import UserNotifications

/// Schedules a time-sensitive local notification when the rest timer finishes so it alerts even when locked.
enum RestAlert {
    private static let id = "track.neon.rest"

    static func schedule(untilMs: Int64) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            if settings.authorizationStatus == .notDetermined {
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { schedule(untilMs: untilMs) }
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

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
}
