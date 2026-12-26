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
    @AppStorage(AppSettings.alertProfileKey, store: AppSettings.store) private var alertProfile = AlertProfile()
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
            // At the bottom of the screen on iPhone, like in Apple Weather.
            .searchable(text: $searchText, placement: .toolbar, prompt: "Search Launches")
            .navigationTitle("Launches")
            // Always says what the list is limited to, so that a short list doesn't look like missing launches.
            .navigationSubtitle(listFilter.text)
            .navigationBarTitleDisplayMode(.large)
            .background(LargeTitleExpander())
            .refreshable { await refresh(minimumInterval: 60) }
            .preferredColorScheme(.dark)
            .scrollIndicators(.never)
            .toolbar {
                // The subtitle's own text is tiny under the large title.
                ToolbarItem(placement: .largeSubtitle) {
                    Text(listFilter.text)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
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
                ToolbarItem(placement: .bottomBar) {
                    Button { showingFilter = true } label: {
                        Label("Show Launches", systemImage: "line.3.horizontal.decrease")
                    }
                    .tint(listFilter.showsEverything ? .white : .accentColor)
                    // The bar leaves out an accessibility value.
                    .accessibilityLabel("Show Launches, \(listFilter.text)")
                }
                ToolbarSpacer(.fixed, placement: .bottomBar)
                DefaultToolbarItem(kind: .search, placement: .bottomBar)
            }
        }
        .requestsReview(afterClosing: path.last, isSearching: !searchText.isEmpty)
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
        .onChange(of: [listFilter.area == .nearYou, alertProfile.usesLocation]) { userLocation.update() }
        .onChange(of: alertProfile) { Task { await LaunchReminders.shared.update() } }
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

/// Keeps the title large after closing a launch, when it would otherwise stay collapsed above a list at its top.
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
