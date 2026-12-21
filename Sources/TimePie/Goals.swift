import Foundation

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
