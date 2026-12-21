import SwiftUI

/// The goal's card in settings: a switch, then the week's goal as one big number you
/// can type or nudge, and the days as seven bars you drag up and down.
///
/// Dragging a day keeps the week's goal: the days you haven't touched share what's
/// left, and move as you drag. A day you set stays where you put it (full colour);
/// right-click it to let it follow the average again. No text explains any of this:
/// the controls have to say it themselves.
struct GoalSettings: View {
    @AppStorage(GoalPlan.storageKey) private var goal = GoalPlan()
    @AppStorage(GoalMarker.storageKey) private var marker = GoalMarker.arrows

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Weekly goal")
                Spacer()
                Toggle("Weekly goal", isOn: $goal.enabled.animation(Motion.snappy))
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            .padding(12)

            if goal.enabled {
                Divider().padding(.leading, 12)
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 2) {
                        WeekGoalField(goal: $goal)
                        TenThousandHours(weekMinutes: goal.weekMinutes)
                    }
                    DayBars(goal: $goal)
                    Picker("Today", selection: $marker) {
                        ForEach(GoalMarker.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.horizontal, 12)
                .padding(.top, 14)
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .clipped()
    }
}

/// "30h a week": type a new figure, or step it an hour at a time.
private struct WeekGoalField: View {
    @Binding var goal: GoalPlan
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            TextField("Week", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .focused($focused)
                .fixedSize()
                .onSubmit(commit)
                .help("Type a goal, such as 30h or 27h 30m")
            Text("a week")
                .foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 6) {
                nudge("minus", by: -GoalPlan.weekStep)
                nudge("plus", by: GoalPlan.weekStep)
            }
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
        }
        .onAppear { text = Duration.format(minutes: goal.weekMinutes) }
        .onChange(of: goal.weekMinutes) { if !focused { text = Duration.format(minutes: $1) } }
        .onChange(of: focused) { if !$1 { commit() } }
    }

    private func nudge(_ symbol: String, by step: Int) -> some View {
        Button {
            withAnimation(Motion.snappy) { goal.setWeek((goal.weekMinutes / step) * step + step) }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .frame(width: 28, height: 28)
                .background(Circle().fill(.quaternary))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(step < 0 && goal.weekMinutes <= GoalPlan.weekStep)
    }

    private func commit() {
        if let minutes = Duration.parse(text), minutes > 0 {
            withAnimation(Motion.snappy) { goal.setWeek(minutes) }
        }
        text = Duration.format(minutes: goal.weekMinutes)
    }
}

/// The seven days as bars, Monday first. Drag one (or click where it should end) to
/// set it.
///
/// The dragged bar follows the pointer exactly, and is pulled onto the half hours and
/// harder onto the hours: it sticks there for a little way, the trackpad clicks, and
/// the hour lines behind the bars show up. Let go and it settles onto its value with a
/// small bounce. The other days spring to their new shares as it moves.
private struct DayBars: View {
    @Binding var goal: GoalPlan
    @State private var drag: Drag?
    @State private var hovered: Int?

    /// A day being dragged: where the pointer has it (unsnapped, in minutes), and the
    /// scale it started with, kept still so the bars don't change size under the pointer.
    private struct Drag: Equatable {
        let day: Int
        let top: Int
        var raw: Double
        /// The mark it's stuck to, if any.
        var mark: Int?
    }

    private static let letters = ["M", "T", "W", "T", "F", "S", "S"]
    private static let barHeight: CGFloat = 120
    private static let valueHeight: CGFloat = 20
    /// How far from a mark, in minutes, the bar is pulled onto it.
    private static let hourPull = 9.0
    private static let halfPull = 5.0

    /// The top of the scale: room for the biggest day and some to grow, in whole hours.
    private var top: Int {
        if let drag { return drag.top }
        let biggest = max(goal.dayMinutes.max() ?? 0, goal.average * 2, 4 * 60)
        return (biggest / 60 + 1) * 60
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let column = geo.size.width / 7
                ZStack(alignment: .bottom) {
                    grid
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { i in
                            bar(i).frame(width: column)
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(dragGesture(column: column))
                .onContinuousHover { phase in
                    if case .active(let point) = phase {
                        hovered = min(6, max(0, Int(point.x / column)))
                    } else {
                        hovered = nil
                    }
                }
            }
            .frame(height: Self.valueHeight + Self.barHeight)

            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(Self.letters[i])
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(i == todayIndex ? .primary : .secondary)
                        .frame(maxWidth: .infinity)
                }
            }

            if !goal.pinned.isEmpty {
                Button("Even Out") { withAnimation(Motion.snappy) { goal.resetDays() } }
                    .buttonStyle(.link)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .help("Every day back to the week's average")
                    .transition(.opacity)
            }
        }
        .animation(Motion.snappy, value: goal.pinned.isEmpty)
    }

    private var todayIndex: Int {
        WeekMath.days(from: WeekMath.weekStart(for: Date()), to: Date())
    }

    private func height(_ minutes: Double) -> CGFloat {
        Self.barHeight * CGFloat(minutes) / CGFloat(max(top, 1))
    }

    /// A line at every hour behind the bars, and fainter ones at the half hours, while
    /// a day is dragged. The one the bar is stuck to lights up.
    private var grid: some View {
        Canvas { context, size in
            for m in stride(from: 30, through: top, by: 30) {
                let y = size.height - height(Double(m))
                let hour = m % 60 == 0
                let lit = drag?.mark == m
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(line, with: .color(.primary.opacity(lit ? 0.45 : hour ? 0.14 : 0.06)),
                               style: StrokeStyle(lineWidth: lit ? 1.5 : 1, dash: hour ? [] : [2, 3]))
            }
        }
        .opacity(drag == nil ? 0 : 1)
        .animation(.easeOut(duration: 0.2), value: drag == nil)
        .animation(Motion.snappy, value: drag?.mark)
        .allowsHitTesting(false)
    }

    private func bar(_ i: Int) -> some View {
        let minutes = goal.dayMinutes[i]
        let pinned = goal.pinned.contains(i)
        let held = drag?.day == i
        let active = held || (drag == nil && hovered == i)
        // The held bar is where the pointer puts it, or on the mark it's stuck to.
        let shown = held ? drag!.mark.map(Double.init) ?? drag!.raw : Double(minutes)
        let onHour = held && drag?.mark.map { $0 % 60 == 0 } == true
        return VStack(spacing: 4) {
            Spacer(minLength: 0)
            Text(minutes == 0 ? "–" : Duration.format(minutes: minutes))
                .font(.system(size: 11, weight: active ? .semibold : .regular))
                .foregroundStyle(active || pinned ? .primary : .secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .fixedSize()
                .scaleEffect(onHour ? 1.15 : 1, anchor: .bottom)
                .animation(Motion.settle, value: onHour)
                .frame(height: Self.valueHeight - 4)
            UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 3,
                                   bottomTrailingRadius: 3, topTrailingRadius: 6, style: .continuous)
                .fill(Color.accentColor.opacity(pinned || held ? 1 : 0.45))
                // A day at zero still shows a sliver to grab.
                .frame(height: max(3, height(shown)))
                .brightness(active ? 0.08 : 0)
        }
        .padding(.horizontal, held ? 4 : 6)
        // The held bar answers the pointer at once; the rest spring after it.
        .animation(held ? nil : Motion.settle, value: shown)
        .animation(Motion.snappy, value: held)
        .contextMenu {
            Button("Follow the Average") { withAnimation(Motion.snappy) { goal.unpin(i) } }
                .disabled(!pinned)
            Button("No Goal This Day") { withAnimation(Motion.snappy) { goal.setDay(i, 0) } }
        }
    }

    private func dragGesture(column: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let day = drag?.day ?? min(6, max(0, Int(value.startLocation.x / column)))
                let scale = drag?.top ?? top
                let fromBottom = Self.valueHeight + Self.barHeight - value.location.y
                let limit = Double(min(scale, goal.maxDay(day)))
                let raw = min(max(0, Double(fromBottom) / Double(Self.barHeight) * Double(scale)), limit)

                // Pulled onto the nearest half hour, harder onto an hour.
                let nearest = Int((raw / 30).rounded()) * 30
                let pull = nearest % 60 == 0 ? Self.hourPull : Self.halfPull
                let mark = abs(raw - Double(nearest)) <= pull && Double(nearest) <= limit ? nearest : nil
                if mark != drag?.mark, let mark {
                    NSHapticFeedbackManager.defaultPerformer
                        .perform(mark % 60 == 0 ? .levelChange : .alignment, performanceTime: .now)
                }
                drag = Drag(day: day, top: scale, raw: raw, mark: mark)

                let minutes = mark ?? Int((raw / Double(GoalPlan.dayStep)).rounded()) * GoalPlan.dayStep
                if minutes != goal.dayMinutes[day] || !goal.pinned.contains(day) {
                    goal.setDay(day, min(minutes, Int(limit)))
                }
            }
            .onEnded { _ in
                // Lets go onto its value, with a small bounce.
                withAnimation(Motion.settle) { drag = nil }
            }
    }
}

/// "10,000h in 3 years 2 months": what's left to 10,000 hours, counting everything
/// logged so far, at this week's goal every week.
private struct TenThousandHours: View {
    let weekMinutes: Int
    @Environment(Store.self) private var store

    private static let target = 10_000 * 60

    var body: some View {
        Text(line)
            .font(.callout)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .contentTransition(.numericText())
            .animation(Motion.snappy, value: line)
    }

    private var logged: Int {
        guard let span = store.loggedSpan else { return 0 }
        return store.totalMinutes(from: span.lowerBound, to: WeekMath.addDays(1, to: span.upperBound))
    }

    private var line: String {
        let left = Self.target - logged
        guard left > 0 else { return "10,000h reached" }
        guard weekMinutes > 0 else { return "" }
        let weeks = Double(left) / Double(weekMinutes)
        let months = Int((weeks * 7 / 30.44).rounded())
        let span: String
        if months < 1 {
            span = "\(max(1, Int(weeks.rounded(.up)))) week" + (weeks > 1 ? "s" : "")
        } else {
            let (y, m) = (months / 12, months % 12)
            let parts = [y > 0 ? "\(y) year\(y == 1 ? "" : "s")" : nil,
                         m > 0 ? "\(m) month\(m == 1 ? "" : "s")" : nil].compactMap { $0 }
            span = parts.joined(separator: " ")
        }
        return "10,000h in \(span)"
    }
}
