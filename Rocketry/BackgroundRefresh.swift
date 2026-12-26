//
//  BackgroundRefresh.swift
//  Rocketry
//

import BackgroundTasks
import SwiftData
import UIKit
import WidgetKit

/// Updates the launches while the app is not open, so that reminders follow launches that move.
///
/// It runs when an alert wakes the app, and now and then by itself, which covers alerts that expired
/// while the phone was offline. iOS decides when, and does neither after the app was swiped closed.
/// It also runs when the user moves to another area, for launches near them.
@MainActor
enum BackgroundRefresh {
    nonisolated static let identifier = "com.dhawley.Rocketry.refresh"

    /// Asks iOS to run a refresh in an hour or later. It is only needed while there are reminders, or may be.
    static func schedule() {
        guard !LaunchReminders.shared.codes.isEmpty || AppSettings.alertFilter != nil
            || !AppSettings.specialLaunches.isEmpty else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = .now.addingTimeInterval(60 * 60)
        // This fails where background refresh is turned off, and then opening the app updates the reminders.
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Downloads the launches and moves the reminders. Returns `false` if the download failed.
    @discardableResult
    static func run() async -> Bool {
        do {
            let context = RocketryApp.container.mainContext
            let collection = try await LaunchResultCollection.fetchResults()
            // A launch that is still open on screen can't be deleted, but a withdrawn one loses its reminder now.
            try LaunchResultCollection.store(collection, in: context, canDelete: false)
            let launches = try context.fetch(FetchDescriptor<Launch>())
            let outdated = Set(collection.outdated(among: launches).map(\.code))
            let current = launches.filter { !outdated.contains($0.code) }
            await updateForecasts(for: current)
            try context.save()
            await LaunchReminders.shared.sync(with: current)
            WidgetCenter.shared.reloadAllTimelines()
            return true
        } catch {
            return false
        }
    }

    /// Finds the launches near the user after their place changed.
    static func moved() async {
        let app = UIApplication.shared
        let isInBackground = app.applicationState == .background
        // Without this, iOS could suspend the app before the downloads are done.
        var task = UIBackgroundTaskIdentifier.invalid
        func end() {
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask { MainActor.assumeIsolated { end() } }
        defer { end() }

        let context = RocketryApp.container.mainContext
        // This weather was for the place before.
        try? context.fetch(FetchDescriptor<Launch>()).forEach { $0.viewerWeather = nil }
        if isInBackground {
            schedule()
            // While the app is open, it downloads the launches itself.
            if await run() { return }
        }

        guard let launches = try? context.fetch(FetchDescriptor<Launch>()) else { return }
        if let viewpoint = AppSettings.viewpoint {
            await LaunchResultCollection.updateWeather(for: launches.filter {
                $0.net > .now && $0.needsWeather() && viewpoint.canSee($0)
            })
        }
        try? context.save()
        WidgetCenter.shared.reloadAllTimelines()
        await LaunchReminders.shared.sync(with: launches)
    }

    /// Loads the weather that decides about reminders soon. There is little time in the background,
    /// so all other weather waits until the app is opened.
    private static func updateForecasts(for launches: [Launch]) async {
        guard let filter = AppSettings.alertFilter, filter.onlyGoodToWatch else { return }
        let matcher = LaunchMatcher(filter: filter, thresholds: .current, viewpoint: AppSettings.viewpoint)
        await LaunchResultCollection.updateWeather(for: launches.filter {
            $0.net > .now && $0.needsWeather(within: LaunchReminders.headsUpPeriod) && matcher.isInArea($0)
        })
    }
}
