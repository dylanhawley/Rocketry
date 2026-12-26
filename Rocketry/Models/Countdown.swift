//
//  Countdown.swift
//  Rocketry
//

import Foundation

/// The largest whole unit of time left, such as 3 DAYS.
struct Countdown: Equatable {
    let number: String
    let unit: String

    var text: String { unit.isEmpty ? number : "\(number) \(unit.lowercased())" }

    init(number: String, unit: String) {
        self.number = number
        self.unit = unit
    }

    init(from date: Date, to net: Date) {
        let minutes = Int((net.timeIntervalSince(date) / 60).rounded(.down))
        let (value, name): (Int, String)
        if minutes >= 24 * 60 {
            (value, name) = (minutes / (24 * 60), "DAY")
        } else if minutes >= 60 {
            (value, name) = (minutes / 60, "HOUR")
        } else {
            (value, name) = (minutes, "MINUTE")
        }

        if value > 0 {
            self.init(number: "\(value)", unit: value == 1 ? name : name + "S")
        } else {
            self.init(number: "Now", unit: "")
        }
    }
}

/// The time to or since liftoff, to the second.
enum MissionClock {
    /// Such as "12:04", "1:12:04" or "2d 01:12:04", without the T− or T+.
    static func text(from date: Date, to net: Date) -> String {
        let total = seconds(from: date, to: net).magnitude
        let (days, hours, minutes, seconds) = (total / 86_400, total / 3600 % 24, total / 60 % 60, total % 60)
        let end = "\(padded(minutes)):\(padded(seconds))"
        if days > 0 { return "\(days)d \(padded(hours)):\(end)" }
        return hours > 0 ? "\(hours):\(end)" : end
    }

    static func isCountingDown(at date: Date, to net: Date) -> Bool {
        seconds(from: date, to: net) > 0
    }

    /// The time of a flight step, such as "T−7:00" or "T+1:07".
    static func text(forOffset offset: TimeInterval) -> String {
        let total = Int(offset.magnitude)
        let (hours, minutes, seconds) = (total / 3600, total / 60 % 60, total % 60)
        let time = hours > 0 ? "\(hours):\(padded(minutes)):\(padded(seconds))" : "\(minutes):\(padded(seconds))"
        return (offset < 0 ? "T−" : "T+") + time
    }

    /// Where a timeline should start to change in step with the clock. It has to be in the past.
    static func timelineStart(for net: Date) -> Date {
        net.addingTimeInterval(-10 * 365 * 86_400)
    }

    /// Rounded up, so that the clock reaches zero at liftoff.
    private static func seconds(from date: Date, to net: Date) -> Int {
        Int(net.timeIntervalSince(date).rounded(.up))
    }

    private static func padded(_ number: some BinaryInteger) -> String {
        number < 10 ? "0\(number)" : "\(number)"
    }
}

/// The moments at which a widget's countdown changes over the next hours.
struct WidgetTimeline {
    let dates: [Date]
    let end: Date

    init(now: Date, net: Date?, horizon: TimeInterval = 6 * 60 * 60) {
        let limit = now.addingTimeInterval(horizon)
        guard let net, net > now else {
            dates = [now]
            end = limit
            return
        }

        end = min(limit, net)
        let hours = (1...24).map { net.addingTimeInterval(-Double($0) * 60 * 60) }
        let days = (2...60).map { net.addingTimeInterval(-Double($0) * 24 * 60 * 60) }
        let minutes = (0..<60).map { net.addingTimeInterval(-Double($0) * 60) }
        let changes = (hours + days + minutes).filter { $0 > now && $0 < limit && $0 < net }
        dates = [now] + changes.sorted()
    }
}
