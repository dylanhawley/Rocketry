//
//  LaunchDetailView.swift
//  Rocketry
//
//  Created by Dylan Hawley on 11/7/24.
//

import SwiftUI

struct LaunchDetailView: View {
    let launch: Launch
    @State private var photo: LaunchPhoto?
    /// Whether the photo is there or is known to be missing.
    @State private var isPhotoSettled = false
    @State private var playing: PlayingWebcast?
    @AppStorage("usePadTimeZone") private var usePadTimeZone: Bool = false

    init(launch: Launch) {
        self.launch = launch
        // A photo that was loaded before is there from the start, so that nothing has to move.
        if let details = LaunchDetails.shared[launch], details.featuredVideo != nil,
           let known = LaunchPhoto.loaded(for: details) {
            _photo = State(initialValue: known)
            _isPhotoSettled = State(initialValue: true)
        }
    }

    private var details: LaunchDetailed? { LaunchDetails.shared[launch] }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    if let photo, let webcast = details?.featuredVideo {
                        WebcastSection(launch: launch, webcast: webcast, playing: $playing)
                            .padding(.top, clearance(for: photo, in: proxy))
                            .background(alignment: .top) {
                                FadingPhoto(photo: photo, width: proxy.size.width, topInset: proxy.safeAreaInsets.top)
                                    // From the top of the screen, behind the navigation bar.
                                    .offset(y: -proxy.safeAreaInsets.top - 16)
                            }
                            .transition(.opacity)
                    }
                    header
                    if photo == nil, isPhotoSettled, let webcast = details?.featuredVideo {
                        WebcastSection(launch: launch, webcast: webcast, playing: $playing)
                    }

                    // Launch details
                    VStack(alignment: .leading) {
                        MissionDetailsView(launch: launch)
                        if showsPath {
                            LaunchPathCard(launch: launch)
                            SpotListCard(launch: launch)
                        }
                        PadMapView(location: launch.location, visibility: launch.weather?.visibility)
                        launch.weather.map { ConditionsView(weather: $0) }
                        footer
                    }
                }
                .padding()
            }
            .scrollIndicators(.hidden)
        }
        .background(
            WeatherAnimationView(launch: launch)
            .ignoresSafeArea()
        )
        .task { await LaunchDetails.shared.follow(launch) }
        .missionView(for: $playing)
        .task(id: photoSource) { await loadPhoto() }
    }

    /// Whether the launch is close enough to look for its path in the sky, or is flying right now.
    private var showsPath: Bool {
        guard launch.net > .now.addingTimeInterval(-10 * 60) else { return false }
        return launch.schedule.hasTime || launch.net < .now.addingTimeInterval(30 * 24 * 60 * 60)
    }

    /// The space above the watch button, inside the scroll view.
    private func clearance(for photo: LaunchPhoto, in proxy: GeometryProxy) -> CGFloat {
        let inset = proxy.safeAreaInsets.top
        return max(FadingPhoto.clearance(for: photo, width: proxy.size.width, topInset: inset) - inset, 0)
    }

    private var header: some View {
        VStack(alignment: .leading) {
            Text(launch.mission.removingParenthesizedText())
                .font(.largeTitle)
                .bold()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .shadow(color: .black.opacity(0.4), radius: 2)
            FormattedDateView(schedule: launch.schedule, timeZone: usePadTimeZone ? launch.timeZone : .current)
                .shadow(color: .black.opacity(0.4), radius: 2)
            if launch.net > .now {
                HStack {
                    if launch.schedule.hasTime {
                        Text("In \(Text(launch.net, style: .relative))")
                            .monospacedDigit()
                            .shadow(color: .black.opacity(0.2), radius: 2)
                    }
                    Spacer()
                    ReminderButton(launch: launch)
                }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 4) {
            Text("Last updated: \(launch.last_updated.formatted())")
            if photo?.isThumbnail == false, let credit = details?.image?.credit, !credit.isEmpty {
                Text("Photo: \(credit)")
            }
        }
        .font(.footnote)
        .foregroundColor(.secondary)
        .padding(.top, 16)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    /// Changes when there is another picture to load. A launch without a webcast has none.
    private var photoSource: String? {
        guard let details, let webcast = details.featuredVideo else { return nil }
        return details.image?.image_url ?? webcast.feature_image ?? webcast.url
    }

    /// The watch button and photo appear together, so that the page makes room only once.
    private func loadPhoto() async {
        guard let details, details.featuredVideo != nil else { return }
        let loaded = await LaunchPhoto.load(for: details)
        guard !Task.isCancelled else { return }
        guard loaded != photo || !isPhotoSettled else { return }
        withAnimation(.smooth) {
            photo = loaded
            isPhotoSettled = true
        }
    }
}

struct CustomLabel: LabelStyle {
    var spacing: Double = 0.0
    
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: spacing) {
            configuration.icon
            configuration.title
        }
    }
}

extension View {
    /// Puts the view on a card that lets the sky show through, dark enough to read white text on.
    func infoCard() -> some View {
        background {
            RoundedRectangle(cornerRadius: 16)
                .fill(.black.opacity(0.4))
                .strokeBorder(.white.opacity(0.15), lineWidth: 0.5)
        }
    }
}

#if DEBUG
#Preview {
    ModelContainerPreview(PreviewSampleData.inMemoryContainer) {
        LaunchDetailView(launch: Launch.sampleLaunches[2])
    }
}
#endif
