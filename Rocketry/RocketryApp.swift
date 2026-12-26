//
//  RocketryApp.swift
//  Rocketry
//
//  Created by Dylan Hawley on 10/16/23.
//

import SwiftUI
import SwiftData

@main
struct RocketryApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate

    /// Shared with the app delegate, which updates launches in the background.
    static let container: ModelContainer = {
        do {
            return try ModelContainer(for: Launch.self)
        } catch {
            fatalError("Could not open the saved launches: \(error)")
        }
    }()

    init() {
        AppSettings.migrate()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(Self.container)
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            // Each request covers one run, so the next one is requested first.
            await BackgroundRefresh.schedule()
            await BackgroundRefresh.run()
        }
    }
}
