//
//  ContentView.swift
//  Rocketry
//
//  Created by Dylan Hawley on 10/16/23.
//

import Network
import SwiftUI
import SwiftData
import WidgetKit

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    @State private var searchText: String = String()
    @AppStorage("usePadTimeZone") private var usePadTimeZone: Bool = false
    @AppStorage(AppSettings.listFilterKey, store: AppSettings.store) private var listFilter = AppSettings.listFilter
    @AppStorage(AppSettings.alertFilterKey, store: AppSettings.store) private var alertFilter: LaunchFilter?
    private let userLocation = UserLocation.shared
    @State private var showingFilter = false
    @State private var showingSettings = false
    @AppStorage(GuideView.hasSeenKey) private var hasSeenGuide = false
    @State private var showingGuide = false
    @State private var path: [Launch] = []
    @State private var isRefreshing = false
    @State private var refreshError: String?

    var body: some View {
        NavigationStack(path: $path) {
            LaunchList(
                searchText: searchText,
                filter: listFilter,
                isRefreshing: isRefreshing,
                refreshError: refreshError,
                changeFilter: { showingFilter = true }
            )
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Launches")
            .navigationTitle("Launches")
            .navigationBarTitleDisplayMode(.large)
            .background(LargeTitleExpander())
            .refreshable { await refresh(minimumInterval: 60) }
            .preferredColorScheme(.dark)
            .scrollIndicators(.never)
            .toolbar {
                ToolbarItem(placement: .largeSubtitle) {
                    Button { showingFilter = true } label: {
                        HStack(spacing: 4) {
                            Text(listFilter.text)
                            Image(systemName: "chevron.down").imageScale(.small)
                        }
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.tint)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Showing \(listFilter.text)")
                    .accessibilityHint("Chooses which launches to show")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showingFilter = true } label: {
                            Label("Show Launches", systemImage: "line.3.horizontal.decrease")
                        }
                        Picker(selection: $usePadTimeZone, label: Text("Select Timezone")) {
                            Text("System Timezone").tag(false)
                            Text("Launch Pad Timezone").tag(true)
                        }
                        Button { showingSettings.toggle() } label: {
                            Label("Settings", systemImage: "gear")
                        }
                    } label: {
                        Label("Options", systemImage: "ellipsis")
                    }
                    .foregroundStyle(Color.white)
                }
            }
        }
        .onChange(of: scenePhase, initial: true) {
            switch scenePhase {
            case .active:
                userLocation.update()
                Task { await refresh(minimumInterval: 5 * 60) }
            case .background: BackgroundRefresh.schedule()
            default: break
            }
        }
        .task {
            // Catches up as soon as the phone is back online while the app is open.
            var wasOffline = false
            for await path in NWPathMonitor() {
                let isOffline = path.status != .satisfied
                if wasOffline, !isOffline { await refresh(minimumInterval: 60) }
                wasOffline = isOffline
            }
        }
        .onChange(of: listFilter) { WidgetCenter.shared.reloadAllTimelines() }
        .onChange(of: [listFilter.area, alertFilter?.area]) { userLocation.update() }
        .onChange(of: alertFilter) { Task { await LaunchReminders.shared.update() } }
        .onChange(of: userLocation.viewpoint) { Task { await updateNearYou() } }
        .sheet(isPresented: $showingFilter) { ListFilterView() }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
        }
        .fullScreenCover(isPresented: $showingGuide, onDismiss: { hasSeenGuide = true }) {
            GuideView()
        }
        .onAppear {
            guard !hasSeenGuide else { return }
            // The guide is there from the start, instead of sliding over the list.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { showingGuide = true }
        }
    }

    /// Loads the weather where the user is now, which is not known yet or was for another place.
    private func updateNearYou() async {
        guard let launches = try? modelContext.fetch(FetchDescriptor<Launch>()) else { return }
        launches.forEach { $0.viewerWeather = nil }
        if let viewpoint = userLocation.viewpoint {
            await LaunchResultCollection.updateWeather(for: launches.filter {
                $0.net > .now && $0.needsWeather() && viewpoint.canSee($0)
            })
        }
        try? modelContext.save()
        WidgetCenter.shared.reloadAllTimelines()
        await LaunchReminders.shared.sync(with: launches)
    }

    private func refresh(minimumInterval: TimeInterval) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        // Pulling to refresh cancels its task when the list redraws, so the work gets its own.
        let context = modelContext
        let canDelete = path.isEmpty
        let work = Task { @MainActor in
            try await LaunchResultCollection.refresh(
                modelContext: context,
                minimumInterval: minimumInterval,
                canDelete: canDelete
            )
        }
        do {
            // The widgets read the same saved launches, so they only change after a download.
            if try await work.value { WidgetCenter.shared.reloadAllTimelines() }
            refreshError = nil
        } catch {
            refreshError = error.localizedDescription
        }

        if let launches = try? context.fetch(FetchDescriptor<Launch>()) {
            await LaunchReminders.shared.sync(with: launches)
        }
    }
}

/// Shows the large title from the start.
///
/// With an always visible search field, the navigation bar first appears with its title collapsed,
/// and the list jumps when the title expands later, such as after closing a launch.
private struct LargeTitleExpander: UIViewControllerRepresentable {
    final class Controller: UIViewController {
        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            navigationController?.navigationBar.sizeToFit()
        }
    }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}
}

#Preview {
    ContentView()
        .modelContainer(for: Launch.self, inMemory: true)
}
