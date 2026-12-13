import Foundation
import UserNotifications

/// Schedules a time-sensitive local notification when the rest timer finishes so it alerts even when locked.
@MainActor
enum RestAlert {
    private static let id = "track.neon.rest"
    private static var generation = 0

    static func schedule(untilMs: Int64) {
        if TrackStore.shared.isDemoMode { return }
        generation += 1
        let gen = generation
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let status = settings.authorizationStatus
            Task { @MainActor in
                guard generation == gen else { return }
                if status == .notDetermined {
                    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                        Task { @MainActor in
                            guard granted, generation == gen else { return }
                            addRequest(untilMs: untilMs, center: center)
                        }
                    }
                    return
                }
                guard [.authorized, .provisional, .ephemeral].contains(status) else { return }
                addRequest(untilMs: untilMs, center: center)
            }
        }
    }

    private static func addRequest(untilMs: Int64, center: UNUserNotificationCenter) {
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

    static func cancel() {
        if TrackStore.shared.isDemoMode { return }
        generation += 1
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
}
