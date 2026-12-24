//
//  LaunchSchedule.swift
//  Rocketry
//

import Foundation

/// Represents the precision of a launch's net (No Earlier Than) time.
enum NetPrecision: String, Codable {
    case second = "SEC"
    case minute = "MIN"
    case hour = "HR"
    case morning = "AM"
    case afternoon = "PM"
    case day = "DAY"
    case week = "WK"
    case month = "M"
    case quarter1 = "Q1"
    case quarter2 = "Q2"
    case quarter3 = "Q3"
    case quarter4 = "Q4"
    case half1 = "H1"
    case half2 = "H2"
    case year = "Y"
    case fiscalYear = "FY"
    case decade = "DEC"
}

/// A launch time described only as precisely as it is known.
struct LaunchSchedule {
    let net: Date
    let precision: NetPrecision?

    /// Whether the time of day is meaningful, and so whether a countdown makes sense.
    var hasTime: Bool {
        switch precision {
        case .second, .minute, .hour: return true
        default: return false
        }
    }

    /// The date, such as "March 4", "March 2027" or "Q2 2027".
    func dateText(in timeZone: TimeZone) -> String {
        switch precision {
        case .second, .minute, .hour, .morning, .afternoon:
            return format("MMMM d", in: timeZone)
        case .day, nil:
            return format("MMMM d", in: .gmt)
        case .week:
            return "Week of \(format("MMMM d", in: .gmt))"
        case .month:
            return format("MMMM yyyy", in: .gmt)
        case .quarter1, .quarter2, .quarter3, .quarter4, .half1, .half2:
            return "\(precision?.rawValue ?? "") \(format("yyyy", in: .gmt))"
        case .year:
            return format("yyyy", in: .gmt)
        case .fiscalYear:
            return "Fiscal Year \(format("yyyy", in: .gmt))"
        case .decade:
            return "\(format("yyyy", in: .gmt).prefix(3))0s"
        }
    }

    /// The time of day, such as "4:30 PM EST", or what is known in its place.
    func timeText(in timeZone: TimeZone) -> String {
        switch precision {
        case .second, .minute, .hour:
            let formatter = DateFormatter()
            formatter.timeZone = timeZone
            formatter.setLocalizedDateFormatFromTemplate("j:mm z")
            return formatter.string(from: net)
        case .morning: return "Morning"
        case .afternoon: return "Afternoon"
        case .day, nil: return "Time TBD"
        default: return "Date TBD"
        }
    }

    // Dates without a known time are published as midnight UTC, so they are read in UTC
    // to avoid slipping to the day (or month) before in American time zones.
    private func format(_ dateFormat: String, in timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.dateFormat = dateFormat
        return formatter.string(from: net)
    }
}
