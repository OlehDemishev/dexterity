import Foundation
import UserNotifications

/// Whether macOS lets Dexterity send notifications.
enum NotificationPermission {
    case notAsked, allowed, denied
}

/// The notifications of "Mac load" (#172). Answers come on the main thread. The default (`NoNotifications`) asks and sends
/// nothing, so no check ever touches macOS; only the app itself makes a `UserNotificationSender`.
protocol NotificationSending: AnyObject {
    /// What macOS says now; never asks the user.
    func permission(_ done: @escaping (NotificationPermission) -> Void)
    /// Asks the user, if macOS has not yet.
    func request(_ done: @escaping (NotificationPermission) -> Void)
    func send(id: String, title: String, body: String)
}

final class NoNotifications: NotificationSending {
    func permission(_ done: @escaping (NotificationPermission) -> Void) { done(.notAsked) }
    func request(_ done: @escaping (NotificationPermission) -> Void) { done(.notAsked) }
    func send(id: String, title: String, body: String) {}
}

/// macOS's notification center. It is asked for only when one of the calls comes: nothing happens at launch.
final class UserNotificationSender: NSObject, NotificationSending, UNUserNotificationCenterDelegate {
    private lazy var center: UNUserNotificationCenter = {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        return center
    }()

    func permission(_ done: @escaping (NotificationPermission) -> Void) {
        center.getNotificationSettings { settings in
            let answer: NotificationPermission
            switch settings.authorizationStatus {
            case .notDetermined: answer = .notAsked
            case .denied: answer = .denied
            default: answer = .allowed
            }
            DispatchQueue.main.async { done(answer) }
        }
    }

    func request(_ done: @escaping (NotificationPermission) -> Void) {
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async { done(granted ? .allowed : .denied) }
        }
    }

    func send(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        // The same id again replaces the one before.
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    /// Shown also while one of Dexterity's windows is in front.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}
