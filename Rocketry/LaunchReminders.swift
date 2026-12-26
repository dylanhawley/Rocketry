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
    /// How long before a launch the user can first hear of it.
    nonisolated static let headsUpPeriod: TimeInterval = 3 * 24 * 60 * 60
    /// How long a reminder is kept after the launch time, for the result or a new attempt.
    private nonisolated static let keepPeriod: TimeInterval = 24 * 60 * 60

    /// iOS keeps at most 64 scheduled notifications for an app, and drops the others.
    private static let maxScheduled = 60

    private static let defaultsKey = "launchReminders"
    private static let automaticKey = "automaticReminders"
    private static let declinedKey = "declinedReminders"
    private static let headsUpsKey = "headsUps"
    private let center = UNUserNotificationCenter.current()

    /// The launches the user picked.
    private var picked: Set<String>
    /// The launches that the user's alerts cover.
    private var automatic: Set<String>
    /// The covered launches that the user turned off.
    private var declined: Set<String>
    /// When the user hears, or heard, early about a launch that an alert covers. Each launch gets one such notification.
    private var headsUps: [String: Date]

    /// The launches that have a reminder.
    var codes: Set<String> { picked.union(automatic.subtracting(declined)) }

    private init() {
        func load(_ key: String) -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
        picked = load(Self.defaultsKey)
        automatic = load(Self.automaticKey)
        declined = load(Self.declinedKey)
        headsUps = UserDefaults.standard.dictionary(forKey: Self.headsUpsKey) as? [String: Date] ?? [:]
    }

    func isOn(for launch: Launch) -> Bool {
        codes.contains(launch.code)
    }

    /// The launches to remind of without being picked: those that match and have a time within the next ten days.
    ///
    /// Launches that were covered stay so for a while after liftoff, for news about their result.
    nonisolated static func automaticCodes(
        among launches: [Launch], matchers: [AlertMatcher], previous: Set<String> = [], now: Date = .now
    ) -> Set<String> {
        guard !matchers.isEmpty else { return [] }
        return Set(launches.filter { launch in
            guard launch.net > now else {
                return previous.contains(launch.code) && launch.net.addingTimeInterval(keepPeriod) > now
            }
            return launch.schedule.hasTime && launch.net < now.addingTimeInterval(Launch.forecastPeriod)
                && matchers.contains { $0.matches(launch) }
        }.map(\.code))
    }

    /// When to notify about a launch, or `nil` if its time is not known or is too close.
    nonisolated static func fireDate(for schedule: LaunchSchedule, now: Date = .now) -> Date? {
        let date = schedule.net.addingTimeInterval(-leadTime)
        return schedule.hasTime && date > now ? date : nil
    }

    /// When to tell the user early about a launch, or `nil` if there is no use in it.
    ///
    /// That is right away, but not at night, and not shortly before the reminder.
    /// - Parameter isNew: Whether the launch did not have a reminder until now.
    nonisolated static func headsUpDate(
        for schedule: LaunchSchedule, isNew: Bool, now: Date = .now, calendar: Calendar = .current
    ) -> Date? {
        guard schedule.hasTime, schedule.net > now, schedule.net < now.addingTimeInterval(headsUpPeriod) else { return nil }
        guard let reminder = fireDate(for: schedule, now: now) else {
            // The user got here too late for the reminder, but can still look up.
            return isNew ? now : nil
        }
        guard reminder > now.addingTimeInterval(60 * 60) else { return nil }
        if (8..<22).contains(calendar.component(.hour, from: now)) { return now }
        let morning = calendar.nextDate(after: now, matching: DateComponents(hour: 8), matchingPolicy: .nextTime)
        return morning.flatMap { $0 < reminder ? $0 : nil }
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
            center.removePendingNotificationRequests(
                withIdentifiers: [identifier(launch.code), headsUpIdentifier(launch.code)])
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
        let matchers = AppSettings.alertProfile.matchers(thresholds: .current, viewpoint: AppSettings.viewpoint)
        automatic = Self.automaticCodes(among: launches, matchers: matchers, previous: automatic)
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
        await giveHeadsUps(for: launches, matchers: matchers, remindedBefore: before)
        await LaunchAlerts.shared.sync()
    }

    /// Tells the user early about launches that their alerts cover, so that they can plan to watch.
    private func giveHeadsUps(for launches: [Launch], matchers: [AlertMatcher], remindedBefore: Set<String>) async {
        // Until notifications are allowed, they would get lost.
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
        let now = Date.now
        let early = matchers.filter(\.alert.isEarly)

        // The ones that wait for the morning are planned anew.
        let waiting = headsUps.filter { $0.value > now }.map(\.key)
        center.removePendingNotificationRequests(
            withIdentifiers: waiting.map(headsUpIdentifier) + [Self.morningSummaryIdentifier])
        let codes = Set(launches.map(\.code))
        headsUps = headsUps.filter { $0.value <= now && codes.contains($0.key) }

        var planned: [(launch: Launch, date: Date, viewpoint: Viewpoint?)] = []
        for launch in launches.sorted(by: { $0.net < $1.net }) {
            let code = launch.code
            // The user knows about launches they picked.
            guard headsUps[code] == nil, automatic.contains(code), !declined.contains(code), !picked.contains(code) else { continue }
            let matching = early.filter { $0.matches(launch) }
            guard !matching.isEmpty, let date = Self.headsUpDate(
                for: launch.schedule, isNew: !remindedBefore.contains(code), now: now) else { continue }
            planned.append((launch, date, matching.lazy.compactMap(\.goodViewpoint).first))
        }
        // They are noted first, so that another update meanwhile does not repeat them.
        for plan in planned { headsUps[plan.launch.code] = plan.date }
        save()

        for group in [planned.filter { $0.date <= now }, planned.filter { $0.date > now }] {
            guard let first = group.first else { continue }
            let trigger = first.date > now ? Self.trigger(at: first.date) : nil
            if group.count > 2 {
                // A new alert can cover many launches at once.
                let id = trigger == nil ? "headsups-\(Int(now.timeIntervalSince1970))" : Self.morningSummaryIdentifier
                await add(Self.summary(of: group.map(\.launch)), id: id, trigger: trigger)
            } else {
                for plan in group {
                    await add(
                        Self.headsUp(for: plan.launch, viewpoint: plan.viewpoint),
                        id: headsUpIdentifier(plan.launch.code), trigger: trigger)
                }
            }
        }
    }

    private func schedule(_ launch: Launch) async {
        let id = identifier(launch.code)
        // It can have been turned off while others were being scheduled.
        guard codes.contains(launch.code), let fireDate = Self.fireDate(for: launch.schedule) else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }

        let message = Self.message(for: launch, thresholds: .current, viewpoint: AppSettings.viewpoint)
        await add(message, id: id, trigger: Self.trigger(at: fireDate))
    }

    /// Adding a request replaces a pending one that has the same identifier. Without a trigger, it is shown now.
    private func add(_ message: (title: String, body: String), id: String, trigger: UNNotificationTrigger?) async {
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    /// The direction to look in, and how far away the launch is.
    private nonisolated static func sight(of launch: Launch, from viewpoint: Viewpoint) -> (direction: String, distance: String) {
        let meters = viewpoint.distance(to: launch.location.coordinate)
        // The user's place is not exact enough to give a direction to a launch pad close by.
        guard meters >= 20_000 else { return ("up", "close by") }
        let distance = Measurement(value: meters, unit: UnitLength.meters).formatted(
            .measurement(width: .wide, usage: .road, numberFormatStyle: .number.precision(.significantDigits(1...2))))
        return (viewpoint.direction(to: launch.location.coordinate), "about \(distance) away")
    }

    /// Announces several launches in the next days, soonest first.
    nonisolated static func summary(of launches: [Launch]) -> (title: String, body: String) {
        let lines = launches.prefix(3).map { launch in
            let day = launch.net.formatted(.dateTime.weekday(.wide))
            return "\(launch.vehicle), \(day) at \(launch.net.formatted(date: .omitted, time: .shortened))"
        }
        let more = launches.count > 3 ? ["And \(launches.count - 3) more."] : []
        return ("\(launches.count) launches for you in the next 3 days", (lines + more).joined(separator: "\n"))
    }

    /// Announces a launch in the next days.
    /// - Parameter viewpoint: Where the user is, if the launch should be good to watch from there.
    nonisolated static func headsUp(for launch: Launch, viewpoint: Viewpoint?) -> (title: String, body: String) {
        let day = launch.net.formatted(.dateTime.weekday(.wide))
        let time = launch.net.formatted(date: .omitted, time: .shortened)
        let mission = launch.mission.removingParenthesizedText()
        guard let viewpoint else {
            let place = launch.location.localityAndAdministrativeArea
            return (
                "\(launch.vehicle) launches \(day) at \(time)",
                "\(mission) is set to launch from \(place)."
                    + (launch.boosterReturns == true ? " Boosters are planned to land back at the launch site." : "")
            )
        }
        let sight = sight(of: launch, from: viewpoint)
        return (
            "Good launch near you \(day) at \(time)",
            "\(mission) launches \(sight.distance), and the forecast is good. Look \(sight.direction)."
        )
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
        let sight = sight(of: launch, from: viewpoint)
        return (
            "Look \(sight.direction) at \(launch.net.formatted(date: .omitted, time: .shortened))",
            "\(mission) \(forecasts.count == 2 ? "should" : "could") be visible from where you are. "
                + "It launches \(sight.distance)."
        )
    }

    private func identifier(_ code: String) -> String { "launch-\(code)" }
    /// For several launches at once, held until the morning.
    private static let morningSummaryIdentifier = "headsups-morning"
    private func headsUpIdentifier(_ code: String) -> String { "headsup-\(code)" }

    private func save() {
        UserDefaults.standard.set(Array(picked), forKey: Self.defaultsKey)
        UserDefaults.standard.set(Array(automatic), forKey: Self.automaticKey)
        UserDefaults.standard.set(Array(declined), forKey: Self.declinedKey)
        UserDefaults.standard.set(headsUps, forKey: Self.headsUpsKey)
    }
}
