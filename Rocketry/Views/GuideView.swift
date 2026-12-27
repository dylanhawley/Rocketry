//
//  GuideView.swift
//  Rocketry
//

import SwiftUI

/// Shows what the app can do. It opens by itself the first time, and later from Settings.
struct GuideView: View {
    /// Set once the guide has been closed for the first time.
    static let hasSeenKey = "hasSeenGuide"

    enum Step: Int, CaseIterable {
        case welcome, goodToWatch, reminders, launchPage, flightPath, widgets

        var title: String {
            switch self {
            case .welcome: "Welcome to Rocketry"
            case .goodToWatch: "Know When to Look Up"
            case .reminders: "Never Miss a Launch"
            case .launchPage: "See the Whole Picture"
            case .flightPath: "See Where It Will Fly"
            case .widgets: "Keep the Next One in Sight"
            }
        }

        var text: String {
            switch self {
            case .welcome:
                "Every upcoming rocket launch, with the sky it is forecast to fly into."
            case .goodToWatch:
                "An eye marks launches with a good forecast. You set the limits."
            case .reminders:
                "Swipe left on a launch to be reminded 30 minutes before liftoff. Try it on this one."
            case .launchPage:
                "Tap a launch to open its page."
            case .flightPath:
                "Find the rocket's path in the sky before it lifts off, and a good place to watch from."
            case .widgets:
                "Put a countdown to the next launch on your Home Screen or Lock Screen."
            }
        }

        var next: Step? { Step(rawValue: rawValue + 1) }
        var previous: Step? { Step(rawValue: rawValue - 1) }
    }

    /// The button on the last page.
    var finishTitle = "Get Started"

    @State private var step = Step.welcome
    @AccessibilityFocusState private var isTitleFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(spacing: 20) {
                    header
                    content
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            // Fades out what is left to scroll to, instead of cutting it off above the button.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
                }
            }
            // On the scroll view, so that each page starts at its top.
            .id(step)
            .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
            continueButton
        }
        .foregroundStyle(.white)
        .background { GuideSky(step: step).ignoresSafeArea() }
        .preferredColorScheme(.dark)
    }

    private var topBar: some View {
        HStack {
            Button("Back", systemImage: "chevron.left") { step.previous.map(go(to:)) }
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
                .opacity(step.previous == nil ? 0 : 1)
                .disabled(step.previous == nil)
                .accessibilityHidden(step.previous == nil)
            Spacer()
            Button("Skip") { dismiss() }
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(.rect)
                .opacity(step.next == nil ? 0 : 1)
                .disabled(step.next == nil)
                .accessibilityHidden(step.next == nil)
        }
        .overlay { progress }
        .font(.body.weight(.medium))
        .buttonStyle(.plain)
        .padding(.horizontal, 24)
    }

    private var progress: some View {
        HStack(spacing: 8) {
            ForEach(Step.allCases, id: \.self) { other in
                Capsule()
                    .fill(.white.opacity(other == step ? 1 : 0.35))
                    .frame(width: other == step ? 20 : 7, height: 7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(step.rawValue + 1) of \(Step.allCases.count)")
    }

    private var header: some View {
        VStack(spacing: 12) {
            if step == .welcome {
                // A copy of the app icon, because an app can't draw its own icon by name.
                Image("GuideIcon")
                    .clipShape(.rect(cornerRadius: 27, style: .continuous))
                    .padding(.top, 48)
                    .padding(.bottom, 16)
                    .accessibilityHidden(true)
            }
            Text(step.title)
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isTitleFocused)
            Text(step.text)
                .font(.body.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .shadow(color: .black.opacity(0.4), radius: 3)
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome: GuideLaunchSites()
        case .goodToWatch: GuideGoodToWatch()
        case .reminders: GuideReminder()
        case .launchPage: GuideLaunchPage()
        case .flightPath: GuideFlightPath()
        case .widgets: GuideWidgets()
        }
    }

    private var continueButton: some View {
        Button {
            if let next = step.next { go(to: next) } else { dismiss() }
        } label: {
            Text(step.next == nil ? finishTitle : "Continue")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(.blue)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    private func go(to newStep: Step) {
        withAnimation(.smooth) { step = newStep }
        // VoiceOver would otherwise stay on the button.
        isTitleFocused = true
    }
}

/// An evening at Cape Canaveral, which gets darker with each page until the stars are out.
private struct GuideSky: View {
    let step: GuideView.Step

    var body: some View {
        // Sunset that day is at 5:32 PM, and it is fully dark by 7.
        let sunset = Date(timeIntervalSince1970: 1_798_237_920)
        let day = SolarDay(
            date: sunset.addingTimeInterval(Double(step.rawValue + 1) * 24 * 60),
            coordinate: GuideSample.location.coordinate,
            timeZone: GuideSample.timeZone)
        ZStack {
            SkyView(solarDay: day)
            // Faint enough to read text over.
            StarsView().opacity(0.6 * Double(step.rawValue) / Double(GuideView.Step.allCases.count - 1))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Pages

/// Chooses which launches to show, because the list leaves out other countries until told otherwise.
private struct GuideLaunchSites: View {
    @AppStorage(AppSettings.listFilterKey, store: AppSettings.store) private var filter = AppSettings.listFilter

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Show Launches").font(.headline)
            Picker("Show Launches", selection: $filter.area) {
                Text("Near You").tag(LaunchFilter.Area.nearYou)
                Text("US").tag(LaunchFilter.Area.unitedStates)
                    .accessibilityLabel("United States")
                Text("Worldwide").tag(LaunchFilter.Area.worldwide)
            }
            .pickerStyle(.segmented)
            Text(filter.area == .nearYou
                 ? "These are launches you could see from where you are. Your location is not sent to Rocketry."
                 : "You can change this with the button next to the search field, and choose single states, countries and spaceports.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .infoCard()
    }
}

/// Moves the eye on and off two launches with the real cloud limit.
private struct GuideGoodToWatch: View {
    @AppStorage("cloudCoverFilterEnabledKey", store: AppSettings.store) private var cloudCoverFilterEnabled = true
    @AppStorage("maxCloudCoverKey", store: AppSettings.store) private var maxCloudCover = 25.0

    var body: some View {
        VStack(spacing: 10) {
            ForEach([GuideSample.clear, GuideSample.cloudy], id: \.code) { launch in
                LaunchRow(launch: launch)
                    .accessibilityElement(children: .combine)
            }
            VStack(alignment: .leading, spacing: 8) {
                if cloudCoverFilterEnabled {
                    HStack {
                        Text("Maximum Cloud Cover")
                        Spacer()
                        Text("\(Int(maxCloudCover))%").monospacedDigit()
                    }
                    .font(.headline)
                    .accessibilityHidden(true)
                    Slider(value: $maxCloudCover, in: 0...100, step: 1) { Text("Maximum Cloud Cover") }
                        .accessibilityValue("\(Int(maxCloudCover))%")
                }
                Text("Limits for clouds, visibility and rain are in Settings, under Good to Watch Conditions.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.75))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .infoCard()
        }
    }
}

/// A launch to practice the swipe on. It sets no reminder, so iOS does not ask about notifications yet.
private struct GuideReminder: View {
    @State private var isOn = false

    var body: some View {
        VStack(spacing: 16) {
            // Swipe actions only work in a list.
            List {
                LaunchRow(launch: GuideSample.clear, isReminderOn: isOn)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 24, bottom: 0, trailing: 24))
                    .swipeActions(edge: .trailing) {
                        Button {
                            withAnimation { isOn.toggle() }
                        } label: {
                            Label(isOn ? "Turn Off" : "Remind Me", systemImage: isOn ? "bell.slash.fill" : "bell.fill")
                        }
                        .tint(isOn ? .gray : .indigo)
                    }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .contentMargins(.vertical, 0, for: .scrollContent)
            .frame(height: 120)
            // Reaches the edges of the screen, so that they don't cut the card off when it moves.
            .padding(.horizontal, -24)

            Label(
                isOn ? "That's it. A bell marks launches with a reminder." : "Swipe the launch to the left",
                systemImage: isOn ? "bell.fill" : "arrow.left"
            )
            .font(.headline)
            .contentTransition(.opacity)

            Text("This one is only for practice. To be alerted by rocket, place or forecast without swiping, go to Settings, then Launch Alerts.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.75))
        }
        .multilineTextAlignment(.center)
        .sensoryFeedback(.success, trigger: isOn) { _, isOn in isOn }
    }
}

private struct GuideLaunchPage: View {
    var body: some View {
        VStack(spacing: 10) {
            GuideSample.clear.weather.map { ConditionsView(weather: $0) }
                .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 20) {
                GuideRow(
                    symbol: "eye.fill", title: "How far away you can see it",
                    text: "A map with the visibility around the launch pad.")
                GuideRow(
                    symbol: "cloud.sun.fill", title: "The sky at liftoff",
                    text: "Clouds and rain in the forecast, drawn behind the page.")
                GuideRow(
                    symbol: "play.fill", title: "The webcast",
                    text: "Watch the launch live, or the replay afterward.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .infoCard()
        }
    }
}

/// Flies a launch through the picture that the app draws for a viewing spot.
private struct GuideFlightPath: View {
    /// In seconds after liftoff. Until the slider is moved, the picture shows the whole flight.
    @State private var time: TimeInterval?

    var body: some View {
        VStack(spacing: 10) {
            if let spot = GuideSample.spot {
                VStack(spacing: 0) {
                    SpotSceneView(
                        launch: GuideSample.night, details: nil, spot: spot,
                        style: time.map { .moment($0) } ?? .longExposure)
                        .frame(height: 230)
                    HStack(spacing: 12) {
                        Text(time.map { MissionClock.text(forOffset: $0) } ?? "Drag to fly it")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .accessibilityHidden(true)
                        Slider(value: Binding { time ?? 0 } set: { time = $0 }, in: 0...300) {
                            Text("Time after liftoff")
                        }
                        .accessibilityValue(MissionClock.text(forOffset: time ?? 0))
                    }
                    .padding()
                }
                .infoCard()
                .clipShape(.rect(cornerRadius: 16))
            }
            VStack(alignment: .leading, spacing: 20) {
                GuideRow(
                    symbol: "arkit", title: "The path in the sky",
                    text: "On a launch's page, point your phone to see where it will fly and where its booster comes back.")
                GuideRow(
                    symbol: "binoculars.fill", title: "Where to watch",
                    text: "For Florida launches, compare viewing spots and see how the launch would look from each.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .infoCard()
        }
    }
}

private struct GuideWidgets: View {
    var body: some View {
        VStack(spacing: 24) {
            GuideWidgetPicture()
            VStack(alignment: .leading, spacing: 20) {
                GuideRow(
                    symbol: "apps.iphone", title: "Home Screen",
                    text: "Touch and hold the background, tap Edit, then Add Widget, and search for Rocketry.")
                GuideRow(
                    symbol: "lock.fill", title: "Lock Screen",
                    text: "Touch and hold the Lock Screen, tap Customize, then tap the widgets under the time.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .infoCard()
        }
    }
}

private struct GuideRow: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A picture of the small widget. The real one belongs to the widget extension.
private struct GuideWidgetPicture: View {
    var body: some View {
        let launch = GuideSample.clear
        let countdown = Countdown(from: .now, to: launch.net)
        VStack(alignment: .leading, spacing: 0) {
            Text(launch.mission)
                .font(.system(size: 15, weight: .semibold))
                .shadow(color: .black.opacity(0.5), radius: 2)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(countdown.number).font(.system(size: 44, weight: .light))
                Text(countdown.unit).font(.system(size: 13, weight: .semibold))
            }
            .shadow(color: .black.opacity(0.5), radius: 2)
            Spacer(minLength: 0)
            Image(systemName: "sun.max.fill")
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 15))
                .shadow(color: .black.opacity(0.5), radius: 2)
                .padding(.bottom, 3)
            Text(launch.net.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                .skyTinted()
                .font(.system(size: 13, weight: .semibold))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding()
        .frame(width: 158, height: 158, alignment: .leading)
        .background {
            SkyView(launch: launch, isCompact: true).overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.22)], startPoint: .center, endPoint: .bottom)
            }
        }
        .clipShape(.rect(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The Rocketry widget, counting down to a launch")
    }
}

// MARK: - Sample launches

/// Made-up launches for the guide. They are never saved, so they don't reach the list or the widgets.
@MainActor
enum GuideSample {
    nonisolated static let timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
    nonisolated static let location = Location(
        name: "Cape Canaveral", locality: "Cape Canaveral, FL, USA",
        longitude: -80.577, latitude: 28.562, details: "")

    static let clear = launch(code: "guide-clear", mission: "Clear Skies", hour: 10, cloudCover: 0.05)
    static let cloudy = launch(code: "guide-cloudy", mission: "Some Clouds", hour: 15, cloudCover: 0.45)

    /// Late enough to be dark all year. Its orbit gives it a known path.
    static let night = launch(
        code: "guide-night", mission: "Night Launch", hour: 22, cloudCover: 0.05,
        vehicle: "Falcon 9", details: "To the International Space Station.", boosterReturns: true)
    /// Where `night` is pictured from.
    static let spot = ViewingSpot.all.first { $0.id == "cocoa-beach-pier" }

    /// A launch tomorrow with nothing against watching it except the clouds.
    private static func launch(
        code: String, mission: String, hour: Int, cloudCover: Double,
        vehicle: String = "", details: String = "", boosterReturns: Bool? = nil
    ) -> Launch {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let tomorrow = Date.now.addingTimeInterval(24 * 60 * 60)
        let net = calendar.date(bySettingHour: hour, minute: 30, second: 0, of: tomorrow) ?? tomorrow

        return Launch(
            code: code, url: "", status: "Go", last_updated: .now,
            net: net, window_start: net, window_end: net, net_precision: "MIN",
            launch_service_provider: "\(Int((cloudCover * 100).rounded()))% cloud cover", vehicle: vehicle, mission: mission,
            details: details, orbit: "LEO", pad: location.name, pad_locality: location.locality, pad_details: "",
            country_code: "USA", longitude: location.longitude, latitude: location.latitude,
            timezone_name: timeZone.identifier,
            weather: WeatherModel(
                cloudCover: cloudCover, condition: cloudCover < 0.25 ? .clear : .partlyCloudy,
                symbolName: "sun.max", humidity: 0.5, isDaylight: true, precipitationChance: 0,
                temperature: 20, apparentTemperature: 20, uvIndex: 4, visibility: 45_000),
            boosterReturns: boosterReturns
        )
    }
}

#Preview {
    GuideView()
}
