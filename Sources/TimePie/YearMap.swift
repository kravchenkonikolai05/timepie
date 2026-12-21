import SwiftUI

/// Every day as a square, a week to a column, the newest on the right: as many weeks
/// as the width holds. The more time logged on a day, the stronger its square.
/// Hovering one names it; clicking opens it in stats. Clicking the header folds it into
/// a bar a week, with nothing else; clicking that opens it out again.
struct YearMap: View {
    @Environment(Store.self) private var store
    @AppStorage(GoalPlan.storageKey) private var goal = GoalPlan()
    let today: Date
    let onOpen: (Date) -> Void

    @State private var hovered: Date?
    /// The pointer's over the part that folds or opens it.
    @State private var zoneHovered = false
    /// Saved between launches; `folded` is what's on screen, as a change to a stored
    /// value doesn't carry the animation.
    @AppStorage("yearMapFolded") private var savedFolded = false
    @State private var folded = UserDefaults.standard.bool(forKey: "yearMapFolded")
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    fileprivate static let cell: CGFloat = 13
    fileprivate static let gap: CGFloat = 3
    fileprivate static let labelWidth: CGFloat = 30
    fileprivate static let monthHeight: CGFloat = 16
    /// The header's row and the space under it.
    fileprivate static let headerHeight: CGFloat = 28
    fileprivate static let barHeight: CGFloat = 50
    /// Header, month names and seven rows of squares.
    fileprivate static var openHeight: CGFloat { headerHeight + monthHeight + 7 * cell + 6 * gap }
    /// Where the squares start.
    fileprivate static var gridTop: CGFloat { headerHeight + monthHeight }

    var body: some View {
        GeometryReader { geo in
            let weeks = max(1, Int((geo.size.width - Self.labelWidth + Self.gap) / (Self.cell + Self.gap)))
            let first = WeekMath.addWeeks(-(weeks - 1), to: WeekMath.weekStart(for: today))
            let end = Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today
            let minutes = store.minutesByDay(from: first, to: end)
            let todayStart = Calendar.current.startOfDay(for: today)
            FoldingMap(fold: folded ? 1 : 0, weeks: weeks, first: first, today: todayStart,
                       minutes: minutes, hovered: hovered, goal: goal)
                .overlay(alignment: .top) {
                    header(minutes: minutes)
                        .opacity(folded ? 0 : 1)
                        // Gone before the squares reach it; back once they've made room.
                        .animation(folded ? .easeOut(duration: 0.1)
                                          : .easeIn(duration: 0.15).delay(0.2), value: folded)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .bottomLeading) {
                    // On the bars' baseline, pointing the way it opens.
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(zoneHovered ? .primary : .secondary)
                        .frame(width: 16, height: 12)
                        .opacity(folded ? 1 : 0)
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if !folded, case .active(let point) = phase {
                        hovered = day(at: point, first: first, weeks: weeks, upTo: todayStart)
                    } else {
                        hovered = nil
                    }
                }
                .onTapGesture {
                    if !folded, let hovered { onOpen(hovered) }
                }
        }
        // Follows the fold as it moves, so what's around it moves with it.
        .frame(height: folded ? Self.barHeight : Self.openHeight)
        .padding(.horizontal, 14)
        .padding(.vertical, Self.inset)
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                // Folded, the card only shows under the pointer, as the cue that a click opens it.
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.quinary)
                    .opacity(folded ? (zoneHovered ? 0.6 : 0) : 1)
                // Open, the header's strip lights up the same way.
                UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14, style: .continuous)
                    .fill(.primary.opacity(0.05))
                    .frame(height: Self.headerZone)
                    .opacity(!folded && zoneHovered ? 1 : 0)
            }
        }
        .overlay(alignment: .top) {
            // What a click folds or opens: open, the header's strip from the card's top
            // edge down to the month names; folded, the whole strip to its edges.
            Color.clear
                .frame(height: folded ? nil : Self.headerZone)
                .frame(maxHeight: folded ? .infinity : nil)
                .contentShape(Rectangle())
                .onHover { inside in
                    withAnimation(.easeOut(duration: 0.12)) { zoneHovered = inside }
                }
                .onTapGesture { toggle() }
                .modifier(LinkCursor())
                .help(folded ? "Show every day" : "Fold into a bar a week")
        }
    }

    /// The card's padding above and below.
    private static let inset: CGFloat = 12
    /// The card's top padding, the header's row and half the space under it.
    private static var headerZone: CGFloat { inset + 20 + 4 }

    private func toggle() {
        hovered = nil
        zoneHovered = false
        withAnimation(reduceMotion ? Motion.reduced : .spring(response: 0.45, dampingFraction: 1)) { folded.toggle() }
        savedFolded = folded
    }

    // MARK: - Header

    private func header(minutes: [Date: Int]) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(zoneHovered ? .primary : .secondary)
                .frame(width: 16, height: 16)
            if let hovered {
                let m = minutes[hovered] ?? 0
                Text(m == 0 ? "Nothing logged" : Duration.format(minutes: m))
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                Text(hovered.formatted(.dateTime.weekday(.wide).day().month(.wide).year()))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            } else {
                // This calendar year's hours, whatever stretch the width shows.
                let year = Calendar.current.component(.year, from: today)
                let hours = minutes
                    .filter { Calendar.current.component(.year, from: $0.key) == year }
                    .values.reduce(0, +) / 60
                Text(hours == 1 ? "1 hour" : "\(hours) hours")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                Text("in \(String(year))")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            legend
        }
        .frame(height: 20)
    }

    private var legend: some View {
        HStack(spacing: 3) {
            Text("Less").padding(.trailing, 3)
            ForEach(0..<5) { level in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Self.fill(level: level))
                    .frame(width: 10, height: 10)
            }
            Text("More").padding(.leading, 3)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    fileprivate static func day(week: Int, weekday: Int, first: Date) -> Date? {
        Calendar.current.date(byAdding: .day, value: week * 7 + weekday, to: first)
            .map { Calendar.current.startOfDay(for: $0) }
    }

    private func day(at point: CGPoint, first: Date, weeks: Int, upTo last: Date) -> Date? {
        let step = Self.cell + Self.gap
        let x = point.x - Self.labelWidth, y = point.y - Self.gridTop
        guard x >= 0, y >= 0 else { return nil }
        let w = Int(x / step), d = Int(y / step)
        guard w < weeks, d < 7 else { return nil }
        guard let day = Self.day(week: w, weekday: d, first: first), day <= last else { return nil }
        return day
    }

    // MARK: - Shades

    /// Nothing, then under 1 h, 3 h, 6 h, and more.
    fileprivate static func level(_ minutes: Int, goal: Int? = nil) -> Int {
        // Against a goal: nothing, under a third, under two thirds, short of it, and met.
        if let goal, goal > 0 {
            let share = Double(minutes) / Double(goal)
            return minutes < 1 ? 0 : share < 1.0 / 3 ? 1 : share < 2.0 / 3 ? 2 : share < 1 ? 3 : 4
        }
        return switch minutes {
        case ..<1: 0
        case ..<60: 1
        case ..<180: 2
        case ..<360: 3
        default: 4
        }
    }

    fileprivate static func fill(level: Int) -> Color {
        level == 0 ? Color.primary.opacity(0.07) : Color.accentColor.opacity([0, 0.3, 0.5, 0.75, 1][level])
    }
}

/// A pointing hand over what folds or opens the map. The pointer API is macOS 15+.
private struct LinkCursor: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.pointerStyle(.link)
        } else {
            content
        }
    }
}

/// The squares and the bars as one drawing, `fold` going from the squares (0) to the
/// bars (1): each week's seven squares close up and slide down into its bar, a day's
/// share of the bar its share of the week, while the names fade.
private struct FoldingMap: View, Animatable {
    var fold: Double
    let weeks: Int
    let first: Date
    let today: Date
    let minutes: [Date: Int]
    let hovered: Date?
    /// With goals on, a day's shade is how much of its goal it got to.
    let goal: GoalPlan

    var animatableData: Double {
        get { fold }
        set { fold = newValue }
    }

    @Environment(\.displayScale) private var displayScale

    private typealias M = YearMap

    /// To the nearest screen pixel, so pieces that meet share an edge exactly: no seam
    /// between them, and no overlap drawn twice.
    private func snap(_ v: CGFloat) -> CGFloat { (v * displayScale).rounded() / displayScale }

    var body: some View {
        let e = CGFloat(fold)
        Canvas { context, _ in
            let labels = max(0, 1 - e * 2.5)
            if labels > 0 {
                var faded = context
                faded.opacity = labels
                drawLabels(in: &faded)
            }
            drawWeeks(in: &context, e: e)
        }
        .frame(height: lerp(M.openHeight, M.barHeight, e))
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    private func drawLabels(in context: inout GraphicsContext) {
        let step = M.cell + M.gap
        var lastMonth = -1
        for w in 0..<weeks {
            let start = WeekMath.addWeeks(w, to: first)
            let month = Calendar.current.component(.month, from: start)
            if month != lastMonth {
                // Not where it wouldn't fit: at the left, a month that began earlier;
                // at the right, one with too few weeks shown to hold its name.
                if (lastMonth != -1 || Calendar.current.component(.day, from: start) <= 7), w <= weeks - 3 {
                    context.draw(Text(start.formatted(.dateTime.month(.abbreviated)))
                                    .font(.system(size: 11)).foregroundStyle(.secondary),
                                 at: CGPoint(x: M.labelWidth + CGFloat(w) * step, y: M.headerHeight),
                                 anchor: .topLeading)
                }
                lastMonth = month
            }
        }
        for (row, name) in [(0, "Mon"), (2, "Wed"), (4, "Fri")] {
            context.draw(Text(name).font(.system(size: 11)).foregroundStyle(.secondary),
                         at: CGPoint(x: 0, y: M.gridTop + CGFloat(row) * step + M.cell / 2),
                         anchor: .leading)
        }
    }

    private func drawWeeks(in context: inout GraphicsContext, e: CGFloat) {
        let step = M.cell + M.gap
        let thisWeek = WeekMath.weekStart(for: today)
        var days: [[(date: Date, minutes: Int)]] = []
        for w in 0..<weeks {
            days.append((0..<7).compactMap { d in
                guard let day = M.day(week: w, weekday: d, first: first), day <= today else { return nil }
                return (day, minutes[day] ?? 0)
            })
        }
        let totals = days.map { $0.reduce(0) { $0 + $1.minutes } }
        let most = CGFloat(max(1, totals.max() ?? 1))
        // The gaps between a week's squares, and their corners, are gone by 70% of the
        // way: from there each week moves as one solid column, with no thin lines in it.
        let closed = min(1, e / 0.7)
        let radius = 3 * (1 - closed)

        for w in 0..<weeks where !days[w].isEmpty {
            let x = M.labelWidth + CGFloat(w) * step
            let total = totals[w]
            let barHeight = total == 0 ? 2 : max(3, M.barHeight * CGFloat(total) / most)

            // Each day's piece of the bar, stacked from the bottom up to Sunday's top.
            let shares: [CGFloat] = days[w].map {
                total == 0 ? barHeight / CGFloat(days[w].count) : barHeight * CGFloat($0.minutes) / CGFloat(total)
            }
            var rects: [CGRect] = []
            var below: CGFloat = 0
            for (i, day) in days[w].enumerated().reversed() {
                let d = CGFloat(Calendar.current.dateComponents([.day], from: first, to: day.date).day! - w * 7)
                let foldedTop = M.barHeight - below - shares[i]
                below += shares[i]
                // The open map sits under the header; the bars at the top of a shorter frame.
                // The squares as if touching move to the bar; the gaps close on their own.
                let gapShift = d * M.gap * (1 - closed)
                let y0 = snap(lerp(M.gridTop + d * M.cell, foldedTop, e) + gapShift)
                let y1 = snap(lerp(M.gridTop + (d + 1) * M.cell, foldedTop + shares[i], e) + gapShift)
                let rect = CGRect(x: x, y: y0, width: M.cell, height: max(0, y1 - y0))
                rects.insert(rect, at: 0)
            }

            // The column clipped to a rounded box: square to start with no effect, a
            // rounded bar at the end, with no seams between the pieces.
            guard let top = rects.first?.minY, let bottom = rects.last?.maxY else { continue }
            let column = CGRect(x: x, y: top, width: M.cell, height: max(0, bottom - top))
            let columnPath = Path(roundedRect: column, cornerRadius: min(3, column.height / 2), style: .continuous)
            // Folded all the way, one bar: stacked pieces show hairline seams where their
            // edges meet.
            if e >= 0.999 {
                let thisOne = WeekMath.weekStart(for: days[w][0].date) == thisWeek
                context.fill(columnPath, with: .color(total == 0 ? M.fill(level: 0)
                                                     : Color.accentColor.opacity(thisOne ? 1 : 0.7)))
                continue
            }
            context.drawLayer { layer in
                layer.clip(to: columnPath)
                for (i, day) in days[w].enumerated() where rects[i].height > 0.01 {
                    let level = M.level(day.minutes, goal: goal.day(day.date))
                    let color: Color
                    if level == 0 || total == 0 {
                        color = M.fill(level: 0)
                    } else {
                        let a = [0, 0.3, 0.5, 0.75, 1][level]
                        let b = WeekMath.weekStart(for: day.date) == thisWeek ? 1.0 : 0.7
                        color = Color.accentColor.opacity(a + (b - a) * Double(e))
                    }
                    let piece = rects[i]
                    let path = Path(roundedRect: piece, cornerRadius: min(radius, piece.height / 2), style: .continuous)
                    if level == 0 && total > 0 {
                        // An empty day in a week with hours shrinks to nothing inside its
                        // bar; it takes the bar's colour as it goes, so it's no dark band.
                        let b = WeekMath.weekStart(for: day.date) == thisWeek ? 1.0 : 0.7
                        layer.fill(path, with: .color(color.opacity(1 - Double(closed))))
                        layer.fill(path, with: .color(Color.accentColor.opacity(b * Double(closed))))
                    } else {
                        layer.fill(path, with: .color(color))
                    }
                    if e < 0.5, day.date == hovered || day.date == today {
                        layer.stroke(path, with: .color(.primary.opacity((day.date == hovered ? 0.8 : 0.35) * Double(1 - e * 2))),
                                     lineWidth: 1)
                    }
                }
            }
        }
    }
}
