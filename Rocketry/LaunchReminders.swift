//
//  LaunchReminders.swift
//  Rocketry
//

import SwiftData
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
    private nonisolated static let keepPeriod: TimeInterval = 24 * 60 * 60

    /// iOS keeps at most 64 scheduled notifications for an app, and drops the others.
    private static let maxScheduled = 60

    private static let defaultsKey = "launchReminders"
    private static let automaticKey = "automaticReminders"
    private static let declinedKey = "declinedReminders"
    private let center = UNUserNotificationCenter.current()

    /// The launches the user picked.
    private var picked: Set<String>
    /// The launches that the user's choice in Launch Alerts covers.
    private var automatic: Set<String>
    /// The covered launches that the user turned off.
    private var declined: Set<String>

    /// The launches that have a reminder.
    var codes: Set<String> { picked.union(automatic.subtracting(declined)) }

    private init() {
        func load(_ key: String) -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
        picked = load(Self.defaultsKey)
        automatic = load(Self.automaticKey)
        declined = load(Self.declinedKey)
    }

    func isOn(for launch: Launch) -> Bool {
        codes.contains(launch.code)
    }

    /// The launches to remind of without being picked: those that match and have a time within the next ten days.
    ///
    /// Launches that were covered stay so for a while after liftoff, for news about their result.
    nonisolated static func automaticCodes(
        among launches: [Launch], matcher: LaunchMatcher?, previous: Set<String> = [], now: Date = .now
    ) -> Set<String> {
        guard let matcher else { return [] }
        return Set(launches.filter { launch in
            guard launch.net > now else {
                return previous.contains(launch.code) && launch.net.addingTimeInterval(keepPeriod) > now
            }
            return launch.schedule.hasTime && launch.net < now.addingTimeInterval(Launch.forecastPeriod)
                && matcher.matches(launch)
        }.map(\.code))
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

    /// Asks to send notifications, the first time. Returns `false` if they are not allowed.
    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) == true
    }

    /// Turns the reminder on or off. Returns `false` if notifications are not allowed.
    func toggle(for launch: Launch) async -> Bool {
        if codes.contains(launch.code) {
            picked.remove(launch.code)
            if automatic.contains(launch.code) { declined.insert(launch.code) }
            save()
            center.removePendingNotificationRequests(withIdentifiers: [identifier(launch.code)])
            Task { await LaunchAlerts.shared.sync() }
            return true
        }

        guard await requestPermission() else { return false }
        if automatic.contains(launch.code) {
            declined.remove(launch.code)
        } else {
            picked.insert(launch.code)
        }
        save()
        await schedule(launch)
        Task { await LaunchAlerts.shared.sync() }
        return true
    }

    /// Updates the reminders after a choice in the settings or the user's place changed.
    func update() async {
        let launches = try? RocketryApp.container.mainContext.fetch(FetchDescriptor<Launch>())
        await sync(with: launches ?? [])
    }

    /// Finds the launches to remind of, and moves the scheduled reminders to their current times.
    func sync(with launches: [Launch]) async {
        guard !launches.isEmpty else { return await LaunchAlerts.shared.sync() }

        let before = codes
        let matcher = AppSettings.alertFilter.map {
            LaunchMatcher(filter: $0, thresholds: .current, viewpoint: AppSettings.viewpoint)
        }
        automatic = Self.automaticCodes(among: launches, matcher: matcher, previous: automatic)
        // Withdrawn launches are deleted, and their reminders go with them.
        let kept = Set(launches.filter { $0.net.addingTimeInterval(Self.keepPeriod) > .now }.map(\.code))
        picked.formIntersection(kept)
        declined.formIntersection(kept)
        save()

        let reminded = launches.filter { codes.contains($0.code) }.sorted { $0.net < $1.net }
        let scheduled = reminded.filter { Self.fireDate(for: $0.schedule) != nil }.prefix(Self.maxScheduled)
        let removed = before.union(codes).subtracting(scheduled.map(\.code))
        center.removePendingNotificationRequests(withIdentifiers: removed.map(identifier))
        for launch in scheduled { await schedule(launch) }
        await LaunchAlerts.shared.sync()
    }

    private func schedule(_ launch: Launch) async {
        let id = identifier(launch.code)
        // It can have been turned off while others were being scheduled.
        guard codes.contains(launch.code), let fireDate = Self.fireDate(for: launch.schedule) else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }

        let message = Self.message(for: launch, thresholds: .current, viewpoint: AppSettings.viewpoint)
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.sound = .default

        // Adding a request replaces a pending one that has the same identifier.
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: Self.trigger(at: fireDate)))
    }

    /// Says where to look if the launch could be seen from where the user is, unless the forecast is bad.
    nonisolated static func message(
        for launch: Launch, thresholds: ViewingThresholds, viewpoint: Viewpoint?
    ) -> (title: String, body: String) {
        let mission = launch.mission.removingParenthesizedText()
        let forecasts = [launch.weather, launch.viewerWeather].compactMap { $0 }
        guard let viewpoint, viewpoint.canSee(launch), forecasts.allSatisfy(thresholds.allows) else {
            return (mission, "\(launch.vehicle) is set to launch in 30 minutes from \(launch.location.localityAndAdministrativeArea).")
        }
        let meters = viewpoint.distance(to: launch.location.coordinate)
        // The user's place is not exact enough to give a direction to a launch pad close by.
        let isClose = meters < 20_000
        let direction = isClose ? "up" : viewpoint.direction(to: launch.location.coordinate)
        let distance = Measurement(value: meters, unit: UnitLength.meters).formatted(
            .measurement(width: .wide, usage: .road, numberFormatStyle: .number.precision(.significantDigits(1...2))))
        return (
            "Look \(direction) at \(launch.net.formatted(date: .omitted, time: .shortened))",
            "\(mission) \(forecasts.count == 2 ? "should" : "could") be visible from where you are. "
                + (isClose ? "It launches close by." : "It launches about \(distance) away.")
        )
    }

    private func identifier(_ code: String) -> String { "launch-\(code)" }

    private func save() {
        UserDefaults.standard.set(Array(picked), forKey: Self.defaultsKey)
        UserDefaults.standard.set(Array(automatic), forKey: Self.automaticKey)
        UserDefaults.standard.set(Array(declined), forKey: Self.declinedKey)
    }
}
