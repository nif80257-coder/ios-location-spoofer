import Foundation
import SwiftUI
import UserNotifications
import os.log

/// نوع هدف الجدول: ملف تعريف (بدء نقطة ثابتة/حركة) أو مسار محفوظ (تشغيل مسار كامل).
enum ScheduleKind: String, Codable {
    case profile
    case route
}

/// جدول تزييف مجدول: ملف تعريف أو مسار محفوظ + وقت بدء/إيقاف يومي + أيام الأسبوع المفعّلة.
/// startMinutes/stopMinutes = دقائق من منتصف الليل (0-1439)؛ stop ≤ start يعني أن
/// النافذة تعبر منتصف الليل (مثال: 22:00 → 06:00).
struct SpoofSchedule: Codable, Identifiable, Equatable {
    var id = UUID()
    var profileID: UUID
    var startMinutes: Int
    var stopMinutes: Int
    /// أيام الأسبوع المفعّلة بترميز Calendar (1=الأحد … 7=السبت)
    var weekdays: Set<Int>
    var enabled: Bool = true
    /// نوع الهدف (nil = بيانات قديمة: ملف تعريف)
    var kind: ScheduleKind? = nil
    /// المسار المحفوظ الهدف (يُستخدم حين kind == .route)
    var routeID: UUID? = nil

    init(profileID: UUID, startMinutes: Int, stopMinutes: Int, weekdays: Set<Int>, enabled: Bool = true) {
        self.id = UUID()
        self.profileID = profileID
        self.startMinutes = startMinutes
        self.stopMinutes = stopMinutes
        self.weekdays = weekdays
        self.enabled = enabled
    }

    var effectiveKind: ScheduleKind { kind ?? .profile }
}

/// تخزين الجداول: قائمة دائمة في UserDefaults (App-side only).
enum SpoofScheduleStore {
    static let key = "spoofSchedules"

    static func load() -> [SpoofSchedule] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SpoofSchedule].self, from: data)) ?? []
    }

    static func save(_ schedules: [SpoofSchedule]) {
        if let data = try? JSONEncoder().encode(schedules) {
            UserDefaults.standard.set(data, forKey: key)
        }
        SpoofScheduler.shared.syncNotifications(schedules)
    }

    static func add(_ schedule: SpoofSchedule) {
        var all = load()
        all.append(schedule)
        save(all)
        DiagLog.add("[schedule] added: \(schedule.debugSummary)")
    }

    static func update(_ schedule: SpoofSchedule) {
        var all = load()
        guard let idx = all.firstIndex(where: { $0.id == schedule.id }) else { return }
        all[idx] = schedule
        save(all)
        DiagLog.add("[schedule] updated: \(schedule.debugSummary)")
    }

    static func remove(_ schedule: SpoofSchedule) {
        var all = load()
        all.removeAll { $0.id == schedule.id }
        save(all)
        DiagLog.add("[schedule] removed: id=\(schedule.id)")
    }

    static func setEnabled(_ enabled: Bool, for schedule: SpoofSchedule) {
        var updated = schedule
        updated.enabled = enabled
        update(updated)
    }

    /// الملف التعريفي المرتبط بجدول (nil = حُذف الملف — لا بدء حتى يعيد المستخدم الربط).
    static func profile(for schedule: SpoofSchedule) -> SpoofProfile? {
        SpoofProfileStore.load().first { $0.id == schedule.profileID }
    }

    /// المسار المحفوظ المرتبط بجدول من نوع مسار (nil = حُذف المسار).
    static func route(for schedule: SpoofSchedule) -> SavedRoute? {
        guard schedule.effectiveKind == .route, let routeID = schedule.routeID else { return nil }
        return SavedRouteStore.load().first { $0.id == routeID }
    }
}

/// محرك الجدولة: فحص كل 30 ثانية أثناء عمل التطبيق + إشعارات محلية متكررة
/// تنفّذ الإجراء عند النقر عليها بعد قتل التطبيق (iOS لا يسمح بأكثر من ذلك
/// دون background modes). "بدء والجلسة نشطة بالفعل" يتجاهل في MapHomeView.
@MainActor
final class SpoofScheduler: ObservableObject {
    static let shared = SpoofScheduler()

    /// اسم إشعار داخلي: نبضة بدء/إيقاف من المحرك أو من نقر إشعار
    static let fireNotification = Notification.Name("spoofScheduleFired")

    /// معرّف الجدول الذي بدأه المحرك تلقائيًا (يُوقف عند نهاية نافذته فقط)
    private var autoStartedID: UUID?

    private var timer: Timer?

    private init() {}

    // MARK: - التشغيل

    /// يبدأ مؤقت الفحص ويزامن الإشعارات (استدعاء عند فتح الخريطة أو صيرورة التطبيق نشطًا).
    func applicationActive() {
        syncNotifications(SpoofScheduleStore.load())
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkNow() }
            }
        }
        checkNow()
    }

    func applicationInactive() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - الفحص الدوري

    func checkNow() {
        let calendar = Calendar.current
        let now = Date()
        let todayWeekday = calendar.component(.weekday, from: now)
        let yesterdayWeekday = calendar.component(.weekday, from: calendar.date(byAdding: .day, value: -1, to: now) ?? now)

        for schedule in SpoofScheduleStore.load() where schedule.enabled {
            let inWindow: Bool
            if schedule.stopMinutes > schedule.startMinutes {
                inWindow = schedule.weekdays.contains(todayWeekday)
                    && now >= startOfDayPlus(schedule.startMinutes, calendar, now)
                    && now < startOfDayPlus(schedule.stopMinutes, calendar, now)
            } else if schedule.stopMinutes < schedule.startMinutes {
                // نافذة تعبر منتصف الليل: ذيل اليوم السابق (منتصف الليل → الإيقاف)
                // أو رأس اليوم الحالي (البدء → منتصف الليل)
                inWindow = (schedule.weekdays.contains(todayWeekday) && now >= startOfDayPlus(schedule.startMinutes, calendar, now))
                    || (schedule.weekdays.contains(yesterdayWeekday) && now < startOfDayPlus(schedule.stopMinutes, calendar, now))
            } else {
                inWindow = false // بدء = إيقاف: نافذة فارغة
            }

            if inWindow, autoStartedID == nil {
                // بدء مجدول: يتجاهل في الواجهة إن كان التزييف نشطًا بالفعل
                autoStartedID = schedule.id
                DiagLog.add("[schedule] firing start (profile \(schedule.profileID))")
                fire(action: "start", scheduleID: schedule.id)
            } else if !inWindow, autoStartedID == schedule.id {
                autoStartedID = nil
                DiagLog.add("[schedule] firing stop (window closed)")
                fire(action: "stop", scheduleID: schedule.id)
            }
        }
    }

    private func startOfDayPlus(_ minutes: Int, _ calendar: Calendar, _ now: Date) -> Date {
        calendar.date(byAdding: .minute, value: minutes, to: calendar.startOfDay(for: now)) ?? now
    }

    private func fire(action: String, scheduleID: UUID) {
        NotificationCenter.default.post(
            name: Self.fireNotification,
            object: nil,
            userInfo: ["action": action, "scheduleID": scheduleID]
        )
    }

    // MARK: - العرض (التالي المجدول)

    /// أقرب بدء وأقرب إيقاف مجدولان قادمان بين الجداول المفعّلة (لعرضهما في القسم).
    func nextEvents(schedules: [SpoofSchedule]) -> (start: Date?, stop: Date?) {
        let calendar = Calendar.current
        var nextStart: Date?
        var nextStop: Date?
        for schedule in schedules where schedule.enabled {
            for weekday in schedule.weekdays {
                if let start = nextOccurrence(minutes: schedule.startMinutes, weekday: weekday, calendar: calendar),
                   start < (nextStart ?? .distantFuture) {
                    nextStart = start
                }
                if let stop = nextOccurrence(minutes: schedule.stopMinutes, weekday: weekday, calendar: calendar),
                   stop < (nextStop ?? .distantFuture) {
                    nextStop = stop
                }
            }
        }
        return (nextStart, nextStop)
    }

    /// أقرب حدوث لوقت (دقائق من منتصف الليل) في يوم من أيام الأسبوع المعطاة، مستقبلًا.
    private func nextOccurrence(minutes: Int, weekday: Int, calendar: Calendar) -> Date? {
        var components = DateComponents()
        components.hour = minutes / 60
        components.minute = minutes % 60
        components.weekday = weekday
        let from = calendar.date(byAdding: .minute, value: 1, to: Date()) ?? Date()
        return calendar.nextDate(after: from, matching: components, matchingPolicy: .nextTime)
    }

    // MARK: - الإشعارات المحلية

    /// مزامنة إشعارات البدء/الإيقاف المتكررة لكل جدول مفعّل.
    /// بعد قتل التطبيق، النقر على الإشعار ينفّذ الإجراء عبر المفوّض.
    func syncNotifications(_ schedules: [SpoofSchedule]) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                DiagLog.add("[schedule] notifications not authorized — scheduling works only while the app is open")
                return
            }
            center.removeAllPendingNotificationRequests()
            for schedule in schedules where schedule.enabled {
                for weekday in schedule.weekdays {
                    Self.addTrigger(schedule: schedule, kind: "start", weekday: weekday, center: center)
                    Self.addTrigger(schedule: schedule, kind: "stop", weekday: weekday, center: center)
                }
            }
            DiagLog.add("[schedule] notifications synced for \(schedules.filter { $0.enabled }.count) enabled schedules")
        }
    }

    private static func addTrigger(schedule: SpoofSchedule, kind: String, weekday: Int, center: UNUserNotificationCenter) {
        let minutes = kind == "start" ? schedule.startMinutes : schedule.stopMinutes
        var components = DateComponents()
        components.hour = minutes / 60
        components.minute = minutes % 60
        components.weekday = weekday
        let targetName: String
        switch schedule.effectiveKind {
        case .route:
            targetName = SpoofScheduleStore.route(for: schedule)?.name ?? "Route"
        case .profile:
            targetName = SpoofScheduleStore.profile(for: schedule)?.name ?? "Profile"
        }
        let titleKey = kind == "start" ? "Scheduled spoofing starting" : "Scheduled spoofing ending"
        let bodyKey = kind == "start"
            ? "Starting '%@' — tap to open the app and apply it."
            : "Stopping '%@' — tap to open the app and disable spoofing."
        let content = UNMutableNotificationContent()
        content.title = L10nTr(titleKey)
        content.body = String(format: L10nTr(bodyKey), targetName)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(
            identifier: "spoof-schedule-\(schedule.id.uuidString)-\(kind)-w\(weekday)",
            content: content,
            trigger: trigger
        )
        center.add(request) { error in
            if let error {
                DiagLog.add("[schedule] notification add failed: \(error.localizedDescription)")
            }
        }
    }
}

// MARK: - مفوّض الإشعارات (نقر إشعار بعد قتل التطبيق ينفّذ الإجراء)

final class SpoofNotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate {

    static func install() {
        UNUserNotificationCenter.current().delegate = shared
    }

    static let shared = SpoofNotificationCenterDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let id = response.notification.request.identifier
        let prefix = "spoof-schedule-"
        if id.hasPrefix(prefix) {
            // الصيغة: spoof-schedule-<uuid 36 حرفًا>-<start|stop>-w<n>
            // (التقسيم بـ "-" يفسد الـ UUID لأنه يحتاج شرطات نفسها)
            let rest = id.dropFirst(prefix.count)
            guard rest.count >= 38 else {
                completionHandler()
                return
            }
            let uuidPart = String(rest.prefix(36))
            let remainder = rest.dropFirst(36)
            let action = remainder.hasPrefix("-start") ? "start" : "stop"
            if let scheduleID = UUID(uuidString: uuidPart) {
                Task { @MainActor in
                    NotificationCenter.default.post(
                        name: SpoofScheduler.fireNotification,
                        object: nil,
                        userInfo: ["action": action, "scheduleID": scheduleID]
                    )
                }
            }
        }
        completionHandler()
    }
}

// MARK: - تذييل التصحيح

extension SpoofSchedule {
    var debugSummary: String {
        let target: String
        switch effectiveKind {
        case .route:
            target = "route=\(SpoofScheduleStore.route(for: self)?.name ?? "missing")"
        case .profile:
            target = "profile=\(SpoofProfileStore.load().first { $0.id == profileID }?.name ?? "missing")"
        }
        return "\(target) \(Self.timeText(startMinutes))→\(Self.timeText(stopMinutes)) weekdays=\(weekdays.sorted()) enabled=\(enabled)"
    }

    /// نص الوقت من دقائق منتصف الليل (تنسيق النظام).
    static func timeText(_ minutes: Int) -> String {
        var components = DateComponents()
        components.hour = minutes / 60
        components.minute = minutes % 60
        let today = Calendar.current.startOfDay(for: Date())
        guard let date = Calendar.current.date(byAdding: components, to: today) else { return "—" }
        return date.formatted(date: .omitted, time: .shortened)
    }
}
