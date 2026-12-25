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
            ForEach(futureLaunches) { row(for: $0) }
            if !pastLaunches.isEmpty {
                Section("Past Launches") {
                    ForEach(pastLaunches) { row(for: $0) }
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
    }

    private func row(for launch: Launch) -> some View {
        LaunchRow(launch: launch)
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
