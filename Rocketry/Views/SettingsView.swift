//
//  SettingsView.swift
//  Rocketry
//
//  Created by Dylan Hawley on 12/26/24.
//

import SwiftData
import SwiftUI
import WidgetKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showingGuide = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink(destination: GoodToWatchSettingsView()) {
                        Label("Good to Watch Conditions", systemImage: "eye.fill")
                    }
                    NavigationLink(destination: LaunchAlertsSettingsView()) {
                        Label("Launch Alerts", systemImage: "bell.badge.fill")
                    }
                }
                
                Section(header: Text("Information")) {
                    Button { showingGuide = true } label: {
                        Label {
                            // Only the icon takes the button's color, like the links below.
                            Text("How to Use Rocketry").foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: "questionmark.circle")
                        }
                    }
                    NavigationLink(destination: AcknowledgementsView()) {
                        Label("Acknowledgements", systemImage: "document")
                    }
                    NavigationLink(destination: AboutView()) {
                        Label("About", systemImage: "info.circle")
                    }
                }
                
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        .modifier(AlertPermission())
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showingGuide) {
            GuideView(finishTitle: "Done")
        }
    }
}

/// Asks to send notifications once some launches get reminders by themselves, and turns that off again if they are not allowed.
///
/// It belongs around the navigation stack, because `onChange` on a page waits for as long as another page covers it.
private struct AlertPermission: ViewModifier {
    @AppStorage(AppSettings.alertFilterKey, store: AppSettings.store) private var filter: LaunchFilter?
    @AppStorage(AppSettings.alertStarshipKey, store: AppSettings.store) private var starship = false
    @AppStorage(AppSettings.alertFalconHeavyKey, store: AppSettings.store) private var falconHeavy = false
    @State private var showingNotificationsOff = false

    func body(content: Content) -> some View {
        content
            .notificationsOffAlert(isPresented: $showingNotificationsOff)
            .onChange(of: filter == nil && !starship && !falconHeavy) { _, isOff in
                guard !isOff else { return }
                Task {
                    if await LaunchReminders.shared.requestPermission() {
                        // Launches in the next days are announced once that is allowed.
                        await LaunchReminders.shared.update()
                    } else {
                        filter = nil
                        starship = false
                        falconHeavy = false
                        showingNotificationsOff = true
                    }
                }
            }
    }
}

struct LaunchAlertsSettingsView: View {
    @AppStorage(LaunchAlerts.scheduleKey) private var schedule = true
    @AppStorage(LaunchAlerts.webcastKey) private var webcast = false
    @AppStorage(LaunchAlerts.resultKey) private var result = false
    @AppStorage(AppSettings.alertFilterKey, store: AppSettings.store) private var filter: LaunchFilter?
    @AppStorage(AppSettings.alertStarshipKey, store: AppSettings.store) private var starship = false
    @AppStorage(AppSettings.alertFalconHeavyKey, store: AppSettings.store) private var falconHeavy = false
    @Query private var launches: [Launch]
    private let viewingPreferences = ViewingPreferences()
    private let userLocation = UserLocation.shared

    init() {
        _launches = Query(filter: Launch.predicate(searchText: "", onlyFutureLaunches: true), sort: \Launch.net)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Text("Always")
                } label: {
                    Label("Launches I Swipe", systemImage: "bell.fill")
                }
                NavigationLink {
                    AlertFilterView(filter: $filter)
                } label: {
                    LabeledContent {
                        Text(filter?.areaText ?? "Off")
                    } label: {
                        Label("Every Launch", systemImage: "location.fill")
                    }
                }
                if filter != nil {
                    Toggle(isOn: Binding { filter?.onlyGoodToWatch ?? false } set: { filter?.onlyGoodToWatch = $0 }) {
                        Label("Only When Good to Watch", systemImage: "eye.fill")
                    }
                }
            } header: {
                Text("Remind Me 30 Minutes Before")
            } footer: {
                if let filter {
                    if filter.area == .nearYou, userLocation.viewpoint == nil {
                        LocationNote()
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(summary(of: filter))
                            if filter.area == .nearYou { TravelNote() }
                        }
                    }
                } else {
                    Text("Choose Every Launch to be reminded without swiping, such as of all launches near you.")
                }
            }

            Section {
                Toggle("Starship", isOn: $starship)
                Toggle("Falcon Heavy With Booster Return", isOn: $falconHeavy)
            } header: {
                Text("Anywhere, in Any Weather")
            } footer: {
                Text("You hear about these up to 3 days ahead, and again 30 minutes before. Booster Return means that the side boosters land back at the launch site.")
            }

            Section {
                Toggle("Time Changes and Holds", isOn: $schedule)
                Toggle("Webcast Goes Live", isOn: $webcast)
                Toggle("Launch Results", isOn: $result)
            } header: {
                Text("Also Tell Me About")
            } footer: {
                Text("For every launch you are reminded of. To send these alerts, Rocketry's server keeps this device's notification token and those launches, but not your location. It deletes them when you turn the reminders off, or soon after the launches.")
            }
        }
        .navigationTitle("Launch Alerts")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: [schedule, webcast, result]) {
            Task { await LaunchAlerts.shared.sync() }
        }
    }

    /// Says which launches the choice covers now, so that its effect is clear.
    private func summary(of filter: LaunchFilter) -> String {
        let matcher = LaunchMatcher(
            filter: filter, thresholds: viewingPreferences.thresholds, viewpoint: userLocation.viewpoint)
        let codes = LaunchReminders.automaticCodes(among: launches, matcher: matcher)
        var text = "No launch in the next 10 days matches yet. You will be reminded when one does."
        if let next = launches.first(where: { codes.contains($0.code) }) {
            let date = next.net.formatted(.dateTime.weekday(.wide).month().day().hour().minute())
            text = "Next: \(next.mission.removingParenthesizedText()), \(date)."
            if codes.count > 1 { text += " \(codes.count - 1) more in the next 10 days." }
        }
        if filter.onlyGoodToWatch {
            text += filter.area == .nearYou
                ? " The forecast has to be good at the launch pad and where you are. You also hear about these launches up to 3 days ahead."
                : " The forecast has to be good at the launch pad."
        }
        return text
    }
}

struct GoodToWatchSettingsView: View {
    @AppStorage("cloudCoverFilterEnabledKey", store: AppSettings.store) private var cloudCoverFilterEnabled: Bool = true
    @AppStorage("maxCloudCoverKey", store: AppSettings.store) private var maxCloudCover: Double = 25
    
    @AppStorage("visibilityFilterEnabledKey", store: AppSettings.store) private var visibilityFilterEnabled: Bool = true
    @AppStorage("minVisibilityKey", store: AppSettings.store) private var minVisibility: Double = 13
    
    @AppStorage("precipitationFilterEnabledKey", store: AppSettings.store) private var precipitationFilterEnabled: Bool = true
    @AppStorage("maxPrecipitationChanceKey", store: AppSettings.store) private var maxPrecipitationChance: Double = 5
    
    // Define default values
    private let defaultCloudCoverFilterEnabled = true
    private let defaultMaxCloudCover = 25.0
    
    private let defaultVisibilityFilterEnabled = true
    private let defaultMinVisibility = 13.0
    
    private let defaultPrecipitationFilterEnabled = true
    private let defaultMaxPrecipitationChance = 5.0
    
    var body: some View {
        Form {
            Section() {
                Toggle("Maximum Cloud Cover", isOn: $cloudCoverFilterEnabled)
                
                if cloudCoverFilterEnabled {
                    HStack {
                        Slider(value: $maxCloudCover, in: 0...100, step: 1) {
                            Text("Max Cloud Cover")
                        }
                        Text("\(Int(maxCloudCover))%")
                            .frame(width: 50, alignment: .trailing)
                    }
                }
            }
            
            Section() {
                Toggle("Minimum Visibility", isOn: $visibilityFilterEnabled)
                
                if visibilityFilterEnabled {
                    HStack {
                        Slider(value: $minVisibility, in: 0...25, step: 1) {
                            Text("Min Visibility (miles)")
                        }
                        Text("\(Int(minVisibility)) mi")
                            .frame(width: 50, alignment: .trailing)
                    }
                }
            }
            
            Section() {
                Toggle("Maximum Precipitation Chance", isOn: $precipitationFilterEnabled)
                
                if precipitationFilterEnabled {
                    HStack {
                        Slider(value: $maxPrecipitationChance, in: 0...100, step: 1) {
                            Text("Max Precipitation Chance")
                        }
                        Text("\(Int(maxPrecipitationChance))%")
                            .frame(width: 50, alignment: .trailing)
                    }
                }
            }
            
            // --- Reset to Default Values ---
            Section {
                Button(action: {
                    resetToDefaults()
                }) {
                    Text("Reset to Defaults")
                }
                .tint(.blue)
            }
        }
        .navigationTitle("Good to Watch Conditions")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            // The limits decide about reminders and what the widgets show.
            WidgetCenter.shared.reloadAllTimelines()
            Task { await LaunchReminders.shared.update() }
        }
    }
    
    private func resetToDefaults() {
        cloudCoverFilterEnabled = defaultCloudCoverFilterEnabled
        maxCloudCover = defaultMaxCloudCover
        
        visibilityFilterEnabled = defaultVisibilityFilterEnabled
        minVisibility = defaultMinVisibility
        
        precipitationFilterEnabled = defaultPrecipitationFilterEnabled
        maxPrecipitationChance = defaultMaxPrecipitationChance
    }
}


#Preview {
    SettingsView()
}
