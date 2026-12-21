import AppKit
import SwiftUI

/// The week's chart while the window widens: at `progress` 0 the narrow window's donut,
/// at 1 one stripe straight across the top. The width drives it, so dragging the window's
/// edge (or zooming it) opens the ring step by step: it turns half a round so its seam
/// comes to the bottom, opens there, and its arc flattens until it lies straight, each
/// slice keeping its share all the way.
struct WeekStripe: View, Animatable {
    let slices: [Slice]
    var progress: Double
    /// The width it's drawn in, known up front so the height never lags a frame behind.
    var width: CGFloat
    var hoveredID: UUID?
    var caption: String?
    var groupNames: [UUID: String] = [:]
    /// The week's goal, as in the donut: the stripe's full length is the goal.
    var goal: Int? = nil
    /// The ghost: where you should be by now, as a fraction of the goal. Your time
    /// races it, as in the donut.
    var ghost: Double? = nil
    /// How far today's mark has come in (0 to 1), as in the donut.
    var ghostShown: Double = 1
    var onHover: ((UUID?) -> Void)?
    @AppStorage(GoalTrack.storageKey) private var track = GoalTrack.groove
    @AppStorage(GoalMarker.storageKey) private var marker = GoalMarker.arrows
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// With a goal, the slices are out of the way while the ring opens or closes, so
    /// only the goal changes shape; they grow in from the left once it's a stripe.
    /// Without a goal they open with the ring, as before.
    @State private var revealed = true

    /// Animated when the window jumps between sizes; set straight while dragging.
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    // The narrow window's donut, so the two meet without a jump: a 240 pt chart whose
    // ring sits 7 pt inside for the folder arcs. Its sectors reach out to 95% of that,
    // and in from there to 64% of their own outer edge: Swift Charts measures the inner
    // ratio from the outer radius, not from the chart's.
    static let donutHeight: CGFloat = 240
    private static let donutRing: CGFloat = 113
    private static let donutOuter: CGFloat = donutRing * 0.95
    private static let ringThickness0: CGFloat = donutOuter * (1 - 0.64)
    private static let ringRadius0: CGFloat = donutOuter * (1 + 0.64) / 2
    /// How far the folder line sits outside the slices: the donut's 1.5 pt beyond a
    /// hovered slice's edge, and the stripe's 6 pt above the bar.
    private static let folderOffset0: CGFloat = donutRing + 1.5 - donutOuter
    private static let folderOffset1: CGFloat = 6
    // The stripe's size at the end.
    private static let barThickness: CGFloat = 30
    /// Room above the bar for the folder names.
    private static let labelBand: CGFloat = 20
    /// Room under the bar for today's mark.
    private static let markBand: CGFloat = GoalMarker.overhang + 1
    static let stripeHeight: CGFloat = labelBand + barThickness + markBand
    /// A slice's height while another one is hovered.
    private static let foldedThickness: CGFloat = 8
    /// The gap between two slices, along the ring or the bar.
    private static let gap: CGFloat = 3
    /// The line under the stripe: the total, or what the pointer is over.
    /// The total's line, and the day's average under it when that's on.
    private var headerHeight: CGFloat { caption == nil ? 36 : 56 }

    private var shown: [Slice] { slices.filter { $0.minutes > 0 } }
    private var total: Int { shown.reduce(0) { $0 + $1.minutes } }
    /// What the full length stands for, mid-animation: the goal, or the time logged.
    private func whole(_ minutes: Double) -> Double { max(minutes, Double(goal ?? 0)) }
    private var p: CGFloat { CGFloat(min(max(progress, 0), 1)) }
    /// Eased, so the change starts and ends gently.
    private var e: CGFloat { p * p * (3 - 2 * p) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The hover springs from slice to slice: the hovered one lifts while the
            // rest fold down to the bottom edge, as one animation.
            // A new week springs too: each slice grows or shrinks to its new share
            // instead of jumping there.
            FocusDriver(animatableData: target) { values in
                Canvas { context, size in
                    draw(in: &context, size: size, pieces: pieces(values),
                         ghost: values[3 * slices.count], mark: CGFloat(values[3 * slices.count + 1]))
                }
            }
            .animation(reduceMotion ? nil : Motion.snappy, value: hoveredID)
            .animation(reduceMotion ? nil : Motion.chart, value: slices)
                .frame(height: lerp(Self.donutHeight, Self.stripeHeight, e * e))
                .onContinuousHover { phase in
                    guard p > 0.98, let onHover else { return }
                    if case .active(let point) = phase {
                        onHover(sliceID(atX: point.x))
                    } else {
                        onHover(nil)
                    }
                }
            // Grows in with the stripe, so the list below starts where it was.
            header
                .frame(height: headerHeight * e, alignment: .bottom)
                .opacity(Double(max(0, (e - 0.6) / 0.4)))
                .clipped()
        }
        .onAppear {
            // Coming from the narrow donut: its slices draw back before the ring opens.
            if p < 0.999 { withAnimation(reduceMotion ? nil : .easeIn(duration: 0.2)) { revealed = false } }
        }
        .onChange(of: p >= 0.999) { _, flat in
            withAnimation(reduceMotion ? nil : flat ? .spring(response: 0.6, dampingFraction: 0.8)
                                                    : .easeIn(duration: 0.2)) {
                revealed = flat
            }
        }
    }

    // MARK: - Header

    /// The week's total under the stripe, or the hovered slice or folder.
    private var header: some View {
        let focused = shown.first { $0.id == hoveredID }
        let folderMinutes = shown.filter { $0.group != nil && $0.group == hoveredID }.reduce(0) { $0 + $1.minutes }
        // As in the donut: the big number is the hovered slice's or folder's time.
        let minutes = focused?.minutes ?? (folderMinutes > 0 ? folderMinutes : total)
        // "7h 22m / 60h", and the day's average on a line of its own under it, with or
        // without a goal. While hovering, what's hovered takes the goal's place.
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Duration.format(minutes: minutes))
                        .foregroundStyle(total == 0 ? .tertiary : .primary)
                        .contentTransition(.numericText())
                    if let goal, focused == nil, folderMinutes == 0 {
                        Text("/ \(Duration.format(minutes: goal))")
                            .fontWeight(.regular)
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                }
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                if let focused {
                    detail(name: focused.name, minutes: focused.minutes, colorSlot: focused.colorSlot)
                } else if folderMinutes > 0, let id = hoveredID {
                    detail(name: groupNames[id] ?? "Folder", minutes: folderMinutes, colorSlot: nil)
                }
                Spacer(minLength: 0)
            }
            if let caption {
                Text("\(caption) a day")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .animation(reduceMotion ? nil : Motion.snappy, value: hoveredID)
        .animation(reduceMotion ? nil : Motion.chart, value: total)
    }

    private func detail(name: String, minutes: Int, colorSlot: Int?) -> some View {
        HStack(spacing: 6) {
            if let colorSlot {
                Circle().fill(Palette.color(slot: colorSlot)).frame(width: 8, height: 8)
            }
            Text("\(name) · \(percent(minutes))")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
    }

    private func percent(_ minutes: Int) -> String {
        "\(Int((Double(minutes) / Double(max(total, 1)) * 100).rounded()))%"
    }

    // MARK: - Geometry

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    /// The ring part way open, before it's placed in the canvas.
    private struct Arc {
        var centre: CGPoint
        let radius: CGFloat
        /// Where the arc starts, clockwise from 3 o'clock, and how far round it goes.
        let start: Double
        let span: Double
        let thickness: CGFloat
    }

    private func arc(in size: CGSize) -> (arc: Arc, top: CGFloat, scale: CGFloat) {
        let thickness = lerp(Self.ringThickness0, Self.barThickness, e)
        // How far round: a full turn at the start, nothing at the end. Curling up
        // quickly toward the end keeps a nearly straight arc from bowing tall.
        let span = 2 * Double.pi * pow(1 - Double(e), 1.5)
        // The same length to begin with, stretching to the width late.
        let length = lerp(2 * .pi * Self.ringRadius0, size.width, e * e)
        let radius = span > 0.0001 ? length / CGFloat(span) : .greatestFiniteMagnitude
        // The donut starts at 12 o'clock, like Swift Charts; the stripe reads left to
        // right from a seam at the bottom. The ring turns half a round on the way,
        // mostly early while it's still round.
        let turn = Double(min(1, p / 0.6))
        let middle = Double.pi / 2 + .pi * turn * turn * (3 - 2 * turn)
        var a = Arc(centre: .zero, radius: radius, start: middle - span / 2, span: span, thickness: thickness)

        // Its bounds, from points along it, to place it: centred across, and its top
        // edge easing from the donut's to the stripe's.
        var minX = CGFloat.infinity, maxX = -CGFloat.infinity
        var minY = CGFloat.infinity, maxY = -CGFloat.infinity
        for i in 0...64 {
            let angle = a.start + a.span * Double(i) / 64
            let x = radius * CGFloat(cos(angle)), y = radius * CGFloat(sin(angle))
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        }
        let half = thickness / 2
        let boxWidth = maxX - minX + thickness, boxHeight = maxY - minY + thickness
        let top = lerp(size.height / 2 - Self.ringRadius0 - half, Self.labelBand, e)
        // Halfway open, the arc can be taller than there's room for: shrink it to fit.
        let scale = min(1, (size.height - top - 2) / boxHeight, size.width / boxWidth)
        a.centre = CGPoint(x: size.width / 2 - (minX + maxX) / 2,
                           y: top + half - minY)
        return (a, top, scale)
    }

    // MARK: - Drawing

    private func isLifted(_ slice: Slice) -> Bool {
        guard let hoveredID else { return false }
        return slice.id == hoveredID || slice.group == hoveredID
    }

    /// Below this the arc bows by less than a third of a point across a full-width window:
    /// it's drawn as the finished stripe. Close to straight, its circle grows huge, and
    /// one that size drew nothing at all, which blinked at the end of the change.
    private static let flatSpan = 0.002

    /// A slice part way through a change: its minutes, how far it's lifted and how far
    /// it's folded down, each in between while they spring.
    private struct Piece {
        let slice: Slice
        let minutes: Double
        let lift: Double
        let fold: Double
    }

    /// Per slice of `slices` (every task, so a new week keeps the same places), in
    /// threes: its minutes, lifted (0 or 1) and folded down (0 or 1).
    /// Then, last, the ghost's minutes, so it springs with the rest.
    private var target: AnimatableValues {
        AnimatableValues(values: slices.flatMap { slice -> [Double] in
            let lifted = isLifted(slice)
            let shown = goal == nil || revealed ? 1.0 : 0
            return [Double(max(0, slice.minutes)) * shown, lifted ? 1 : 0, hoveredID != nil && !lifted ? 1 : 0]
        } + [ghostMinutes, markTarget])
    }

    private var ghostMinutes: Double { (ghost ?? 0) * Double(goal ?? 0) }

    /// Today's mark shows once the time has landed, only while the stripe is flat, and
    /// only while you're behind it.
    private var markTarget: Double {
        guard revealed, ghostMinutes > Double(total) + 1 else { return 0 }
        return ghostShown
    }

    /// The slices as they are mid-animation, without the ones that have no time.
    private func pieces(_ v: AnimatableValues) -> [Piece] {
        slices.indices.compactMap { i in
            let minutes = v[3 * i]
            guard minutes > 0.01 else { return nil }
            return Piece(slice: slices[i], minutes: minutes, lift: v[3 * i + 1], fold: v[3 * i + 2])
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, pieces: [Piece], ghost: Double, mark: CGFloat) {
        if p >= 0.999 || 2 * Double.pi * pow(1 - Double(e), 1.5) < Self.flatSpan {
            drawBar(in: &context, size: size, pieces: pieces, ghost: ghost, mark: mark)
            return
        }
        let logged = pieces.reduce(0) { $0 + $1.minutes }
        let total = whole(logged)
        let (a, top, scale) = arc(in: size)
        // Shrinks about its top centre, so the arc keeps its place under the toolbar.
        context.translateBy(x: size.width / 2, y: top)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -size.width / 2, y: -top)

        let style = StrokeStyle(lineWidth: a.thickness)
        guard total > 0.01 else {
            context.stroke(arcPath(a, from: a.start, to: a.start + a.span),
                           with: .color(.secondary.opacity(0.2)), style: style)
            return
        }

        // The goal under the slices, all along the arc, as on the donut and the stripe.
        if goal != nil { drawArcTrack(a, in: &context) }
        let ghostEnd = a.start + a.span * min(1, ghost / total)

        let gap = Double(Self.gap / a.radius)
        var angle = a.start
        for piece in pieces {
            let sweep = a.span * piece.minutes / total
            context.opacity = 1 - 0.6 * piece.fold
            fillSegment(a, from: angle + gap / 2, to: angle + sweep - gap / 2,
                        thickness: a.thickness + 4 * CGFloat(piece.lift),
                        color: Palette.color(slot: piece.slice.colorSlot), in: &context)
            angle += sweep
        }
        context.opacity = 1

        drawArcFolders(a, pieces: pieces, total: total, in: &context)
        if ghost > 0.5 {
            let c = CGPoint(x: a.centre.x + a.radius * CGFloat(cos(ghostEnd)), y: a.centre.y + a.radius * CGFloat(sin(ghostEnd)))
            marker.drawMark(in: &context, at: c, outward: CGVector(dx: cos(ghostEnd), dy: sin(ghostEnd)),
                            half: a.thickness / 2, shown: mark)
        }

        // The total in the middle of the donut, fading as it opens.
        let fade = max(0, 1 - Double(e) * 3)
        if fade > 0 {
            context.opacity = fade
            // The week's own total, even while its slices are drawn back.
            let text = context.resolve(Text(Duration.format(minutes: goal == nil ? Int(logged.rounded()) : self.total))
                .font(.system(size: 32, weight: .semibold, design: .rounded)))
            context.draw(text, at: a.centre)
            // The day's average hung under it, where the donut has it.
            if let caption {
                let below = a.centre.y - text.measure(in: CGSize(width: 1000, height: 100)).height / 2 + 40
                context.draw(Text(caption).font(.system(size: 18)).foregroundStyle(.secondary),
                             at: CGPoint(x: a.centre.x, y: below), anchor: .top)
            }
        }
        context.opacity = 1
    }

    /// Points along a circle about the arc's centre, a few points apart.
    private func sample(_ a: Arc, radius: CGFloat, from start: Double, to end: Double) -> [CGPoint] {
        let steps = min(400, max(2, Int(Double(radius) * abs(end - start) / 6)))
        return (0...steps).map { k in
            let t = start + (end - start) * Double(k) / Double(steps)
            return CGPoint(x: a.centre.x + radius * CGFloat(cos(t)), y: a.centre.y + radius * CGFloat(sin(t)))
        }
    }

    /// The goal's track along the arc part way open, in the style picked in settings.
    private func drawArcTrack(_ a: Arc, in context: inout GraphicsContext) {
        let end = a.start + a.span
        func line(_ radius: CGFloat) -> Path {
            var path = Path()
            for (k, point) in sample(a, radius: radius, from: a.start, to: end).enumerated() {
                if k == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            return path
        }
        switch track {
        case .groove:
            context.stroke(line(a.radius), with: .color(.primary.opacity(0.05)),
                           style: StrokeStyle(lineWidth: a.thickness))
        case .outline:
            for r in [a.radius + a.thickness / 2 - 0.5, a.radius - a.thickness / 2 + 0.5] {
                context.stroke(line(r), with: .color(.primary.opacity(0.2)), lineWidth: 1)
            }
        case .rail:
            context.stroke(line(a.radius), with: .color(.primary.opacity(0.14)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round))
        case .dots:
            let n = min(60, max(12, (goal ?? 0) / 60))
            for k in 0..<n {
                let t = a.start + a.span * (Double(k) + 0.5) / Double(n)
                let p = CGPoint(x: a.centre.x + a.radius * CGFloat(cos(t)), y: a.centre.y + a.radius * CGFloat(sin(t)))
                context.fill(Path(ellipseIn: CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3)),
                             with: .color(.primary.opacity(0.28)))
            }
        }
    }

    /// Part of the arc as short straight lines, worked out in full precision. A true arc
    /// with a circle this big loses its place when it's drawn, once it's nearly straight.
    private func arcPath(_ a: Arc, from start: Double, to end: Double) -> Path {
        guard end > start else { return Path() }
        // A line every few points along it, however round or flat it is.
        let steps = min(400, max(4, Int(Double(a.radius) * (end - start) / 6)))
        var path = Path()
        for i in 0...steps {
            let angle = start + (end - start) * Double(i) / Double(steps)
            let point = CGPoint(x: a.centre.x + a.radius * CGFloat(cos(angle)),
                                y: a.centre.y + a.radius * CGFloat(sin(angle)))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

    /// Each folder's line along the arc: the donut's, broken round the name set along
    /// it, moving out to where the stripe's lies above the bar. The curved name fades as
    /// the ring opens; the stripe's, on the line at its left end, fades in toward the end.
    private func drawArcFolders(_ a: Arc, pieces: [Piece], total: Double, in context: inout GraphicsContext) {
        guard total > 0.01 else { return }
        var runs: [(group: UUID, start: Double, end: Double, fraction: Double)] = []
        var angle = a.start, minutes = 0.0
        for piece in pieces {
            let sweep = a.span * piece.minutes / total
            defer { angle += sweep; minutes += piece.minutes }
            guard let group = piece.slice.group else { continue }
            if let last = runs.last, last.group == group, abs(last.end - angle) < 1e-9 {
                runs[runs.count - 1].end = angle + sweep
            } else {
                runs.append((group, angle, angle + sweep, minutes / total))
            }
        }
        let radius = Double(a.radius + a.thickness / 2 + lerp(Self.folderOffset0, Self.folderOffset1, e))
        let curved = max(0, 1 - Double(e) / 0.3)
        let straight = max(0, (Double(e) - 0.7) / 0.3)
        for run in runs {
            let ink = hoveredID == run.group ? Ink.secondary : Ink.muted
            let name = groupNames[run.group] ?? ""
            // Pulled in so the round caps end level with the slices.
            let pad = Double(lerp(2.75, 2 + Self.gap / 2, e)) / radius
            let from = run.start + pad, to = run.end - pad
            guard to > from else { continue }
            var gaps: [(Double, Double)] = []
            // Each piece of a name: where along the arc, which way up, and how faded.
            var labels: [(text: GraphicsContext.ResolvedText, at: Double, turn: Double, opacity: Double)] = []

            if curved > 0, !name.isEmpty {
                // Letters along the circle from the middle, as the donut sets them; on the
                // lower half (as it began) they turn over to read left to right.
                let font = Font.system(size: 9, weight: .medium)
                let letters = name.map { context.resolve(Text(String($0)).font(font).foregroundStyle(ink)) }
                let advances = letters.map { Double($0.measure(in: CGSize(width: 100, height: 100)).width) + 0.6 }
                let width = advances.reduce(0, +) - 0.6
                let middle = (run.start + run.end) / 2
                let fraction = run.fraction + (run.end - run.start) / a.span / 2
                let flipped = fraction > 0.25 && fraction < 0.75
                let half = (width / 2 + 4) / radius
                if run.end - run.start > 2 * (half + pad + 0.01 * a.span) {
                    gaps.append((middle - half, middle + half))
                    var along = -width / 2
                    for (letter, advance) in zip(letters, advances) {
                        let at = middle + (along + advance / 2) / radius * (flipped ? -1 : 1)
                        labels.append((letter, at, flipped ? at - .pi / 2 : at + .pi / 2, curved))
                        along += advance
                    }
                }
            }
            if straight > 0, !name.isEmpty {
                let text = context.resolve(Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(ink))
                let width = Double(text.measure(in: CGSize(width: 1000, height: 20)).width)
                let start = from + 4 / radius
                if run.end - run.start > (width + 12) / radius {
                    let centre = start + (width / 2) / radius
                    gaps.append((start - 4 / radius, start + (width + 4) / radius))
                    labels.append((text, centre, centre + .pi / 2, straight))
                }
            }
            // The line, with its gaps opening and closing as the names fade.
            var pieces = [(from, to)]
            for (g0, g1) in gaps.sorted(by: { $0.0 < $1.0 }) {
                pieces = pieces.flatMap { p -> [(Double, Double)] in
                    guard g1 > p.0, g0 < p.1 else { return [p] }
                    // A piece shorter than a point would draw as a dot, its round caps alone.
                    return [(p.0, g0), (g1, p.1)].filter { ($0.1 - $0.0) * radius > 1 }
                }
            }
            for (p0, p1) in pieces {
                var line = Path()
                let steps = min(400, max(2, Int(radius * (p1 - p0) / 6)))
                for k in 0...steps {
                    let t = p0 + (p1 - p0) * Double(k) / Double(steps)
                    let point = CGPoint(x: a.centre.x + CGFloat(radius * cos(t)), y: a.centre.y + CGFloat(radius * sin(t)))
                    if k == 0 { line.move(to: point) } else { line.addLine(to: point) }
                }
                context.stroke(line, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
            for label in labels {
                var layer = context
                layer.opacity = label.opacity
                layer.translateBy(x: a.centre.x + CGFloat(radius * cos(label.at)),
                                  y: a.centre.y + CGFloat(radius * sin(label.at)))
                layer.rotate(by: .radians(label.turn))
                layer.draw(label.text, at: .zero)
            }
        }
    }

    /// Corners as round as the donut's at the start and the stripe's at the end.
    private var cornerRadius: CGFloat { lerp(5, 6, e) }

    /// One slice of the arc with rounded corners: the segment made smaller by the corner
    /// radius all round, then filled and traced with a round pen that wide, which puts
    /// back what was taken off with the corners rounded.
    private func fillSegment(_ a: Arc, from start: Double, to end: Double, thickness: CGFloat,
                             color: Color, in context: inout GraphicsContext) {
        guard end > start else { return }
        let length = Double(a.radius) * (end - start)
        let r = min(cornerRadius, thickness / 2 - 0.5, CGFloat(length / 2) - 0.5)
        guard r > 0 else {
            context.stroke(arcPath(a, from: start, to: end), with: .color(color),
                           style: StrokeStyle(lineWidth: thickness))
            return
        }
        let outer = Double(a.radius + thickness / 2 - r), inner = Double(a.radius - thickness / 2 + r)
        let steps = min(400, max(4, Int(length / 6)))
        var path = Path()
        func point(_ radius: Double, _ angle: Double) -> CGPoint {
            CGPoint(x: a.centre.x + CGFloat(radius * cos(angle)), y: a.centre.y + CGFloat(radius * sin(angle)))
        }
        // Along the outer edge, then back along the inner one; each pulled in at its ends
        // by the corner radius at its own distance from the centre.
        let (o0, o1) = (start + Double(r) / outer, end - Double(r) / outer)
        let (i0, i1) = (start + Double(r) / inner, end - Double(r) / inner)
        for k in 0...steps {
            let p = point(outer, o0 + (o1 - o0) * Double(k) / Double(steps))
            if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        for k in 0...steps {
            path.addLine(to: point(inner, i1 + (i0 - i1) * Double(k) / Double(steps)))
        }
        path.closeSubpath()
        // As one layer, so a faded slice doesn't show the fill and the pen overlapping.
        context.drawLayer { layer in
            layer.fill(path, with: .color(color))
            layer.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2 * r, lineJoin: .round))
        }
    }

    /// The finished stripe: straight slices, each named inside when it's wide enough,
    /// and each folder's run marked by a line above it with the folder's name.
    private func drawBar(in context: inout GraphicsContext, size: CGSize, pieces: [Piece], ghost: Double, mark: CGFloat) {
        let y = Self.labelBand, thickness = Self.barThickness
        let total = whole(pieces.reduce(0) { $0 + $1.minutes })
        if total <= 0.01 {
            let rect = CGRect(x: 0, y: y, width: size.width, height: thickness)
            context.fill(Path(roundedRect: rect, cornerRadius: 6, style: .continuous),
                         with: .color(.secondary.opacity(0.2)))
            return
        }
        var x: CGFloat = 0
        // Where each slice sits at rest, for the folder lines: they stay put.
        var frames: [(Slice, CGRect)] = []
        for piece in pieces {
            let w = size.width * CGFloat(piece.minutes / total)
            frames.append((piece.slice, CGRect(x: x + Self.gap / 2, y: y, width: max(0, w - Self.gap), height: thickness)))
            x += w
        }
        // The goal, the full width under the slices, in the style picked in settings.
        if goal != nil {
            drawTrack(in: &context, rect: CGRect(x: 0, y: y, width: size.width, height: thickness))
        }
        let ghostEnd = size.width * CGFloat(ghost / total)
        for (piece, (slice, rest)) in zip(pieces, frames) {
            guard rest.width > 0.5 else { continue }
            let lift = CGFloat(piece.lift) * 2, fold = CGFloat(piece.fold)
            // Folded, a slice keeps its bottom edge and flattens to a thin band.
            let height = thickness - (thickness - Self.foldedThickness) * fold
            let rect = CGRect(x: rest.minX, y: y + thickness - height - lift,
                              width: rest.width, height: height + 2 * lift)
            context.opacity = 1 - 0.45 * Double(fold)
            let color = Palette.color(slot: slice.colorSlot)
            context.fill(Path(roundedRect: rect, cornerRadius: min(6, rect.height / 2), style: .continuous),
                         with: .color(color))
            let name = context.resolve(Text(slice.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Self.isLight(color) ? Color.black.opacity(0.75) : .white))
            // The name goes before the slice is too flat to hold it.
            // Faded in and out as the slice grows past or shrinks under its name's width,
            // so a new week doesn't make names pop.
            let room = Double((rect.width - name.measure(in: rest.size).width - 16) / 12)
            if fold < 0.5, room > 0 {
                context.opacity = Double(1 - 2 * fold) * min(1, room)
                context.draw(name, at: CGPoint(x: rect.midX, y: rect.midY))
            }
        }
        context.opacity = 1
        drawFolders(in: &context, frames: frames)
        if ghost > 0.5 {
            marker.drawMark(in: &context, at: CGPoint(x: min(max(ghostEnd, 3), size.width - 3), y: y + thickness / 2),
                            outward: CGVector(dx: 0, dy: -1), half: thickness / 2, shown: mark)
        }
    }

    private func drawTrack(in context: inout GraphicsContext, rect: CGRect) {
        switch track {
        case .groove:
            context.fill(Path(roundedRect: rect, cornerRadius: 6, style: .continuous),
                         with: .color(.primary.opacity(0.05)))
        case .outline:
            context.stroke(Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 6, style: .continuous),
                           with: .color(.primary.opacity(0.2)), lineWidth: 1)
        case .rail:
            var line = Path()
            line.move(to: CGPoint(x: rect.minX + 1, y: rect.midY))
            line.addLine(to: CGPoint(x: rect.maxX - 1, y: rect.midY))
            context.stroke(line, with: .color(.primary.opacity(0.14)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round))
        case .dots:
            let n = min(60, max(12, (goal ?? 0) / 60))
            for k in 0..<n {
                let x = rect.minX + rect.width * (CGFloat(k) + 0.5) / CGFloat(n)
                context.fill(Path(ellipseIn: CGRect(x: x - 1.5, y: rect.midY - 1.5, width: 3, height: 3)),
                             with: .color(.primary.opacity(0.28)))
            }
        }
    }

    private func drawFolders(in context: inout GraphicsContext, frames: [(Slice, CGRect)]) {
        var runs: [(group: UUID, rect: CGRect)] = []
        for (slice, rect) in frames {
            guard let group = slice.group else { continue }
            if let last = runs.last, last.group == group {
                runs[runs.count - 1].rect = last.rect.union(rect)
            } else {
                runs.append((group, rect))
            }
        }
        for run in runs {
            let lineY = Self.labelBand - 6
            context.opacity = hoveredID == nil || hoveredID == run.group ? 1 : 0.5
            // The donut's colours, so the line doesn't change shade as the ring opens.
            let ink = hoveredID == run.group ? Ink.secondary : Ink.muted
            let name = context.resolve(Text(groupNames[run.group] ?? "")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(ink))
            let measured = name.measure(in: CGSize(width: 1000, height: 20))
            // The name opens the line, which starts after it. It fades in and out as the
            // run grows past or shrinks under it, and the line grows into its place,
            // so the name never jumps while the week changes.
            let reveal = min(1, max(0, (run.rect.width - measured.width - 12) / 16))
            let x = run.rect.minX + 6 + measured.width / 2
            if reveal > 0 {
                var layer = context
                layer.opacity *= Double(reveal)
                layer.draw(name, at: CGPoint(x: x, y: lineY))
            }
            let lineStart = run.rect.minX + 2 + (x + measured.width / 2 + 4 - run.rect.minX - 2) * reveal
            var line = Path()
            line.move(to: CGPoint(x: lineStart, y: lineY))
            line.addLine(to: CGPoint(x: run.rect.maxX - 2, y: lineY))
            context.stroke(line, with: .color(ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
        context.opacity = 1
    }

    // MARK: - Hit testing

    private func sliceID(atX x: CGFloat) -> UUID? {
        guard total > 0, width > 0 else { return nil }
        var start: CGFloat = 0
        for slice in shown {
            let w = width * CGFloat(slice.minutes) / CGFloat(whole(Double(total)))
            if x >= start && x < start + w { return slice.id }
            start += w
        }
        return nil
    }

    /// Dark text on a light slice, white on a dark one.
    private static func isLight(_ color: Color) -> Bool {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return false }
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent > 0.6
    }
}

/// Numbers SwiftUI animates together: a list that may grow or shrink, where a missing
/// number counts as 0.
struct AnimatableValues: VectorArithmetic {
    var values: [Double]

    subscript(i: Int) -> Double { i < values.count ? values[i] : 0 }

    static var zero: Self { .init(values: []) }
    static func + (l: Self, r: Self) -> Self { combine(l, r, +) }
    static func - (l: Self, r: Self) -> Self { combine(l, r, -) }
    private static func combine(_ l: Self, _ r: Self, _ op: (Double, Double) -> Double) -> Self {
        .init(values: (0..<max(l.values.count, r.values.count)).map { op(l[$0], r[$0]) })
    }
    mutating func scale(by rhs: Double) { values = values.map { $0 * rhs } }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }
}

/// Hands its content the values part way through an animation.
private struct FocusDriver<Content: View>: View, Animatable {
    var animatableData: AnimatableValues
    let content: (AnimatableValues) -> Content
    var body: some View { content(animatableData) }
}
