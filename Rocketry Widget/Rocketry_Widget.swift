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

    /// Only the Home Screen shows the sky.
    @MainActor
    private func weatherImage(for launch: Launch?, in context: Context) -> UIImage? {
        guard context.family == .systemSmall, let launch else { return nil }
        return StillWeather(launch: launch)?.image(size: context.displaySize)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (SimpleEntry) -> Void) {
        Task { @MainActor in
            let launch = nextLaunch()
            completion(SimpleEntry(date: .now, launch: launch, weatherImage: weatherImage(for: launch, in: context)))
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<SimpleEntry>) -> Void) {
        Task { @MainActor in
            // Keeps the widget current when the app has not been opened for a while.
            if let modelContext = Self.container?.mainContext {
                _ = try? await LaunchResultCollection.refresh(modelContext: modelContext, minimumInterval: 2 * 60 * 60)
            }

            let now = Date.now
            let launch = nextLaunch(after: now)
            let timeline = WidgetTimeline(now: now, net: launch?.net)
            let weatherImage = weatherImage(for: launch, in: context)
            var entries = timeline.dates.map { SimpleEntry(date: $0, launch: launch, weatherImage: weatherImage) }
            if let launch, timeline.end == launch.net {
                let following = nextLaunch(after: launch.net)
                entries.append(SimpleEntry(
                    date: launch.net, launch: following, weatherImage: self.weatherImage(for: following, in: context)))
            }
            completion(Timeline(entries: entries, policy: .after(timeline.end)))
        }
    }
}

struct SimpleEntry: TimelineEntry {
    let date: Date
    let launch: Launch?
    /// The sun, clouds, rain and so on, drawn once and shared by the entries of a launch.
    var weatherImage: UIImage?
}

struct Rocketry_WidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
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

    /// Laid out like Apple Weather's widget: a name, one large figure, and the details at the bottom.
    private func small(_ launch: Launch, countdown: Countdown) -> some View {
        // A tinted or clear Home Screen has no sky, and would turn the shadows into smudges.
        let isOverSky = renderingMode == .fullColor
        let shadow = Color.black.opacity(isOverSky ? 0.5 : 0)

        return VStack(alignment: .leading, spacing: 0) {
            Text(launch.mission.removingParenthesizedText())
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .shadow(color: shadow, radius: 2)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(countdown.number)
                    .font(.system(size: 44, weight: .light))
                Text(countdown.unit)
                    .font(.system(size: 13, weight: .semibold))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .shadow(color: shadow, radius: 2)
            Spacer(minLength: 0)
            if let weather = launch.weather {
                Image(systemName: weather.symbolName)
                    .symbolVariant(.fill)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 15))
                    .shadow(color: shadow, radius: 2)
                    .padding(.bottom, 3)
            }
            Group {
                if isOverSky {
                    Text(dateText(for: launch)).skyTinted()
                } else {
                    Text(dateText(for: launch))
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding()
        .foregroundStyle(.white)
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
                        SkyView(launch: launch, isCompact: true)
                            .overlay {
                                if let image = entry.weatherImage {
                                    Image(uiImage: image).resizable()
                                }
                            }
                            .overlay {
                                if launch.schedule.hasTime {
                                    // Keeps the date readable on a bright sky.
                                    LinearGradient(colors: [.clear, .black.opacity(0.22)], startPoint: .center, endPoint: .bottom)
                                }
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
