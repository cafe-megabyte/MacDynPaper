import Foundation

/// When to switch the system between light and dark mode (PLAN §15).
///
/// Light mode starts at sunrise, dark mode half an hour before sunset (`darkLead`), each shifted
/// by a user offset: in the last half hour before sunset it is already too dim for light mode.
/// Sunrise and
/// sunset are the standard ones (upper limb at the horizon, with refraction: geometric altitude
/// −0.833°), taken as a phase on the canonical scale (§6.1). Where the day has a full twilight
/// band that is exactly the standard sunrise and sunset. Where it doesn't (polar day and night),
/// the scale squeezes the bands, so there is still one switch to light and one to dark every day.
public struct AppearanceSchedule: Hashable, Sendable {
    public enum Mode: String, Codable, Sendable { case light, dark }

    /// A switch to `mode` at `date`.
    public struct Transition: Hashable, Sendable {
        public var date: Date
        public var mode: Mode
        /// Sunrise or sunset before the offset.
        public var base: Date
        /// How much later (negative: earlier) the weather makes this switch (PLAN §17).
        public var weatherShift: TimeInterval = 0
    }

    /// Canonical level of sunrise and sunset. Equals the real altitude on days with a full
    /// twilight band, because the band −18 … 0 maps onto itself there.
    public static let horizonLevel = -0.833
    public static let sunrise = SolarPhase(half: .rising, level: horizonLevel)
    public static let sunset = SolarPhase(half: .setting, level: horizonLevel)

    /// Dark mode starts this many minutes before sunset when the offset is zero.
    public static let darkLead = 30

    /// Offsets in minutes; positive = later. The dark offset counts from `darkLead` before sunset.
    public var lightOffset: Int
    public var darkOffset: Int
    /// The weather's darkening (PLAN §17): light mode comes later, dark mode earlier.
    public var dimming: SkyDimming?

    public init(lightOffset: Int = 0, darkOffset: Int = 0, dimming: SkyDimming? = nil) {
        self.lightOffset = lightOffset
        self.darkOffset = darkOffset
        self.dimming = dimming
    }

    /// The two transitions of one solar day, in order of time. Empty on unsupported days.
    public func transitions(on day: SolarDay) -> [Transition] {
        guard let rise = day.time(for: Self.sunrise), let set = day.time(for: Self.sunset) else { return [] }
        let feltRise = dimming.flatMap { day.time(for: Self.sunrise, dimming: $0) } ?? rise
        let feltSet = dimming.flatMap { day.time(for: Self.sunset, dimming: $0) } ?? set
        return [
            Transition(date: feltRise.addingTimeInterval(Double(lightOffset) * 60), mode: .light, base: rise,
                       weatherShift: feltRise.timeIntervalSince(rise)),
            Transition(date: feltSet.addingTimeInterval(Double(darkOffset - Self.darkLead) * 60), mode: .dark, base: set,
                       weatherShift: feltSet.timeIntervalSince(set)),
        ].sorted { $0.date < $1.date }
    }

    /// Transitions from the day before to the day after the solar day containing `date`, so that
    /// offsets that push a switch across solar midnight are still found.
    public func transitions(around date: Date, at coordinate: Coordinate) -> [Transition] {
        let today = SolarDay.containing(date, at: coordinate)
        let yesterday = SolarDay.containing(today.start.addingTimeInterval(-3_600), at: coordinate)
        return [yesterday, today, today.next].flatMap(transitions(on:)).sorted { $0.date < $1.date }
    }

    /// The latest transition at or before `date`: its mode is the one that should be active.
    public func current(at date: Date, coordinate: Coordinate) -> Transition? {
        transitions(around: date, at: coordinate).last { $0.date <= date }
    }

    /// The first transition after `date`.
    public func next(after date: Date, coordinate: Coordinate) -> Transition? {
        transitions(around: date, at: coordinate).first { $0.date > date }
    }
}
