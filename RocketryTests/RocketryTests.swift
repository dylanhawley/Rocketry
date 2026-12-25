//
//  RocketryTests.swift
//  RocketryTests
//

import CoreLocation
import SwiftData
import UIKit
import WeatherKit
import XCTest
@testable import Rocketry

final class LaunchDecodingTests: XCTestCase {
    func testDecodesLaunch() throws {
        let collection = try LaunchResultCollection.decode(page([launchJSON(id: "a")]))
        let launch = Launch(from: try XCTUnwrap(collection.results.first))

        XCTAssertEqual(launch.mission, "BlackSky Gen-3 7")
        XCTAssertEqual(launch.country_code, "NZL")
        XCTAssertEqual(launch.location.latitude, -39.262833)
        XCTAssertEqual(launch.net_precision, .hour)
        XCTAssertEqual(launch.status, .go)
        XCTAssertEqual(launch.orbit, "LEO")
    }

    func testLaunchWithoutMissionUsesItsName() throws {
        let collection = try LaunchResultCollection.decode(page([launchJSON(id: "a", mission: "null")]))
        XCTAssertEqual(Launch(from: collection.results[0]).mission, "BlackSky Gen-3 7")
        XCTAssertEqual(Launch(from: collection.results[0]).orbit, "TBD")
    }

    func testMissionWithoutOrbitOrDescription() throws {
        let mission = #"{"name": "Secret", "description": null, "orbit": null}"#
        let collection = try LaunchResultCollection.decode(page([launchJSON(id: "a", mission: mission)]))
        XCTAssertEqual(Launch(from: collection.results[0]).mission, "Secret")
    }

    func testOneMalformedLaunchDoesNotDiscardTheRest() throws {
        let collection = try LaunchResultCollection.decode(page([#"{"id": "broken"}"#, launchJSON(id: "b")]))
        XCTAssertEqual(collection.results.map(\.id), ["b"])
        XCTAssertEqual(collection.skippedCount, 1)
    }

    func testOnlyMalformedLaunchesIsAnError() {
        XCTAssertThrowsError(try LaunchResultCollection.decode(page([#"{"id": "broken"}"#])))
    }

    func testRequestCoversThePastWeekInOrder() throws {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        let url = LaunchResultCollection.url(now: now)
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) })
        XCTAssertEqual(query["net__gte"], now.addingTimeInterval(-7 * 86_400).formatted(.iso8601))
        XCTAssertEqual(query["ordering"], "net")
        XCTAssertEqual(query["limit"], "100")
    }

    func testFeaturedVideoToleratesMissingFields() throws {
        let json = #"{"vid_urls": [{"priority": 1, "url": "https://a.example"}, {"priority": 10, "title": null, "feature_image": null, "url": "https://b.example"}]}"#
        let detailed = try JSONDecoder().decode(LaunchDetailed.self, from: Data(json.utf8))
        XCTAssertEqual(detailed.featuredVideo?.url, "https://b.example")
    }
}

@MainActor
final class LaunchStoreTests: XCTestCase {
    private var container: ModelContainer!

    override func setUp() async throws {
        container = try ModelContainer(
            for: Launch.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private let now = ISO8601DateFormatter().date(from: "2026-12-24T00:00:00Z")!

    private func store(_ launches: [String], canDelete: Bool = true) throws {
        let collection = try LaunchResultCollection.decode(page(launches))
        try LaunchResultCollection.store(collection, in: container.mainContext, canDelete: canDelete, now: now)
    }

    private func codes(_ predicate: Predicate<Launch>? = nil) throws -> [String] {
        let descriptor = FetchDescriptor<Launch>(predicate: predicate, sortBy: [SortDescriptor(\.net)])
        return try container.mainContext.fetch(descriptor).map(\.code)
    }

    func testUpdatingKeepsWeather() throws {
        try store([launchJSON(id: "a")])
        let launch = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<Launch>()).first)
        launch.weather = WeatherModel(
            cloudCover: 0.1, condition: .clear, symbolName: "sun.max", humidity: 0, isDaylight: true,
            precipitationChance: 0, temperature: 20, apparentTemperature: 20, uvIndex: 1, visibility: 30_000)

        try store([launchJSON(id: "a", net: "2026-12-27T10:00:00Z")])

        let updated = try container.mainContext.fetch(FetchDescriptor<Launch>())
        XCTAssertEqual(updated.count, 1)
        XCTAssertEqual(updated.first?.net, ISO8601DateFormatter().date(from: "2026-12-27T10:00:00Z"))
        XCTAssertNotNil(updated.first?.weather)
    }

    func testDeletesOldAndWithdrawnLaunches() throws {
        try store([
            launchJSON(id: "old", net: "2026-12-10T00:00:00Z"),
            launchJSON(id: "withdrawn", net: "2026-12-25T00:00:00Z"),
            launchJSON(id: "kept", net: "2026-12-26T00:00:00Z"),
            launchJSON(id: "beyond the page", net: "2027-06-01T00:00:00Z")
        ])
        try store([launchJSON(id: "kept", net: "2026-12-26T00:00:00Z")], canDelete: false)
        XCTAssertEqual(try codes().count, 4)

        try store([launchJSON(id: "kept", net: "2026-12-26T00:00:00Z")])
        XCTAssertEqual(try codes(), ["kept", "beyond the page"])
    }

    func testFilters() throws {
        try store([
            launchJSON(id: "nz", net: "2026-12-26T00:00:00Z"),
            launchJSON(id: "us", net: "2026-12-27T00:00:00Z", country: "USA")
        ])
        XCTAssertEqual(try codes(Launch.predicate(searchText: "")), ["us"])
        XCTAssertEqual(try codes(Launch.predicate(searchText: "", onlyUSLaunches: false)), ["nz", "us"])
        XCTAssertEqual(try codes(Launch.predicate(searchText: "rocket lab", onlyUSLaunches: false)), ["nz", "us"])
        XCTAssertEqual(try codes(Launch.predicate(searchText: "starship", onlyUSLaunches: false)), [])
        XCTAssertEqual(
            try codes(Launch.predicate(
                searchText: "", onlyUSLaunches: false,
                endDate: ISO8601DateFormatter().date(from: "2026-12-26T12:00:00Z"))),
            ["nz"])
    }
}

final class LaunchScheduleTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!

    private func schedule(_ date: String, _ precision: NetPrecision?) -> LaunchSchedule {
        LaunchSchedule(net: ISO8601DateFormatter().date(from: date)!, precision: precision)
    }

    func testKnownTimeIsShownInTheTimeZone() {
        let launch = schedule("2027-01-01T02:30:00Z", .minute)
        XCTAssertTrue(launch.hasTime)
        XCTAssertEqual(launch.dateText(in: newYork), "December 31")
        XCTAssertTrue(launch.timeText(in: newYork).contains("30"))
    }

    func testVagueDatesDoNotSlipToTheDayBefore() {
        XCTAssertEqual(schedule("2027-01-01T00:00:00Z", .day).dateText(in: newYork), "January 1")
        XCTAssertEqual(schedule("2027-01-01T00:00:00Z", .month).dateText(in: newYork), "January 2027")
        XCTAssertEqual(schedule("2027-06-30T00:00:00Z", .quarter2).dateText(in: newYork), "Q2 2027")
        XCTAssertEqual(schedule("2027-12-31T00:00:00Z", .year).dateText(in: newYork), "2027")
        XCTAssertEqual(schedule("2027-01-01T00:00:00Z", .day).timeText(in: newYork), "Time TBD")
    }

    func testReminderNeedsAKnownFutureTime() {
        let now = ISO8601DateFormatter().date(from: "2026-12-31T00:00:00Z")!
        XCTAssertEqual(
            LaunchReminders.fireDate(for: schedule("2027-01-01T02:30:00Z", .minute), now: now),
            ISO8601DateFormatter().date(from: "2027-01-01T02:00:00Z"))
        XCTAssertNil(LaunchReminders.fireDate(for: schedule("2027-01-01T00:00:00Z", .month), now: now))
        XCTAssertNil(LaunchReminders.fireDate(for: schedule("2026-12-31T00:10:00Z", .minute), now: now))
    }
}

final class CountdownTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    private func countdown(_ seconds: TimeInterval) -> String {
        Countdown(from: now, to: now.addingTimeInterval(seconds)).text
    }

    func testUnits() {
        XCTAssertEqual(countdown(2 * 86_400), "2 days")
        XCTAssertEqual(countdown(86_400), "1 day")
        XCTAssertEqual(countdown(86_399), "23 hours")
        XCTAssertEqual(countdown(3_600), "1 hour")
        XCTAssertEqual(countdown(60), "1 minute")
        XCTAssertEqual(countdown(59), "Now")
        XCTAssertEqual(countdown(-10), "Now")
    }

    func testWidgetTimelineChangesWithTheCountdown() {
        let net = now.addingTimeInterval(2.5 * 3_600)
        let timeline = WidgetTimeline(now: now, net: net)
        XCTAssertEqual(timeline.end, net)
        XCTAssertEqual(timeline.dates, timeline.dates.sorted())
        let shown = timeline.dates.map { Countdown(from: $0, to: net).text }
        XCTAssertEqual(Array(shown.prefix(4)), ["2 hours", "2 hours", "1 hour", "59 minutes"])
        XCTAssertEqual(shown.last, "1 minute")
    }
}

final class ViewingThresholdsTests: XCTestCase {
    func testVisibilityIsComparedInMiles() {
        let thresholds = ViewingThresholds(maxCloudCover: 25, minVisibility: 13, maxPrecipitationChance: 5)
        XCTAssertTrue(thresholds.allows(cloudCover: 0.1, visibility: 25_000, precipitationChance: 0))
        XCTAssertFalse(thresholds.allows(cloudCover: 0.1, visibility: 5_000, precipitationChance: 0))
    }

    func testDisabledFiltersAllowAnything() {
        let thresholds = ViewingThresholds(maxCloudCover: nil, minVisibility: nil, maxPrecipitationChance: nil)
        XCTAssertTrue(thresholds.allows(cloudCover: 1, visibility: 0, precipitationChance: 1))
    }
}

final class SolarDayTests: XCTestCase {
    private func solarDay(_ date: String, latitude: Double, longitude: Double, timeZone: String) -> SolarDay {
        SolarDay(
            date: ISO8601DateFormatter().date(from: date)!,
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            timeZone: TimeZone(identifier: timeZone)!)
    }

    private func assertAscending(_ day: SolarDay, line: UInt = #line) {
        let stages = [0, day.dawn, day.sunrise, day.dayStart, day.dayEnd, day.sunset, day.dusk, 1]
        XCTAssertEqual(stages, stages.sorted(), line: line)
    }

    func testFlorida() {
        let noon = solarDay("2026-12-24T17:00:00Z", latitude: 28.56, longitude: -80.58, timeZone: "America/New_York")
        assertAscending(noon)
        XCTAssertFalse(noon.isNight)
        let night = solarDay("2026-12-24T07:00:00Z", latitude: 28.56, longitude: -80.58, timeZone: "America/New_York")
        XCTAssertTrue(night.isNight)
        XCTAssertTrue(noon.isSunUp)
        XCTAssertFalse(night.isSunUp)
    }

    func testSunIsDownAtDuskButItIsNotYetNight() {
        let dusk = solarDay("2026-12-25T01:48:00Z", latitude: 34.63, longitude: -120.61, timeZone: "America/Los_Angeles")
        assertAscending(dusk)
        XCTAssertFalse(dusk.isSunUp)
        XCTAssertFalse(dusk.isNight)
    }

    /// Andøya in Norway has no sunrise in December and no sunset in June.
    func testPolarNightAndDay() {
        let winter = solarDay("2026-12-24T11:00:00Z", latitude: 69.1, longitude: 15.6, timeZone: "Europe/Oslo")
        assertAscending(winter)
        XCTAssertTrue(winter.isNight)
        let summer = solarDay("2026-06-21T00:30:00Z", latitude: 69.1, longitude: 15.6, timeZone: "Europe/Oslo")
        assertAscending(summer)
        XCTAssertFalse(summer.isNight)
    }

    func testSunIsHigherInSummer() {
        let summer = solarDay("2026-06-21T17:22:00Z", latitude: 28.56, longitude: -80.58, timeZone: "America/New_York")
        XCTAssertEqual(summer.sunAltitude, 84.9, accuracy: 0.5)
        let winter = solarDay("2026-12-25T17:22:00Z", latitude: 28.56, longitude: -80.58, timeZone: "America/New_York")
        XCTAssertEqual(winter.sunAltitude, 38.0, accuracy: 0.5)
    }

    func testSunIsOnTheHorizonAtSunset() {
        let sunset = solarDay("2026-12-25T22:32:00Z", latitude: 28.56, longitude: -80.58, timeZone: "America/New_York")
        XCTAssertEqual(sunset.sunAltitude, -0.8, accuracy: 0.5)
        XCTAssertEqual(sunset.time, sunset.sunset, accuracy: 3.0 / (24 * 60))
    }

    func testLaunchWithoutATimeHasNoTimeOfDay() throws {
        let result = try XCTUnwrap(LaunchResultCollection.decode(page([launchJSON(id: "a")])).results.first)
        let launch = Launch(from: result)
        XCTAssertNotNil(SolarDay(launch: launch))
        launch.net_precision = .month
        XCTAssertNil(SolarDay(launch: launch))
    }

    func testSummerNightThatNeverGetsFullyDark() {
        assertAscending(solarDay("2026-06-21T10:00:00Z", latitude: 62.9, longitude: 40.5, timeZone: "Europe/Moscow"))
    }
}

final class WeatherSceneTests: XCTestCase {
    private func scene(_ condition: WeatherCondition, cloudCover: Double = 0) -> WeatherScene {
        WeatherScene(condition: condition, cloudCover: cloudCover)
    }

    func testFallingWeatherHasClouds() {
        for condition in WeatherCondition.allCases {
            let scene = scene(condition)
            if scene.rain + scene.snow + scene.hail + scene.lightning > 0 {
                XCTAssertGreaterThan(scene.cloudCover, 0.3, "\(condition)")
            }
        }
    }

    func testSunShowsThroughSunShowers() {
        XCTAssertGreaterThan(scene(.sunShowers, cloudCover: 1).clearness, 0.5)
        XCTAssertLessThan(scene(.rain).clearness, 0.1)
    }

    func testCloudCoverComesFromTheForecast() {
        XCTAssertEqual(scene(.partlyCloudy, cloudCover: 0.4).cloudCover, 0.4)
        XCTAssertEqual(WeatherScene(weather: nil), .clear)
    }

    func testStormsAreDarkerThanRain() {
        XCTAssertGreaterThan(scene(.thunderstorms).gloom, scene(.rain).gloom)
        XCTAssertGreaterThan(scene(.thunderstorms).lightning, 0)
        XCTAssertEqual(scene(.rain).lightning, 0)
    }
}

final class StillWeatherTests: XCTestCase {
    private func image(_ condition: WeatherCondition, cloudCover: Double = 0, hour: Double) -> UIImage? {
        // The day starts at midnight in New York.
        let date = Date(timeIntervalSince1970: 1_798_174_800 + hour * 3600)
        let solarDay = SolarDay(
            date: date, coordinate: CLLocationCoordinate2D(latitude: 28.56, longitude: -80.58),
            timeZone: TimeZone(identifier: "America/New_York")!)
        return StillWeather(solarDay: solarDay, scene: WeatherScene(condition: condition, cloudCover: cloudCover))
            .image(size: CGSize(width: 40, height: 30))
    }

    func testDrawsTheSunStarsAndWeather() throws {
        for (condition, hour) in [(WeatherCondition.clear, 12.0), (.clear, 0), (.rain, 12), (.blizzard, 0)] {
            let image = try XCTUnwrap(image(condition, hour: hour))
            XCTAssertEqual(image.size, CGSize(width: 40, height: 30))
            XCTAssertEqual(image.cgImage?.width, 80)
        }
    }

    func testClearTwilightHasNothingToDraw() {
        // The sun rises at about 7:10 in late December.
        XCTAssertNil(image(.clear, hour: 6.9))
    }
}

// MARK: - Fixtures

private func page(_ launches: [String]) -> Data {
    Data(#"{"count": 1, "next": null, "previous": null, "results": [\#(launches.joined(separator: ","))]}"#.utf8)
}

/// A launch in the shape of Launch Library 2.3.0, cut down to the parts that matter here.
private func launchJSON(
    id: String,
    net: String = "2026-12-26T12:45:00Z",
    mission: String = #"{"id": 1, "name": "BlackSky Gen-3 7", "type": "Earth Science", "description": "An imaging satellite.", "orbit": {"id": 8, "name": "Low Earth Orbit", "abbrev": "LEO"}}"#,
    country: String = "NZL"
) -> String {
    #"""
    {
      "id": "\#(id)",
      "url": "https://ll.thespacedevs.com/2.3.0/launches/\#(id)/",
      "name": "Electron | BlackSky Gen-3 7",
      "status": {"id": 1, "name": "Go for Launch", "abbrev": "Go", "description": ""},
      "last_updated": "2026-12-23T08:00:00Z",
      "net": "\#(net)",
      "window_start": "\#(net)",
      "window_end": "\#(net)",
      "net_precision": {"id": 2, "name": "Hour", "abbrev": "HR", "description": ""},
      "image": {"id": 1727, "image_url": "https://example.com/a.jpg", "thumbnail_url": "https://example.com/b.jpg"},
      "launch_service_provider": {"id": 147, "name": "Rocket Lab", "abbrev": "RL"},
      "rocket": {"id": 1, "configuration": {"id": 26, "name": "Electron", "full_name": "Electron"}},
      "mission": \#(mission),
      "pad": {
        "id": 185,
        "name": "Rocket Lab Launch Complex 1B",
        "latitude": -39.262833,
        "longitude": 177.864469,
        "country": {"id": 51, "name": "New Zealand", "alpha_2_code": "NZ", "alpha_3_code": "\#(country)"},
        "location": {"id": 10, "name": "Rocket Lab Launch Complex 1, Mahia Peninsula, New Zealand", "description": "", "timezone_name": "Pacific/Auckland"}
      }
    }
    """#
}
