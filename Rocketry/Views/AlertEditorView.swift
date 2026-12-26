//
//  AlertEditorView.swift
//  Rocketry
//

import SwiftData
import SwiftUI

/// The sheet that makes or changes one alert. Nothing applies until it is saved, so that no reminders come of half an alert.
struct AlertEditorView: View {
    let isNew: Bool
    let save: (LaunchAlert) -> Void
    let delete: () -> Void

    @State private var alert: LaunchAlert
    private let original: LaunchAlert
    @Environment(\.dismiss) private var dismiss

    init(alert: LaunchAlert, isNew: Bool, save: @escaping (LaunchAlert) -> Void, delete: @escaping () -> Void) {
        self.isNew = isNew
        self.save = save
        self.delete = delete
        original = alert
        _alert = State(initialValue: alert)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        RocketsView(chosen: $alert.rockets)
                    } label: {
                        LabeledContent("Rocket", value: alert.rocketsText)
                    }
                    Toggle("Only With Booster Return", isOn: $alert.onlyBoosterReturns)
                } header: {
                    Text("What")
                } footer: {
                    if alert.onlyBoosterReturns {
                        Text("A booster is planned to land back at the launch site. This is often only known in the last weeks before a launch.")
                    }
                }

                LaunchAreaSection(filter: $alert.filter, title: "Where")

                Section("Conditions") {
                    Toggle("Only When Good to Watch", isOn: $alert.filter.onlyGoodToWatch)
                }

                Section("When") {
                    LabeledContent("30 Minutes Before", value: "Always")
                    Toggle("Up to 3 Days Before", isOn: $alert.isEarly)
                }

                if !isNew {
                    Button("Delete Alert", role: .destructive) {
                        delete()
                        dismiss()
                    }
                }
            }
            .navigationTitle(isNew ? "New Alert" : "Edit Alert")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Save") {
                        save(alert)
                        dismiss()
                    }
                }
            }
        }
        // Swiping the sheet away would lose the changes without a word.
        .interactiveDismissDisabled(alert != original)
        .preferredColorScheme(.dark)
    }
}

/// Chooses rockets by name.
private struct RocketsView: View {
    @Binding var chosen: Set<String>
    @Query private var launches: [Launch]
    @State private var searchText = ""
    @Environment(\.dismiss) private var dismiss

    /// Rockets that are always offered, since they may have no launch on the schedule.
    private static let common = ["Electron", "Falcon 9", "Falcon Heavy", "New Glenn", "Starship"]

    init(chosen: Binding<Set<String>>) {
        _chosen = chosen
        _launches = Query(filter: Launch.predicate(searchText: "", onlyFutureLaunches: true))
    }

    var body: some View {
        let counts = Dictionary(grouping: launches, by: \.vehicle).mapValues(\.count)
        let names = Set(counts.keys).union(Self.common).union(chosen)
            .filter { searchText.isEmpty || $0.localizedStandardContains(searchText) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        List {
            if searchText.isEmpty {
                row("Any Rocket", count: nil, isChosen: chosen.isEmpty) { chosen = [] }
            }
            Section(searchText.isEmpty ? "Or Choose One or More" : "") {
                ForEach(names, id: \.self) { name in
                    row(name, count: counts[name] ?? 0, isChosen: chosen.contains(name)) {
                        chosen.formSymmetricDifference([name])
                    }
                }
            }
        }
        .overlay {
            if names.isEmpty { ContentUnavailableView.search(text: searchText) }
        }
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Rockets")
        .navigationTitle("Rocket")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }

    private func row(_ name: String, count: Int?, isChosen: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack {
                Text(name)
                Spacer()
                if let count {
                    Text("\(count)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .accessibilityLabel("\(count) upcoming launches")
                }
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
                    .opacity(isChosen ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
