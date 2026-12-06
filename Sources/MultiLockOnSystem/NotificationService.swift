import AppKit
import Foundation
import UserNotifications

/// Non-blocking native macOS notification delivery for batch completion and rate-limit pauses.
/// Safely guards `Bundle.main.bundleIdentifier != nil` so `swift test` never crashes, never blocks
/// on permission sheets, and gracefully falls back to Dock attention bounce (`NSApp.requestUserAttention`)
/// when notification authorization is denied or reset across ad-hoc macOS 26 rebuilds.
@MainActor
@Observable
final class NotificationService {
    static let shared = NotificationService()

    private static let enabledKey = "notifications.enabled"

    var notificationsEnabled: Bool {
        didSet {
            if !Store.isOverridden {
                UserDefaults.standard.set(notificationsEnabled, forKey: Self.enabledKey)
            }
        }
    }

    /// Last notification title/body posted (also readable in automated self-tests without firing OS banners).
    var lastPostedSummary: String? = nil

    private init() {
        if UserDefaults.standard.object(forKey: Self.enabledKey) != nil {
            self.notificationsEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        } else {
            self.notificationsEnabled = true
        }
    }

    func notifyBatchCompleted(completedCount: Int, failedCount: Int) {
        let title = failedCount == 0 ? "Batch Extraction Complete" : "Batch Extraction Finished with Issues"
        let body: String
        if failedCount == 0 {
            body = "Finished \(completedCount) \(completedCount == 1 ? "job" : "jobs") cleanly."
        } else {
            body = "Completed \(completedCount), \(failedCount) failed — check Capture & Queue for inline Retry."
        }
        post(identifier: "batch-complete-\(UUID().uuidString)", title: title, body: body)
    }

    func notifyRateLimitPaused(jobTitle: String, detail: String) {
        post(
            identifier: "rate-limit-\(UUID().uuidString)",
            title: "Extraction Paused (Rate Limit)",
            body: "\(jobTitle): \(detail)"
        )
    }

    func post(identifier: String, title: String, body: String) {
        guard notificationsEnabled else { return }
        lastPostedSummary = "\(title) — \(body)"

        // Never access UNUserNotificationCenter inside `swift test` (no app bundle) or isolated test runs.
        guard Bundle.main.bundleIdentifier != nil, !Store.isOverridden else {
            return
        }

        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)

            switch settings.authorizationStatus {
            case .authorized, .provisional:
                do {
                    try await center.add(request)
                } catch {
                    NSApp.requestUserAttention(.informationalRequest)
                }
            case .notDetermined:
                let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
                if granted {
                    try? await center.add(request)
                } else {
                    NSApp.requestUserAttention(.informationalRequest)
                }
            case .denied, .ephemeral:
                NSApp.requestUserAttention(.informationalRequest)
            @unknown default:
                NSApp.requestUserAttention(.informationalRequest)
            }
        }
    }
}
