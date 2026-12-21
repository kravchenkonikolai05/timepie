import SwiftUI
import Combine

struct ContentView: View {
    @Environment(Store.self) private var store
    @Environment(Friends.self) private var friends
    @Environment(Updates.self) private var updates

    /// The week being viewed. Past weeks are fully editable — arrow back and log into them.
    @State private var viewedWeek = WeekMath.weekStart(for: Date())
    /// Today, kept up to date so a window left open overnight moves on with the date.
    @State private var today = WeekMath.startOfDay(Date())
    /// The row, slice or folder under the pointer. Kept apart from the window's own state,
    /// so a hover redraws only the chart and the rows, not the whole window.
    @State private var hover = Hover()
    /// Your friends' weeks in place of your own chart and rows.
    /// TIMEPIE_SHOW_FRIENDS opens on it, for a test run.
    @State private var showingFriends = ProcessInfo.processInfo.environment["TIMEPIE_SHOW_FRIENDS"] != nil
    /// The log of what's been added this week, dropped down from the toolbar.
    /// TIMEPIE_SHOW_LOG opens on it, for a test run.
    @State private var showingLog = ProcessInfo.processInfo.environment["TIMEPIE_SHOW_LOG"] != nil
    /// Your time over any day, month or interval in place of the week.
    /// TIMEPIE_SHOW_STATS opens on it, for a test run.
    @State private var showingStats = ProcessInfo.processInfo.environment["TIMEPIE_SHOW_STATS"] != nil
    @State private var stats = StatsSelection()
    /// Preferences. TIMEPIE_SHOW_SETTINGS opens on it, for a test run.
    @State private var showingSettings = ProcessInfo.processInfo.environment["TIMEPIE_SHOW_SETTINGS"] != nil
    @AppStorage(Settings.showDayAverage) private var showDayAverage = false
    @AppStorage(GoalPlan.storageKey) private var goal = GoalPlan()
    /// The ghost as drawn: where you should be by now, as a fraction of the goal. Kept
    /// apart from the goal itself so it can run out from zero when a week opens.
    @State private var ghost: Double = 0
    /// The week's time in the chart: off for a moment while a week opens, so it can
    /// set off after the ghost.
    @State private var timeShown = false
    /// How far today's mark has come in: it waits until the time has landed.
    @State private var markShown: Double = 0
    /// The panel beside the tasks in a wide window.
    @AppStorage(SidePanel.storageKey) private var sidePanel: SidePanel = .stats
    /// The window is wide enough for the donut and the list side by side.
    @State private var isWide = false
    @State private var widthJumps = WidthJumps()
    /// The change from narrow to wide while it's animated after a jump in the window's
    /// size; nil while the width drives it directly.
    @State private var morph: Double?
    /// Keeps the wide layout up while it rolls back into the narrow one.
    @State private var morphAnimating = false
    /// Where the running change is going: 0 back to the donut, 1 out to the stripe.
    @State private var morphTarget: Double?
    /// What the wide window shows along its bottom, picked in settings.
    @AppStorage(Settings.wideBottom) private var wideBottom = "yearMap"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The row being dragged by its handle, and how far it has travelled.
    @State private var drag: RowDrag?
    /// One row's height plus the gap below it: how far a row moves per place.
    @State private var rowStride: CGFloat = 30

    /// A running timer. Nothing is logged until you stop it, but the timer itself is
    /// remembered, so quitting or a crash picks it back up still running.
    @State private var running: RunningTimer? = RunningTimer.restore()
    /// Drives the once-a-second redraw while a timer runs.
    @State private var now = Date()
    /// Holds keyboard focus for the ← / → week shortcuts.
    @FocusState private var rootFocused: Bool

    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private struct RunningTimer: Codable, Equatable {
        let activityID: UUID
        let startedAt: Date

        private static let key = "runningTimer"

        static func restore() -> RunningTimer? {
            guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(RunningTimer.self, from: data)
        }

        static func persist(_ timer: RunningTimer?) {
            if let timer, let data = try? JSONEncoder().encode(timer) {
                UserDefaults.standard.set(data, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    private struct RowDrag {
        let id: UUID
        let isFolder: Bool
        /// Its place in the rows when picked up.
        let from: Int
        var offset: CGFloat
        /// Where the gap is, as an index into the rows without the lifted one.
        var slot: Int
        /// A folder the lifted task is held over, to drop it in.
        var into: UUID?
    }

    /// One line in the list as drawn.
    private enum Row: Identifiable {
        case folder(Folder, tasks: [Activity])
        case task(Activity, folder: UUID?)

        var id: UUID {
            switch self {
            case .folder(let folder, _): folder.id
            case .task(let activity, _): activity.id
            }
        }

        /// The folder a task sits in. Nil for folders and loose tasks: the top level.
        var parent: UUID? {
            if case .task(_, let folder) = self { return folder }
            return nil
        }
    }

    private var weekEnd: Date { WeekMath.weekEnd(for: viewedWeek) }
    private var outline: [OutlineItem] { store.outline(forWeek: viewedWeek) }

    /// Every task in the week in list order, hidden ones included — the chart's slices.
    private var activities: [Activity] {
        outline.flatMap { item -> [Activity] in
            switch item {
            case .folder(_, let tasks): tasks
            case .activity(let activity): [activity]
            }
        }
    }

    /// The rows on screen. A collapsed folder's tasks are left out, and so are the
    /// tasks of a folder being dragged — they travel with it.
    private func visibleRows(hidingTasksOf dragged: UUID? = nil) -> [Row] {
        let dragged = dragged ?? drag?.id
        return outline.flatMap { item -> [Row] in
            switch item {
            case .activity(let activity):
                return [.task(activity, folder: nil)]
            case .folder(let folder, let tasks):
                let hidden = folder.collapsed || folder.id == dragged
                return [.folder(folder, tasks: tasks)]
                    + (hidden ? [] : tasks.map { .task($0, folder: folder.id) })
            }
        }
    }

    var body: some View {
        routesPagesToSidePanel(layout)
    }

    /// The narrow layout, or past `WideLayout.morphStart` the one that turns into the
    /// wide layout step by step as the window widens.
    private var adaptiveLayout: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let wide = width >= WideLayout.minWidth
            // Dragging the window's edge moves the change along with it. The zoom button
            // jumps straight to the new size: then the change is animated from where it was.
            let _ = widthJumps.note(width)
            let progress = morph ?? widthJumps.pendingFrom ?? WideLayout.progress(for: width)
            // A page open in place of the week stays there until the panel has room for it.
            let pageOpen = showingSettings || (!wide && (showingStats || showingFriends))
            let showWide = (width > WideLayout.morphStart || progress > 0 || morphAnimating) && !pageOpen
            // Going back to the donut, the narrow layout is built at the start, while macOS
            // is still moving the window, rather than at the end, where building it all
            // (the chart, the list) caught as the change landed. Till then it's all but clear.
            let narrowEarly = showWide && morphAnimating && morphTarget == 0
            ZStack(alignment: .top) {
                if !showWide || narrowEarly {
                    narrowLayout
                        .opacity(showWide ? 0.001 : 1)
                        .allowsHitTesting(!showWide)
                }
                if showWide {
                    wideLayout(width: width, progress: progress)
                }
            }
            .onAppear { isWide = wide; _ = FullScreenWatch.shared }
            .onChange(of: wide) { _, now in isWide = now }
            .onChange(of: width) { _, now in
                guard let from = widthJumps.pendingFrom else { return }
                widthJumps.started()
                guard !reduceMotion else { return }
                morph = from
                morphAnimating = true
                morphTarget = WideLayout.progress(for: now)
                // With a goal, the time and today's mark step aside while the chart
                // changes shape, and come back once it's done.
                if goal.week != nil {
                    withAnimation(.easeIn(duration: 0.18)) { timeShown = false; markShown = 0 }
                }
                animateMorph(to: WideLayout.progress(for: now))
            }
        }
    }

    /// Plays the change to `target`. Going in or out of full screen, macOS shows a still
    /// picture of the window until it's done, and a zoom is a live resize, during which
    /// SwiftUI animates nothing: either way this waits for it to end first.
    private func animateMorph(to target: Double, waited: Int = 0) {
        if waited < 100, FullScreenWatch.shared.changing || NSApp.windows.contains(where: \.inLiveResize) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
                animateMorph(to: target, waited: waited + 1)
            }
            return
        }
        withAnimation(Motion.morph, completionCriteria: .logicallyComplete) {
            morph = target
        } completion: {
            morph = nil
            morphAnimating = false
            morphTarget = nil
            if goal.week != nil { growIn() }
        }
    }

    private var layout: some View {
        adaptiveLayout
        // Clicking the background ends any inline edit: focus goes back to the window.
        .contentShape(Rectangle())
        .onTapGesture { rootFocused = true }
        .environment(\.endEditing) { rootFocused = true }
        // History floats on glass over the bottom of the list, which scrolls under it, and
        // word of a newer version floats in the corner above it.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .trailing, spacing: 0) {
                if let version = updates.available, !updates.dismissed {
                    UpdateNotice(version: version, highlights: updates.highlights) {
                        withAnimation(motion(Motion.snappy)) { updates.dismissed = true }
                    }
                    .padding([.horizontal, .bottom], 12)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
                // A group's code and settings, kept out of the way like History.
                if showingFriends, !isWide, let group = friends.current {
                    GroupPanel(group: group)
                        .id(group.code)
                        .padding([.horizontal, .bottom], 12)
                }
                if !isWide && !showingFriends && !showingStats && !showingSettings {
                    HistoryStrip(
                        weeks: historyThumbs(),
                        selectedWeekStart: viewedWeek,
                        onSelect: { select(week: $0) },
                        goal: goal.week
                    )
                    .padding([.horizontal, .bottom], 12)
                }
            }
            .animation(motion(Motion.snappy), value: updates.available)
        }
        .frame(minWidth: 460, minHeight: 620)
        .navigationTitle(showingStats ? stats.title : WeekMath.weekLabel(for: viewedWeek))
        .toolbar { weekToolbar }
        // The pages that take the week's place take turns.
        .modifier(PagesTakeTurns(pages: [$showingStats, $showingFriends, $showingSettings]))
        // Every change goes out to the group, if you're in one.
        .onAppear { friends.storeChanged(store, after: 0, force: true) }
        .onChange(of: store.revision) { friends.storeChanged(store) }
        // So does a running timer, renamed or recoloured along with its activity.
        .onChange(of: sharedTimer) { friends.setTimer(sharedTimer) }
        // A timer still running from before a relaunch goes out too, not only a new one.
        .onAppear { friends.setTimer(sharedTimer) }
        // The friends page keeps itself current while it's on screen.
        .task(id: friendsOnScreen) {
            guard friendsOnScreen else { return }
            while !Task.isCancelled {
                await friends.refresh()
                // Often enough to catch a friend starting a timer.
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onChange(of: running) { RunningTimer.persist(running) }
        // Already logged: the Mac went to sleep or shut down.
        .onReceive(NotificationCenter.default.publisher(for: .timerStoppedForPowerOff)) { _ in running = nil }
        // A remembered timer whose activity has since gone is dropped, not resumed.
        .onAppear {
            if let id = running?.activityID, !store.activities.contains(where: { $0.id == id }) {
                running = nil
            }
        }
        .onReceive(tick) { instant in
            // Only redraw while something is actually running.
            if running != nil { now = instant }
            // Checked every tick rather than on a notification, so midnight, waking
            // from sleep and a changed clock or time zone are all caught the same way.
            let day = WeekMath.startOfDay(instant)
            if day != today { dayChanged(to: day) }
        }
        // ← and → step through weeks. Focus lives here only when no text field has it,
        // so arrow keys still move the cursor while you're typing a name or an amount.
        .focusable()
        .focused($rootFocused)
        .focusEffectDisabled()
        .onAppear { rootFocused = true; race() }
        // A new day, or a changed goal, moves the ghost on.
        .onChange(of: currentPace) { _, pace in
            withAnimation(motion(Motion.chart)) { ghost = pace ?? 0 }
        }
        // Escape leaves whichever page is open and goes back to the week.
        .onKeyPress(.escape) {
            guard showingStats || showingFriends || showingSettings else { return .ignored }
            showingStats = false; showingFriends = false; showingSettings = false
            return .handled
        }
        .onKeyPress(.leftArrow) {
            step(-1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            step(1)
            return .handled
        }
    }

    /// A wide window has room for stats, friends and the log beside the week, so the
    /// menu opens them in the side panel instead of in place of the week.
    private func routesPagesToSidePanel(_ content: some View) -> some View {
        content
            .onChange(of: showingStats) { if isWide && showingStats { open(.stats) } }
            .onChange(of: showingFriends) { if isWide && showingFriends { open(.friends) } }
            .onChange(of: showingLog) { if isWide && showingLog { open(.log) } }
            .onChange(of: isWide) {
                // Back to the donut: with a goal its time grows in again, as when a
                // week opens, since the stripe drew its slices back while closing.
                // A jump in size brings it back itself, once the change is done.
                guard isWide else {
                    if widthJumps.pendingFrom == nil && !morphAnimating { race() }
                    return
                }
                if showingStats { open(.stats) } else if showingFriends { open(.friends) }
                if showingLog { open(.log) }
            }
    }

    // MARK: - Toolbar

    /// Week navigation lives in the window's toolbar, the way Calendar does it: arrows
    /// on the left beside the week as the window title. On the stats page they step
    /// through days, months or intervals instead. Stats, the log and the group sit on the right.
    @ToolbarContentBuilder
    private var weekToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            let unit = showingStats ? stats.unitName : "Week"
            ControlGroup {
                Button { step(-1) } label: {
                    Label("Previous \(unit)", systemImage: "chevron.left")
                }
                .help("Previous \(unit.lowercased()) (←)")
                Button { step(1) } label: {
                    Label("Next \(unit)", systemImage: "chevron.right")
                }
                .help("Next \(unit.lowercased()) (→)")
            }
            .disabled(showingStats && stats.mode == .allTime)
        }
        // In a wide window the panel's pages are picked in the middle of the toolbar.
        ToolbarItem(placement: .principal) {
            if isWide {
                Picker("Panel", selection: $sidePanel) {
                    ForEach(SidePanel.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
        ToolbarItem(placement: .primaryAction) {
            // The pages live in one ☰ menu, whatever the window's width.
            Menu {
                pageToggles
            } label: {
                Label("Menu", systemImage: "line.3.horizontal")
            }
            .menuIndicator(.hidden)
            .help("Stats, log, friends and settings")
            .popover(isPresented: $showingLog, arrowEdge: .bottom) {
                LogView(weekStart: viewedWeek)
            }
        }
    }

    /// Along the bottom of a wide window: past weeks as donuts, or every day as a square.
    @ViewBuilder
    private var wideBottomView: some View {
        if wideBottom == "history" {
            HistoryStrip(weeks: historyThumbs(weeks: 26), selectedWeekStart: viewedWeek,
                         onSelect: { select(week: $0) }, alwaysOpen: true, goal: goal.week)
        } else {
            YearMap(today: today, onOpen: { day in
                withAnimation(motion(Motion.snappy)) {
                    stats = StatsSelection(today: day)
                    sidePanel = .stats
                }
            })
        }
    }

    @ViewBuilder
    private var pageToggles: some View {
        Toggle(isOn: $showingStats) {
            Label("Stats", systemImage: "calendar")
        }
        Toggle(isOn: $showingLog) {
            Label("Log", systemImage: "list.bullet.clipboard")
        }
        Toggle(isOn: $showingFriends) {
            Label("Friends", systemImage: "person.2")
        }
        Divider()
        Toggle(isOn: $showingSettings) {
            Label("Settings", systemImage: "gearshape")
        }
    }

    // MARK: - Chart

    private var chart: some View {
        let slices = slices(), caption = dayAverageCaption, names = folderNames
        let goal = goal.week, ghost = currentPace == nil ? nil : ghost
        return HoverReader(hover: hover) { hover in
            DonutChart(slices: slices, hoveredID: hover.id, caption: caption,
                       showsFolders: true,
                       groupNames: names,
                       goal: goal, ghost: ghost, ghostShown: markShown,
                       onHover: { hover.id = $0 })
        }
        .frame(height: 240)
    }

    private var folderNames: [UUID: String] {
        Dictionary(uniqueKeysWithValues: store.folders.map { ($0.id, $0.name) })
    }

    // MARK: - Layouts

    /// One column, for a narrow window: the donut over the list, or a page in its place.
    private var narrowLayout: some View {
        ScrollView {
            VStack(spacing: 22) {
                if showingSettings {
                    SettingsView(week: viewedWeek)
                } else if showingStats {
                    StatsView(selection: $stats)
                } else if showingFriends {
                    FriendsView(week: viewedWeek)
                } else {
                    chart
                    rows
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// The week as a stripe across the top, the tasks and the chosen panel side by side
    /// below it. Between `morphStart` and `morphEnd` it's part way there: the donut
    /// opening out, the list narrowing and the panel fading in beside it.
    private func wideLayout(width: CGFloat, progress p: Double) -> some View {
        let e = p * p * (3 - 2 * p)
        let inner = width - 2 * WideLayout.margin
        let tasks = inner + (min(inner, WideLayout.tasksWidth(for: width)) - inner) * e
        // The panel takes what the list leaves; the list's own margin is the gap between them.
        let panelWidth = width - tasks - 2 * WideLayout.margin
        return VStack(spacing: 0) {
            HoverReader(hover: hover) { [slices = slices(), caption = dayAverageCaption, names = folderNames,
                                         goal = goal.week, ghost = currentPace == nil ? nil : ghost,
                                         markShown = markShown] hover in
                WeekStripe(slices: slices, progress: p, width: inner, hoveredID: hover.id,
                           caption: caption, groupNames: names, goal: goal, ghost: ghost, ghostShown: markShown,
                           onHover: { hover.id = $0 })
            }
                .padding(.horizontal, WideLayout.margin)
                .padding(.top, 12)
            HStack(alignment: .top, spacing: 0) {
                // The narrow layout's 22 pt under the donut, closing to 12 under the stripe.
                column(top: 22 - 10 * e) { rows }
                    .frame(width: tasks + 2 * WideLayout.margin)
                // Laid out at its full width and uncovered from the right as the list
                // narrows, rather than squeezed. Always there, so it isn't built mid-drag.
                panelColumn(top: 22 - 10 * e)
                    .frame(width: max(panelWidth, WideLayout.panelWidth(for: width)))
                    .frame(width: max(0, panelWidth), alignment: .leading)
                    .clipped()
                    .opacity(Double(min(1, max(0, (e - 0.3) / 0.5))))
                    .allowsHitTesting(e > 0.5)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Below the columns rather than over them, so they end above it.
            if isWide {
                wideBottomView
                    .padding(.horizontal, WideLayout.margin)
                    .padding(.bottom, 14)
                    .opacity(Double(min(1, max(0, (e - 0.3) / 0.5))))
            }
        }
    }

    /// The panel's column. Friends scrolls inside its own card, so its column doesn't
    /// scroll and stops at the year map; the other pages scroll as a whole.
    @ViewBuilder
    private func panelColumn(top: CGFloat) -> some View {
        if sidePanel == .friends {
            panel
                .padding(.trailing, WideLayout.margin)
                .padding(.top, top)
                .padding(.bottom, 14)
                .frame(maxHeight: .infinity, alignment: .top)
        } else {
            column(top: top, leading: 0) { panel }
        }
    }

    private func column(top: CGFloat, leading: CGFloat = WideLayout.margin,
                        @ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            content()
                .padding(.leading, leading)
                .padding(.trailing, WideLayout.margin)
                .padding(.top, top)
                .padding(.bottom, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
        // A column longer than its room fades out at the bottom rather than being cut
        // off flat. One that fits ends in its own bottom padding, where nothing shows.
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 20)
            }
        }
    }

    // MARK: - Side panel

    /// Stats, friends, history or the log, picked at the top. The choice is remembered.
    private var panel: some View {
        // The choice of page sits in the toolbar, so the panel starts level with the list.
        VStack(spacing: 18) {
            switch sidePanel {
            case .stats:
                StatsView(selection: $stats, wide: true, header: AnyView(statsHeader))
            case .friends:
                FriendsView(week: viewedWeek, scrollsRows: true)
                if let group = friends.current {
                    GroupPanel(group: group)
                        .id(group.code)
                }
            case .log:
                LogView(weekStart: viewedWeek, width: nil, maxListHeight: 640)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quinary))
            }
        }
    }

    /// The toolbar arrows move the week, so stats in the panel has arrows of its own.
    private var statsHeader: some View {
        HStack {
            Button { withAnimation(motion(Motion.snappy)) { stats.step(-1) } } label: {
                Image(systemName: "chevron.left")
            }
            .help("Previous \(stats.unitName.lowercased())")
            Spacer()
            Text(stats.title)
                .font(.headline)
                .monospacedDigit()
            Spacer()
            Button { withAnimation(motion(Motion.snappy)) { stats.step(1) } } label: {
                Image(systemName: "chevron.right")
            }
            .help("Next \(stats.unitName.lowercased())")
        }
        .buttonStyle(.borderless)
        .disabled(stats.mode == .allTime)
    }

    /// Shows a page in the side panel, and closes it where it would take the week's place.
    private func open(_ page: SidePanel) {
        sidePanel = page
        showingStats = false
        showingFriends = false
        showingLog = false
    }

    /// Friends is on screen, as a page or in the side panel.
    private var friendsOnScreen: Bool {
        showingFriends || (isWide && sidePanel == .friends)
    }

    // MARK: - Rows

    private var rows: some View {
        let rows = visibleRows()
        // Logged time only: a running session lands in one step when it's stopped.
        // Worked out once here, not again in each row every time the hover moves.
        let weekMinutes = store.minutesByActivity(from: viewedWeek, to: weekEnd)
        return VStack(spacing: RowMetrics.spacing) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                let isDragged = drag?.id == row.id
                HoverReader(hover: hover) { hover in
                    rowView(row, at: index, hover: hover, weekMinutes: weekMinutes)
                }
                    // Picked up on press: the row rises a touch before it moves.
                    .scaleEffect(isDragged && !reduceMotion ? 1.02 : 1)
                    .animation(motion(Motion.snappy), value: isDragged)
                    // A folder's tasks drop out of it when it opens and fold back up
                    // into it when it closes — the same path both ways.
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
                    // Not while the layout changes: rows sliding under a still cursor
                    // would light up one after another and slow the change down.
                    // The hover area reaches half the gap up and down, so the
                    // cursor never falls between two rows and drops the highlight.
                    .padding(.vertical, RowMetrics.spacing / 2)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        guard !morphAnimating else { return }
                        // Only clear our own highlight: the next row may already
                        // have taken it when this one reports the exit.
                        if inside {
                            hover.id = row.id
                        } else if hover.id == row.id {
                            hover.id = nil
                        }
                    }
                    .padding(.vertical, -RowMetrics.spacing / 2)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        rowStride = $0 + RowMetrics.spacing
                    }
                    .offset(y: displacement(at: index))
                    .zIndex(isDragged ? 1 : 0)
                    // The lifted row tracks the cursor exactly; the others slide aside.
                    .animation(isDragged ? nil : motion(Motion.snappy), value: drag?.slot)
            }

            AddActivityField(
                onAdd: { store.addActivity(named: $0, inWeek: viewedWeek) },
                onAddFolder: { store.addFolder(named: $0, inWeek: viewedWeek) }
            )
        }
        // A tick on the trackpad as the lifted row snaps into each new place, and a
        // firmer one when it's held over a folder it would drop into.
        .sensoryFeedback(.alignment, trigger: drag?.slot) { old, new in old != nil && new != nil }
        .sensoryFeedback(.levelChange, trigger: drag?.into) { _, new in new != nil }
        .padding(6)
        // An inset grouped card, as in System Settings.
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quinary))
    }

    /// While dragging, the highlight stays on the lifted row rather than flickering
    /// across the rows it passes.
    private func isHighlighted(_ id: UUID, hoveredID: UUID?) -> Bool {
        drag.map { $0.id == id } ?? (hoveredID == id)
    }

    @ViewBuilder
    private func rowView(_ row: Row, at index: Int, hover: Hover, weekMinutes: [UUID: Int]) -> some View {
        let hoveredID = hover.id
        switch row {
        case .folder(let folder, let tasks):
            FolderRow(
                name: folder.name,
                taskCount: tasks.count,
                minutes: tasks.reduce(0) { $0 + max(0, weekMinutes[$1.id] ?? 0) },
                isCollapsed: folder.collapsed,
                isHovered: isHighlighted(folder.id, hoveredID: hoveredID),
                isDragging: drag?.id == folder.id,
                isDropTarget: drag?.into == folder.id,
                runningSeconds: folder.collapsed
                    ? tasks.first { $0.id == running?.activityID }.map { elapsedSeconds(for: $0.id) }
                    : nil,
                onToggle: {
                    withAnimation(motion(Motion.snappy)) {
                        store.setCollapsed(folder.id, !folder.collapsed)
                    }
                },
                onRename: { store.renameFolder(folder.id, to: $0) },
                onDelete: { withAnimation(motion(Motion.snappy)) { store.deleteFolder(folder.id) } },
                onDragChanged: { dragRow(folder.id, isFolder: true, at: index, by: $0) },
                onDragEnded: endDrag
            )
        case .task(let activity, let folder):
            ActivityRow(
                name: activity.name,
                colorSlot: activity.colorSlot,
                minutes: weekMinutes[activity.id] ?? 0,
                isHovered: isHighlighted(activity.id, hoveredID: hoveredID),
                isDragging: drag?.id == activity.id,
                // A lifted task shows the line when it would land in a folder.
                inFolder: (drag?.id == activity.id
                           ? drag.flatMap { dropTarget(of: $0).parent }
                           : folder) != nil,
                isRunning: running?.activityID == activity.id,
                elapsedSeconds: elapsedSeconds(for: activity.id),
                takenSlots: Set(activities.map(\.colorSlot)),
                onAdd: { minutes in
                    withAnimation(motion(Motion.snappy)) {
                        store.add(minutes: minutes, to: activity.id, on: loggingDay)
                    }
                },
                onSetTotal: {
                    store.setTotal($0, for: activity.id,
                                   weekStart: viewedWeek, weekEnd: weekEnd, on: loggingDay)
                },
                onToggleTimer: { toggleTimer(for: activity) },
                onSetColor: { store.setColor(activity.id, to: $0) },
                onRename: { store.rename(activity.id, to: $0) },
                onDelete: {
                    // Don't leave a timer running against something that's gone.
                    if running?.activityID == activity.id { running = nil }
                    store.delete(activity.id, fromWeek: viewedWeek)
                },
                onDragChanged: { dragRow(activity.id, isFolder: false, at: index, by: $0) },
                onDragEnded: endDrag
            )
        }
    }

    // MARK: - Reordering

    private func dragRow(_ id: UUID, isFolder: Bool, at index: Int, by translation: CGFloat) {
        var lifted = drag ?? RowDrag(id: id, isFolder: isFolder, from: index,
                                     offset: 0, slot: index, into: nil)
        let others = visibleRows(hidingTasksOf: id).filter { $0.id != id }
        let lowest = -CGFloat(lifted.from) * rowStride
        let highest = CGFloat(others.count - lifted.from) * rowStride
        lifted.offset = rubberBand(translation, lower: lowest, upper: highest)
        settle(&lifted, among: others)
        drag = lifted
    }

    /// Past either end of the list the row follows less and less instead of stopping
    /// dead, so the list reads as having an edge rather than freezing. It springs back
    /// on release.
    private func rubberBand(_ x: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        let span = rowStride * 2
        let c: CGFloat = 0.55
        func resist(_ over: CGFloat) -> CGFloat { over * span * c / (span + c * over) }
        if x < lower { return lower - resist(lower - x) }
        if x > upper { return upper + resist(x - upper) }
        return x
    }

    /// The spring to use, or a plain cross-fade under Reduce Motion.
    private func motion(_ spring: Animation) -> Animation {
        reduceMotion ? Motion.reduced : spring
    }

    /// Moves the gap to follow the lifted row, a place at a time once it covers more
    /// than half of its neighbour. A task passing over a folder pauses there instead:
    /// held over the middle of the folder's row, it would drop into the folder.
    private func settle(_ lifted: inout RowDrag, among others: [Row]) {
        // The lifted row's top edge, in rows.
        let top = lifted.offset / rowStride + CGFloat(lifted.from)
        lifted.into = nil
        while true {
            let down = top > CGFloat(lifted.slot)
            let overlap = abs(top - CGFloat(lifted.slot))
            let neighbour = down ? lifted.slot : lifted.slot - 1
            guard others.indices.contains(neighbour) else { return }

            if !lifted.isFolder, case .folder(let folder, _) = others[neighbour] {
                if overlap > 0.7 {
                    lifted.slot += down ? 1 : -1
                    continue
                }
                if overlap >= 0.3 { lifted.into = folder.id }
                return
            }
            guard overlap > 0.5 else { return }
            lifted.slot += down ? 1 : -1
        }
    }

    /// How far a row is pushed to open the gap; the lifted row follows the cursor.
    private func displacement(at index: Int) -> CGFloat {
        guard let drag else { return 0 }
        if index == drag.from { return drag.offset }
        let k = index < drag.from ? index : index - 1
        let shown = k < drag.slot ? k : k + 1
        return CGFloat(shown - index) * rowStride
    }

    /// Where the lifted row would land: in a folder or at the top level (nil), and
    /// its place among what this week shows there.
    private func dropTarget(of lifted: RowDrag) -> (parent: UUID?, index: Int) {
        if let into = lifted.into { return (into, .max) }
        let others = visibleRows(hidingTasksOf: lifted.id).filter { $0.id != lifted.id }
        let before = others.prefix(lifted.slot)
        let topLevel = before.filter { $0.parent == nil }.count
        // Folders don't nest; one dropped among a folder's tasks lands after it.
        if lifted.isFolder { return (nil, topLevel) }
        // Between two of a folder's tasks, or above its first: in that folder.
        if lifted.slot < others.count, let folder = others[lifted.slot].parent {
            return (folder, before.filter { $0.parent == folder }.count)
        }
        // Straight under an open folder that has nothing else in it.
        if case .folder(let folder, _)? = before.last, !folder.collapsed {
            return (folder.id, 0)
        }
        return (nil, topLevel)
    }

    private func endDrag() {
        guard let finished = drag else { return }
        let target = dropTarget(of: finished)
        // Moving the row and clearing its offset in one animated step means the
        // rows that slid aside stay put; only the lifted one settles into its slot.
        withAnimation(motion(Motion.settle)) {
            store.move(finished.id, into: target.parent, at: target.index, inWeek: viewedWeek)
            drag = nil
        }
    }

    // MARK: - The timer

    private func toggleTimer(for activity: Activity) {
        if running?.activityID == activity.id {
            stopTimer()
        } else {
            // One timer at a time: starting a new one logs and closes the old.
            stopTimer()
            now = Date()
            running = RunningTimer(activityID: activity.id, startedAt: now)
        }
    }

    private func stopTimer() {
        guard let timer = running else { return }
        running = nil
        store.logSession(timer.activityID, from: timer.startedAt, to: Date())
    }

    /// Logs and stops the remembered timer when the Mac sleeps or shuts down, with the
    /// window open or not. An open window hears of it and lets its timer go.
    static func stopTimerForPowerOff(in store: Store) {
        guard let timer = RunningTimer.restore() else { return }
        RunningTimer.persist(nil)
        if store.activities.contains(where: { $0.id == timer.activityID }) {
            store.logSession(timer.activityID, from: timer.startedAt, to: Date())
        }
        NotificationCenter.default.post(name: .timerStoppedForPowerOff, object: nil)
    }

    /// The running timer as the group sees it.
    private var sharedTimer: Friends.MyTimer? {
        guard let timer = running,
              let activity = store.activities.first(where: { $0.id == timer.activityID }) else { return nil }
        return Friends.MyTimer(name: activity.name, colorSlot: activity.colorSlot, startedAt: timer.startedAt)
    }

    private func elapsedSeconds(for id: UUID) -> Int {
        guard let timer = running, timer.activityID == id else { return 0 }
        return max(0, Int(now.timeIntervalSince(timer.startedAt)))
    }

    // MARK: - Derived data

    private var weekTotalMinutes: Int {
        store.totalMinutes(from: viewedWeek, to: weekEnd)
    }

    /// "~3,5h": the week's total spread over its days so far, if that's switched on.
    /// Today only counts once it lifts the average, so it doesn't sink every morning
    /// before any work is in; a short day pulls it down at midnight instead.
    private var dayAverageCaption: String? {
        guard showDayAverage, weekTotalMinutes > 0 else { return nil }
        let days = WeekMath.daysElapsed(inWeek: viewedWeek, today: today)
        guard days > 0 else { return nil }
        var average = Double(weekTotalMinutes) / Double(days)
        if WeekMath.isSameWeek(viewedWeek, today), days > 1 {
            let past = store.totalMinutes(from: viewedWeek, to: today)
            average = max(average, Double(past) / Double(days - 1))
        }
        return Duration.approx(minutes: average)
    }

    /// Every activity, not just this week's: the chart keeps the same slices from week
    /// to week (the ones without time there are empty), so flipping weeks animates.
    private func slices() -> [Slice] {
        let known = Set(store.folders.map(\.id))
        let weekMinutes = store.minutesByActivity(from: viewedWeek, to: weekEnd)
        return store.orderedActivities.map {
            Slice(id: $0.id, name: $0.name,
                  minutes: timeShown ? max(0, weekMinutes[$0.id] ?? 0) : 0, colorSlot: $0.colorSlot,
                  group: $0.folderID.flatMap { known.contains($0) ? $0 : nil })
        }
    }

    /// Where you should be by now in the viewed week, if it's this week and goals are on.
    private var currentPace: Double? {
        goal.pace(week: viewedWeek, today: today)
    }

    /// With a goal on, a week opens empty and its time grows into the goal; then the
    /// ghost follows out to where you should be by now. Only its part past your time shows.
    private func race(to week: Date? = nil) {
        guard goal.week != nil, !reduceMotion else {
            if let week { viewedWeek = week }
            timeShown = true
            ghost = currentPace ?? 0
            markShown = 1
            return
        }
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            if let week { viewedWeek = week }
            ghost = 0
            timeShown = false
            markShown = 0
        }
        DispatchQueue.main.async { growIn() }
    }

    /// The week's time grows into the goal, then today's mark comes in where you should
    /// be by now.
    private func growIn() {
        withAnimation(.spring(response: 0.55, dampingFraction: 0.75)) { timeShown = true }
        ghost = currentPace ?? 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { markShown = 1 }
        }
    }

    private func historyThumbs(weeks: Int = 12) -> [HistoryStrip.WeekThumb] {
        let thisWeek = WeekMath.weekStart(for: today)
        return (-(weeks - 1)...0).map { offset in
            let start = WeekMath.addWeeks(offset, to: thisWeek)
            let end = WeekMath.weekEnd(for: start)
            let slices = store.activities(forWeek: start).compactMap { activity -> Slice? in
                let mins = store.minutes(activityID: activity.id, from: start, to: end)
                guard mins > 0 else { return nil }
                return Slice(id: activity.id, name: activity.name,
                             minutes: mins, colorSlot: activity.colorSlot)
            }
            return HistoryStrip.WeekThumb(
                id: start,
                slices: slices,
                totalMinutes: store.totalMinutes(from: start, to: end),
                label: WeekMath.weekLabel(for: start)
            )
        }
    }

    // MARK: - Navigation

    /// ← / →: a week, or on the stats page whatever span it shows.
    private func step(_ n: Int) {
        if showingStats {
            withAnimation(motion(Motion.snappy)) { stats.step(n) }
        } else {
            select(week: WeekMath.addWeeks(n, to: viewedWeek))
        }
    }

    private func select(week: Date) {
        let start = WeekMath.weekStart(for: week)
        guard start != viewedWeek else { return }
        race(to: start)
    }

    /// The day a click attributes to: today in this week, the Monday of any other.
    /// Worked out at the moment of the click, so it can never be left behind on a
    /// day that has passed.
    private var loggingDay: Date {
        let now = Date()
        return WeekMath.isSameWeek(viewedWeek, now) ? WeekMath.startOfDay(now) : viewedWeek
    }

    /// Whatever was showing the old today follows on to the new one: this week moves
    /// to the next on Monday, and an untouched stats page to the new day. A week or
    /// day you went back to on purpose stays where you put it.
    private func dayChanged(to day: Date) {
        let previous = today
        today = day
        if viewedWeek == WeekMath.weekStart(for: previous) { select(week: day) }
        if stats == StatsSelection(today: previous) { stats = StatsSelection(today: day) }
    }
}

/// Turning one page on turns the others off.
private struct PagesTakeTurns: ViewModifier {
    let pages: [Binding<Bool>]

    func body(content: Content) -> some View {
        content.onChange(of: pages.map(\.wrappedValue)) { old, new in
            guard let opened = new.indices.first(where: { new[$0] && !old[$0] }) else { return }
            for i in pages.indices where i != opened { pages[i].wrappedValue = false }
        }
    }
}

/// Tells a window resized by dragging, a little at a time, from one that jumped to a new
/// size, as the zoom button does. Kept outside SwiftUI's state: it's read while drawing,
/// so the first frame at the new size can still show the change where it was.
private final class WidthJumps {
    /// Far enough in one step that the window can't have been dragged there.
    static let threshold: CGFloat = 150

    private var last: CGFloat = 0
    /// After a jump, until its animation starts: how far the change was before it.
    private(set) var pendingFrom: Double?

    func note(_ width: CGFloat) {
        guard width != last else { return }
        defer { last = width }
        pendingFrom = last > 0 && abs(width - last) > Self.threshold
            ? WideLayout.progress(for: last) : nil
    }

    func started() { pendingFrom = nil }
}

/// Whether a window is on its way in or out of full screen.
private final class FullScreenWatch {
    static let shared = FullScreenWatch()
    private(set) var changing = false

    private init() {
        let centre = NotificationCenter.default
        for (name, changing) in [(NSWindow.willEnterFullScreenNotification, true),
                                 (NSWindow.willExitFullScreenNotification, true),
                                 (NSWindow.didEnterFullScreenNotification, false),
                                 (NSWindow.didExitFullScreenNotification, false)] {
            centre.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.changing = changing
            }
        }
    }
}

/// What the pointer is over, shared by the chart and the rows.
@Observable
final class Hover {
    var id: UUID?
}

/// Reads the hover in its own body, so a change redraws only what it holds.
struct HoverReader<Content: View>: View {
    let hover: Hover
    @ViewBuilder let content: (Hover) -> Content
    var body: some View { content(hover) }
}
