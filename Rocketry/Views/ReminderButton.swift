//
//  ReminderButton.swift
//  Rocketry
//

import SwiftUI

struct ReminderButton: View {
    let launch: Launch
    private let reminders = LaunchReminders.shared
    @State private var showingDenied = false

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
        .notificationsOffAlert(isPresented: $showingDenied)
    }
}

/// Turns a launch's reminder on or off from a swipe on its row.
struct ReminderSwipeButton: View {
    let launch: Launch
    /// Set when notifications are not allowed. The row can't show the alert, as its actions close.
    @Binding var showingDenied: Bool
    private let reminders = LaunchReminders.shared

    var body: some View {
        let isOn = reminders.isOn(for: launch)
        if launch.net > .now, isOn || LaunchReminders.canRemind(for: launch.schedule) {
            Button {
                Task { showingDenied = !(await reminders.toggle(for: launch)) }
            } label: {
                Label(isOn ? "Turn Off" : "Remind Me", systemImage: isOn ? "bell.slash.fill" : "bell.fill")
            }
            .tint(isOn ? .gray : .indigo)
            .accessibilityLabel(isOn ? "Turn Off Reminder" : "Remind Me")
        }
    }
}

/// A bell on the row of an upcoming launch that has a reminder.
struct ReminderBell: View {
    let launch: Launch
    /// Overrides whether the launch has a reminder, for the guide.
    var isOn: Bool?

    var body: some View {
        if launch.net > .now, isOn ?? LaunchReminders.shared.isOn(for: launch) {
            Image(systemName: "bell.fill")
                .imageScale(.small)
                .shadow(color: .black.opacity(0.7), radius: 2)
                .accessibilityLabel("Reminder on")
        }
    }
}

private struct NotificationsOffAlert: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.alert("Notifications Are Off", isPresented: $isPresented) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow notifications for Rocketry in Settings to be reminded 30 minutes before launch.")
        }
    }
}

extension View {
    /// Explains why a reminder could not be turned on.
    func notificationsOffAlert(isPresented: Binding<Bool>) -> some View {
        modifier(NotificationsOffAlert(isPresented: isPresented))
    }
}
