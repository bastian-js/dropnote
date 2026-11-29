import Foundation
import AppKit
import Combine
import UserNotifications

/// Owns every local notification DropNote shows, and what their buttons do.
///
/// * **Expired note** — "Restore" brings it back out of Recently Deleted;
///   clicking the banner opens Recently Deleted.
/// * **Todo due** — fires on the due day at the configured hour, with "Done" and
///   "Tomorrow" buttons. Reminders are rebuilt from the todo list whenever it
///   (or the reminder setting) changes, so there's no separate state to drift.
/// * **Recovered from backup** — informational, see `DataFileGuard`.
final class NotificationCoordinator: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationCoordinator()

    static let expiredNoteCategory = "NOTE_EXPIRED"
    static let todoReminderCategory = "TODO_REMINDER"
    static let noteIDKey = "noteID"
    static let todoIDKey = "todoID"

    private static let restoreNoteAction = "RESTORE_NOTE"
    private static let todoDoneAction = "TODO_DONE"
    private static let todoTomorrowAction = "TODO_TOMORROW"
    private static let todoRequestPrefix = "todo-"
    /// macOS keeps at most 64 pending requests per app; stay well below.
    private static let maxScheduledReminders = 50

    private struct ReminderConfig: Equatable {
        var enabled: Bool
        var hour: Int
    }

    private var cancellables = Set<AnyCancellable>()
    private var started = false

    private override init() {
        super.init()
    }

    func start() {
        guard !started else { return }
        started = true

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.expiredNoteCategory,
                actions: [UNNotificationAction(identifier: Self.restoreNoteAction, title: "Restore")],
                intentIdentifiers: []
            ),
            UNNotificationCategory(
                identifier: Self.todoReminderCategory,
                actions: [
                    UNNotificationAction(identifier: Self.todoDoneAction, title: "Done"),
                    UNNotificationAction(identifier: Self.todoTomorrowAction, title: "Tomorrow")
                ],
                intentIdentifiers: []
            )
        ])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }

        let config = SettingsService.shared.$settings
            .map { ReminderConfig(enabled: $0.todoRemindersEnabled, hour: $0.todoReminderHour) }
            .removeDuplicates()

        TodoFileService.shared.$todos
            .combineLatest(config)
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] todos, config in
                self?.rescheduleTodoReminders(todos: todos, config: config)
            }
            .store(in: &cancellables)
    }

    // MARK: - Todo Reminders

    private func rescheduleTodoReminders(todos: [TodoItem], config: ReminderConfig) {
        let center = UNUserNotificationCenter.current()
        let now = Date()
        let calendar = Calendar.current
        let hour = min(max(config.hour, 0), 23)

        // Work out the new set on the main thread, from a consistent snapshot.
        var requests: [(fire: Date, request: UNNotificationRequest)] = []
        if config.enabled {
            for todo in todos where !todo.isCompleted {
                guard let due = todo.dueDate else { continue }
                var components = calendar.dateComponents([.year, .month, .day], from: due)
                components.hour = hour
                components.minute = 0
                guard let fire = calendar.date(from: components), fire > now else { continue }

                let content = UNMutableNotificationContent()
                content.title = "Due today"
                content.body = todo.title
                content.sound = .default
                content.categoryIdentifier = Self.todoReminderCategory
                content.userInfo = [Self.todoIDKey: todo.id.uuidString]

                let request = UNNotificationRequest(
                    identifier: Self.todoRequestPrefix + todo.id.uuidString,
                    content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                )
                requests.append((fire, request))
            }
        }
        let upcoming = requests
            .sorted { $0.fire < $1.fire }
            .prefix(Self.maxScheduledReminders)
            .map(\.request)

        center.getPendingNotificationRequests { pending in
            let stale = pending.map(\.identifier).filter { $0.hasPrefix(Self.todoRequestPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            upcoming.forEach { center.add($0) }
        }
    }

    // MARK: - Recovery Notice

    /// Tells the user a damaged data file was replaced by a backup. Safe to call
    /// from any thread.
    func notifyRecoveredFromBackup(what: String, backupDate: Date) {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none

        let content = UNMutableNotificationContent()
        content.title = "DropNote restored your \(what)"
        content.body = "The saved file couldn't be read, so the backup from \(formatter.string(from: backupDate)) was restored. The damaged file was kept next to it."
        content.sound = .default

        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "recovered-\(what)-\(UUID().uuidString)",
            content: content,
            trigger: nil
        ))
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// DropNote is often the active app while it sits in the menu bar; show
    /// banners anyway instead of swallowing them.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let content = response.notification.request.content
        let info = content.userInfo
        let action = response.actionIdentifier
        let category = content.categoryIdentifier

        DispatchQueue.main.async {
            defer { completionHandler() }

            switch action {
            case Self.restoreNoteAction:
                guard let id = Self.uuid(info[Self.noteIDKey]) else { return }
                NotesStore.shared.whenLoaded { NotesStore.shared.restore(id: id) }

            case Self.todoDoneAction:
                guard let id = Self.uuid(info[Self.todoIDKey]) else { return }
                TodoFileService.shared.update(id: id) { $0.isCompleted = true }

            case Self.todoTomorrowAction:
                guard let id = Self.uuid(info[Self.todoIDKey]) else { return }
                let calendar = Calendar.current
                let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))
                TodoFileService.shared.update(id: id) { $0.dueDate = tomorrow }

            case UNNotificationDefaultActionIdentifier:
                if category == Self.expiredNoteCategory {
                    FullWindowController.shared.show(selecting: .trash)
                } else if category == Self.todoReminderCategory {
                    AppDelegate.shared?.showPopover(tab: .todos)
                }

            default:
                break
            }
        }
    }

    private static func uuid(_ value: Any?) -> UUID? {
        (value as? String).flatMap(UUID.init(uuidString:))
    }
}
