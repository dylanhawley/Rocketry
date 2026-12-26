//
//  LaunchFilterView.swift
//  Rocketry
//

import SwiftData
import SwiftUI

/// The sheet that chooses what the list shows.
struct ListFilterView: View {
    @AppStorage(AppSettings.listFilterKey, store: AppSettings.store) private var filter = AppSettings.listFilter
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                LaunchAreaSection(filter: Binding { filter } set: { filter = $0 ?? filter })
                Section {
                    Toggle(isOn: $filter.onlyGoodToWatch) {
                        Label("Only Good to Watch", systemImage: "eye.fill")
                    }
                } footer: {
                    Text("Leaves out launches without a good forecast. Forecasts reach 10 days ahead.")
                }
            }
            .navigationTitle("Show Launches")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
    }
}

/// The page in Settings that chooses which launches get a reminder by themselves.
struct AlertFilterView: View {
    @Binding var filter: LaunchFilter?

    var body: some View {
        Form {
            LaunchAreaSection(filter: $filter, allowsNone: true)
        }
        .navigationTitle("Every Launch")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The choice between launches near the user, in the United States, worldwide and in some places.
private struct LaunchAreaSection: View {
    /// `nil` stands for no launches.
    @Binding var filter: LaunchFilter?
    var allowsNone = false

    var body: some View {
        Section {
            if allowsNone {
                row("Off", symbol: "bell.slash.fill", isChosen: filter == nil) { filter = nil }
            }
            row("Near You", detail: "Ones you could see from where you are", symbol: "location.fill", area: .nearYou)
            row("United States", symbol: "flag.fill", area: .unitedStates)
            row("Worldwide", symbol: "globe", area: .worldwide)
            NavigationLink {
                PlacesView(filter: Binding { filter ?? LaunchFilter(area: .places) } set: { filter = $0 })
            } label: {
                HStack {
                    label("Places You Choose", detail: filter?.placesText, symbol: "mappin.and.ellipse")
                    Spacer()
                    if filter?.area == .places { checkmark }
                }
            }
            .accessibilityAddTraits(filter?.area == .places ? .isSelected : [])
        } footer: {
            if filter?.area == .nearYou { LocationNote() }
        }
    }

    private func row(_ title: String, detail: String? = nil, symbol: String, area: LaunchFilter.Area) -> some View {
        row(title, detail: detail, symbol: symbol, isChosen: filter?.area == area) {
            var changed = filter ?? LaunchFilter()
            changed.area = area
            filter = changed
        }
    }

    private func row(
        _ title: String, detail: String? = nil, symbol: String, isChosen: Bool, choose: @escaping () -> Void
    ) -> some View {
        Button(action: choose) {
            HStack {
                label(title, detail: detail, symbol: symbol)
                Spacer()
                if isChosen { checkmark }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var checkmark: some View {
        Image(systemName: "checkmark")
            .fontWeight(.semibold)
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
    }

    private func label(_ title: String, detail: String?, symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(.tint)
        }
    }
}

/// Says what happens with the user's location, or why there is none.
struct LocationNote: View {
    private let location = UserLocation.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if location.isDenied {
                Text("Rocketry needs your approximate location to find launches you could see.")
                Button("Allow Location in Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .font(.footnote)
            } else {
                Text("How far you can see depends on the time of day, from about 100 miles by day to 500 at dusk. Your approximate location stays on this device, except that Apple Weather gets it for the forecast.")
            }
        }
    }
}

/// Says whether alerts follow the user to other areas, and how to change that.
struct TravelNote: View {
    private let location = UserLocation.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        if location.isAlwaysAllowed {
            Text("When you travel, this follows you, even while Rocketry is closed.")
        } else {
            Text("Rocketry only checks where you are while it is open. To hear about launches when you travel, set Location to Always.")
            Button("Change in Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .font(.footnote)
        }
    }
}

/// Chooses states, countries and single spaceports.
private struct PlacesView: View {
    @Binding var filter: LaunchFilter
    @Query private var launches: [Launch]
    @State private var searchText = ""
    @State private var expanded: Set<String> = []

    init(filter: Binding<LaunchFilter>) {
        _filter = filter
        _launches = Query(filter: Launch.predicate(searchText: "", onlyFutureLaunches: true))
    }

    var body: some View {
        let regions = LaunchPlace.regions(of: launches, chosen: filter.places).filter(isFound)
        List {
            section("United States", regions: regions.filter(\.isInUnitedStates))
            section("Rest of the World", regions: regions.filter { !$0.isInUnitedStates })
        }
        .overlay {
            if regions.isEmpty {
                if searchText.isEmpty {
                    ContentUnavailableView("No Launches", systemImage: "mappin.slash", description: Text("Places appear here once the launches have loaded."))
                } else {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Spaceports")
        .navigationTitle("Places")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func isFound(_ region: LaunchPlace.Region) -> Bool {
        searchText.isEmpty || region.name.localizedStandardContains(searchText)
            || region.spaceports.contains { $0.name.localizedStandardContains(searchText) }
    }

    @ViewBuilder
    private func section(_ title: String, regions: [LaunchPlace.Region]) -> some View {
        if !regions.isEmpty {
            Section(title) {
                ForEach(regions) { region in
                    row(for: region)
                    if region.spaceports.count > 1, expanded.contains(region.id) || !searchText.isEmpty {
                        ForEach(region.spaceports) { spaceport in
                            row(for: spaceport, in: region)
                        }
                    }
                }
            }
        }
    }

    private func row(for region: LaunchPlace.Region) -> some View {
        let names = region.spaceports.map { LaunchPlace.shortName($0.name) }
        let chosenCount = region.spaceports.count { filter.isSpaceportChosen($0.name, in: region) }
        let isChosen = filter.isRegionChosen(region) || (names.count == 1 && chosenCount == 1)
        return HStack {
            choice(
                region.name, detail: names.count > 1 ? "\(names.count) spaceports" : names.first ?? "No upcoming launches",
                count: region.launchCount,
                symbol: isChosen ? "checkmark.circle.fill" : chosenCount > 0 ? "minus.circle.fill" : "circle",
                isChosen: isChosen
            ) {
                change { filter in
                    // A region with one spaceport is the same choice as that spaceport.
                    if isChosen, !filter.isRegionChosen(region), let only = region.spaceports.first {
                        filter.toggle(only.name, in: region)
                    } else {
                        filter.toggle(region)
                    }
                }
            }
            if names.count > 1, searchText.isEmpty {
                let isExpanded = expanded.contains(region.id)
                Button {
                    withAnimation { expanded.formSymmetricDifference([region.id]) }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 32, height: 32)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "Hide spaceports in \(region.name)" : "Show spaceports in \(region.name)")
            }
        }
    }

    private func row(for spaceport: LaunchPlace.Region.Spaceport, in region: LaunchPlace.Region) -> some View {
        let isChosen = filter.isSpaceportChosen(spaceport.name, in: region)
        return choice(
            LaunchPlace.shortName(spaceport.name), count: spaceport.launchCount,
            symbol: isChosen ? "checkmark.circle.fill" : "circle", isChosen: isChosen
        ) {
            change { $0.toggle(spaceport.name, in: region) }
        }
        .padding(.leading, 32)
    }

    private func choice(
        _ title: String, detail: String? = nil, count: Int, symbol: String, isChosen: Bool, toggle: @escaping () -> Void
    ) -> some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(symbol == "circle" ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let detail {
                        Text(detail).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text("\(count)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityLabel("\(count) upcoming launches")
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// Choosing a place switches the filter to places. Without any, it goes back to the United States.
    private func change(_ body: (inout LaunchFilter) -> Void) {
        var changed = filter
        body(&changed)
        changed.area = changed.places.isEmpty ? .unitedStates : .places
        filter = changed
    }
}
