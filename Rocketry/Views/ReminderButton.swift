//
//  ReminderButton.swift
//  Rocketry
//

import SwiftUI

struct ReminderButton: View {
    let launch: Launch
    private let reminders = LaunchReminders.shared
    @State private var showingDenied = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        let isOn = reminders.isOn(for: launch)
        Button {
            Task { showingDenied = !(await reminders.toggle(for: launch)) }
        } label: {
            Label(isOn ? "Reminder On" : "Remind Me", systemImage: isOn ? "bell.fill" : "bell")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Notifies you 30 minutes before launch")
        .sensoryFeedback(.selection, trigger: isOn)
        .alert("Notifications Are Off", isPresented: $showingDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow notifications for Rocketry in Settings to be reminded 30 minutes before launch.")
        }
    }
}
