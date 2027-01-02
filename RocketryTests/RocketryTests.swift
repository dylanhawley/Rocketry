//
//  RocketryTests.swift
//  RocketryTests
//

import CoreLocation
import simd
import SwiftData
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

final class WebcastTests: XCTestCase {
    private func video(_ url: String, priority: Int = 0, live: Bool = false, start: String = "null") -> String {
        #"{"priority": \#(priority), "publisher": "P", "url": "\#(url)", "live": \#(live), "start_time": \#(start)}"#
    }

    private func details(_ videos: [String], timeline: String = "[]") throws -> LaunchDetailed {
        try LaunchDetailed.decode(Data(#"{"vid_urls": [\#(videos.joined(separator: ","))], "timeline": \#(timeline)}"#.utf8))
    }

    private let youTube = "https://www.youtube.com/watch?v=XXhtGLsOodw"
    private let x = "https://x.com/i/broadcasts/2lgXAnpmAebLqr"

    func testPrefersAWebcastThatPlaysInTheApp() throws {
        XCTAssertEqual(try details([video(x, priority: 10), video(youTube, priority: 8)]).featuredVideo?.url, youTube)
    }

    func testPrefersALiveWebcast() throws {
        XCTAssertEqual(try details([video(x, live: true), video(youTube, priority: 8)]).featuredVideo?.url, x)
    }

    func testIgnoresLiveMarksLeftOnAfterTheLaunch() throws {
        let net = Date(timeIntervalSince1970: 1_798_000_000)
        func featured(hoursAfter hours: Double, launchIsLive: Bool) throws -> LaunchDetailed.VidURL? {
            let videos = [video(x, live: true), video(youTube, priority: 8)].joined(separator: ",")
            return try LaunchDetailed.decode(Data(#"{"vid_urls": [\#(videos)], "webcast_live": \#(launchIsLive)}"#.utf8))
                .removingStaleLiveMarks(net: net, now: net.addingTimeInterval(hours * 60 * 60))
                .featuredVideo
        }
        // Early streams and the launch itself.
        XCTAssertEqual(try featured(hoursAfter: -3, launchIsLive: false)?.isLive, true)
        XCTAssertEqual(try featured(hoursAfter: 0.5, launchIsLive: false)?.isLive, true)
        // A long mission that is still on air.
        XCTAssertEqual(try featured(hoursAfter: 3, launchIsLive: true)?.isLive, true)
        // Left on by mistake. The replay that plays in the app is then the better one.
        XCTAssertEqual(try featured(hoursAfter: 3, launchIsLive: false)?.isLive, false)
        XCTAssertEqual(try featured(hoursAfter: 96, launchIsLive: true)?.isLive, false)
        XCTAssertEqual(try featured(hoursAfter: 96, launchIsLive: false)?.url, youTube)
    }

    func testYouTubeIdentifiers() throws {
        func id(_ url: String) throws -> String? { try details([video(url)]).vid_urls[0].youTubeID }
        XCTAssertEqual(try id(youTube), "XXhtGLsOodw")
        XCTAssertEqual(try id("https://youtu.be/XXhtGLsOodw?t=3"), "XXhtGLsOodw")
        XCTAssertEqual(try id("https://youtube.com/live/XXhtGLsOodw"), "XXhtGLsOodw")
        XCTAssertNil(try id(x))
        XCTAssertNil(try id("https://notyoutube.com/watch?v=XXhtGLsOodw"))
        XCTAssertNil(try id("https://www.youtube.com/watch?v=%22%3E%3Cscript%3E"))
    }

    func testOnlyWebLinksAreUsable() throws {
        XCTAssertNil(try details([video("tel:123")]).featuredVideo)
    }

    func testFlightSteps() throws {
        let timeline = #"[{"type": {"id": 9, "abbrev": "MECO"}, "relative_time": "PT2M26S"}, {"type": {"id": 1, "abbrev": "Engine Chill"}, "relative_time": "-PT7M"}, {"type": {"id": 5, "abbrev": "Liftoff"}, "relative_time": "P0D"}, {"type": {"id": 6, "abbrev": "Odd"}, "relative_time": "soon"}]"#
        XCTAssertEqual(try details([], timeline: timeline).flightSteps, [
            FlightStep(name: "Engine chill", offset: -420),
            FlightStep(name: "Liftoff", offset: 0),
            FlightStep(name: "Main engine cutoff", offset: 146)
        ])
    }

    func testDurations() {
        XCTAssertEqual(TimeInterval(iso8601Duration: "P1DT2H"), 93_600)
        XCTAssertEqual(TimeInterval(iso8601Duration: "-PT1M30.5S"), -90)
        XCTAssertNil(TimeInterval(iso8601Duration: "P"))
    }

    func testMissionClock() {
        let net = Date(timeIntervalSince1970: 1_798_000_000)
        func text(_ offset: TimeInterval) -> String { MissionClock.text(from: net.addingTimeInterval(offset), to: net) }
        XCTAssertEqual(text(-724), "12:04")
        XCTAssertEqual(text(-3 * 86_400 - 3723), "3d 01:02:03")
        XCTAssertEqual(text(3723), "1:02:03")
        XCTAssertTrue(MissionClock.isCountingDown(at: net.addingTimeInterval(-0.5), to: net))
        XCTAssertFalse(MissionClock.isCountingDown(at: net, to: net))
        XCTAssertEqual(MissionClock.text(forOffset: -420), "T−7:00")
        XCTAssertEqual(MissionClock.text(forOffset: 67), "T+1:07")
    }

    func testLooksAgainWhenAWebcastStarts() {
        let last = Date(timeIntervalSince1970: 1_798_000_000)
        func next(_ start: TimeInterval) -> TimeInterval {
            LaunchDetails.nextLoad(after: last, webcastStarts: [last.addingTimeInterval(start)]).timeIntervalSince(last)
        }
        XCTAssertEqual(next(120), 150)
        XCTAssertEqual(next(0), 60)
        XCTAssertEqual(next(-600), LaunchDetails.lifetime)
        XCTAssertEqual(next(3600), LaunchDetails.lifetime)

        let fromServer = LaunchDetails.nextLoad(after: last, lifetime: LaunchDetails.serverLifetime, webcastStarts: [])
        XCTAssertEqual(fromServer.timeIntervalSince(last), 60)
    }

    @MainActor
    func testLiveCandidateIsTheNearestLaunch() throws {
        let now = ISO8601DateFormatter().date(from: "2026-12-26T12:00:00Z")!
        let launches = try LaunchResultCollection.decode(page([
            launchJSON(id: "later", net: "2026-12-26T20:00:00Z"),
            launchJSON(id: "soon", net: "2026-12-26T12:50:00Z"),
            launchJSON(id: "sooner", net: "2026-12-26T11:45:00Z")
        ])).results.map { Launch(from: $0) }
        XCTAssertEqual(Launch.liveCandidate(among: launches, now: now)?.code, "sooner")
        launches[0].isWebcastLive = true
        XCTAssertEqual(Launch.liveCandidate(among: launches, now: now)?.code, "later")
        XCTAssertNil(Launch.liveCandidate(among: launches, now: now.addingTimeInterval(5 * 86_400)))
    }

    @MainActor
    func testDetailsMoveTheLaunch() throws {
        let launch = Launch(from: try LaunchResultCollection.decode(page([launchJSON(id: "a")])).results[0])
        launch.update(from: try LaunchDetailed.decode(Data(
            #"{"vid_urls": [], "net": "2026-12-26T13:00:00Z", "status": {"abbrev": "Hold"}}"#.utf8)))
        XCTAssertEqual(launch.net, ISO8601DateFormatter().date(from: "2026-12-26T13:00:00Z"))
        XCTAssertEqual(launch.status, .hold)
        XCTAssertEqual(launch.net_precision, .hour)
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
        let latest = try LaunchResultCollection.decode(page([launchJSON(id: "kept", net: "2026-12-26T00:00:00Z")]))
        let outdated = latest.outdated(among: try container.mainContext.fetch(FetchDescriptor<Launch>()), now: now)
        XCTAssertEqual(Set(outdated.map(\.code)), ["old", "withdrawn"])

        try store([launchJSON(id: "kept", net: "2026-12-26T00:00:00Z")])
        XCTAssertEqual(try codes(), ["kept", "beyond the page"])
    }

    func testFilters() throws {
        try store([
            launchJSON(id: "nz", net: "2026-12-26T00:00:00Z"),
            launchJSON(id: "us", net: "2026-12-27T00:00:00Z", country: "USA")
        ])
        XCTAssertEqual(try codes(Launch.predicate(searchText: "")), ["nz", "us"])
        XCTAssertEqual(try codes(Launch.predicate(searchText: "rocket lab")), ["nz", "us"])
        XCTAssertEqual(try codes(Launch.predicate(searchText: "starship")), [])
        XCTAssertEqual(
            try codes(Launch.predicate(
                searchText: "",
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

    func testOnlyLaunchesPlannedForADayOrWeekHaveADate() {
        for precision: NetPrecision? in [.minute, .morning, .day, .week, nil] {
            XCTAssertTrue(schedule("2027-01-31T00:00:00Z", precision).hasDate)
        }
        for precision: NetPrecision in [.month, .quarter1, .half1, .year, .fiscalYear] {
            XCTAssertFalse(schedule("2027-01-31T00:00:00Z", precision).hasDate)
        }
    }

    func testUndatedLaunchesAreFolded() throws {
        let launches = try upcomingLaunches([.minute, .month, .quarter1, .day, .year])
        let upcoming = UpcomingLaunches(launches, isSearching: false)
        XCTAssertEqual(upcoming.listed.map(\.code), ["0", "3"])
        XCTAssertEqual(upcoming.folded.map(\.code), ["1", "2", "4"])
    }

    func testNothingIsFoldedInSearchResultsOrShortLists() throws {
        let launches = try upcomingLaunches([.minute, .month, .quarter1, .day, .year])
        XCTAssertTrue(UpcomingLaunches(launches, isSearching: true).folded.isEmpty)
        XCTAssertEqual(UpcomingLaunches(launches, isSearching: true).listed.map(\.code), ["0", "1", "2", "3", "4"])
        XCTAssertTrue(UpcomingLaunches(Array(launches.dropLast()), isSearching: false).folded.isEmpty)
    }

    func testNothingIsFoldedWithoutDatedLaunches() throws {
        let launches = try upcomingLaunches([.month, .month, .quarter1, .year])
        let upcoming = UpcomingLaunches(launches, isSearching: false)
        XCTAssertEqual(upcoming.listed.count, 4)
        XCTAssertTrue(upcoming.folded.isEmpty)
    }

    private func upcomingLaunches(_ precisions: [NetPrecision]) throws -> [Launch] {
        let json = precisions.indices.map { launchJSON(id: "\($0)") }
        let launches = try LaunchResultCollection.decode(page(json)).results.map { Launch(from: $0) }
        for (launch, precision) in zip(launches, precisions) { launch.net_precision = precision }
        return launches
    }

    func testReminderNeedsAKnownFutureTime() {
        let now = ISO8601DateFormatter().date(from: "2026-12-31T00:00:00Z")!
        XCTAssertEqual(
            LaunchReminders.fireDate(for: schedule("2027-01-01T02:30:00Z", .minute), now: now),
            ISO8601DateFormatter().date(from: "2027-01-01T02:00:00Z"))
        XCTAssertNil(LaunchReminders.fireDate(for: schedule("2027-01-01T00:00:00Z", .month), now: now))
        XCTAssertNil(LaunchReminders.fireDate(for: schedule("2026-12-31T00:10:00Z", .minute), now: now))
    }

    func testReminderKeepsItsMomentInAnotherTimeZone() {
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        let date = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 + 5 * 3600).rounded())
        NSTimeZone.default = newYork
        let trigger = LaunchReminders.trigger(at: date)
        NSTimeZone.default = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertEqual(trigger.dateComponents.timeZone, .gmt)
        XCTAssertEqual(trigger.nextTriggerDate(), date)
    }

    func testReminderIsOfferedWhileItCanStillNotify() {
        let now = ISO8601DateFormatter().date(from: "2026-12-31T00:00:00Z")!
        XCTAssertTrue(LaunchReminders.canRemind(for: schedule("2027-01-01T02:30:00Z", .minute), now: now))
        XCTAssertTrue(LaunchReminders.canRemind(for: schedule("2027-01-31T00:00:00Z", .month), now: now))
        XCTAssertFalse(LaunchReminders.canRemind(for: schedule("2026-12-31T00:10:00Z", .minute), now: now))
        XCTAssertFalse(LaunchReminders.canRemind(for: schedule("2026-12-30T00:00:00Z", .minute), now: now))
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

@MainActor
final class GuideTests: XCTestCase {
    /// The guide's cloud slider has to be the only thing that decides whether its launches get an eye.
    func testOnlyCloudsDecideAboutTheSampleLaunches() throws {
        let clear = try XCTUnwrap(GuideSample.clear.weather)
        let cloudy = try XCTUnwrap(GuideSample.cloudy.weather)
        func allows(_ weather: WeatherModel, maxCloudCover: Double) -> Bool {
            // The strictest visibility and rain limits that Settings offers.
            ViewingThresholds(maxCloudCover: maxCloudCover, minVisibility: 25, maxPrecipitationChance: 0)
                .allows(cloudCover: weather.cloudCover, visibility: weather.visibility, precipitationChance: weather.precipitationChance)
        }
        XCTAssertTrue(allows(clear, maxCloudCover: 25))
        XCTAssertFalse(allows(cloudy, maxCloudCover: 25))
        XCTAssertTrue(allows(cloudy, maxCloudCover: 50))
        XCTAssertFalse(allows(clear, maxCloudCover: 0))
    }

    func testSampleLaunchesCanHaveAReminder() {
        XCTAssertTrue(LaunchReminders.canRemind(for: GuideSample.clear.schedule))
    }

    /// Without a path, the guide's picture would only show the glow at the pad.
    func testNightSampleHasAPathToPicture() throws {
        let spot = try XCTUnwrap(GuideSample.spot)
        let input = SpotSceneInput(launch: GuideSample.night, details: nil, spot: spot)
        XCTAssertFalse(input.isDay)
        XCTAssertFalse(input.hasOtherPath)
        XCTAssertEqual(try XCTUnwrap(input.path).boosters.count, 1)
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

@MainActor
final class LaunchFilterTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-27T00:00:00Z")!
    private let orlando = Viewpoint(CLLocationCoordinate2D(latitude: 28.54, longitude: -81.38))
    private let atlanta = Viewpoint(CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39))

    private func florida(id: String = "fl", net: String = "2026-12-28T17:00:00Z") throws -> Launch {
        try launch(launchJSON(
            id: id, net: net, country: "USA", place: "Cape Canaveral SFS, FL, USA", latitude: 28.56, longitude: -80.58))
    }

    private func launch(_ json: String) throws -> Launch {
        Launch(from: try XCTUnwrap(LaunchResultCollection.decode(page([json])).results.first))
    }

    private func weather(cloudCover: Double) -> WeatherModel {
        WeatherModel(
            cloudCover: cloudCover, condition: .clear, symbolName: "sun.max", humidity: 0, isDaylight: true,
            precipitationChance: 0, temperature: 20, apparentTemperature: 20, uvIndex: 1, visibility: 30_000)
    }

    private func matcher(_ filter: LaunchFilter, from viewpoint: Viewpoint? = nil) -> LaunchMatcher {
        LaunchMatcher(filter: filter, thresholds: ViewingThresholds(), viewpoint: viewpoint)
    }

    private func alert(
        rockets: Set<String> = [], onlyBoosterReturns: Bool = false, filter: LaunchFilter, from viewpoint: Viewpoint? = nil
    ) -> AlertMatcher {
        AlertMatcher(
            alert: LaunchAlert(rockets: rockets, onlyBoosterReturns: onlyBoosterReturns, filter: filter),
            matcher: matcher(filter, from: viewpoint))
    }

    func testIsStoredAsText() throws {
        let filter = LaunchFilter(area: .places, places: ["Florida", "Vandenberg SFB, CA, USA"], onlyGoodToWatch: true)
        XCTAssertEqual(LaunchFilter(rawValue: filter.rawValue), filter)
        XCTAssertNil(LaunchFilter(rawValue: "nonsense"))
        XCTAssertEqual(filter.text, "Florida, Vandenberg SFB · Good to Watch")
    }

    func testSettingsOfOlderVersionsAreKept() throws {
        let name = "LaunchFilterTests"
        let (old, new) = (UserDefaults(suiteName: name + ".old")!, UserDefaults(suiteName: name + ".new")!)
        defer {
            old.removePersistentDomain(forName: name + ".old")
            new.removePersistentDomain(forName: name + ".new")
        }
        old.set(60.0, forKey: "maxCloudCoverKey")
        new.set(false, forKey: "onlyUSLaunches")
        new.set(LaunchFilter(area: .nearYou, onlyGoodToWatch: true).rawValue, forKey: "alertFilter")
        AppSettings.migrate(from: old, to: new)
        let alerts = try XCTUnwrap(new.string(forKey: AppSettings.alertProfileKey).flatMap(AlertProfile.init)).alerts
        XCTAssertEqual(alerts.count, 1)
        XCTAssertTrue(try XCTUnwrap(alerts.first).isSame(as: LaunchAlert.suggestions[0]))
        XCTAssertNil(new.string(forKey: "alertFilter"))
        XCTAssertEqual(new.double(forKey: "maxCloudCoverKey"), 60)
        XCTAssertEqual(new.string(forKey: AppSettings.listFilterKey).flatMap(LaunchFilter.init)?.area, .worldwide)

        // A later change is not overwritten the next time.
        new.set(10.0, forKey: "maxCloudCoverKey")
        AppSettings.migrate(from: old, to: new)
        XCTAssertEqual(new.double(forKey: "maxCloudCoverKey"), 10)
    }

    func testAreas() throws {
        let (us, nz) = (try florida(), try launch(launchJSON(id: "nz")))
        func matched(_ filter: LaunchFilter) -> [String] { [us, nz].filter(matcher(filter).matches).map(\.code) }
        XCTAssertEqual(matched(.init(area: .unitedStates)), ["fl"])
        XCTAssertEqual(matched(.init(area: .worldwide)), ["fl", "nz"])
        XCTAssertEqual(matched(.init(area: .places, places: ["New Zealand"])), ["nz"])
        XCTAssertEqual(matched(.init(area: .places, places: ["Florida"])), ["fl"])
        XCTAssertEqual(matched(.init(area: .places, places: ["Cape Canaveral SFS, FL, USA"])), ["fl"])
        XCTAssertEqual(matched(.init(area: .nearYou)), [], "The user's place is not known")
    }

    func testRegionNames() {
        XCTAssertEqual(LaunchPlace.region(locality: "Vandenberg SFB, CA, USA"), "California")
        XCTAssertEqual(LaunchPlace.region(locality: "Wallops Island, Virginia, USA"), "Virginia")
        XCTAssertEqual(LaunchPlace.region(locality: "Jiuquan Satellite Launch Center, People's Republic of China"), "China")
        XCTAssertEqual(LaunchPlace.region(locality: "Guiana Space Centre, French Guiana"), "French Guiana")
    }

    func testSpaceportsNamedWithoutACountry() throws {
        let andoya = try launch(launchJSON(id: "no", country: "NOR", place: "Andøya Spaceport"))
        XCTAssertEqual(LaunchPlace.region(of: andoya), "Norway")
        XCTAssertEqual(LaunchPlace.regions(of: [andoya], chosen: ["Andøya Spaceport"]).map(\.name), ["Norway"])
        XCTAssertTrue(matcher(.init(area: .places, places: ["Norway"])).matches(andoya))
        XCTAssertEqual(LaunchPlace.region(locality: "Alcântara Space Center, Federative Republic of Brazil"), "Brazil")
    }

    func testChoosingRegionsAndSpaceports() throws {
        let kennedy = "Kennedy Space Center, FL, USA", cape = "Cape Canaveral SFS, FL, USA"
        let launches = [
            try florida(), try florida(id: "fl2"), try launch(launchJSON(id: "ksc", country: "USA", place: kennedy))
        ]
        let region = try XCTUnwrap(LaunchPlace.regions(of: launches).first)
        XCTAssertEqual(region.name, "Florida")
        XCTAssertTrue(region.isInUnitedStates)
        XCTAssertEqual(region.spaceports.map(\.name), [cape, kennedy])
        XCTAssertEqual(region.launchCount, 3)

        var filter = LaunchFilter(area: .places)
        filter.toggle(cape, in: region)
        XCTAssertEqual(filter.places, [cape])
        filter.toggle(region)
        XCTAssertEqual(filter.places, ["Florida"])
        filter.toggle(cape, in: region)
        XCTAssertEqual(filter.places, [kennedy])
        filter.toggle(kennedy, in: region)
        XCTAssertEqual(filter.places, [])
    }

    func testChosenPlacesWithoutLaunchesAreListed() {
        let regions = LaunchPlace.regions(of: [], chosen: ["Texas", "Spaceport Kii, Japan"])
        XCTAssertEqual(regions.map(\.name), ["Japan", "Texas"])
        XCTAssertEqual(regions.map(\.launchCount), [0, 0])
        XCTAssertEqual(regions.map(\.isInUnitedStates), [false, true])
    }

    func testLaunchesAreSeenFromFartherAwayInTheDark() throws {
        // Atlanta is about 425 miles from Cape Canaveral.
        let day = try florida(net: "2026-12-28T17:00:00Z")
        let dusk = try florida(net: "2026-12-28T23:05:00Z")
        let night = try florida(net: "2026-12-28T05:00:00Z")
        XCTAssertEqual([day, dusk, night].map(atlanta.canSee), [false, true, false])
        XCTAssertEqual([day, dusk, night].map(orlando.canSee), [true, true, true])
    }

    func testDirections() {
        XCTAssertEqual(orlando.direction(to: CLLocationCoordinate2D(latitude: 28.56, longitude: -80.58)), "east")
        XCTAssertEqual(orlando.direction(to: atlanta.coordinate), "northwest")
        XCTAssertEqual(atlanta.direction(to: orlando.coordinate), "southeast")
        XCTAssertEqual(orlando.direction(to: CLLocationCoordinate2D(latitude: 28.5, longitude: -85)), "west")
    }

    func testNearYouNeedsAGoodForecastInBothPlaces() throws {
        let launch = try florida()
        let near = matcher(.init(area: .nearYou, onlyGoodToWatch: true), from: orlando)
        let anywhere = matcher(.init(area: .worldwide, onlyGoodToWatch: true), from: orlando)
        XCTAssertFalse(anywhere.isGoodToWatch(launch, now: now), "There is no forecast yet")
        launch.weather = weather(cloudCover: 0.1)
        XCTAssertTrue(anywhere.isGoodToWatch(launch, now: now))
        XCTAssertFalse(near.isGoodToWatch(launch, now: now))
        launch.viewerWeather = weather(cloudCover: 0.9)
        XCTAssertFalse(near.isGoodToWatch(launch, now: now))
        launch.viewerWeather = weather(cloudCover: 0.1)
        XCTAssertTrue(near.isGoodToWatch(launch, now: now))
    }

    func testAutomaticReminders() throws {
        let soon = try florida(id: "soon")
        let later = try florida(id: "later", net: "2027-01-20T17:00:00Z")
        let undated = try florida(id: "undated")
        undated.net_precision = .day
        let flown = try florida(id: "flown", net: "2026-12-26T12:00:00Z")
        let missed = try florida(id: "missed", net: "2026-12-26T12:00:00Z")
        let launches = [soon, later, undated, flown, missed, try launch(launchJSON(id: "nz", net: "2026-12-28T17:00:00Z"))]
        let codes = LaunchReminders.automaticCodes(
            among: launches, matchers: [alert(filter: .init(area: .unitedStates))], previous: ["flown", "nz"], now: now)
        XCTAssertEqual(codes, ["soon", "flown"])
        XCTAssertEqual(LaunchReminders.automaticCodes(among: launches, matchers: [], previous: ["flown"], now: now), [])
    }

    func testReminderSaysWhereToLook() throws {
        let launch = try florida()
        func message(from viewpoint: Viewpoint?) -> (title: String, body: String) {
            LaunchReminders.message(for: launch, thresholds: ViewingThresholds(), viewpoint: viewpoint)
        }
        XCTAssertEqual(message(from: nil).title, "BlackSky Gen-3 7")
        XCTAssertEqual(message(from: atlanta).title, "BlackSky Gen-3 7")
        XCTAssertTrue(message(from: orlando).title.hasPrefix("Look east at "))
        XCTAssertTrue(message(from: orlando).body.hasPrefix("BlackSky Gen-3 7 could be visible"))
        launch.weather = weather(cloudCover: 0.1)
        launch.viewerWeather = weather(cloudCover: 0.1)
        XCTAssertTrue(message(from: orlando).body.hasPrefix("BlackSky Gen-3 7 should be visible"))
        launch.viewerWeather = weather(cloudCover: 1)
        XCTAssertEqual(message(from: orlando).title, "BlackSky Gen-3 7")
    }

    func testAlertsByRocketAndBoosterReturn() throws {
        func rocket(_ name: String, landings: [String]) throws -> Launch {
            let stages = landings.map { #"{"type": "Strap-On Booster", "landing": {"attempt": true, "type": {"abbrev": "\#($0)"}}}"# }
            let json = launchJSON(
                id: name, net: "2026-12-28T17:00:00Z", country: "USA", place: "Starbase, TX, USA", latitude: 26, longitude: -97)
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            object["rocket"] = [
                "configuration": ["name": name],
                "launcher_stage": try JSONSerialization.jsonObject(with: Data("[\(stages.joined(separator: ","))]".utf8))
            ]
            return try launch(String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self))
        }
        let starship = try rocket("Starship", landings: [])
        let returning = try rocket("Falcon Heavy", landings: ["ASDS", "RTLS", "RTLS"])
        let expended = try rocket("Falcon Heavy", landings: ["ASDS"])
        let small = try rocket("Falcon 9", landings: ["RTLS"])
        let all = [starship, returning, expended, small]
        let anywhere = LaunchFilter(area: .worldwide)
        XCTAssertEqual(all.map(alert(rockets: ["Starship"], filter: anywhere).matches), [true, false, false, false])
        XCTAssertEqual(all.map(alert(onlyBoosterReturns: true, filter: anywhere).matches), [false, true, false, true])
        XCTAssertEqual(
            all.map(alert(rockets: ["Falcon Heavy"], onlyBoosterReturns: true, filter: anywhere).matches),
            [false, true, false, false])
        XCTAssertNil(try florida().boosterReturns, "The source did not say")

        // Alerts add up: one needs neither the user's place nor a forecast because another does.
        let near = alert(filter: .init(area: .nearYou, onlyGoodToWatch: true), from: orlando)
        let both = [near, alert(rockets: ["Starship"], filter: anywhere)]
        XCTAssertEqual(LaunchReminders.automaticCodes(among: [starship], matchers: [near], now: now), [])
        XCTAssertEqual(LaunchReminders.automaticCodes(among: [starship], matchers: both, now: now), ["Starship"])
        XCTAssertTrue(LaunchReminders.headsUp(for: starship, viewpoint: nil).title.hasPrefix("Starship launches "))
        XCTAssertTrue(LaunchReminders.headsUp(for: returning, viewpoint: nil).body.contains("land back"))
    }

    func testAlertsAreStoredAsText() throws {
        let profile = AlertProfile(alerts: LaunchAlert.suggestions + [
            LaunchAlert(rockets: ["Electron", "Falcon 9"], filter: .init(area: .places, places: ["Florida"]), isEarly: false)
        ])
        XCTAssertEqual(AlertProfile(rawValue: profile.rawValue), profile)
        XCTAssertNil(AlertProfile(rawValue: "nonsense"))
        XCTAssertTrue(profile.usesLocation)
        XCTAssertEqual(
            profile.alerts.map(\.rocketsText), ["Any Rocket", "Starship", "Falcon Heavy", "Electron, Falcon 9"])
        XCTAssertEqual(
            profile.alerts.map(\.detailText),
            ["Near You · Good to Watch", "Worldwide", "Worldwide · Booster Return", "Florida"])
    }

    func testManyLaunchesAreSummedUp() throws {
        let summary = LaunchReminders.summary(of: try (1...5).map { try florida(id: "\($0)") })
        XCTAssertEqual(summary.title, "5 launches for you in the next 3 days")
        XCTAssertEqual(summary.body.components(separatedBy: "\n").count, 4)
        XCTAssertTrue(summary.body.hasSuffix("And 2 more."))
    }

    func testHeadsUpTimes() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        func date(_ text: String) throws -> Date { try XCTUnwrap(ISO8601DateFormatter().date(from: text)) }
        func headsUp(at now: String, isNew: Bool = false) throws -> Date? {
            LaunchReminders.headsUpDate(
                for: try florida(net: "2026-12-30T12:00:00Z").schedule, isNew: isNew, now: try date(now), calendar: calendar)
        }
        XCTAssertNil(try headsUp(at: "2026-12-27T11:00:00Z"), "More than three days ahead")
        XCTAssertEqual(try headsUp(at: "2026-12-27T13:00:00Z"), try date("2026-12-27T13:00:00Z"))
        XCTAssertEqual(try headsUp(at: "2026-12-28T23:00:00Z"), try date("2026-12-29T08:00:00Z"), "Not at night")
        XCTAssertEqual(try headsUp(at: "2026-12-29T03:00:00Z"), try date("2026-12-29T08:00:00Z"))
        XCTAssertEqual(try headsUp(at: "2026-12-30T10:00:00Z"), try date("2026-12-30T10:00:00Z"))
        XCTAssertNil(try headsUp(at: "2026-12-30T10:45:00Z"), "The reminder comes soon")
        XCTAssertNil(try headsUp(at: "2026-12-30T11:40:00Z"), "The reminder was given")
        XCTAssertEqual(try headsUp(at: "2026-12-30T11:40:00Z", isNew: true), try date("2026-12-30T11:40:00Z"))
        XCTAssertNil(try headsUp(at: "2026-12-30T12:01:00Z", isNew: true))
    }

    func testHeadsUpSaysWhenAndWhereToLook() throws {
        let launch = try florida()
        let message = LaunchReminders.headsUp(for: launch, viewpoint: orlando)
        XCTAssertTrue(message.title.hasPrefix("Good launch near you "))
        XCTAssertTrue(message.body.hasPrefix("BlackSky Gen-3 7 launches about "))
        XCTAssertTrue(message.body.hasSuffix(" away, and the forecast is good. Look east."))
        let pad = Viewpoint(launch.location.coordinate)
        XCTAssertEqual(
            LaunchReminders.headsUp(for: launch, viewpoint: pad).body,
            "BlackSky Gen-3 7 launches close by, and the forecast is good. Look up.")
    }
}

// MARK: - Fixtures

final class LaunchSourceTests: XCTestCase {
    private var session: URLSession!

    override func setUp() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        session = URLSession(configuration: configuration)
        StubProtocol.asked = []
    }

    private func load() async throws -> (ids: [String], source: LaunchSource) {
        let (value, source) = try await LaunchSource.load(
            { $0.listURL() }, session: session, decode: { try LaunchResultCollection.decode($0) })
        return (value.results.map(\.id), source)
    }

    func testUsesRocketrysServer() async throws {
        StubProtocol.answers = ["api.rocketry.app": (200, page([launchJSON(id: "a")]))]
        let (ids, source) = try await load()
        XCTAssertEqual(ids, ["a"])
        XCTAssertEqual(source, .rocketry)
        XCTAssertEqual(StubProtocol.asked, ["api.rocketry.app"])
    }

    func testFallsBackToLaunchLibrary() async throws {
        let library = (200, page([launchJSON(id: "b")]))
        let failures: [(Int, Data)?] = [nil, (503, Data()), (200, Data("not JSON".utf8))]
        for failure in failures {
            StubProtocol.asked = []
            StubProtocol.answers = ["ll.thespacedevs.com": library]
            StubProtocol.answers["api.rocketry.app"] = failure
            let (ids, source) = try await load()
            XCTAssertEqual(ids, ["b"])
            XCTAssertEqual(source, .launchLibrary)
            XCTAssertEqual(StubProtocol.asked, ["api.rocketry.app", "ll.thespacedevs.com"])
        }
    }

    func testReportsLaunchLibrarysErrorWhenBothFail() async {
        StubProtocol.answers = ["api.rocketry.app": (503, Data()), "ll.thespacedevs.com": (429, Data())]
        do {
            _ = try await load()
            XCTFail("Expected an error")
        } catch DownloadError.rateLimited {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testDetailAddresses() {
        XCTAssertEqual(LaunchSource.rocketry.detailURL(code: "x").absoluteString, "https://api.rocketry.app/v1/launches/x")
        XCTAssertEqual(
            LaunchSource.launchLibrary.detailURL(code: "x").absoluteString,
            "https://ll.thespacedevs.com/2.3.0/launches/x/")
    }
}

/// Answers requests by host, without a network. A host without an answer can't be reached.
private final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var answers: [String: (Int, Data)] = [:]
    nonisolated(unsafe) static var asked: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        Self.asked.append(url.host()!)
        guard let (status, data) = Self.answers[url.host()!] else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func page(_ launches: [String]) -> Data {
    Data(#"{"count": 1, "next": null, "previous": null, "results": [\#(launches.joined(separator: ","))]}"#.utf8)
}

/// A launch in the shape of Launch Library 2.3.0, cut down to the parts that matter here.
private func launchJSON(
    id: String,
    net: String = "2026-12-26T12:45:00Z",
    mission: String = #"{"id": 1, "name": "BlackSky Gen-3 7", "type": "Earth Science", "description": "An imaging satellite.", "orbit": {"id": 8, "name": "Low Earth Orbit", "abbrev": "LEO"}}"#,
    country: String = "NZL",
    place: String = "Rocket Lab Launch Complex 1, Mahia Peninsula, New Zealand",
    latitude: Double = -39.262833,
    longitude: Double = 177.864469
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
        "latitude": \#(latitude),
        "longitude": \#(longitude),
        "country": {"id": 51, "name": "New Zealand", "alpha_2_code": "NZ", "alpha_3_code": "\#(country)"},
        "location": {"id": 10, "name": "\#(place)", "description": "", "timezone_name": "Pacific/Auckland"}
      }
    }
    """#
}

final class LaunchAlertsTests: XCTestCase {
    private func signUp(_ launches: Set<String>, _ alerts: LaunchAlerts.SignUp.Alerts = .init()) -> LaunchAlerts.SignUp {
        LaunchAlerts.SignUp(token: "ab", launches: launches, alerts: alerts)
    }

    func testRequest() throws {
        let request = try signUp(["b", "a"]).request
        XCTAssertEqual(request.httpMethod, "PUT")
        let body = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? NSDictionary
        XCTAssertEqual(body, [
            "token": "ab", "launches": ["a", "b"],
            "alerts": ["schedule": true, "webcast": false, "result": false]
        ] as NSDictionary)
    }

    func testNoAlertsMeansNoLaunches() {
        XCTAssertEqual(signUp(["a"], .init(schedule: false)).launches, [])
    }

    func testSendsOnlyWhatChanged() {
        let now = Date.now
        func needs(_ signUp: LaunchAlerts.SignUp, after sent: LaunchAlerts.SignUp?, hours: Double = 1) -> Bool {
            let sent = sent.map { LaunchAlerts.Sent(signUp: $0, date: now.addingTimeInterval(-hours * 3600)) }
            return LaunchAlerts.Sent.needsSending(signUp, after: sent, now: now)
        }
        XCTAssertTrue(needs(signUp(["a"]), after: nil))
        XCTAssertFalse(needs(signUp([]), after: nil))
        XCTAssertFalse(needs(signUp(["a"]), after: signUp(["a"])))
        XCTAssertTrue(needs(signUp(["a"]), after: signUp(["a"]), hours: 25))
        XCTAssertTrue(needs(signUp(["a", "b"]), after: signUp(["a"])))
        XCTAssertTrue(needs(signUp([]), after: signUp(["a"])))
        XCTAssertFalse(needs(signUp([]), after: signUp([]), hours: 25))
    }
}

final class ReviewHistoryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_000_000)
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    private func day(_ number: Double) -> Date { start.addingTimeInterval(number * 86_400) }

    private func makeHistory(visitedOn days: [Double]) -> ReviewHistory {
        var history = ReviewHistory()
        days.forEach { history.recordVisit(at: day($0), calendar: calendar) }
        return history
    }

    func testAsksOnlyAfterRepeatedUse() {
        XCTAssertFalse(ReviewHistory().isDue(at: start))
        XCTAssertFalse(makeHistory(visitedOn: [0, 1, 2, 3, 4]).isDue(at: day(4)), "Too soon")
        XCTAssertFalse(makeHistory(visitedOn: [0, 5, 10, 20]).isDue(at: day(20)), "Too few days")
        XCTAssertTrue(makeHistory(visitedOn: [0, 4, 8, 12, 14]).isDue(at: day(14)))
    }

    func testManyLaunchesOnOneDayCountOnce() {
        XCTAssertEqual(makeHistory(visitedOn: [0, 0.01, 0.02, 0.03, 0.04]).days, 1)
    }

    func testAsksAtMostOnceAYearAndAfterNewUse() {
        var history = makeHistory(visitedOn: [0, 4, 8, 12, 14])
        history.recordRequest(at: day(14))
        XCTAssertFalse(history.isDue(at: day(400)), "Not used since")
        [20, 40, 60, 80, 100].forEach { history.recordVisit(at: day($0), calendar: calendar) }
        XCTAssertFalse(history.isDue(at: day(378)))
        XCTAssertTrue(history.isDue(at: day(379)))
    }

    func testMoments() {
        func isGood(_ status: MissionStatus?, hoursToLaunch: Double) -> Bool {
            ReviewHistory.isGoodMoment(status: status, net: start.addingTimeInterval(hoursToLaunch * 3600), now: start)
        }
        XCTAssertTrue(isGood(.success, hoursToLaunch: -1))
        XCTAssertTrue(isGood(.go, hoursToLaunch: 24))
        XCTAssertFalse(isGood(.go, hoursToLaunch: 0.5), "Liftoff is close")
        XCTAssertFalse(isGood(.go, hoursToLaunch: -0.5), "The result is not known")
        XCTAssertFalse(isGood(.failure, hoursToLaunch: -1))
        XCTAssertFalse(isGood(.hold, hoursToLaunch: 24))
    }

    func testIsKept() throws {
        let name = "ReviewHistoryTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(ReviewHistory.load(from: defaults), ReviewHistory())
        let history = makeHistory(visitedOn: [0, 1])
        history.save(to: defaults)
        XCTAssertEqual(ReviewHistory.load(from: defaults), history)
    }
}

final class FeedbackTests: XCTestCase {
    private let details = Feedback.Details(appVersion: "1.2.0 (13)", system: "iOS 26.2", device: "iPhone18,1")

    private func body(_ feedback: Feedback) throws -> NSDictionary? {
        try JSONSerialization.jsonObject(with: XCTUnwrap(feedback.request.httpBody)) as? NSDictionary
    }

    func testRequest() throws {
        let feedback = Feedback(kind: .bug, message: " It crashed\n", email: "fan@example.com ", details: details)
        XCTAssertEqual(try feedback.request.httpMethod, "POST")
        XCTAssertEqual(try body(feedback), [
            "kind": "bug", "message": "It crashed", "email": "fan@example.com",
            "app_version": "1.2.0 (13)", "system": "iOS 26.2", "device": "iPhone18,1"
        ] as NSDictionary)
    }

    func testDetailsCanBeLeftOut() throws {
        let feedback = Feedback(kind: .feature, message: "More rockets", email: "", details: nil)
        XCTAssertEqual(try body(feedback), ["kind": "feature", "message": "More rockets", "email": ""] as NSDictionary)
    }

    func testWhatCanBeSent() {
        func canSend(_ message: String, email: String = "") -> Bool {
            Feedback(kind: .other, message: message, email: email, details: nil).canSend
        }
        XCTAssertTrue(canSend("Hi"))
        XCTAssertTrue(canSend("Hi", email: "a@example.com"))
        XCTAssertFalse(canSend(" \n"))
        XCTAssertFalse(canSend("Hi", email: "a@example"))
        XCTAssertFalse(canSend("Hi", email: "a b@example.com"))
        XCTAssertTrue(canSend(String(repeating: "é", count: Feedback.maxLength)))
        XCTAssertFalse(canSend(String(repeating: "é", count: Feedback.maxLength + 1)))
    }

    func testErrors() {
        XCTAssertEqual(Feedback.SendError(statusCode: 400), .refused)
        XCTAssertEqual(Feedback.SendError(statusCode: 429), .tooMany)
        XCTAssertEqual(Feedback.SendError(statusCode: 503), .unavailable)
    }
}

@MainActor
final class FlightPathTests: XCTestCase {
    func testScreenAngleLeadsToThingsOutOfView() {
        let place = CLLocationCoordinate2D(latitude: 28.5, longitude: -80.8)
        let north = SkyPoint(time: 0, altitude: 0, above: place.destination(distance: 20_000, bearing: 0), from: place)
        func angle(facing bearing: Double) -> Double {
            SkyCamera(bearing: bearing, pitch: 0, verticalAngle: 60, size: CGSize(width: 400, height: 800))
                .screenAngle(to: north)
        }
        XCTAssertEqual(cos(angle(facing: 270)), 1, accuracy: 0.01, "To the right")
        XCTAssertEqual(cos(angle(facing: 90)), -1, accuracy: 0.01, "To the left")
        let high = SkyPoint(time: 0, altitude: 50_000, above: place.destination(distance: 10_000, bearing: 0), from: place)
        let level = SkyCamera(bearing: 0, pitch: 0, verticalAngle: 60, size: CGSize(width: 400, height: 800))
        XCTAssertEqual(sin(level.screenAngle(to: high)), -1, accuracy: 0.01, "Up")
    }

    private let slc40 = CLLocationCoordinate2D(latitude: 28.5619, longitude: -80.5774)
    private let vandenberg = CLLocationCoordinate2D(latitude: 34.632, longitude: -120.611)
    private let elsewhere = CLLocationCoordinate2D(latitude: -39.262833, longitude: 177.864469)
    private let stAugustine = CLLocationCoordinate2D(latitude: 29.857, longitude: -81.2659)

    private let profiles: [(name: String, profile: FlightProfile)] = [
        ("other", .other), ("shipLanding", .shipLanding), ("siteLanding", .siteLanding), ("highOrbit", .highOrbit),
        ("heavy", .heavy), ("starship", .starship)
    ]

    private func makeLaunch(
        vehicle: String = "Falcon 9", mission: String, orbit: String = "LEO", from pad: CLLocationCoordinate2D
    ) throws -> Launch {
        let json = launchJSON(id: "a", latitude: pad.latitude, longitude: pad.longitude)
        let launch = Launch(from: try XCTUnwrap(LaunchResultCollection.decode(page([json])).results.first))
        launch.vehicle = vehicle
        launch.mission = mission
        launch.orbit = orbit
        return launch
    }

    private func details(landings: [String]) throws -> LaunchDetailed {
        let stages = landings.map { #"{"type": "Core", "landing": \#($0)}"# }.joined(separator: ",")
        return try LaunchDetailed.decode(Data(#"{"vid_urls": [], "rocket": {"launcher_stage": [\#(stages)]}}"#.utf8))
    }

    private let shipLanding = #"{"attempt": true, "type": {"abbrev": "ASDS"}, "downrange_distance": 640.5, "landing_location": {"abbrev": "ASOG", "latitude": null, "longitude": null}}"#
    private let siteLanding = #"{"attempt": true, "type": {"abbrev": "RTLS"}, "downrange_distance": 0, "landing_location": {"abbrev": "LZ-1", "latitude": 28.485833, "longitude": -80.544444}}"#

    private func headings(_ mission: String, orbit: String = "LEO", from pad: CLLocationCoordinate2D) -> [Double] {
        FlightPath.headings(vehicle: "Falcon 9", mission: mission, details: "", orbit: orbit, pad: pad)
    }

    /// The distance in meters on a round Earth, which is what the paths are laid out on.
    private func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let radians = Double.pi / 180
        let latitudeTurn = sin((b.latitude - a.latitude) * radians / 2)
        let longitudeTurn = sin((b.longitude - a.longitude) * radians / 2)
        let part = latitudeTurn * latitudeTurn
            + cos(a.latitude * radians) * cos(b.latitude * radians) * longitudeTurn * longitudeTurn
        return 2 * 6_371_000 * asin(part.squareRoot())
    }

    // MARK: Directions

    func testHeadingAllowsForTheEarthsRotation() {
        // The hazard area that the Space Force published for Starlink 10-50 points to 40.9 degrees.
        XCTAssertEqual(FlightPath.heading(inclination: 53.16, latitude: 28.56), 40.8, accuracy: 0.2)
    }

    func testHeadingsOfKnownMissions() throws {
        let transfer = headings("Some Satellite", orbit: "GTO", from: slc40)
        XCTAssertEqual(transfer.count, 1)
        XCTAssertEqual(try XCTUnwrap(transfer.first), 90, accuracy: 0.5)

        let starlink15 = headings("Starlink Group 15-18", from: vandenberg)
        XCTAssertEqual(starlink15.count, 1)
        XCTAssertEqual(try XCTUnwrap(starlink15.first), 158, accuracy: 0.5)

        let starlink17 = headings("Starlink Group 17-9", from: vandenberg)
        XCTAssertEqual(starlink17.count, 1)
        XCTAssertEqual(try XCTUnwrap(starlink17.first), 192, accuracy: 0.5)
    }

    func testStarlinkCanLeaveFloridaInTwoDirections() throws {
        let both = headings("Starlink Group 6-98", from: slc40)
        XCTAssertEqual(both.count, 2)
        XCTAssertEqual(try XCTUnwrap(both.first), 125.4, accuracy: 0.2)
        XCTAssertEqual(try XCTUnwrap(both.last), 54.6, accuracy: 0.2)
        XCTAssertEqual(FlightPath.paths(for: try makeLaunch(mission: "Starlink Group 6-98", from: slc40)).count, 2)
    }

    func testUnknownMissionsAndSitesHaveNoPath() throws {
        XCTAssertEqual(headings("Secret", from: slc40), [])
        XCTAssertEqual(headings("Starlink Group 99-1", from: slc40), [])
        XCTAssertEqual(headings("Starlink Group 6-98", from: elsewhere), [])
        XCTAssertTrue(FlightPath.paths(for: try makeLaunch(mission: "Secret", from: slc40)).isEmpty)
        XCTAssertTrue(FlightPath.paths(for: try makeLaunch(mission: "Starlink Group 6-98", from: elsewhere)).isEmpty)
    }

    // MARK: The view

    func testPadAcrossTheRiverIsAtTheHorizon() {
        let spaceViewPark = CLLocationCoordinate2D(latitude: 28.6145, longitude: -80.8048)
        let pad = SkyPoint(time: 0, altitude: 0, above: slc40, from: spaceViewPark)
        XCTAssertEqual(pad.bearing, 104.7, accuracy: 0.2)
        XCTAssertEqual(pad.elevation, 0, accuracy: 0.2)
        XCTAssertEqual(pad.distance, 22_960, accuracy: 50)
    }

    func testRocketRisesAboveTheHorizonLaterFromFarAway() throws {
        let launch = try makeLaunch(mission: "Crew-14", from: slc40)
        let path = try XCTUnwrap(FlightPath.paths(for: launch, details: details(landings: [siteLanding])).first)
        XCTAssertTrue(path.boosters.contains(where: \.isOnGround))
        let first = try XCTUnwrap(path.climb(from: stAugustine, step: 1).firstVisible)
        XCTAssertGreaterThanOrEqual(first.time, 30)
        XCTAssertLessThanOrEqual(first.time, 45)
    }

    // MARK: Boosters

    func testReturningBoosterEndsAtItsLandingZone() throws {
        let launch = try makeLaunch(mission: "Crew-14", from: slc40)
        let path = try XCTUnwrap(FlightPath.paths(for: launch, details: details(landings: [siteLanding])).first)
        XCTAssertEqual(path.boosters.count, 1)
        let booster = try XCTUnwrap(path.boosters.first)
        XCTAssertEqual(booster.name, "LZ-1")

        let zone = CLLocationCoordinate2D(latitude: 28.485833, longitude: -80.544444)
        XCTAssertLessThan(distance(try XCTUnwrap(path.landingPlace(of: booster)), zone), 100)
        // Seen from the zone itself, the last point is right there.
        let last = try XCTUnwrap(path.descent(of: booster, from: zone).last)
        XCTAssertEqual(last.altitude, 0, accuracy: 0.001)
        XCTAssertLessThan(last.distance, 100)
    }

    func testBoosterLandsOnItsShip() throws {
        let launch = try makeLaunch(mission: "Starlink Group 10-50", from: slc40)
        let path = try XCTUnwrap(FlightPath.paths(for: launch, details: details(landings: [shipLanding])).first)
        let booster = try XCTUnwrap(path.boosters.first)
        XCTAssertEqual(booster.name, "ASOG")
        XCTAssertFalse(booster.isOnGround)
        XCTAssertEqual(distance(slc40, try XCTUnwrap(path.landingPlace(of: booster))), 640_500, accuracy: 1_000)
        XCTAssertEqual(try XCTUnwrap(path.descent(of: booster, from: slc40).last).altitude, 0, accuracy: 0.001)
    }

    func testBoosterThatIsNotRecoveredHasNoWayBack() throws {
        let launch = try makeLaunch(mission: "Starlink Group 10-50", from: slc40)
        let expended = try details(landings: [#"{"attempt": false, "type": null, "landing_location": null}"#])
        XCTAssertEqual(FlightPath.paths(for: launch, details: expended).map(\.boosters.count), [0])
    }

    func testTracksAreContinuous() {
        for (name, profile) in profiles {
            for track in [profile.climb, profile.descent].compactMap({ $0 }) {
                let positions = track.times(step: 1).map { track.position(at: $0) }
                for (before, after) in zip(positions, positions.dropFirst()) {
                    XCTAssertLessThanOrEqual(abs(after.altitude - before.altitude), 5_000, name)
                    XCTAssertLessThanOrEqual(abs(after.downrange - before.downrange), 10_000, name)
                }
            }
        }
    }

    // MARK: The camera

    private func makeCamera(bearing: Double, pitch: Double) -> SkyCamera {
        SkyCamera(bearing: bearing, pitch: pitch, verticalAngle: 60, size: CGSize(width: 390, height: 844))
    }

    func testCameraShowsWhereItPointsInTheMiddle() throws {
        for (bearing, pitch) in [(0.0, 0.0), (104.7, 12.0), (270.0, -20.0), (359.0, 60.0)] {
            let camera = makeCamera(bearing: bearing, pitch: pitch)
            let middle = try XCTUnwrap(camera.project(bearing: bearing, elevation: pitch))
            XCTAssertEqual(middle.x, 195, accuracy: 0.001)
            XCTAssertEqual(middle.y, 422, accuracy: 0.001)
            XCTAssertEqual(camera.turn(to: bearing), 0, accuracy: 0.001)
            XCTAssertEqual(camera.pitch, pitch, accuracy: 0.001)
        }
    }

    func testCameraPlacesThingsToTheRightAndAbove() throws {
        let place = try XCTUnwrap(makeCamera(bearing: 90, pitch: 0).project(bearing: 100, elevation: 10))
        XCTAssertGreaterThan(place.x, 195)
        XCTAssertLessThan(place.y, 422)
    }

    func testDirectionReversesProjection() throws {
        let camera = makeCamera(bearing: 355, pitch: 15)
        for (bearing, elevation) in [(355.0, 15.0), (5.0, 3.0), (340.0, 30.0), (350.0, -8.0)] {
            let place = try XCTUnwrap(camera.project(bearing: bearing, elevation: elevation))
            let direction = camera.direction(at: place)
            XCTAssertEqual(SkyCamera.turn(from: bearing, to: direction.bearing), 0, accuracy: 0.001)
            XCTAssertEqual(direction.elevation, elevation, accuracy: 0.001)
        }
    }

    func testThingsBehindTheCameraAreNotOnScreen() {
        let camera = makeCamera(bearing: 90, pitch: 0)
        XCTAssertNil(camera.project(bearing: 270, elevation: 0))
        XCTAssertNil(camera.project(bearing: 180, elevation: 0), "Right beside it")
        XCTAssertNil(camera.project(bearing: 230, elevation: 20))
    }

    func testTurnsTakeTheShortWayAcrossNorth() {
        XCTAssertEqual(SkyCamera.turn(from: 350, to: 10), 20, accuracy: 0.001)
        XCTAssertEqual(SkyCamera.turn(from: 10, to: 350), -20, accuracy: 0.001)
        XCTAssertEqual(SkyCamera.turn(from: 90, to: 100), 10, accuracy: 0.001)
        XCTAssertEqual(makeCamera(bearing: 350, pitch: 0).turn(to: 10), 20, accuracy: 0.001)
    }

    // MARK: Facing

    /// A phone held level while it turns right at a steady rate, with the camera's picture and compass of each frame.
    private struct TurningPhone {
        var orientation = SkyOrientation()
        /// Where the phone really faces, in degrees.
        var bearing = 100.0
        /// Where north is in the camera's own world.
        var cameraNorth = 40.0
        /// How far off the compass is.
        var compassError = 0.0
        /// Where the camera stopped noticing turns, if it has.
        var stuckBearing: Double?
        private(set) var largestError = 0.0
        private(set) var largestStep = 0.0
        private var lastError: Double?

        private func view(_ bearing: Double) -> simd_double3x3 {
            SkyCamera(bearing: bearing, pitch: 10, verticalAngle: 60, size: CGSize(width: 390, height: 844)).rotation
        }

        /// Returns how far off the shown bearing is at the end, or `nil` when none is shown.
        @discardableResult
        mutating func turn(by angle: Double, seconds: Double, isTracking: Bool, keepsNorth: Bool = false) -> Double? {
            let frames = Int(seconds * 60)
            (largestError, largestStep) = (0, 0)
            var error: Double?
            for _ in 0..<frames {
                bearing += angle / Double(frames)
                let compass = SkyOrientation.Compass(
                    view: view(bearing + compassError), turnRate: angle / seconds * .pi / 180, trust: 1)
                let shown = orientation.update(
                    view: view((stuckBearing ?? bearing) - cameraNorth), isTracking: isTracking,
                    compass: compass, elapsed: 1.0 / 60, keepsNorth: keepsNorth)
                error = shown.map {
                    let camera = SkyCamera(rotation: $0, size: CGSize(width: 390, height: 844), focalLength: 700)
                    return SkyCamera.turn(from: bearing, to: camera.bearing)
                }
                if let error {
                    largestError = max(largestError, abs(error))
                    if let lastError { largestStep = max(largestStep, abs(error - lastError)) }
                }
                lastError = error
            }
            return error
        }
    }

    func testNorthStaysWhenTheCameraFollowsNothing() throws {
        var phone = TurningPhone()
        phone.stuckBearing = phone.bearing
        let error = try XCTUnwrap(phone.turn(by: 0, seconds: 1, isTracking: false), "The compass is enough")
        XCTAssertEqual(error, 0, accuracy: 0.1)
        phone.turn(by: 300, seconds: 8, isTracking: false)
        XCTAssertLessThan(phone.largestError, 0.1)
        XCTAssertTrue(phone.orientation.usesCompassAlone)
    }

    func testNoticesThatTheCameraIsStuckWhenItSaysOtherwise() throws {
        var phone = TurningPhone()
        phone.turn(by: 0, seconds: 5, isTracking: true)
        XCTAssertFalse(phone.orientation.usesCompassAlone)
        phone.stuckBearing = phone.bearing
        let error = try XCTUnwrap(phone.turn(by: 180, seconds: 6, isTracking: true))
        XCTAssertTrue(phone.orientation.usesCompassAlone)
        XCTAssertLessThan(phone.largestError, 16)
        XCTAssertEqual(error, 0, accuracy: 4)
    }

    func testNoticesSlowTurnsThatTheCameraMisses() throws {
        var phone = TurningPhone()
        phone.turn(by: 0, seconds: 5, isTracking: true)
        phone.stuckBearing = phone.bearing
        phone.turn(by: 60, seconds: 20, isTracking: true)
        XCTAssertTrue(phone.orientation.usesCompassAlone)
        XCTAssertLessThan(phone.largestError, 16)
    }

    func testStuckCameraDoesNotUndoWhatWasLinedUpByHand() throws {
        var phone = TurningPhone()
        phone.turn(by: 0, seconds: 5, isTracking: true)
        phone.stuckBearing = phone.bearing
        for _ in 0..<4 {
            phone.turn(by: 90, seconds: 3, isTracking: true, keepsNorth: true)
            let error = try XCTUnwrap(phone.turn(by: 0, seconds: 20, isTracking: true, keepsNorth: true))
            XCTAssertEqual(error, 0, accuracy: 1.5)
        }
        XCTAssertTrue(phone.orientation.usesCompassAlone, "Resting doesn't show that the camera works")
    }

    func testBelievesTheCameraOnceItFollowsTurnsAgain() throws {
        var phone = TurningPhone()
        phone.turn(by: 0, seconds: 5, isTracking: true)
        phone.stuckBearing = phone.bearing
        phone.turn(by: 90, seconds: 3, isTracking: true)
        XCTAssertTrue(phone.orientation.usesCompassAlone)
        phone.cameraNorth += phone.bearing - (phone.stuckBearing ?? 0)
        phone.stuckBearing = nil
        phone.turn(by: 40, seconds: 3, isTracking: true)
        XCTAssertFalse(phone.orientation.usesCompassAlone)
        XCTAssertLessThan(phone.largestStep, 0.2)
    }

    func testGoesBetweenCameraAndCompassWithoutAJump() throws {
        var phone = TurningPhone()
        phone.turn(by: 60, seconds: 20, isTracking: true)
        XCTAssertLessThan(phone.largestError, 0.1)
        // The compass now says something else than it did.
        phone.compassError = 10
        phone.turn(by: 0, seconds: 0.1, isTracking: true)
        phone.turn(by: 30, seconds: 12, isTracking: false)
        XCTAssertLessThan(phone.largestStep, 0.2)
        // The camera starts again from another direction.
        phone.cameraNorth = 200
        phone.turn(by: 0, seconds: 1, isTracking: false)
        let error = try XCTUnwrap(phone.turn(by: 45, seconds: 5, isTracking: true))
        XCTAssertLessThan(phone.largestStep, 0.2)
        XCTAssertEqual(error, 10, accuracy: 1)
        phone.turn(by: 0, seconds: 4, isTracking: true)
        XCTAssertFalse(phone.orientation.usesCompassAlone)
    }

    func testKeepsWhatWasLinedUpByHand() throws {
        var phone = TurningPhone()
        phone.turn(by: 20, seconds: 5, isTracking: true)
        phone.compassError = 10
        phone.turn(by: 20, seconds: 0.5, isTracking: true, keepsNorth: true)
        phone.turn(by: 90, seconds: 10, isTracking: false, keepsNorth: true)
        XCTAssertLessThan(phone.largestError, 0.1)
    }

    // MARK: Viewing spots

    func testViewingSpots() {
        let spots = ViewingSpot.all
        XCTAssertGreaterThanOrEqual(spots.count, 20)
        XCTAssertEqual(Set(spots.map(\.id)).count, spots.count)
        for spot in spots {
            XCTAssertLessThan(spot.distance(to: slc40), 250_000, spot.name)
        }
    }

    func testClosedSpotsAreLeftOut() throws {
        let gantry = "ksc-gantry-lc39"
        let lc39a = CLLocationCoordinate2D(latitude: 28.6083, longitude: -80.6043)
        let near39A = ViewingSpot.spots(for: try makeLaunch(mission: "Crew-14", from: lc39a)).map(\.id)
        XCTAssertFalse(near39A.isEmpty)
        XCTAssertFalse(near39A.contains(gantry), "It is next to the pad")
        XCTAssertTrue(ViewingSpot.spots(for: try makeLaunch(mission: "Crew-14", from: slc40)).map(\.id).contains(gantry))
        XCTAssertTrue(ViewingSpot.spots(for: try makeLaunch(mission: "Crew-14", from: vandenberg)).isEmpty)
    }

    // MARK: Decoding

    func testDecodesLandings() throws {
        let landings = try details(landings: [shipLanding, siteLanding, "null"]).boosterLandings
        XCTAssertEqual(landings.map { $0.type?.abbrev }, ["ASDS", "RTLS"])
        XCTAssertEqual(landings.map(\.downrange_distance), [640.5, 0])
        XCTAssertEqual(landings.map { $0.landing_location?.abbrev }, ["ASOG", "LZ-1"])
        XCTAssertEqual(landings.map { $0.landing_location?.latitude }, [nil, 28.485833])
        XCTAssertEqual(landings.map { $0.landing_location?.longitude }, [nil, -80.544444])
    }

    func testDecodesDetailsWithoutARocket() throws {
        let detailed = try LaunchDetailed.decode(Data(#"{"vid_urls": []}"#.utf8))
        XCTAssertNil(detailed.rocket)
        XCTAssertTrue(detailed.boosterLandings.isEmpty)
    }
}
