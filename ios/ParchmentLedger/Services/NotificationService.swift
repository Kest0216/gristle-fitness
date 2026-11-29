// MARK: - Local Notification Service (Roast Mode Alerts)
//
// Manages UNUserNotificationCenter permissions and scheduling for opt-in Roast Mode alerts
// (such as multi-day nutrient streaks, oversized meals, and workout hiatus reminders).

import Foundation
@preconcurrency import UserNotifications

@MainActor
final class NotificationService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()

    private let identifierPrefix = "gristle.roast."

    @Published var authorizationStatus: UNAuthorizationStatus = .notDetermined

    private override init() {
        super.init()
    }

    func configure() {
        UNUserNotificationCenter.current().delegate = self
        refreshAuthorizationStatus()
    }

    func refreshAuthorizationStatus() {
        Task { @MainActor [weak self] in
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            self?.authorizationStatus = settings.authorizationStatus
        }
    }

    func requestPermission() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            refreshAuthorizationStatus()
            return granted
        } catch {
            refreshAuthorizationStatus()
            return false
        }
    }

    func scheduleRoastNotification(id: String, title: String, body: String, delaySeconds: TimeInterval) {
        let prefix = identifierPrefix
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            let allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            guard allowed else { return }

            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default

            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(5, delaySeconds), repeats: false)
            let req = UNNotificationRequest(
                identifier: "\(prefix)\(id)",
                content: content,
                trigger: trigger
            )
            try? await center.add(req)
        }
    }

    func cancelAllRoastNotifications() {
        let prefix = identifierPrefix
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let requests = await center.pendingNotificationRequests()
            let pendingIds = requests.map(\.identifier).filter { $0.hasPrefix(prefix) }
            if !pendingIds.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: pendingIds)
            }
            let delivered = await center.deliveredNotifications()
            let deliveredIds = delivered.map(\.request.identifier).filter { $0.hasPrefix(prefix) }
            if !deliveredIds.isEmpty {
                center.removeDeliveredNotifications(withIdentifiers: deliveredIds)
            }
        }
    }

    func cancelWorkoutHiatusNotifications() {
        let hiatusPrefix = "\(identifierPrefix)workout_hiatus"
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let requests = await center.pendingNotificationRequests()
            let ids = requests.map(\.identifier).filter { $0.hasPrefix(hiatusPrefix) }
            if !ids.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: ids)
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
