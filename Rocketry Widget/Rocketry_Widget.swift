//
//  Rocketry_Widget.swift
//  Rocketry Widget
//
//  Created by Dylan Hawley on 10/16/23.
//

import WidgetKit
import SwiftUI
import SwiftData

struct Provider: TimelineProvider {
    private static let container = try? ModelContainer(for: Launch.self)

    @MainActor
    private func nextLaunch(after date: Date = .now) -> Launch? {
        var descriptor = FetchDescriptor<Launch>(
            predicate: Launch.predicate(
                searchText: "",
                onlyUSLaunches: AppSettings.onlyUSLaunches,
                startDate: date
            ),
            sortBy: [SortDescriptor(\Launch.net, order: .forward)]
        )
        descriptor.fetchLimit = 1
        return try? Self.container?.mainContext.fetch(descriptor).first
    }

    func placeholder(in context: Context) -> SimpleEntry {
        SimpleEntry(date: .now, launch: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (SimpleEntry) -> Void) {
        Task { @MainActor in
            completion(SimpleEntry(date: .now, launch: nextLaunch()))
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<SimpleEntry>) -> Void) {
        Task { @MainActor in
            // Keeps the widget current when the app has not been opened for a while.
            if let modelContext = Self.container?.mainContext {
                try? await LaunchResultCollection.refresh(modelContext: modelContext, minimumInterval: 2 * 60 * 60)
            }

            let now = Date.now
            let launch = nextLaunch(after: now)
            let timeline = WidgetTimeline(now: now, net: launch?.net)
            var entries = timeline.dates.map { SimpleEntry(date: $0, launch: launch) }
            if let launch, timeline.end == launch.net {
                entries.append(SimpleEntry(date: launch.net, launch: nextLaunch(after: launch.net)))
            }
            completion(Timeline(entries: entries, policy: .after(timeline.end)))
        }
    }
}

struct SimpleEntry: TimelineEntry {
    let date: Date
    let launch: Launch?
}

struct Rocketry_WidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: Provider.Entry

    @ViewBuilder
    var body: some View {
        if let launch = entry.launch {
            let countdown = launch.schedule.hasTime
                ? Countdown(from: entry.date, to: launch.net)
                : Countdown(number: "TBD", unit: "")
            let mission = launch.mission.removingParenthesizedText()

            switch family {
            case .accessoryInline:
                Label("\(countdown.text) · \(mission)", image: "rocket.fill")
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Text(countdown.number)
                            .font(.title2.bold())
                            .minimumScaleFactor(0.5)
                        Text(countdown.unit)
                            .font(.system(size: 9, weight: .semibold))
                            .minimumScaleFactor(0.5)
                    }
                    .lineLimit(1)
                    .padding(4)
                }
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Text(mission)
                        .font(.headline)
                        .widgetAccentable()
                    Text(launch.vehicle)
                    Text(dateText(for: launch))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                small(launch, countdown: countdown)
            }
        } else {
            Text("No Launches")
                .foregroundStyle(.secondary)
        }
    }

    private func small(_ launch: Launch, countdown: Countdown) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Text(countdown.number)
                    .font(.title)
                    .bold()
                    .minimumScaleFactor(0.1)
                Text(countdown.unit)
                    .lineLimit(1)
                    .minimumScaleFactor(0.1)
                Spacer()
                if let weather = launch.weather { Image(systemName: weather.symbolName) }
            }
            .padding(.bottom, 2)
            Text(dateText(for: launch))
                .font(.caption)
                .padding(.bottom, 8)
            Spacer()
            Text(launch.mission)
                .font(.headline)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .padding()
        .foregroundColor(.white)
    }

    private func dateText(for launch: Launch) -> String {
        guard launch.schedule.hasTime else { return launch.schedule.dateText(in: .current) }
        return launch.net.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

struct Rocketry_Widget: Widget {
    let kind: String = "Rocketry Widget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            Rocketry_WidgetEntryView(entry: entry)
                .containerBackground(for: .widget) {
                    if let launch = entry.launch {
                        if let weather = launch.weather, weather.isOvercast {
                            weather.overcastColor
                        } else {
                            SkyView(launch: launch)
                        }
                    } else {
                        Color.black
                    }
                }
        }
        .contentMarginsDisabled()
        .supportedFamilies([.systemSmall, .accessoryInline, .accessoryCircular, .accessoryRectangular])
        .configurationDisplayName("Upcoming Launch")
        .description("Keep track of the next space launch.")
    }
}

#Preview(as: .systemSmall) {
    Rocketry_Widget()
} timeline: {
    SimpleEntry(date: .now, launch: Launch.sampleLaunches.first)
}

#Preview(as: .accessoryRectangular) {
    Rocketry_Widget()
} timeline: {
    SimpleEntry(date: .now, launch: Launch.sampleLaunches.first)
}
