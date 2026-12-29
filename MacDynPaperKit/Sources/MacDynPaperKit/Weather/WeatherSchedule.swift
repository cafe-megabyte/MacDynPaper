import Foundation

/// When the iOS app should ask for time to load the weather in the background.
///
/// iOS grants that time sparingly and often late, so the app only asks when new weather changes
/// something: the weather only moves images while the sun is near the horizon
/// (``SkyDimming/effectiveAltitude(_:at:)``). At night the iPhone may be offline, so there is also one load
/// in the evening, whose forecast lasts through the next day.
public enum WeatherSchedule {
    /// Sun altitudes between which the weather moves an image noticeably.
    static let altitudes = -12.0 ... 9.0
    /// Ask this long before the sun gets there.
    static let lead: TimeInterval = 2 * 3_600
    /// The forecasts are hourly.
    static let interval: TimeInterval = 3_600
    /// Hour of the load for the night.
    static let eveningHour = 20

    /// For somebody who asks after a break: right away if the weather loaded at `last` is out of date by now.
    public static func next(now: Date, last: Date?, at coordinate: Coordinate, calendar: Calendar = .current) -> Date {
        max(now, next(after: max(last ?? .distantPast, now.addingTimeInterval(-interval)), at: coordinate, calendar: calendar))
    }

    public static func next(after now: Date, at coordinate: Coordinate, calendar: Calendar = .current) -> Date {
        let soon = now.addingTimeInterval(interval)
        let evening = calendar.nextDate(after: now, matching: DateComponents(hour: eveningHour, minute: 0), matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(24 * 3_600)
        let step: TimeInterval = 10 * 60
        var time = soon
        while time < evening {
            let ahead = stride(from: 0, through: lead, by: step).map { time.addingTimeInterval($0) }
            if ahead.contains(where: { altitudes.contains(SolarCalculator.position(at: $0, coordinate: coordinate).altitude) }) { return time }
            time.addTimeInterval(step)
        }
        return max(soon, evening)
    }
}
