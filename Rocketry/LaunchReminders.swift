//
//  LaunchReminders.swift
//  Rocketry
//

import SwiftUI
import UserNotifications

/// Local notifications shortly before the launches the user asked about.
///
/// The chosen launches are kept separately from the scheduled notifications, so a reminder
/// follows its launch when the time moves or is not known yet.
@MainActor
@Observable
final class LaunchReminders {
    static let shared = LaunchReminders()
    nonisolated static let leadTime: TimeInterval = 30 * 60
    /// How long a reminder is kept after the launch time, for the result or a new attempt.
    private static let keepPeriod: TimeInterval = 24 * 60 * 60

    private static let defaultsKey = "launchReminders"
    private let center = UNUserNotificationCenter.current()

    private(set) var codes: Set<String>

    private init() {
        codes = Set(UserDefaults.standard.stringArray(forKey: Self.defaultsKey) ?? [])
    }

    func isOn(for launch: Launch) -> Bool {
        codes.contains(launch.code)
    }

    /// When to notify about a launch, or `nil` if its time is not known or is too close.
    nonisolated static func fireDate(for schedule: LaunchSchedule, now: Date = .now) -> Date? {
        let date = schedule.net.addingTimeInterval(-leadTime)
        return schedule.hasTime && date > now ? date : nil
    }

    /// Fires at an exact moment. Without a time zone, it would shift when the phone travels to another one.
    nonisolated static func trigger(at date: Date) -> UNCalendarNotificationTrigger {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        components.calendar = calendar
        components.timeZone = .gmt
        return UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
    }

    /// Whether a reminder turned on now could still notify before the launch.
    ///
    /// A launch without a set time counts, because its reminder is scheduled once the time is known.
    nonisolated static func canRemind(for schedule: LaunchSchedule, now: Date = .now) -> Bool {
        schedule.net > now && (!schedule.hasTime || fireDate(for: schedule, now: now) != nil)
    }

    /// Turns the reminder on or off. Returns `false` if notifications are not allowed.
    func toggle(for launch: Launch) async -> Bool {
        if codes.contains(launch.code) {
            codes.remove(launch.code)
            save()
            center.removePendingNotificationRequests(withIdentifiers: [identifier(launch.code)])
            Task { await LaunchAlerts.shared.sync() }
            return true
        }

        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        codes.insert(launch.code)
        save()
        await schedule(launch)
        Task { await LaunchAlerts.shared.sync() }
        return true
    }

    /// Moves the scheduled reminders to the launches' current times.
    func sync(with launches: [Launch]) async {
        for launch in launches where codes.contains(launch.code) {
            if launch.net.addingTimeInterval(Self.keepPeriod) < .now {
                codes.remove(launch.code)
            } else {
                await schedule(launch)
            }
        }
        // Withdrawn launches are deleted, and their reminders go with them.
        if !launches.isEmpty {
            let withdrawn = codes.subtracting(launches.map(\.code))
            center.removePendingNotificationRequests(withIdentifiers: withdrawn.map(identifier))
            codes.subtract(withdrawn)
        }
        save()
        await LaunchAlerts.shared.sync()
    }

    private func schedule(_ launch: Launch) async {
        let id = identifier(launch.code)
        guard let fireDate = Self.fireDate(for: launch.schedule) else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }

        let content = UNMutableNotificationContent()
        content.title = launch.mission.removingParenthesizedText()
        content.body = "\(launch.vehicle) is set to launch in 30 minutes from \(launch.location.localityAndAdministrativeArea)."
        content.sound = .default

        // Adding a request replaces a pending one that has the same identifier.
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: Self.trigger(at: fireDate)))
    }

    private func identifier(_ code: String) -> String { "launch-\(code)" }

    private func save() {
        UserDefaults.standard.set(Array(codes), forKey: Self.defaultsKey)
    }
}
