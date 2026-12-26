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
                    NavigationLink(destination: FeedbackView()) {
                        Label("Send Feedback", systemImage: "bubble.left.and.text.bubble.right")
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

/// Asks to send notifications once there is an alert, and removes it again if they are not allowed.
///
/// It belongs around the navigation stack, because `onChange` on a page waits for as long as another page covers it.
private struct AlertPermission: ViewModifier {
    @AppStorage(AppSettings.alertProfileKey, store: AppSettings.store) private var profile = AlertProfile()
    @State private var showingNotificationsOff = false

    func body(content: Content) -> some View {
        content
            .notificationsOffAlert(isPresented: $showingNotificationsOff)
            .onChange(of: profile.alerts.isEmpty) { _, isOff in
                guard !isOff else { return }
                Task {
                    if await LaunchReminders.shared.requestPermission() {
                        // Launches in the next days are announced once that is allowed.
                        await LaunchReminders.shared.update()
                    } else {
                        profile.alerts = []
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
    @AppStorage(AppSettings.alertProfileKey, store: AppSettings.store) private var profile = AlertProfile()
    @Query private var launches: [Launch]
    private let viewingPreferences = ViewingPreferences()
    private let userLocation = UserLocation.shared
    /// The alert that is being made or changed.
    @State private var draft: LaunchAlert?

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
                ForEach(profile.alerts) { alert in
                    Button { draft = alert } label: { row(for: alert) }
                        .buttonStyle(.plain)
                }
                .onDelete { profile.alerts.remove(atOffsets: $0) }
                addMenu
            } header: {
                Text("Remind Me Of")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if profile.alerts.isEmpty {
                        Text("Add alerts for the launches you care about, such as every Starship, or good ones near you.")
                    } else {
                        Text(summary)
                    }
                    if profile.usesLocation {
                        if userLocation.viewpoint == nil { LocationNote() } else { TravelNote() }
                    }
                }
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
        .sheet(item: $draft) { alert in
            let index = profile.alerts.firstIndex { $0.id == alert.id }
            AlertEditorView(alert: alert, isNew: index == nil) { changed in
                if let index = profile.alerts.firstIndex(where: { $0.id == changed.id }) {
                    profile.alerts[index] = changed
                } else {
                    profile.alerts.append(changed)
                }
            } delete: {
                profile.alerts.removeAll { $0.id == alert.id }
            }
        }
        .onChange(of: [schedule, webcast, result]) {
            Task { await LaunchAlerts.shared.sync() }
        }
    }

    /// Offers common alerts with one tap, and an editor for any other.
    private var addMenu: some View {
        Menu {
            ForEach(LaunchAlert.suggestions.filter { new in !profile.alerts.contains(where: new.isSame) }) { alert in
                Button {
                    var added = alert
                    added.id = UUID()
                    profile.alerts.append(added)
                } label: {
                    Text(alert.rocketsText)
                    Text(alert.detailText)
                }
            }
            Button { draft = LaunchAlert() } label: { Label("Custom Alert", systemImage: "slider.horizontal.3") }
        } label: {
            Label("Add Alert", systemImage: "plus.circle.fill")
                // Without this, only the text and icon open the menu, not the rest of the row.
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
    }

    private func row(for alert: LaunchAlert) -> some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(alert.rocketsText)
                    Text(alert.detailText).font(.footnote).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: alert.filter.area == .nearYou ? "location.fill" : "bell.badge.fill")
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
    }

    /// Says which launches the alerts cover now, so that their effect is clear.
    private var summary: String {
        let matchers = profile.matchers(thresholds: viewingPreferences.thresholds, viewpoint: userLocation.viewpoint)
        let codes = LaunchReminders.automaticCodes(among: launches, matchers: matchers)
        guard let next = launches.first(where: { codes.contains($0.code) }) else {
            return "No launch in the next 10 days matches yet. You will be reminded when one does."
        }
        let date = next.net.formatted(.dateTime.weekday(.wide).month().day().hour().minute())
        let more = codes.count > 1 ? " \(codes.count - 1) more in the next 10 days." : ""
        return "Next: \(next.mission.removingParenthesizedText()), \(date)." + more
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
