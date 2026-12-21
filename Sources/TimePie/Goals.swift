import SwiftUI

/// A goal for the week, and how it splits over the days. Set in settings; with it on,
/// the charts show the time against the goal instead of filling the whole ring.
///
/// The week's goal leads. Each day starts at the week's average; a day changed by hand
/// is pinned, and the days that aren't take up the difference, so the week still adds
/// up. Once every day is pinned, the week is their sum.
///
/// Kept in UserDefaults as JSON, so `@AppStorage` can hold it.
struct GoalPlan: Codable, Equatable, RawRepresentable {
    static let storageKey = "goalPlan"

    var enabled = false
    var weekMinutes = 20 * 60
    /// Monday first, as the weeks are.
    var dayMinutes: [Int] = Array(repeating: 20 * 60 / 7, count: 7)
    /// Days set by hand, by index from Monday.
    var pinned: Set<Int> = []

    static let dayStep = 15
    static let weekStep = 60

    init() { rebalance() }

    init?(rawValue: String) {
        guard let data = rawValue.data(using: .utf8),
              let plan = try? JSONDecoder().decode(GoalPlan.self, from: data),
              plan.dayMinutes.count == 7 else { return nil }
        self = plan
    }

    var rawValue: String {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    // Written out: a RawRepresentable type would otherwise be coded as its `rawValue`,
    // which is this same JSON, and saving would call itself without end.
    private enum CodingKeys: String, CodingKey { case enabled, weekMinutes, dayMinutes, pinned }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        weekMinutes = try c.decode(Int.self, forKey: .weekMinutes)
        dayMinutes = try c.decode([Int].self, forKey: .dayMinutes)
        pinned = try c.decode(Set<Int>.self, forKey: .pinned)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(weekMinutes, forKey: .weekMinutes)
        try c.encode(dayMinutes, forKey: .dayMinutes)
        try c.encode(pinned.sorted(), forKey: .pinned)
    }

    /// The week's goal, if goals are on.
    var week: Int? { enabled && weekMinutes > 0 ? weekMinutes : nil }

    var average: Int { weekMinutes / 7 }

    // MARK: - Changes

    mutating func setWeek(_ minutes: Int) {
        weekMinutes = max(Self.weekStep, minutes)
        // Pinned days that no longer fit come loose, so the week can still shrink.
        if pinnedSum > weekMinutes { pinned = [] }
        rebalance()
    }

    mutating func setDay(_ index: Int, _ minutes: Int) {
        dayMinutes[index] = max(0, minutes)
        pinned.insert(index)
        if pinned.count == 7 || pinnedSum > weekMinutes {
            // Nothing left to take up the change: the week moves with the day.
            weekMinutes = dayMinutes.reduce(0, +)
        }
        rebalance()
    }

    /// One day back to following the average.
    mutating func unpin(_ index: Int) {
        pinned.remove(index)
        rebalance()
    }

    /// The most a day can be set to while the week's goal stays put: what the other
    /// pinned days leave. With every other day pinned, the week moves instead, so no limit.
    func maxDay(_ index: Int) -> Int {
        let others = pinned.subtracting([index])
        if others.count == 6 { return .max }
        return max(0, weekMinutes - others.reduce(0) { $0 + dayMinutes[$1] })
    }

    /// Every day back to the week's average.
    mutating func resetDays() {
        pinned = []
        rebalance()
    }

    private var pinnedSum: Int { pinned.reduce(0) { $0 + dayMinutes[$1] } }

    /// Shares what the pinned days leave over the others, in steps of 5 minutes, so the
    /// days still add up to the week exactly.
    private mutating func rebalance() {
        let free = (0..<7).filter { !pinned.contains($0) }
        guard !free.isEmpty else { return }
        let left = max(0, weekMinutes - pinnedSum)
        let steps = left / 5, base = steps / free.count, extra = steps % free.count
        for (n, i) in free.enumerated() {
            dayMinutes[i] = (base + (n < extra ? 1 : 0)) * 5
        }
        dayMinutes[free[0]] += left % 5
    }

    // MARK: - Reading

    /// The goal for one day, if goals are on.
    func day(_ date: Date) -> Int? {
        guard enabled else { return nil }
        let index = WeekMath.days(from: WeekMath.weekStart(for: date), to: date)
        return dayMinutes[min(6, max(0, index))]
    }

    /// The goals of every day from `first` to `last`, both counted.
    func minutes(from first: Date, through last: Date) -> Int? {
        guard enabled else { return nil }
        let n = WeekMath.days(from: first, to: last)
        guard n >= 0 else { return 0 }
        return (0...n).reduce(0) { $0 + (day(WeekMath.addDays($1, to: first)) ?? 0) }
    }

    /// How far into the week's goal you should be by the end of `today`, as a fraction:
    /// only for the week `today` is in.
    func pace(week: Date, today: Date) -> Double? {
        guard let goal = self.week, WeekMath.isSameWeek(week, today),
              let done = minutes(from: WeekMath.weekStart(for: week), through: today) else { return nil }
        return min(1, Double(done) / Double(goal))
    }
}

/// How the part of the goal still to do is drawn: for trying them side by side, picked
/// in settings.
enum GoalTrack: String, CaseIterable, Identifiable {
    /// A faint full ring, like a channel the slices sit in.
    case groove
    /// Only the ring's two edges, as a shape to fill in.
    case outline
    /// A thin line round the middle of the ring.
    case rail
    /// A dot for every hour of the goal.
    case dots

    static let storageKey = "goalTrack"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .groove: "Groove"
        case .outline: "Outline"
        case .rail: "Rail"
        case .dots: "Dots"
        }
    }
}

/// How the point you should have reached by now is marked on the ring and the stripe:
/// for trying them side by side, picked in settings.
enum GoalMarker: String, CaseIterable, Identifiable {
    /// Two small arrows, either side of the ring or stripe, pointing at each other, with
    /// a dashed line between them.
    case arrows
    /// A small dot in the middle of the ring or stripe.
    case dot
    /// A thin cut through the ring or stripe.
    case notch

    static let storageKey = "goalMarker"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .arrows: "Arrows"
        case .dot: "Dot"
        case .notch: "Notch"
        }
    }

    /// Room it takes past each side of the band.
    static let overhang: CGFloat = 7

    /// Draws the mark: `centre` is the middle of the band at the point, `outward` the
    /// unit direction across it (up on the stripe, out from the centre on the ring),
    /// `half` half its thickness, `shown` how far it has come in (0 to 1): the arrows
    /// slide in from outside and the line between them grows from the middle. The
    /// notch clears what's under it, so on the donut a view that cuts through the ring
    /// draws it instead.
    func drawMark(in context: inout GraphicsContext, at centre: CGPoint, outward: CGVector, half: CGFloat,
                  shown: CGFloat = 1) {
        guard shown > 0.01 else { return }
        let (nx, ny) = (outward.dx, outward.dy)
        let away = (1 - shown) * 8
        func point(_ across: CGFloat, _ along: CGFloat) -> CGPoint {
            // `along` runs at right angles to `outward`.
            CGPoint(x: centre.x + nx * across - ny * along, y: centre.y + ny * across + nx * along)
        }
        switch self {
        case .arrows:
            var dashes = Path()
            dashes.move(to: point((half + 1) * shown, 0))
            dashes.addLine(to: point(-(half + 1) * shown, 0))
            context.stroke(dashes, with: .color(.primary.opacity(0.55 * shown)),
                           style: StrokeStyle(lineWidth: 1.2, dash: [3, 2.5]))
            for side: CGFloat in [1, -1] {
                var arrow = Path()
                arrow.move(to: point(side * (half + 1 + away), 0))
                arrow.addLine(to: point(side * (half + Self.overhang + away), -3.5))
                arrow.addLine(to: point(side * (half + Self.overhang + away), 3.5))
                arrow.closeSubpath()
                context.fill(arrow, with: .color(.primary.opacity(0.75 * shown)))
            }
        case .dot:
            let r = 3 * shown
            context.fill(Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r)),
                         with: .color(.primary.opacity(0.8)))
        case .notch:
            var cut = Path()
            cut.move(to: point(half + 1, 0))
            cut.addLine(to: point(-half - 1, 0))
            var layer = context
            layer.blendMode = .clear
            layer.stroke(cut, with: .color(.black), lineWidth: 3 * shown)
        }
    }
}
