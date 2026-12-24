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
