import SwiftUI
import UserNotifications

struct OfficeReminder: Equatable, Sendable {
    let day: CalendarDay
    let fireDate: Date
    let clothes: String
    var needsRepair = false
    var needsCare = false

    static let idPrefix = "wearthis.office."
    static let dayKey = "officeDay"
    private static let careKey = "careWarning"

    var id: String { Self.idPrefix + day.id }

    static func upcoming(
        plan: [PlannedLook], wardrobe: [Garment], schedule: OfficeSchedule, now: Date = Date()
    ) -> [OfficeReminder] {
        let reminders = plan.compactMap { look -> OfficeReminder? in
            let outfit = look.selection.outfit
            let garments = outfit.garments(in: wardrobe)
            let needsCare = garments.contains { !$0.careBlockers.isEmpty }
            guard outfit.occasion == .office || needsCare else { return nil }
            let planned = look.day.time(hour: schedule.hour, minute: schedule.minute)
            guard planned > now else { return nil }
            var fireDate = planned
            if needsCare {
                // There is no per-look hour. Reuse the configured Plan time;
                // aim for the evening before, then one hour before when still possible.
                let eve = look.day.adding(-1).time(hour: 18, minute: 0)
                let oneHourBefore = planned.addingTimeInterval(-3600)
                if eve > now && eve < planned { fireDate = eve }
                else if oneHourBefore > now { fireDate = oneHourBefore }
                else {
                    let nextMinute = CalendarDay.calendar.nextDate(after: now, matching: DateComponents(second: 0),
                                                                   matchingPolicy: .nextTime) ?? planned
                    fireDate = min(planned, nextMinute)
                }
            }
            return OfficeReminder(
                day: look.day, fireDate: fireDate,
                clothes: garments.map(\.title).joined(separator: " · "),
                needsRepair: !outfit.isComplete(in: wardrobe),
                needsCare: needsCare
            )
        }.sorted { $0.fireDate == $1.fireDate ? $0.day < $1.day : $0.fireDate < $1.fireDate }
        return Array(reminders.prefix(48))
    }

    /// The request retains the existing calendar routing and stable per-date
    /// identity, including when a care notice replaces the normal reminder.
    static func isCareWarning(_ request: UNNotificationRequest) -> Bool {
        request.content.userInfo[careKey] as? Bool == true
    }

    func request() -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = needsCare ? "Pregătește ținuta planificată"
            : needsRepair ? "Ajustează ținuta de birou" : "Ținuta ta de birou"
        content.body = needsCare ? "O piesă nu e gata de purtat. Vezi în Plan ce trebuie făcut sau caută o alternativă."
            : needsRepair ? "Deschide planul pentru a înlocui piesele indisponibile." : clothes
        content.sound = .default
        content.userInfo = [Self.dayKey: day.id, Self.careKey: needsCare]
        let components = CalendarDay.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        return UNNotificationRequest(
            identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        )
    }
}

@MainActor
@Observable
final class OfficeReminders {
    private(set) var permission: UNAuthorizationStatus = .notDetermined
    private(set) var scheduledCount = 0
    private(set) var schedulingFailed = false
    @ObservationIgnored private var queuedUpdate: Task<Void, Never>?
    @ObservationIgnored private var deliveredCareDates: Set<String> = []
    private let center = UNUserNotificationCenter.current()

    func update(
        plan: [PlannedLook], wardrobe: [Garment], schedule: OfficeSchedule, askPermission: Bool = false
    ) {
        let upcoming = OfficeReminder.upcoming(plan: plan, wardrobe: wardrobe, schedule: schedule)
        let prior = queuedUpdate
        queuedUpdate = Task { [weak self] in
            await prior?.value
            await self?.reconcile(upcoming, askPermission: askPermission)
        }
    }

    private func reconcile(_ reminders: [OfficeReminder], askPermission: Bool) async {
        permission = await center.notificationSettings().authorizationStatus
        if permission == .notDetermined, askPermission {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            permission = await center.notificationSettings().authorizationStatus
        }

        let requests = await center.pendingNotificationRequests().filter {
            $0.identifier.hasPrefix(OfficeReminder.idPrefix)
        }
        let allowed = permission == .authorized || permission == .provisional || permission == .ephemeral
        if allowed {
            let delivered = await center.deliveredNotifications().map(\.request)
            deliveredCareDates.formUnion(delivered.filter(OfficeReminder.isCareWarning).map(\.identifier))
            deliveredCareDates.formIntersection(reminders.filter(\.needsCare).map(\.id))
        }
        let wanted = allowed ? reminders.filter {
            $0.fireDate > Date() && (!$0.needsCare || !deliveredCareDates.contains($0.id))
        } : []
        let ids = Set(wanted.map(\.id))
        let stale = requests.filter { !ids.contains($0.identifier) }.map(\.identifier)
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
        let current = Dictionary(uniqueKeysWithValues: requests.map { ($0.identifier, $0) })
        var submitted = 0
        var failed = false
        for reminder in wanted {
            let replacement = reminder.request()
            let existing = current[reminder.id]
            if existing?.content.title == replacement.content.title,
               existing?.content.body == replacement.content.body,
               (existing?.trigger as? UNCalendarNotificationTrigger)?.dateComponents
                == (replacement.trigger as? UNCalendarNotificationTrigger)?.dateComponents {
                submitted += 1
                continue
            }
            do {
                try await center.add(replacement)
                submitted += 1
            } catch {
                center.removePendingNotificationRequests(withIdentifiers: [reminder.id])
                failed = true
            }
        }
        scheduledCount = submitted
        schedulingFailed = failed
    }
}

@MainActor
final class WearThisDelegate: NSObject, UIApplicationDelegate, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var openDay: String?

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let day = response.notification.request.content.userInfo[OfficeReminder.dayKey] as? String
        Task { @MainActor in
            openDay = day
            // UIKit also finishes restoring the scene from this completion.
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
