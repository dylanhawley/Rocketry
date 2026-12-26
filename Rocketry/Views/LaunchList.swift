//
//  LaunchList.swift
//  Rocketry
//
//  Created by Dylan Hawley on 8/27/24.
//

import SwiftUI
import SwiftData

struct LaunchList: View {
    @Query private var futureLaunches: [Launch]
    @Query private var pastLaunches: [Launch]
    @Namespace private var namespace
    @State private var playing: PlayingWebcast?
    @State private var showingNotificationsOff = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext

    private let searchText: String
    private let onlyUSLaunches: Bool
    private let isRefreshing: Bool
    private let refreshError: String?

    init(
        searchText: String = String(),
        onlyUSLaunches: Bool = true,
        isRefreshing: Bool = false,
        refreshError: String? = nil
    ) {
        self.searchText = searchText
        self.onlyUSLaunches = onlyUSLaunches
        self.isRefreshing = isRefreshing
        self.refreshError = refreshError

        let oldest = Calendar.current.date(byAdding: .day, value: -LaunchResultCollection.historyDays, to: Date())
        _futureLaunches = Query(
            filter: Launch.predicate(searchText: searchText, onlyFutureLaunches: true, onlyUSLaunches: onlyUSLaunches),
            sort: \Launch.net, order: .forward)
        _pastLaunches = Query(
            filter: Launch.predicate(searchText: searchText, onlyPastLaunches: true, onlyUSLaunches: onlyUSLaunches, startDate: oldest),
            sort: \Launch.net, order: .reverse)
    }

    private var isEmpty: Bool { futureLaunches.isEmpty && pastLaunches.isEmpty }

    var body: some View {
        List {
            if let refreshError, !isEmpty {
                Label("Showing saved launches. \(refreshError)", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            if let liveLaunch, let webcast = LaunchDetails.shared[liveLaunch]?.featuredVideo {
                liveRow(for: liveLaunch, webcast: webcast)
            }
            ForEach(futureLaunches.filter { $0 != liveLaunch }) { row(for: $0) }
            if !pastLaunches.isEmpty {
                Section("Past Launches") {
                    ForEach(pastLaunches.filter { $0 != liveLaunch }) { row(for: $0) }
                }
            }
            if !isEmpty {
                AttributionView()
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        }
        .overlay {
            if isEmpty { emptyState }
        }
        .navigationDestination(for: Launch.self) { launch in
            LaunchDetailView(launch: launch)
                .navigationTransition(.zoom(sourceID: launch.id, in: namespace))
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        }
        .listStyle(.plain)
        .animation(.default, value: futureLaunches)
        .animation(.default, value: pastLaunches)
        .animation(.default, value: liveLaunch)
        .missionView(for: $playing)
        .notificationsOffAlert(isPresented: $showingNotificationsOff)
        .task(id: [scenePhase == .active, onlyUSLaunches]) { await followWebcasts() }
    }

    /// The launch whose webcast is on air, which goes to the top of the list.
    private var liveLaunch: Launch? {
        (futureLaunches + pastLaunches).first { launch in
            launch.mayBeLive() && LaunchDetails.shared[launch]?.featuredVideo?.isLive == true
        }
    }

    /// Checks the launch that is about to happen for a webcast, for as long as the list is in use.
    private func followWebcasts() async {
        guard scenePhase == .active else { return }
        while !Task.isCancelled {
            let now = Date.now
            let nearby = FetchDescriptor(predicate: Launch.predicate(
                searchText: "", onlyUSLaunches: onlyUSLaunches,
                startDate: now.addingTimeInterval(-12 * 60 * 60), endDate: now.addingTimeInterval(12 * 60 * 60)))
            if let launches = try? modelContext.fetch(nearby), let launch = Launch.liveCandidate(among: launches) {
                await LaunchDetails.shared.load(launch)
            }
            // Details that are still fresh are not downloaded again.
            try? await Task.sleep(for: .seconds(15))
        }
    }

    private func liveRow(for launch: Launch, webcast: LaunchDetailed.VidURL) -> some View {
        styled(LiveLaunchRow(launch: launch), for: launch)
            .overlay(alignment: .bottomTrailing) {
                WatchButton(launch: launch, webcast: webcast, playing: $playing, isCompact: true)
                    .padding(.trailing, 14)
                    .padding(.bottom, 16)
            }
    }

    private func row(for launch: Launch) -> some View {
        styled(LaunchRow(launch: launch), for: launch)
    }

    /// Lays out a row and links it to the launch's page.
    private func styled(_ row: some View, for launch: Launch) -> some View {
        row
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            // The default insets differ between iOS versions. These leave 10 points between launches.
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
            .matchedTransitionSource(id: launch.id, in: namespace) { source in
                source.clipShape(RoundedRectangle(cornerRadius: 15))
            }
            .overlay(
                NavigationLink("", value: launch).opacity(0)
            )
            .swipeActions(edge: .trailing) {
                ReminderSwipeButton(launch: launch, showingDenied: $showingNotificationsOff)
            }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !searchText.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else if isRefreshing {
            ProgressView("Loading Launches")
        } else if let refreshError {
            ContentUnavailableView {
                Label("Couldn't Load Launches", systemImage: "wifi.exclamationmark")
            } description: {
                Text("\(refreshError)\nPull down to try again.")
            }
        } else {
            ContentUnavailableView("No Launches", image: "rocket", description: Text("Pull down to refresh."))
        }
    }
}

#if DEBUG
#Preview {
    LaunchList()
        .modelContainer(PreviewSampleData.container)
}
#endif
