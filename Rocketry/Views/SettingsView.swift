//
//  SettingsView.swift
//  Rocketry
//
//  Created by Dylan Hawley on 12/26/24.
//

import SwiftUI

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
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $showingGuide) {
            GuideView(finishTitle: "Done")
        }
    }
}


struct LaunchAlertsSettingsView: View {
    @AppStorage(LaunchAlerts.scheduleKey) private var schedule = true
    @AppStorage(LaunchAlerts.webcastKey) private var webcast = false
    @AppStorage(LaunchAlerts.resultKey) private var result = false

    var body: some View {
        Form {
            Section {
                Toggle("Time Changes and Holds", isOn: $schedule)
                Toggle("Webcast Goes Live", isOn: $webcast)
                Toggle("Launch Results", isOn: $result)
            } header: {
                Text("Launches With a Reminder")
            } footer: {
                Text("To send these alerts, Rocketry's server keeps this device's notification token and the launches you have reminders for. It deletes them when you turn the reminders off, or soon after the launches.")
            }
        }
        .navigationTitle("Launch Alerts")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: [schedule, webcast, result]) {
            Task { await LaunchAlerts.shared.sync() }
        }
    }
}

struct GoodToWatchSettingsView: View {
    @AppStorage("cloudCoverFilterEnabledKey") private var cloudCoverFilterEnabled: Bool = true
    @AppStorage("maxCloudCoverKey") private var maxCloudCover: Double = 25
    
    @AppStorage("visibilityFilterEnabledKey") private var visibilityFilterEnabled: Bool = true
    @AppStorage("minVisibilityKey") private var minVisibility: Double = 13
    
    @AppStorage("precipitationFilterEnabledKey") private var precipitationFilterEnabled: Bool = true
    @AppStorage("maxPrecipitationChanceKey") private var maxPrecipitationChance: Double = 5
    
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
