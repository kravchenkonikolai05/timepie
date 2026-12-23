import AppKit
import SwiftUI

/// Half a circle out of the screen's edge: the day's chart round the outside, and inside
/// it the list of activities as a wheel. Scrolling turns the wheel, a click starts or
/// stops the one in the middle.
struct EdgeHalf: View {
    let activities: [Activity]
    let selected: UUID?
    /// Today's time for each activity, the running session counted in.
    let seconds: [UUID: Int]
    /// What the whole half circle stands for: the day's goal, or the day so far.
    let whole: Int
    let running: UUID?
    let runningSeconds: Int
    let isOpen: Bool
    let isPressed: Bool
    let reduceMotion: Bool

    private static let row: CGFloat = 32

    var body: some View {
        let size = EdgeLayout.size(.half)
        ZStack(alignment: .topLeading) {
            chart
            wheel
                .frame(width: EdgeLayout.innerRadius - 10, height: 2 * EdgeLayout.innerRadius)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0.08), .init(color: .black, location: 0.34),
                                             .init(color: .black, location: 0.66), .init(color: .clear, location: 0.92)],
                                     startPoint: .top, endPoint: .bottom))
                .scaleEffect(isPressed ? 0.95 : 1, anchor: .trailing)
                .animation(Motion.snappy, value: isPressed)
                .position(x: size.width - (EdgeLayout.innerRadius - 10) / 2 - 3, y: size.height / 2)
        }
    }

    // MARK: - The chart

    private var chart: some View {
        // Every activity has a slice, empty or not, so each can grow from nothing.
        var from = 0.0
        let slices = activities.map { activity in
            let share = whole > 0 ? Double(max(0, seconds[activity.id] ?? 0)) / Double(whole) : 0
            let start = min(1, from)
            from += share
            return (activity: activity, start: start, end: min(1, from))
        }
        let selectedHasTime = selected.map { (seconds[$0] ?? 0) > 0 } ?? false
        return ZStack {
            HalfArc(start: 0, end: 1)
                .stroke(.white.opacity(0.14), style: StrokeStyle(lineWidth: EdgeLayout.band))
            ForEach(slices, id: \.activity.id) { slice in
                let isSelected = slice.activity.id == selected
                HalfArc(start: isOpen ? slice.start : 0, end: isOpen ? slice.end : 0)
                    .stroke(Palette.color(slot: slice.activity.colorSlot),
                            style: StrokeStyle(lineWidth: EdgeLayout.band + (isSelected ? 5 : 0)))
                    .opacity(slice.end <= slice.start ? 0 : isSelected || !selectedHasTime ? 1 : 0.5)
                    .animation(reduceMotion ? Motion.reduced : Motion.snappy, value: selected)
                    .animation(reduceMotion ? Motion.reduced : Motion.chart, value: slice.end)
                    .animation(reduceMotion ? Motion.reduced : Motion.chart.delay(isOpen ? 0.08 : 0), value: isOpen)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: - The wheel

    private var wheel: some View {
        let middle = activities.firstIndex { $0.id == selected } ?? 0
        return ZStack {
            ForEach(Array(activities.enumerated()), id: \.element.id) { index, activity in
                let away = index - middle
                if abs(away) <= 3 {
                    item(activity, isSelected: away == 0)
                        .scaleEffect(away == 0 ? 1 : 0.86)
                        .frame(width: Self.width(away))
                        .offset(x: (Self.width(0) - Self.width(away)) / 2, y: CGFloat(away) * Self.row)
                        .opacity(away == 0 ? 1 : 0.45)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? Motion.reduced : Motion.snappy, value: selected)
    }

    /// The room between the ring and the screen's edge, less of it the further from the middle.
    private static func width(_ away: Int) -> CGFloat {
        let radius = EdgeLayout.innerRadius - 6, up = CGFloat(abs(away)) * row + (away == 0 ? 0 : 7)
        return max(24, max(0, radius * radius - up * up).squareRoot() - 6)
    }

    private func item(_ activity: Activity, isSelected: Bool) -> some View {
        let isRunning = activity.id == running
        let color = Palette.color(slot: activity.colorSlot)
        return VStack(spacing: 2) {
            Text(activity.name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isRunning && !isSelected ? AnyShapeStyle(color) : AnyShapeStyle(.white))
                .lineLimit(1)
                .truncationMode(.tail)
            if isSelected {
                HStack(spacing: 4) {
                    Image(systemName: isRunning ? "stop.fill" : "play.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(color)
                    Text(isRunning ? Duration.clock(seconds: runningSeconds)
                                   : Duration.format(minutes: (seconds[activity.id] ?? 0) / 60))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                .transition(.opacity)
            }
        }
    }
}

/// Part of the half ring, from the top (0) round the left to the bottom (1).
private struct HalfArc: Shape {
    var start: Double
    var end: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(start, end) }
        set { (start, end) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        guard end > start else { return Path() }
        // Angles run clockwise on screen, so from the top round the left they go down.
        var path = Path()
        path.addArc(center: CGPoint(x: rect.maxX, y: rect.midY),
                    radius: EdgeLayout.innerRadius + EdgeLayout.band / 2,
                    startAngle: .degrees(270 - 180 * start), endAngle: .degrees(270 - 180 * end), clockwise: true)
        return path
    }
}

/// The black half circle, meeting the edge in a curve above and below.
struct HalfShape: Shape {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = EdgeLayout.halfRadius * max(0, progress)
        guard radius > 0.5 else { return Path() }
        let flare = min(EdgeLayout.flare, radius * 0.4)
        // The small circle that touches both the edge and the half circle from outside.
        let rise = (radius * radius + 2 * radius * flare).squareRoot()
        let turn = Angle(radians: atan2(rise, flare))
        let half = Angle.degrees(180)
        let (x, y) = (rect.maxX, rect.midY)

        var path = Path()
        path.addArc(center: CGPoint(x: x - flare, y: y - rise), radius: flare,
                    startAngle: .zero, endAngle: turn, clockwise: false)
        path.addArc(center: CGPoint(x: x, y: y), radius: radius,
                    startAngle: half + turn, endAngle: half - turn, clockwise: true)
        path.addArc(center: CGPoint(x: x - flare, y: y + rise), radius: flare,
                    startAngle: .zero - turn, endAngle: .zero, clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// The dot at rest. While a timer runs it pulses like a camera's recording light. Drawn
/// with layers: the system animates those by itself, so hours of pulsing cost the app nothing.
struct PulsingDot: NSViewRepresentable {
    /// The running activity's colour, or nil with no timer running.
    let color: Color?
    let reduceMotion: Bool

    func makeNSView(context: Context) -> DotView { DotView() }

    func updateNSView(_ view: DotView, context: Context) {
        view.show(color.map { NSColor($0) }, reduceMotion: reduceMotion)
    }

    final class DotView: NSView {
        private let halo = CALayer(), rim = CALayer(), core = CALayer()
        private var isPulsing = false
        private var reduceMotion = false

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            for (dot, size) in [(halo, 8.0), (rim, 12.0), (core, 8.0)] {
                dot.bounds = CGRect(x: 0, y: 0, width: size, height: size)
                dot.cornerRadius = size / 2
                layer?.addSublayer(dot)
            }
            rim.backgroundColor = NSColor.black.withAlphaComponent(0.75).cgColor
            halo.opacity = 0
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for dot in [halo, rim, core] { dot.position = CGPoint(x: bounds.midX, y: bounds.midY) }
            CATransaction.commit()
        }

        func show(_ color: NSColor?, reduceMotion: Bool) {
            // The dark colours, as on the black shape.
            NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
                core.backgroundColor = (color ?? .white).cgColor
                halo.backgroundColor = (color ?? .white).cgColor
            }
            guard isPulsing != (color != nil) || self.reduceMotion != reduceMotion else { return }
            isPulsing = color != nil
            self.reduceMotion = reduceMotion
            animate()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            animate()
        }

        private func animate() {
            core.removeAllAnimations()
            halo.removeAllAnimations()
            guard isPulsing, window != nil else { return }

            let blink = CABasicAnimation(keyPath: "opacity")
            (blink.fromValue, blink.toValue) = (1, 0.35)
            blink.duration = 0.8
            blink.autoreverses = true
            blink.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            repeatForever(blink, on: core)
            guard !reduceMotion else { return }

            let grow = CABasicAnimation(keyPath: "transform.scale")
            (grow.fromValue, grow.toValue) = (1, 2)
            let fade = CABasicAnimation(keyPath: "opacity")
            (fade.fromValue, fade.toValue) = (0.7, 0)
            let ripple = CAAnimationGroup()
            ripple.animations = [grow, fade]
            ripple.duration = 1.6
            ripple.timingFunction = CAMediaTimingFunction(name: .easeOut)
            repeatForever(ripple, on: halo)
        }

        private func repeatForever(_ animation: CAAnimation, on layer: CALayer) {
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: "pulse")
        }
    }
}
