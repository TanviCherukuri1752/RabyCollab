import Foundation
import UserNotifications

/// Thin wrapper over local notifications, used to nudge a walker who seems to
/// have stopped moving ("are you still walking?").
enum Notifier {
    /// Ask once for permission to show local notifications.
    static func requestAuthorization() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func stillWalkingPrompt() {
        let content = UNMutableNotificationContent()
        content.title = "Still walking?"
        content.body = "You haven't moved in a while. Tap Finish if your walk is done, or keep going!"
        content.sound = .default
        // Fire almost immediately; the tracker decides when to call this.
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(identifier: "still-walking", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }
}
