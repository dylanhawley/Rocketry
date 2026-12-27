//
//  LaunchList.swift
//  Rocketry
//
//  Created by Dylan Hawley on 8/27/24.
//

import SwiftUI
import SwiftData

struct LaunchList: View {
    @Query private var allFutureLaunches: [Launch]
    @Query private var allPastLaunches: [Launch]
    @Namespace private var namespace
    @State private var playing: PlayingWebcast?
    @State private var showingNotificationsOff = false
    @State private var showingUndated = false
    @State private var hasOpened = false
    /// Whether the list was left where it opens. Only scrolling changes this, not rows that move the heading.
    @State private var isAtHeading = true
    /// How far the heading is below the place where the list opens.
    @State private var headingOffset: CGFloat = 0
    /// Whether the heading has scrolled under the bar, which then shows the title instead.
    @Binding private var isHeadingHidden: Bool
    @State private var listHeight: CGFloat = 0
    @State private var barHeight: CGFloat = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL

    private let searchText: String
    private let filter: LaunchFilter
    private let changeFilter: () -> Void
    private let viewingPreferences = ViewingPreferences()
    private let userLocation = UserLocation.shared
    private let isRefreshing: Bool
    private let refreshError: String?

    init(
        searchText: String = String(),
        filter: LaunchFilter = LaunchFilter(),
        isRefreshing: Bool = false,
        refreshError: String? = nil,
        isHeadingHidden: Binding<Bool> = .constant(false),
        changeFilter: @escaping () -> Void = {}
    ) {
        self.searchText = searchText
        self.filter = filter
        self.changeFilter = changeFilter
        self.isRefreshing = isRefreshing
        self.refreshError = refreshError
        _isHeadingHidden = isHeadingHidden

        let oldest = Calendar.current.date(byAdding: .day, value: -LaunchResultCollection.historyDays, to: Date())
        _allFutureLaunches = Query(
            filter: Launch.predicate(searchText: searchText, onlyFutureLaunches: true),
            sort: \Launch.net, order: .forward)
        _allPastLaunches = Query(
            filter: Launch.predicate(searchText: searchText, onlyPastLaunches: true, startDate: oldest),
            sort: \Launch.net, order: .reverse)
    }

    /// Distances and forecasts can't be part of a query, so the launches are filtered here.
    private var matcher: LaunchMatcher {
        LaunchMatcher(filter: filter, thresholds: viewingPreferences.thresholds, viewpoint: userLocation.viewpoint)
    }
    private var futureLaunches: [Launch] { allFutureLaunches.filter(matcher.matches) }
    private var pastLaunches: [Launch] { allPastLaunches.filter(matcher.matches) }

    private var isEmpty: Bool { futureLaunches.isEmpty && pastLaunches.isEmpty }

    private var isSearching: Bool { !searchText.isEmpty }

    /// The past launches above the heading, oldest first, so that scrolling up goes back in time.
    ///
    /// Search results have them at the end instead, because there they would be out of sight.
    private var launchesAbove: [Launch] {
        isSearching ? [] : pastLaunches.reversed().filter { $0 != liveLaunch }
    }

    var body: some View {
        ScrollViewReader { proxy in
            list(proxy: proxy)
                // Not after closing a launch, which should leave the list where it was.
                .onAppear {
                    if !hasOpened { openAtNextLaunch(proxy) }
                    hasOpened = true
                }
                .onChange(of: launchesAbove.map(\.code)) {
                    // A launch that moves above the heading should not push it down, unless someone is looking there.
                    if isAtHeading || pastLaunches.isEmpty { openAtNextLaunch(proxy) }
                }
                .onScrollPhaseChange { _, phase in isAtHeading = phase == .idle && abs(headingOffset) < 60 }
                .onChange(of: filter) { openAtNextLaunch(proxy) }
                .onChange(of: searchText) { openAtNextLaunch(proxy) }
        }
    }

    private static let headingID = "heading"

    private func openAtNextLaunch(_ proxy: ScrollViewProxy) {
        isAtHeading = true
        proxy.scrollTo(Self.headingID, anchor: .top)
        // Again after this update, because rows that were just added can still push the heading down.
        Task { proxy.scrollTo(Self.headingID, anchor: .top) }
    }

    private func list(proxy: ScrollViewProxy) -> some View {
        let upcoming = UpcomingLaunches(futureLaunches.filter { $0 != liveLaunch }, isSearching: isSearching)
        return List {
            ForEach(launchesAbove) { row(for: $0) }
            // The list only finds a row that is out of sight by the identifier that a ForEach gives it.
            ForEach([Self.headingID], id: \.self) { _ in
                if isSearching {
                    // Only marks the top of the search results.
                    Color.clear
                        .frame(height: 0)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .accessibilityHidden(true)
                } else {
                    heading(proxy: proxy)
                }
            }
            if let refreshError, !isEmpty {
                Label("Showing saved launches. \(refreshError)", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            if isEmpty {
                // In a row of the list, so that it moves along when the list is pulled down.
                emptyState
                    // Otherwise a tap anywhere in the row presses its buttons.
                    .buttonStyle(.borderless)
                    // Its own height is the least, so that large text is not cut off.
                    .frame(maxWidth: .infinity, minHeight: listHeight * 0.58)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            if let liveLaunch, let webcast = LaunchDetails.shared[liveLaunch]?.featuredVideo {
                liveRow(for: liveLaunch, webcast: webcast)
            }
            ForEach(upcoming.listed) { row(for: $0) }
            if !upcoming.folded.isEmpty {
                undatedToggle(count: upcoming.folded.count, isAfterOthers: !upcoming.listed.isEmpty)
                if showingUndated {
                    ForEach(upcoming.folded) { row(for: $0) }
                }
            }
            if isSearching, !pastLaunches.isEmpty {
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
            if !launchesAbove.isEmpty {
                // Lets a short list open at the heading as well.
                Color.clear
                    .frame(height: spaceBelow(rowCount: upcoming.listed.count + (liveLaunch == nil ? 0 : 1)))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .accessibilityHidden(true)
            }
        }
        .navigationDestination(for: Launch.self) { launch in
            LaunchDetailView(launch: launch)
                .navigationTransition(.zoom(sourceID: launch.id, in: namespace))
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        }
        .listStyle(.plain)
        // Rows without content should not take up space.
        .environment(\.defaultMinListRowHeight, 0)
        // Otherwise the latest past launch shines through the bar when the list opens.
        .overlay(alignment: .top) {
            Color.clear.frame(height: 0).background(.black, ignoresSafeAreaEdges: .top)
        }
        // Measured from the top of the screen, because the area below the bar shrinks while refreshing.
        .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.top } action: { listHeight = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { barHeight = $0 }
        // Rows that slide in above the heading would undo the scrolling to it.
        .transaction(value: launchesAbove.map(\.code)) { $0.animation = nil }
        .animation(.default, value: futureLaunches)
        .animation(.default, value: pastLaunches)
        .animation(.default, value: liveLaunch)
        .missionView(for: $playing)
        .notificationsOffAlert(isPresented: $showingNotificationsOff)
        .task(id: WebcastTask(isActive: scenePhase == .active, matcher: matcher)) { await followWebcasts() }
    }

    /// The launch whose webcast is on air, which goes to the top of the list.
    private var liveLaunch: Launch? {
        (futureLaunches + pastLaunches).first { launch in
            launch.mayBeLive() && LaunchDetails.shared[launch]?.featuredVideo?.isLive == true
        }
    }

    /// What the check for webcasts depends on.
    private struct WebcastTask: Equatable {
        let isActive: Bool
        let matcher: LaunchMatcher
    }

    /// Checks the launch that is about to happen for a webcast, for as long as the list is in use.
    private func followWebcasts() async {
        guard scenePhase == .active else { return }
        while !Task.isCancelled {
            let now = Date.now
            let nearby = FetchDescriptor(predicate: Launch.predicate(
                searchText: "",
                startDate: now.addingTimeInterval(-12 * 60 * 60), endDate: now.addingTimeInterval(12 * 60 * 60)))
            if let launches = try? modelContext.fetch(nearby).filter(matcher.matches),
               let launch = Launch.liveCandidate(among: launches) {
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
        styled(LaunchRow(launch: launch, isGoodToWatch: matcher.isGoodToWatch(launch)), for: launch)
    }

    /// The list's title, with the past launches above it and the upcoming ones below.
    private func heading(proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Launches")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            // Always says what the list is limited to, so that a short list doesn't look like missing launches.
            Text(filter.text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let newest = launchesAbove.last {
                Button {
                    withAnimation { proxy.scrollTo(newest.id, anchor: .center) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.up").accessibilityHidden(true)
                        Text(launchesAbove.count == 1 ? "1 launch in the past week"
                            : "\(launchesAbove.count) launches in the past week")
                    }
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 10)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Scrolls up to past launches")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .scrollView(axis: .vertical))
        } action: { frame in
            // The scroll view starts at the top of the screen, behind the bar.
            headingOffset = frame.minY - barHeight
            updateHeadingHidden()
        }
        // Scrolling fast removes the row before its last position is known. Closing a launch brings it back in place.
        .onAppear { updateHeadingHidden() }
        .onDisappear { isHeadingHidden = true }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 8, trailing: 20))
    }

    private func updateHeadingHidden() {
        isHeadingHidden = headingOffset < -40 || headingOffset + barHeight > listHeight
    }

    /// The room needed for the heading to reach the top of the screen above only a few launches.
    private func spaceBelow(rowCount: Int) -> CGFloat {
        max(0, listHeight - 300 - CGFloat(rowCount) * 130)
    }

    /// Shows or hides the launches that have no date yet, which would otherwise push the past ones out of reach.
    private func undatedToggle(count: Int, isAfterOthers: Bool) -> some View {
        Button {
            withAnimation { showingUndated.toggle() }
        } label: {
            HStack {
                Text(isAfterOthers ? "\(count) More Without a Set Date" : "\(count) Without a Set Date")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(showingUndated ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal)
            .frame(minHeight: 54)
            // Plain, like the cards it hides.
            .background(SkyView(solarDay: nil, scene: .clear, isCompact: true))
            .cornerRadius(15)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(showingUndated ? "Expanded" : "Collapsed")
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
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
        } else if isRefreshing, allFutureLaunches.isEmpty, allPastLaunches.isEmpty {
            ProgressView("Loading Launches")
        } else if let refreshError {
            ContentUnavailableView {
                Label("Couldn't Load Launches", systemImage: "wifi.exclamationmark")
            } description: {
                Text("\(refreshError)\nPull down to try again.")
            }
        } else if filter.area == .nearYou, userLocation.viewpoint == nil {
            ContentUnavailableView {
                Label("Where Are You?", systemImage: "location.slash")
            } description: {
                Text("Rocketry needs your approximate location to find launches you could see.")
            } actions: {
                if userLocation.isDenied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                Button("Show Other Launches", action: changeFilter)
            }
        } else if !allFutureLaunches.isEmpty || !allPastLaunches.isEmpty {
            ContentUnavailableView {
                Label("No Launches to Show", systemImage: "line.3.horizontal.decrease")
            } description: {
                Text("None of the upcoming launches match \(filter.text).")
            } actions: {
                Button("Show Other Launches", action: changeFilter)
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
