import AppKit
import SwiftUI

/// What the dot at the screen's edge opens into, picked in settings.
enum EdgeStyle: String, CaseIterable, Identifiable {
    case off
    /// A column with a ring per activity.
    case rings
    /// Half a circle with the day's chart and a wheel of activities.
    case half

    static let storageKey = "edgeStyle"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .off: "Off"
        case .rings: "Rings"
        case .half: "Half circle"
        }
    }

    static var current: EdgeStyle {
        UserDefaults.standard.string(forKey: storageKey).flatMap(EdgeStyle.init) ?? .off
    }
}

/// A dot at the right edge of the screen, above other apps. The pointer on it opens a
/// black shape with the activities; a click on one starts or stops its timer.
@MainActor
final class EdgeDot {
    /// Opens a new main window. Set by the window's own view, the only place it's known.
    static var openWindow: (() -> Void)?

    private let store: Store
    private let clock: RunningClock
    private let friends: Friends
    private let model = EdgeModel()
    private var panel: EdgePanel?
    private var observers: [NSObjectProtocol] = []
    /// Follows the pointer while open: leaving a window that is changing size can go unnoticed.
    private var follow: Timer?
    private var leftAt: Date?
    private var isLaunched = false
    private var shrink: DispatchWorkItem?

    init(store: Store, clock: RunningClock, friends: Friends) {
        self.store = store
        self.clock = clock
        self.friends = friends
        for name in [NSApplication.didFinishLaunchingNotification,
                     NSApplication.didChangeScreenParametersNotification,
                     UserDefaults.didChangeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if name == NSApplication.didFinishLaunchingNotification { self?.isLaunched = true }
                    self?.update()
                }
            })
        }
    }

    /// Shows or hides the dot as set, and keeps it at the edge of the screen.
    private func update() {
        guard isLaunched else { return }
        let style = EdgeStyle.current
        if style != model.style, panel != nil {
            // Another style is another size of window: start over.
            shrink?.cancel()
            shrink = nil
            follow?.invalidate()
            follow = nil
            model.isOpen = false
            panel?.orderOut(nil)
            panel = nil
        }
        model.style = style
        guard style != .off else { return }
        if panel == nil { makePanel() }
        place()
    }

    private func makePanel() {
        let panel = EdgePanel()
        let area = EdgeArea(frame: NSRect(origin: .zero, size: EdgeLayout.size(model.style)))
        area.openSize = EdgeLayout.size(model.style)
        area.onScroll = { [weak self] in self?.turn(by: $0) }
        area.onEnter = { [weak self] in self?.open() }
        area.onMove = { [weak self] in self?.model.hovered = $0.flatMap { self?.target(at: $0) } }
        area.onPress = { [weak self] in self?.model.pressed = $0.flatMap { self?.target(at: $0) } }
        area.onClick = { [weak self] in
            guard let self, let target = self.target(at: $0) else { return }
            self.clock.toggle(target)
        }

        let host = NSHostingView(rootView: EdgeDotView(model: model, toggle: { [weak self] in self?.clock.toggle($0) })
            .environment(store)
            .environment(clock)
            .environment(friends))
        // The content keeps its full size, held to the right; the window only uncovers it.
        host.sizingOptions = []
        host.autoresizingMask = []
        area.addSubview(host)
        area.host = host
        panel.contentView = area
        self.panel = panel
        place()
        panel.orderFrontRegardless()
        // TIMEPIE_SHOW_EDGE opens it and keeps it open, for a test run.
        if ProcessInfo.processInfo.environment["TIMEPIE_SHOW_EDGE"] != nil {
            choose()
            model.isOpen = true
            place()
        }
    }

    private func place() {
        guard let panel, let screen = NSScreen.screens.first else { return }
        let size = model.isOpen || shrink != nil ? EdgeLayout.size(model.style) : EdgeLayout.restSize
        let frame = NSRect(x: screen.visibleFrame.maxX - size.width,
                           y: (screen.frame.midY - size.height / 2).rounded(),
                           width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    // MARK: - Opening and closing

    private func open() {
        guard let panel, !model.isOpen, NSEvent.pressedMouseButtons == 0 else { return }
        // While it closes the window is still large, but only the dot opens it again.
        let rest = EdgeLayout.restSize
        let dot = NSRect(x: panel.frame.maxX - rest.width, y: panel.frame.midY - rest.height / 2,
                         width: rest.width, height: rest.height).insetBy(dx: -2, dy: -2)
        guard dot.contains(NSEvent.mouseLocation) else { return }
        shrink?.cancel()
        shrink = nil
        choose()
        model.isOpen = true
        place()
        leftAt = nil
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followPointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        follow = timer
    }

    private func followPointer() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let point = CGPoint(x: mouse.x - panel.frame.minX, y: panel.frame.maxY - mouse.y)
        if EdgeLayout.keepsOpen(point, style: model.style, count: model.activities.count) {
            leftAt = nil
            return
        }
        model.hovered = nil
        let left = leftAt ?? Date()
        leftAt = left
        // A moment's grace, so brushing past the edge of the shape doesn't shut it.
        if Date().timeIntervalSince(left) > 0.2 { close() }
    }

    private func close() {
        follow?.invalidate()
        follow = nil
        model.hovered = nil
        model.pressed = nil
        model.isOpen = false
        // The window gets out of the way of clicks once the shape has gone back in.
        let work = DispatchWorkItem { [weak self] in
            self?.shrink = nil
            self?.place()
        }
        shrink = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    // MARK: - What's in it

    /// The half circle has the whole week's list, on the running activity or the one timed
    /// last. The rings have the five activities with the most time in this week and the last, and always the
    /// running one, in the order of the list. Picked on opening, so nothing moves under the pointer.
    private func choose() {
        let week = WeekMath.weekStart(for: Date())
        let minutes = store.minutesByActivity(from: WeekMath.addWeeks(-1, to: week), to: WeekMath.weekEnd(for: week))
        let shown = Set(store.activities(forWeek: week).map(\.id))
        let all = store.orderedActivities.map(\.id).filter(shown.contains)
        let running = clock.running?.activityID
        guard model.style == .rings else {
            let last = store.entries.filter { $0.minutes > 0 && shown.contains($0.activityID) }
                .max { $0.createdAt < $1.createdAt }?.activityID
            model.activities = all
            model.selected = running.flatMap { all.contains($0) ? $0 : nil } ?? last ?? all.first
            return
        }
        let ranked = all.enumerated().sorted { a, b in
            if (a.element == running) != (b.element == running) { return a.element == running }
            let (x, y) = (minutes[a.element] ?? 0, minutes[b.element] ?? 0)
            return x == y ? a.offset < b.offset : x > y
        }
        let picked = Set(ranked.prefix(EdgeLayout.maxRings).map(\.element))
        model.activities = all.filter(picked.contains)
    }

    private func target(at point: CGPoint) -> UUID? {
        guard model.isOpen else { return nil }
        switch model.style {
        case .off: return nil
        case .half: return EdgeLayout.isInHalf(point) ? model.selected : nil
        case .rings:
            let count = model.activities.count
            return (0..<count).first { EdgeLayout.cell($0, count: count).contains(point) }
                .map { model.activities[$0] }
        }
    }

    private func turn(by steps: Int) {
        guard model.isOpen, model.style == .half, let selected = model.selected,
              let index = model.activities.firstIndex(of: selected) else { return }
        let next = min(max(index + steps, 0), model.activities.count - 1)
        guard next != index else { return }
        model.selected = model.activities[next]
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    // MARK: - The main window

    static var mainWindow: NSWindow? {
        NSApp.windows.first { !($0 is EdgePanel) && $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }
    }

}

/// The dot counts as an open window, so a click on the Dock icon would no longer bring
/// a closed main window back by itself.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard EdgeDot.mainWindow == nil, let open = EdgeDot.openWindow else { return true }
        open()
        return false
    }
}

@MainActor
@Observable
final class EdgeModel {
    var style = EdgeStyle.off
    var isOpen = false
    var activities: [UUID] = []
    /// The one in the middle of the half circle's wheel.
    var selected: UUID?
    var hovered: UUID?
    var pressed: UUID?
}

/// Where everything sits, from the top left of the open window.
enum EdgeLayout {
    static let maxRings = 5
    static let bodyWidth: CGFloat = 76
    static let cellHeight: CGFloat = 80
    static let ring: CGFloat = 40
    static let padding: CGFloat = 12
    /// The curve from the screen's edge into the shape.
    static let flare: CGFloat = 22

    /// The half circle: its whole radius, the chart's thickness, and the room inside it.
    static let halfRadius: CGFloat = 118
    static let band: CGFloat = 14
    static let innerRadius: CGFloat = 92

    /// The open window, with some room for the shape to spring past its size.
    static func size(_ style: EdgeStyle) -> CGSize {
        switch style {
        case .half: CGSize(width: halfRadius + 14, height: 330)
        case .rings, .off: CGSize(width: bodyWidth + 16, height: bodyHeight(maxRings) + 2 * (flare + 14))
        }
    }

    /// The part that takes the pointer at rest: only the dot and a little round it.
    static let restSize = CGSize(width: 16, height: 40)

    static func bodyHeight(_ count: Int) -> CGFloat {
        CGFloat(max(count, 1)) * cellHeight + 2 * padding
    }

    static func body(count: Int) -> CGRect {
        let height = bodyHeight(count)
        return CGRect(x: size(.rings).width - bodyWidth, y: (size(.rings).height - height) / 2, width: bodyWidth, height: height)
    }

    static func cell(_ index: Int, count: Int) -> CGRect {
        let body = body(count: count)
        return CGRect(x: body.minX, y: body.minY + padding + CGFloat(index) * cellHeight,
                      width: bodyWidth, height: cellHeight)
    }

    static func isInHalf(_ point: CGPoint, slack: CGFloat = 0) -> Bool {
        let size = size(.half)
        return hypot(point.x - size.width, point.y - size.height / 2) <= halfRadius + slack
    }

    static func keepsOpen(_ point: CGPoint, style: EdgeStyle, count: Int) -> Bool {
        if style == .half { return isInHalf(point, slack: 8) }
        var area = body(count: count).insetBy(dx: -8, dy: -8)
        // The pointer stops on the last pixel of the screen, or runs on to the next one.
        area.size.width += 4
        return area.contains(point)
    }
}

/// Never takes focus, so the app being worked in stays the active one.
private final class EdgePanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(origin: .zero, size: EdgeLayout.restSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        canHide = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // On black whatever the system's appearance, so the colours are the dark ones.
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Takes every pointer event itself: SwiftUI's own hover isn't dependable in a window
/// that never becomes active.
private final class EdgeArea: NSView {
    var onEnter: () -> Void = {}
    var onMove: (CGPoint?) -> Void = { _ in }
    var onPress: (CGPoint?) -> Void = { _ in }
    var onClick: (CGPoint) -> Void = { _ in }
    var onScroll: (Int) -> Void = { _ in }
    var openSize = CGSize.zero
    private var scrolled: CGFloat = 0
    private var pressedAt: CGPoint?
    var host: NSView? { didSet { placeHost() } }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        placeHost()
    }

    /// Against the right edge and centred, whatever part of it the window shows.
    private func placeHost() {
        let size = openSize
        host?.frame = NSRect(x: bounds.width - size.width, y: (bounds.height - size.height) / 2,
                             width: size.width, height: size.height)
    }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseEntered(with event: NSEvent) { onEnter() }
    override func mouseExited(with event: NSEvent) { onMove(nil) }
    override func mouseMoved(with event: NSEvent) {
        onEnter()
        onMove(point(event))
    }
    /// One activity a notch on a wheel, or for every bit of travel on a trackpad. The
    /// glide after the fingers lift is left out, so it stops where they did.
    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas else {
            if event.scrollingDeltaY != 0 { onScroll(event.scrollingDeltaY < 0 ? 1 : -1) }
            return
        }
        guard event.momentumPhase.isEmpty else { return }
        if event.phase == .began { scrolled = 0 }
        scrolled += event.scrollingDeltaY
        let step: CGFloat = 24
        let steps = (scrolled / step).rounded(.towardZero)
        guard steps != 0 else { return }
        scrolled -= steps * step
        onScroll(-Int(steps))
    }

    override func mouseDown(with event: NSEvent) {
        pressedAt = point(event)
        onPress(pressedAt)
    }
    override func mouseUp(with event: NSEvent) {
        let up = point(event)
        onPress(nil)
        if let down = pressedAt, hypot(up.x - down.x, up.y - down.y) < 12 { onClick(up) }
        pressedAt = nil
    }
}
