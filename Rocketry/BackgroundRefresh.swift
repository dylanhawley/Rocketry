//
//  BackgroundRefresh.swift
//  Rocketry
//

import BackgroundTasks
import SwiftData
import WidgetKit

/// Updates the launches while the app is not open, so that reminders follow launches that move.
///
/// It runs when an alert wakes the app, and now and then by itself, which covers alerts that expired
/// while the phone was offline. iOS decides when, and does neither after the app was swiped closed.
@MainActor
enum BackgroundRefresh {
    nonisolated static let identifier = "com.dhawley.Rocketry.refresh"

    /// Asks iOS to run a refresh in an hour or later. It is only needed while there are reminders.
    static func schedule() {
        guard !LaunchReminders.shared.codes.isEmpty else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = .now.addingTimeInterval(60 * 60)
        // This fails where background refresh is turned off, and then opening the app updates the reminders.
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Downloads the launches and moves the reminders. Returns `false` if the download failed.
    @discardableResult
    static func run() async -> Bool {
        do {
            // There is little time in the background, so the weather waits until the app is opened.
            let context = RocketryApp.container.mainContext
            try LaunchResultCollection.store(try await LaunchResultCollection.fetchResults(), in: context, canDelete: false)
            await LaunchReminders.shared.sync(with: try context.fetch(FetchDescriptor<Launch>()))
            WidgetCenter.shared.reloadAllTimelines()
            return true
        } catch {
            return false
        }
    }
}
