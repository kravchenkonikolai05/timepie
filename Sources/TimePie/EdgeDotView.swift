import SwiftUI

/// What the edge window draws: the dot at rest, the shape with its rings when open.
/// The pointer is handled by the window (`EdgeDot`), so this only shows state.
struct EdgeDotView: View {
    let model: EdgeModel
    /// For VoiceOver, which presses without a pointer.
    let toggle: (UUID) -> Void

    @Environment(Store.self) private var store
    @Environment(RunningClock.self) private var clock
    @Environment(Friends.self) private var friends
    @AppStorage(GoalPlan.storageKey) private var goal = GoalPlan()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let count = model.activities.count
        let isOpen = model.isOpen
        ZStack(alignment: .topLeading) {
            Group {
                if model.style == .half {
                    HalfShape(progress: isOpen || reduceMotion ? 1 : 0)
                } else {
                    EdgeShape(progress: isOpen || reduceMotion ? 1 : 0, bodyHeight: EdgeLayout.bodyHeight(count))
                }
            }
            .foregroundStyle(.black)
            .opacity(isOpen || !reduceMotion ? 1 : 0)
            .animation(reduceMotion ? Motion.reduced : .spring(response: 0.36, dampingFraction: isOpen ? 0.78 : 1),
                       value: isOpen)

            dot

            // Counts up only while it can be seen.
            TimelineView(.animation(minimumInterval: 1, paused: !isOpen)) { timeline in
                // A stack of its own: loose views in a timeline are laid out one below the other.
                ZStack(alignment: .topLeading) { content(at: max(timeline.date, Date())) }
            }

        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        // The groups hear of changes made here with the main window closed too.
        .onChange(of: clock.shared, initial: true) { friends.setTimer(clock.shared) }
        .onChange(of: store.revision) { friends.storeChanged(store) }
    }

    private var size: CGSize { EdgeLayout.size(model.style) }

    // MARK: - At rest

    private var dot: some View {
        let running = store.activities.first { $0.id == clock.running?.activityID }
        return PulsingDot(color: running.map { Palette.color(slot: $0.colorSlot) }, reduceMotion: reduceMotion)
            .frame(width: 16, height: 16)
            .scaleEffect(model.isOpen ? 0.4 : 1)
            .opacity(model.isOpen ? 0 : 1)
            .animation(motion(Motion.snappy), value: model.isOpen)
            .position(x: size.width - 8, y: size.height / 2)
            .accessibilityHidden(true)
    }

    // MARK: - Open

    @ViewBuilder
    private func content(at now: Date) -> some View {
        let today = WeekMath.startOfDay(now)
        let seconds = todaySeconds(at: now, today: today)
        // Against the day's goal if there is one, otherwise as a share of the day so far.
        let whole = goal.day(today).flatMap { $0 > 0 ? $0 * 60 : nil } ?? seconds.values.reduce(0, +)

        if model.style == .half {
            let activities = model.activities.compactMap { id in store.activities.first { $0.id == id } }
            let running = clock.running?.activityID
            EdgeHalf(activities: activities, selected: model.selected, seconds: seconds, whole: whole,
                     running: running,
                     runningSeconds: running.map { clock.elapsedSeconds(for: $0, at: now) } ?? 0,
                     isOpen: model.isOpen, isPressed: model.pressed != nil, reduceMotion: reduceMotion)
                .frame(width: size.width, height: size.height)
                .modifier(Arrives(isOpen: model.isOpen, order: 0, reduceMotion: reduceMotion))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { if let id = model.selected { toggle(id) } }
                .accessibilityHidden(!model.isOpen)
        } else {
            rings(seconds: seconds, whole: whole, at: now)
        }
    }

    /// Today's time for each activity. The running session counts from its start, or from
    /// midnight if it began yesterday.
    private func todaySeconds(at now: Date, today: Date) -> [UUID: Int] {
        let known = Set(store.activities.map(\.id))
        var seconds = store.minutesByActivity(from: today, to: WeekMath.addDays(1, to: today))
            .filter { known.contains($0.key) }
            .mapValues { max(0, $0) * 60 }
        if let timer = clock.running {
            seconds[timer.activityID, default: 0] += max(0, Int(now.timeIntervalSince(max(timer.startedAt, today))))
        }
        return seconds
    }

    private func rings(seconds: [UUID: Int], whole: Int, at now: Date) -> some View {
        let count = model.activities.count
        return ForEach(Array(model.activities.enumerated()), id: \.element) { index, id in
            if let activity = store.activities.first(where: { $0.id == id }) {
                let cell = EdgeLayout.cell(index, count: count)
                let done = seconds[id] ?? 0
                EdgeRing(name: activity.name,
                         color: Palette.color(slot: activity.colorSlot),
                         fraction: whole > 0 ? min(1, Double(done) / Double(whole)) : 0,
                         time: clock.running?.activityID == id
                             ? Duration.clock(seconds: clock.elapsedSeconds(for: id, at: now))
                             : Duration.format(minutes: done / 60),
                         isRunning: clock.running?.activityID == id,
                         isHovered: model.hovered == id,
                         isPressed: model.pressed == id)
                    .frame(width: cell.width, height: cell.height)
                    .modifier(Arrives(isOpen: model.isOpen, order: index, reduceMotion: reduceMotion))
                    .position(x: cell.midX, y: cell.midY)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { toggle(id) }
                    .accessibilityHidden(!model.isOpen)
            }
        }
    }

    private func motion(_ animation: Animation) -> Animation {
        reduceMotion ? Motion.reduced : animation
    }
}

/// Comes out of the edge just after the shape, one after the other; all leave at once.
private struct Arrives: ViewModifier {
    let isOpen: Bool
    let order: Int
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(isOpen || reduceMotion ? 1 : 0.6)
            .offset(x: isOpen || reduceMotion ? 0 : 36)
            .opacity(isOpen ? 1 : 0)
            .animation(reduceMotion ? Motion.reduced
                       : isOpen ? .spring(response: 0.36, dampingFraction: 0.8).delay(0.04 + 0.025 * Double(order))
                       : .easeOut(duration: 0.12), value: isOpen)
    }
}

/// One activity: its share of the day as a ring, its initial inside, or what a click does.
private struct EdgeRing: View {
    let name: String
    let color: Color
    let fraction: Double
    let time: String
    let isRunning: Bool
    let isHovered: Bool
    let isPressed: Bool

    var body: some View {
        VStack(spacing: 1) {
            ZStack {
                Circle().fill(color.opacity(isRunning ? 0.28 : isHovered ? 0.16 : 0))
                Circle().stroke(.white.opacity(0.16), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    // A round cap would still draw a dot at zero.
                    .opacity(fraction > 0 ? 1 : 0)
                    .animation(Motion.chart, value: fraction)
                centre
            }
            .frame(width: EdgeLayout.ring - 4, height: EdgeLayout.ring - 4)
            .frame(width: EdgeLayout.ring, height: EdgeLayout.ring)
            .scaleEffect(isPressed ? 0.92 : isHovered ? 1.06 : 1)
            .padding(.bottom, 3)

            Text(name)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.tail)
            Text(time)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(isRunning ? AnyShapeStyle(color) : AnyShapeStyle(.white.opacity(0.55)))
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .animation(Motion.snappy, value: isHovered)
        .animation(Motion.snappy, value: isPressed)
        .animation(Motion.snappy, value: isRunning)
    }

    @ViewBuilder
    private var centre: some View {
        if isRunning || isHovered {
            Image(systemName: isRunning ? "stop.fill" : "play.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .transition(.opacity)
        } else {
            Text(name.prefix(1).uppercased())
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .transition(.opacity)
        }
    }
}

/// The black shape: out of the screen's edge with a curve above and below, as if the
/// edge itself had stretched. `progress` runs from nothing (0) to its full size (1).
private struct EdgeShape: Shape {
    var progress: CGFloat
    var bodyHeight: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let width = EdgeLayout.bodyWidth * max(0, progress)
        guard width > 0.5 else { return Path() }
        // It starts about as tall as the dot and opens up and down as it comes out.
        let height = 24 + (bodyHeight - 24) * max(0, progress)
        let flare = min(EdgeLayout.flare, width * 0.45)
        let corner = min(26, width * 0.5, height / 2)
        let (left, right) = (rect.maxX - width, rect.maxX)
        let (top, bottom) = (rect.midY - height / 2, rect.midY + height / 2)

        var path = Path()
        path.move(to: CGPoint(x: right, y: top - flare))
        path.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: left, y: top), radius: flare)
        path.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: left, y: bottom), radius: corner)
        path.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: right, y: bottom), radius: corner)
        path.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: right, y: bottom + flare), radius: flare)
        path.addLine(to: CGPoint(x: right, y: bottom + flare))
        path.closeSubpath()
        return path
    }
}
