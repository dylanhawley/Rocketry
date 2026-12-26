//
//  LaunchAlerts.swift
//  Rocketry
//

import OSLog
import SwiftUI
import UserNotifications

/// Signs the phone up with Rocketry's server for news about the launches that have a reminder.
///
/// The reminders themselves are scheduled on the phone. The server watches for new times, holds,
/// webcasts and results, and only knows a phone by its push token.
@MainActor
final class LaunchAlerts {
    static let shared = LaunchAlerts()

    nonisolated static let scheduleKey = "alertScheduleChanges"
    nonisolated static let webcastKey = "alertWebcasts"
    nonisolated static let resultKey = "alertResults"
    private static let sentKey = "alertSignUp"

    /// What the server is asked to do for this phone.
    struct SignUp: Codable, Equatable {
        struct Alerts: Codable, Equatable {
            var schedule = true
            var webcast = false
            var result = false

            var isEmpty: Bool { !schedule && !webcast && !result }
        }

        let token: String
        let launches: [String]
        let alerts: Alerts

        init(token: String, launches: Set<String>, alerts: Alerts) {
            self.token = token
            // The server forgets a phone without launches, so it is not sent any that it has no use for.
            self.launches = alerts.isEmpty ? [] : launches.sorted()
            self.alerts = alerts
        }

        var request: URLRequest {
            get throws {
                var request = URLRequest(url: URL(string: "https://api.rocketry.app/v1/devices")!, timeoutInterval: 20)
                request.httpMethod = "PUT"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(self)
                return request
            }
        }
    }

    /// The last sign-up that the server accepted.
    struct Sent: Codable {
        let signUp: SignUp
        let date: Date

        /// Whether to send a sign-up. An unchanged one is repeated daily, in case the server lost it.
        static func needsSending(_ signUp: SignUp, after sent: Sent?, now: Date = .now) -> Bool {
            guard let sent else { return !signUp.launches.isEmpty }
            if sent.signUp != signUp { return !(signUp.launches.isEmpty && sent.signUp.launches.isEmpty) }
            return !signUp.launches.isEmpty && now.timeIntervalSince(sent.date) > 24 * 60 * 60
        }
    }

    private let logger = Logger(subsystem: "com.dhawley.Rocketry", category: "alerts")
    private var token: String?
    private var isSyncing = false
    private var needsSync = false

    private init() {}

    private var alerts: SignUp.Alerts {
        let defaults = UserDefaults.standard
        return SignUp.Alerts(
            schedule: defaults.object(forKey: Self.scheduleKey) as? Bool ?? true,
            webcast: defaults.bool(forKey: Self.webcastKey),
            result: defaults.bool(forKey: Self.resultKey)
        )
    }

    private var sent: Sent? {
        get { UserDefaults.standard.data(forKey: Self.sentKey).flatMap { try? JSONDecoder().decode(Sent.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.sentKey) }
    }

    func received(token: Data) {
        self.token = token.map { String(format: "%02x", $0) }.joined()
        Task { await sync() }
    }

    /// Tells the server which launches have a reminder and which alerts are wanted, if that changed.
    func sync() async {
        #if DEBUG
        // Builds from Xcode get tokens for Apple's test service, which the server does not use.
        return
        #else
        // Requests go one after another, so that an older one can't replace a newer one.
        needsSync = true
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        while needsSync {
            needsSync = false
            await send()
        }
        #endif
    }

    private func send() async {
        let codes = LaunchReminders.shared.codes
        guard !codes.isEmpty || sent?.signUp.launches.isEmpty == false else { return }
        guard let token else {
            // The token can change, so Apple is asked for it each time the app starts. `received` continues.
            UIApplication.shared.registerForRemoteNotifications()
            return
        }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let isAllowed = settings.authorizationStatus != .denied
        let signUp = SignUp(token: token, launches: isAllowed ? codes : [], alerts: alerts)
        guard Sent.needsSending(signUp, after: sent) else { return }
        do {
            let (_, response) = try await URLSession.shared.data(for: signUp.request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 204 else { throw DownloadError.serverError(statusCode: status) }
            sent = Sent(signUp: signUp, date: .now)
        } catch {
            // It is tried again when the app next refreshes.
            logger.error("Sign-up failed: \(error.localizedDescription)")
        }
    }
}

/// Handles what only an app delegate is told: the push token, and pushes that arrive in the background.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // iOS can have started the app because the user moved, and then waits for it to listen.
        _ = UserLocation.shared
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        LaunchAlerts.shared.received(token: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Logger(subsystem: "com.dhawley.Rocketry", category: "alerts")
            .error("No push token: \(error.localizedDescription)")
    }

    /// Moves the reminders when an alert says that a launch changed. iOS does not always wake the app for this.
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Task { completionHandler(await BackgroundRefresh.run() ? .newData : .failed) }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// Alerts are also shown while the app is open. Without this, iOS would drop them.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
