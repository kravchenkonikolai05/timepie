import SwiftUI
import AppKit
import Charts

struct Slice: Identifiable, Equatable {
    let id: UUID
    let name: String
    let minutes: Int
    let colorSlot: Int
    /// The folder the task sits in, so the chart can show which slices belong together.
    var group: UUID? = nil
}

/// Part-to-whole at a glance. 100% is the time you logged, not the whole week.
///
/// Drawn with Swift Charts as rounded sectors with a hairline gap between them, the
/// way the system's own charts look. Hovering a slice (or its row) lifts it, dims the
/// rest, and puts its name and hours in the centre.
///
/// A folder's slices sit side by side, with a thin arc just outside them carrying the
/// folder's name in small letters. Hovering the arc or the folder's row lifts all of
/// its slices and puts the folder's total in the centre.
struct DonutChart: View {
    let slices: [Slice]
    var hoveredID: UUID?
    var compact: Bool = false
    /// A small grey line under the total, such as the average per day. Hidden while a
    /// slice is hovered, when the centre shows that slice instead.
    var caption: String? = nil
    /// Draws the folder arcs. Only the week's own chart has folders to show.
    var showsFolders: Bool = false
    /// Folder names, for the arcs and the centre while a folder is hovered.
    var groupNames: [UUID: String] = [:]
    /// Paints palette slots in this palette instead of the active one (friends' charts).
    var palette: ColorPalette? = nil
    /// The goal for this stretch, in minutes. With one, the ring is the goal: the time
    /// fills its share of it, and the rest is a faint track.
    var goal: Int? = nil
    /// How far into the goal you should be by now, as a fraction: a tick on the ring.
    var pace: Double? = nil
    var onHover: ((UUID?) -> Void)?

    private var total: Int { slices.reduce(0) { $0 + max(0, $1.minutes) } }
    /// What a full turn stands for: the goal, or the time logged without one.
    /// Overdoing the goal fills the ring, for now.
    private var whole: Int { max(total, goal ?? 0) }
    /// The part of the goal still to do, as a slice of its own.
    private static let remainderID = UUID(uuidString: "00000000-0000-0000-0000-00000000600A")!
    private var chartSlices: [Slice] {
        guard let goal else { return slices }
        return slices + [Slice(id: Self.remainderID, name: "", minutes: max(0, goal - total), colorSlot: 0)]
    }
    private var shown: [Slice] { slices.filter { $0.minutes > 0 } }
    private var innerRatio: CGFloat { compact ? 0.52 : 0.64 }
    private var drawsFolders: Bool { showsFolders && !compact }

    /// Room left outside the ring for the folder arcs and their names.
    private var outerMargin: CGFloat { drawsFolders ? 7 : 0 }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let outerR = side / 2
            let ringR = outerR - outerMargin
            let innerR = ringR * innerRatio
            let centre = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)

            ZStack {
                if total == 0 {
                    // Empty skeleton: the ring holding its shape, waiting.
                    Circle()
                        .stroke(.quaternary, lineWidth: ringR - innerR)
                        .frame(width: ringR + innerR, height: ringR + innerR)
                } else {
                    chart
                        .frame(width: ringR * 2, height: ringR * 2)
                    if drawsFolders {
                        folderArcs(radius: ringR + FolderArc.gap)
                    }
                }
                if let pace, goal != nil {
                    paceTick(pace, innerR: innerR, ringR: ringR)
                }

                if !compact {
                    centerFigure
                        .frame(width: max(0, innerR * 2 - 24))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            // Which slice the pointer is over is worked out from its angle and radius,
            // rather than trusting whichever shape happens to be on top.
            .onContinuousHover { phase in
                guard !compact, let notify = onHover else { return }
                switch phase {
                case .active(let point):
                    notify(hitID(at: point, centre: centre, innerR: innerR,
                                 ringR: ringR, outerR: outerR))
                case .ended:
                    notify(nil)
                @unknown default:
                    notify(nil)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func isLifted(_ slice: Slice) -> Bool {
        guard let hoveredID else { return false }
        return slice.id == hoveredID || slice.group == hoveredID
    }

    private var chart: some View {
        // Empty slices stay in the chart, at zero and invisible, so a slice that comes
        // or goes grows from or shrinks to nothing instead of changing the set.
        Chart(chartSlices) { slice in
            let lifted = isLifted(slice)
            let track = slice.id == Self.remainderID
            SectorMark(
                angle: .value("Minutes", max(0, slice.minutes)),
                innerRadius: .ratio(innerRatio),
                outerRadius: .ratio(lifted || compact ? 1 : 0.95),
                angularInset: compact ? 0.5 : 1.5
            )
            .cornerRadius(compact ? 1.5 : 5)
            // The same grey as the stripe's track.
            .foregroundStyle(track ? Color.secondary.opacity(0.2)
                                   : Palette.color(slot: slice.colorSlot, palette: palette))
            .opacity(slice.minutes <= 0 ? 0 : track || hoveredID == nil || lifted ? 1 : 0.4)
        }
        .chartLegend(.hidden)
        // Swift Charts traps when a sector animation is interrupted by a different set
        // of sectors (delete a row, then flip the week mid-animation). A new set of
        // slices gets a fresh chart instead; resizing the existing ones still animates.
        .id(chartSlices.map(\.id))
        .animation(Motion.chart, value: chartSlices)
        .animation(Motion.snappy, value: hoveredID)
    }

    // MARK: - Folder arcs

    /// One folder's run of slices, as fractions of the way round from 12 o'clock.
    private struct Span: Identifiable, Equatable {
        let id: UUID
        var start: Double
        var end: Double
        var middle: Double { (start + end) / 2 }
    }

    private var spans: [Span] {
        guard total > 0 else { return [] }
        var out: [Span] = []
        var cursor = 0.0
        var lastGroup: UUID?
        for slice in shown {
            let start = cursor / Double(whole)
            cursor += Double(slice.minutes)
            let end = cursor / Double(whole)
            if let group = slice.group, group == lastGroup, var last = out.popLast() {
                last.end = end
                out.append(last)
            } else if let group = slice.group {
                out.append(Span(id: group, start: start, end: end))
            }
            lastGroup = slice.group
        }
        return out
    }

    /// Every folder in list order, empty ones too, so a new week keeps the same places
    /// and each folder's run grows or shrinks instead of appearing or vanishing.
    private var folderOrder: [UUID] {
        var seen = Set<UUID>()
        return slices.compactMap { slice in
            guard let group = slice.group, seen.insert(group).inserted else { return nil }
            return group
        }
    }

    /// Per folder of `folderOrder`, in pairs: where its run starts and ends, as
    /// fractions of the way round.
    private var folderTarget: AnimatableValues {
        let found = Dictionary(spans.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var cursor = 0.0
        var values: [Double] = []
        for group in folderOrder {
            if let span = found[group] {
                values += [span.start, span.end]
                cursor = span.end
            } else {
                // No time this week: an empty run where it would be.
                let at = slices.firstIndex { $0.group == group }.map { i in
                    Double(slices[..<i].reduce(0) { $0 + max(0, $1.minutes) }) / Double(max(whole, 1))
                } ?? cursor
                values += [at, at]
            }
        }
        return AnimatableValues(values: values)
    }

    private func folderArcs(radius: CGFloat) -> some View {
        // Drawn from values that spring together, so a name follows its run round the
        // ring and turns over in place at the side, rather than sliding across it.
        FolderRing(animatableData: folderTarget, groups: folderOrder, names: groupNames,
                   hoveredID: hoveredID, radius: radius)
            // Bigger than the circle: the letters stand out past it, and a canvas
            // cuts off what it draws beyond its own edges.
            .frame(width: radius * 2 + 2 * FolderRing.overhang, height: radius * 2 + 2 * FolderRing.overhang)
            .animation(Motion.chart, value: slices)
            .allowsHitTesting(false)
    }

    // MARK: - Centre

    /// The one number the app leads with — or, while a slice or folder is hovered, its.
    private var centerFigure: some View {
        let focused = shown.first { $0.id == hoveredID }
        let folderMinutes = shown
            .filter { $0.group != nil && $0.group == hoveredID }
            .reduce(0) { $0 + $1.minutes }
        let label: String? = if let focused {
            "\(focused.name) · \(percent(focused.minutes))"
        } else if folderMinutes > 0, let id = hoveredID {
            "\(groupNames[id] ?? "Folder") · \(percent(folderMinutes))"
        } else {
            nil
        }
        let minutes = focused?.minutes ?? (folderMinutes > 0 ? folderMinutes : total)
        return VStack(spacing: 2) {
            Text(Duration.format(minutes: minutes))
                .font(.system(size: 32, weight: .semibold, design: .rounded))
                .foregroundStyle(total == 0 ? .tertiary : .primary)
                .contentTransition(.numericText())
                // Hung just below the total rather than stacked with it, so the total
                // stays dead centre in the ring.
                // (An alignment guide is lost through the `if`, which laid it over the total.)
                .overlay(alignment: .top) {
                    if label == nil, let caption = goalCaption ?? caption {
                        Text(caption)
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                            .fixedSize()
                            .offset(y: 40)
                    }
                }
            if let label {
                Text(label)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .animation(Motion.snappy, value: hoveredID)
    }

    private func percent(_ minutes: Int) -> String {
        "\(Int((Double(minutes) / Double(max(total, 1)) * 100).rounded()))%"
    }

    /// "of 40h" under the total, in place of the day's average.
    private var goalCaption: String? {
        goal.map { "of \(Duration.format(minutes: $0))" }
    }

    /// A short line across the ring where you should be by now.
    private func paceTick(_ pace: Double, innerR: CGFloat, ringR: CGFloat) -> some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let angle = pace * 2 * .pi - .pi / 2
            let (c, s) = (CGFloat(cos(angle)), CGFloat(sin(angle)))
            var line = Path()
            line.move(to: CGPoint(x: centre.x + (innerR - 3) * c, y: centre.y + (innerR - 3) * s))
            line.addLine(to: CGPoint(x: centre.x + (ringR * 0.95 + 3) * c, y: centre.y + (ringR * 0.95 + 3) * s))
            context.stroke(line, with: .color(.primary.opacity(0.55)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .frame(width: ringR * 2 + 8, height: ringR * 2 + 8)
        .allowsHitTesting(false)
    }

    // MARK: - Geometry

    /// The slice under the pointer, or the folder whose arc it's on.
    private func hitID(at point: CGPoint, centre: CGPoint,
                       innerR: CGFloat, ringR: CGFloat, outerR: CGFloat) -> UUID? {
        guard total > 0 else { return nil }

        let dx = point.x - centre.x
        let dy = point.y - centre.y
        let radius = sqrt(dx * dx + dy * dy)

        // Screen y grows downward, so atan2 gives -π/2 at 12 o'clock; shifting by π/2
        // puts 0 there and makes the angle grow clockwise, as the chart draws.
        var angle = atan2(dy, dx) + Double.pi / 2
        if angle < 0 { angle += 2 * Double.pi }
        let fraction = angle / (2 * Double.pi)

        // The band the arcs run through answers for their folder.
        if drawsFolders && radius > ringR && radius <= outerR + 4 {
            return spans.first { fraction >= $0.start && fraction < $0.end }?.id
        }

        // Ignore the hole and anything outside the ring.
        guard radius >= innerR, radius <= ringR else { return nil }

        var cursor = 0.0
        for slice in shown {
            let share = Double(slice.minutes) / Double(whole)
            if fraction >= cursor && fraction < cursor + share { return slice.id }
            cursor += share
        }
        return nil
    }
}

/// Sizes of the folder arcs.
private enum FolderArc {
    /// From the ring's outer edge (a lifted slice's) to the middle of the arc.
    static let gap: CGFloat = 1.5
    static let width: CGFloat = 1.5
    /// Space between the end of the arc and the name it breaks around.
    static let labelGap: CGFloat = 4
}

/// The folder arcs round the donut: for each folder a thin line just outside its
/// slices, broken round its name set along the circle. On the lower half the name turns
/// over, so it still reads left to right.
private struct FolderRing: View, Animatable {
    /// Per folder, in pairs: where its run starts and ends, as fractions from 12 o'clock.
    var animatableData: AnimatableValues
    let groups: [UUID]
    let names: [UUID: String]
    let hoveredID: UUID?
    let radius: CGFloat

    private static let font = Font.system(size: 9, weight: .medium)
    private static let tracking = 0.6
    /// Room round the circle for the letters, which sit across it.
    static let overhang: CGFloat = 12

    var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = Double(radius)
            let circumference = 2 * Double.pi * r
            // Pulled in at both ends so the round caps finish level with the slices' edges.
            let capPad = Double(FolderArc.width / 2 + 2) / circumference
            // Fraction of the way round from 12 o'clock to an angle on screen.
            func angle(_ f: Double) -> Double { f * 2 * .pi - .pi / 2 }
            func point(_ a: Double) -> CGPoint {
                CGPoint(x: centre.x + CGFloat(r * cos(a)), y: centre.y + CGFloat(r * sin(a)))
            }

            for (i, group) in groups.enumerated() {
                let start = animatableData[2 * i], end = animatableData[2 * i + 1]
                let from = start + capPad, to = end - capPad
                guard to > from else { continue }
                let ink = hoveredID == group ? Ink.secondary : Ink.muted
                let name = names[group] ?? ""
                let middle = (start + end) / 2
                let flipped = middle > 0.25 && middle < 0.75

                let letters = name.map { context.resolve(Text(String($0)).font(Self.font).foregroundStyle(ink)) }
                let advances = letters.map { Double($0.measure(in: CGSize(width: 100, height: 100)).width) + Self.tracking }
                let width = advances.reduce(0, +) - Self.tracking
                // The arc breaks round the name, with a little air either side.
                let half = (width / 2 + Double(FolderArc.labelGap)) / circumference
                let fits = !name.isEmpty && end - start > 2 * (half + capPad + 0.01)

                var pieces = [(from, to)]
                if fits { pieces = [(from, middle - half), (middle + half, to)] }
                for (p0, p1) in pieces where p1 > p0 {
                    var line = Path()
                    let steps = max(2, Int((p1 - p0) * circumference / 4))
                    for k in 0...steps {
                        let p = point(angle(p0 + (p1 - p0) * Double(k) / Double(steps)))
                        if k == 0 { line.move(to: p) } else { line.addLine(to: p) }
                    }
                    context.stroke(line, with: .color(ink),
                                   style: StrokeStyle(lineWidth: FolderArc.width, lineCap: .round))
                }
                guard fits else { continue }
                // Each letter upright to the curve; upside down, left to right runs
                // anticlockwise.
                var along = -width / 2
                for (letter, advance) in zip(letters, advances) {
                    let a = angle(middle) + (along + advance / 2) / r * (flipped ? -1 : 1)
                    var layer = context
                    layer.translateBy(x: point(a).x, y: point(a).y)
                    layer.rotate(by: .radians(flipped ? a - .pi / 2 : a + .pi / 2))
                    layer.draw(letter, at: .zero)
                    along += advance
                }
            }
        }
    }
}

// Outside labels were removed deliberately: the activity rows below the chart are
// both the legend and the table view, so every name, value and percentage is already
// readable there — and the ring stays a clean object with nothing crowding it.
