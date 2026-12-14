import AppKit
import SwiftUI

/// Your friends' week, all of them on All or one group at a time, in place of your own
/// chart and rows. It follows the week the window is on, so the arrows and History move
/// it like everything else.
struct FriendsView: View {
    let week: Date
    /// The list scrolls inside its card, which stops at the height it's given: for a
    /// wide window's panel, which doesn't scroll as a whole.
    var scrollsRows = false

    @Environment(Friends.self) private var friends
    /// Adding a friend, or starting or joining a group, over the tab on screen.
    /// TIMEPIE_SHOW_ADD_FRIEND opens on adding a friend, for a test run.
    @State private var adding: Adding? = ProcessInfo.processInfo.environment["TIMEPIE_SHOW_ADD_FRIEND"] != nil
        ? .friend : nil

    enum Adding { case friend, group }

    var body: some View {
        VStack(spacing: 18) {
            ForEach(friends.invites) { InviteBanner(invite: $0) }
            FriendTabs(adding: $adding)
            switch adding {
            case .friend:
                AddFriendCard(onDone: { adding = nil })
            case .group:
                JoinGroupCard(onDone: { adding = nil }, onCancel: { adding = nil })
            case nil:
                if let group = friends.current {
                    // Fresh state for each group: nothing open. Its code and settings
                    // are in the panel at the bottom of the window.
                    Leaderboard(standings: friends.standings(week: week),
                                alone: "Nobody else is here yet. Invite your friends with +, or send them the group code from the panel below.",
                                rename: { friends.rename(group: group.code, to: $0) },
                                scrollsRows: scrollsRows)
                        .id(group.code)
                } else if friends.me == nil {
                    WelcomeCard(adding: $adding)
                } else {
                    Leaderboard(standings: friends.everyone(week: week),
                                alone: "No friends here yet. Click + to add one.",
                                rename: { friends.setMyName($0) },
                                scrollsRows: scrollsRows)
                }
            }
            status
        }
    }

    @ViewBuilder
    private var status: some View {
        if let problem = friends.problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.secondary)
                .symbolRenderingMode(.multicolor)
                .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Tabs

/// All, then your groups in the order you dragged them into, and the way to add more.
private struct FriendTabs: View {
    @Binding var adding: FriendsView.Adding?

    @Environment(Friends.self) private var friends
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Each tab's frame in the row, by group code, and "" for All.
    @State private var frames: [String: CGRect] = [:]
    /// The group tab being dragged. It stays in its slot and jumps to the next one once
    /// the pointer passes that tab's middle, so there's never a second copy on screen.
    @State private var dragging: String?

    private struct TabFrames: PreferenceKey {
        static let defaultValue: [String: CGRect] = [:]
        static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
            value.merge(nextValue()) { $1 }
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    tab("All", code: nil)
                        .help("All your friends")
                    ForEach(friends.groups) { group in
                        tab(group.title, code: group.code)
                            .scaleEffect(dragging == group.code ? 1.06 : 1)
                            .shadow(color: .black.opacity(dragging == group.code ? 0.25 : 0), radius: 4, y: 1)
                            .gesture(dragGesture(group.code))
                            .contextMenu {
                                Button("Move Left") { move(group.code, by: -1) }
                                    .disabled(group.code == friends.groups.first?.code)
                                Button("Move Right") { move(group.code, by: 1) }
                                    .disabled(group.code == friends.groups.last?.code)
                            }
                            .help("Drag to change the order")
                    }
                }
                .padding(.vertical, 2)
                .coordinateSpace(name: "tabs")
                .onPreferenceChange(TabFrames.self) { frames = $0 }
            }
            .scrollIndicators(.never)

            Menu {
                Button("Add a Friend…") { adding = .friend }
                Button("Start or Join a Group…") { adding = .group }
                if let group = friends.current {
                    Divider()
                    InviteMenu(group: group)
                }
            } label: {
                Image(systemName: "plus")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help(friends.current == nil ? "Add a friend, or start or join a group"
                  : "Add a friend, start or join a group, or invite a friend into this one")
        }
    }

    private func tab(_ title: String, code: String?) -> some View {
        let selected = adding == nil && friends.selectedCode == code
        return Text(title)
            .lineLimit(1)
            .fontWeight(selected ? .semibold : .regular)
            .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.vertical, 5)
            .padding(.horizontal, 12)
            .background(Capsule().fill(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quinary)))
            .contentShape(Capsule())
            .onTapGesture {
                adding = nil
                friends.select(code)
            }
            .background(GeometryReader { geometry in
                Color.clear.preference(key: TabFrames.self, value: [code ?? "": geometry.frame(in: .named("tabs"))])
            })
    }

    private func dragGesture(_ code: String) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("tabs"))
            .onChanged { value in
                if dragging == nil {
                    withAnimation(reduceMotion ? Motion.reduced : Motion.snappy) { dragging = code }
                }
                makeRoom(for: code, pointer: value.location.x)
            }
            .onEnded { _ in
                withAnimation(reduceMotion ? Motion.reduced : Motion.snappy) { dragging = nil }
            }
    }

    /// Moves the dragged tab one slot over once the pointer passes the middle of the tab
    /// next to it. Past All it can't go: there, a group is first.
    private func makeRoom(for code: String, pointer x: CGFloat) {
        guard let i = friends.groups.firstIndex(where: { $0.code == code }) else { return }
        let animation = reduceMotion ? Motion.reduced : Motion.snappy
        if i + 1 < friends.groups.count, let next = frames[friends.groups[i + 1].code], x > next.midX {
            withAnimation(animation) { friends.move(group: code, to: friends.groups[i + 1].code) }
        } else if i > 0, let previous = frames[friends.groups[i - 1].code], x < previous.midX {
            withAnimation(animation) { friends.move(group: code, to: friends.groups[i - 1].code) }
        }
    }

    private func move(_ code: String, by step: Int) {
        guard let i = friends.groups.firstIndex(where: { $0.code == code }) else { return }
        let j = i + step
        guard friends.groups.indices.contains(j) else { return }
        friends.move(group: code, to: friends.groups[j].code)
    }
}

// MARK: - Invites

/// A friend asking you into one of their groups.
private struct InviteBanner: View {
    let invite: Friends.Invite

    @Environment(Friends.self) private var friends

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "envelope.fill")
                .foregroundStyle(.tint)
            Text("\(invite.from ?? "A friend") invited you to **\(invite.title)**")
                .lineLimit(2)
            Spacer(minLength: 8)
            Button("Decline") { Task { await friends.decline(invite) } }
            Button("Join") { Task { await friends.accept(invite) } }
                .buttonStyle(.borderedProminent)
                .disabled(friends.isWorking)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quinary))
    }
}

// MARK: - Leaderboard

private struct Leaderboard: View {
    let standings: [Friends.Standing]
    /// Shown when you're the only one here.
    let alone: String
    /// Changes the name you go by here.
    let rename: (String) -> Void
    /// The rows scroll inside the card once they don't fit.
    var scrollsRows = false

    @Environment(Friends.self) private var friends
    @State private var removing: Friends.Standing?
    @State private var renaming = false
    @State private var nameDraft = ""
    @State private var expanded: Set<String> = []
    /// The people with nothing logged, folded at the bottom, are shown.
    @State private var showsIdle = false
    @State private var hoveredID: String?
    /// The rows' own height, which the scroll view grows to while there's room.
    @State private var rowsHeight: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// People with nothing logged this week, apart from you: folded into one row at the
    /// bottom once there are two or more of them.
    private var idle: [Friends.Standing] {
        standings.filter { $0.total == 0 && !$0.isMe }
    }

    private var rows: some View {
        let idle = idle
        let folds = idle.count >= 2
        let shown = folds ? standings.filter { $0.total > 0 || $0.isMe } : standings
        return VStack(spacing: RowMetrics.spacing) {
            ForEach(shown) { row($0) }
            if folds {
                idleRow(count: idle.count)
                if showsIdle {
                    ForEach(idle) { row($0) }
                }
            }
            if standings.count == 1 {
                Text(alone)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(12)
            }
        }
    }

    private func row(_ standing: Friends.Standing) -> some View {
        VStack(spacing: 0) {
            summary(standing)
            if expanded.contains(standing.id) && standing.total > 0 {
                Breakdown(standing: standing)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
        .rowChrome(isHovered: hoveredID == standing.id, isDragging: false)
        .onHover { hoveredID = $0 ? standing.id : nil }
        .contextMenu {
            if standing.isFriend {
                Button("Remove Friend…", role: .destructive) { removing = standing }
            } else if standing.isMe {
                Button("Change Your Name…") {
                    nameDraft = standing.name
                    renaming = true
                }
            }
        }
        .transition(.opacity)
    }

    /// "5 bums": the people with nothing logged, opening into their rows.
    private func idleRow(count: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .rotationEffect(.degrees(showsIdle ? 90 : 0))
                .foregroundStyle(Ink.muted)
                .frame(width: 20)
            Text("\(count) bums")
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
        .rowChrome(isHovered: hoveredID == Leaderboard.idleID, isDragging: false)
        .onHover { hoveredID = $0 ? Leaderboard.idleID : nil }
        .onTapGesture {
            withAnimation(reduceMotion ? Motion.reduced : Motion.snappy) { showsIdle.toggle() }
        }
        .help(showsIdle ? "Hide them" : "Show them")
    }

    private static let idleID = "idle"

    var body: some View {
        Group {
            if scrollsRows {
                // As tall as its rows while they fit; past that, as tall as there's room
                // for, with the rows scrolling inside. Always the same scroll view, so a
                // row opening or closing animates in place instead of the list being
                // swapped for another copy of it halfway.
                ScrollView {
                    rows
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            // The first height is set as is, so the card doesn't grow open.
                            if rowsHeight == nil {
                                rowsHeight = height
                            } else {
                                withAnimation(reduceMotion ? Motion.reduced : Motion.snappy) { rowsHeight = height }
                            }
                        }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: rowsHeight ?? 0)
            } else {
                rows
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quinary))
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { standing in
            Button("Remove Friend", role: .destructive) { Task { await friends.removeFriend(standing.id) } }
        } message: { _ in
            Text("You stop seeing each other's weeks on All. Groups you share stay as they are.")
        }
        .alert("Your name", isPresented: $renaming) {
            TextField("Name", text: $nameDraft)
            Button("Cancel", role: .cancel) {}
            Button("Change") { rename(nameDraft) }
        } message: {
            Text("The name the others here see.")
        }
    }

    private func summary(_ standing: Friends.Standing) -> some View {
        HStack(spacing: 12) {
            Text(standing.place.map(String.init) ?? "–")
                .font(.system(size: 13, weight: standing.place == 1 ? .bold : .regular))
                .monospacedDigit()
                .foregroundStyle(standing.place == 1 ? AnyShapeStyle(Color.orange) : AnyShapeStyle(Ink.muted))
                .frame(width: 20)

            DonutChart(slices: standing.slices, compact: true, palette: .standard)
                .frame(width: 22, height: 22)
                .allowsHitTesting(false)

            HStack(spacing: 6) {
                Text(standing.name)
                    .fontWeight(standing.isMe ? .semibold : .regular)
                    .lineLimit(1)
                if standing.isMe {
                    Text("You")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let group = standing.group {
                    Text(group)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help("In \(group). Not one of your friends yet.")
                }
            }
            .foregroundStyle(standing.total == 0 ? .secondary : .primary)

            if let live = standing.live {
                LiveBadge(live: live)
            }

            Spacer(minLength: 8)

            Text(Duration.format(minutes: standing.total))
                .monospacedDigit()
                .foregroundStyle(standing.total == 0 ? Ink.muted : Ink.secondary)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            guard standing.total > 0 else { return }
            withAnimation(reduceMotion ? Motion.reduced : Motion.snappy) {
                if expanded.contains(standing.id) {
                    expanded.remove(standing.id)
                } else {
                    expanded.insert(standing.id)
                }
            }
        }
        .help(standing.isMe ? "Right-click to change your name"
              : standing.total > 0 ? "Click to see their week" : "Nothing logged this week")
    }
}

/// A timer someone has running right now, counting up.
private struct LiveBadge: View {
    let live: Friends.Live

    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Palette.color(slot: live.colorSlot, palette: .standard))
                .frame(width: 7, height: 7)
                .opacity(dim ? 0.35 : 1)
            if let name = live.name {
                Text(name)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(Duration.clock(seconds: Int(context.date.timeIntervalSince(live.startedAt ?? context.date))))
                    .monospacedDigit()
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.vertical, 2)
        .padding(.horizontal, 8)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .layoutPriority(-1)
        .help("Timing this right now")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dim = true }
        }
    }
}

/// One person's donut and what it's made of, biggest first.
private struct Breakdown: View {
    let standing: Friends.Standing

    @State private var hoveredID: UUID?

    var body: some View {
        let slices = standing.slices
        HStack(alignment: .center, spacing: 18) {
            DonutChart(slices: slices, hoveredID: hoveredID, palette: .standard, onHover: { hoveredID = $0 })
                .frame(width: 150, height: 150)

            VStack(alignment: .leading, spacing: 5) {
                ForEach(slices.sorted { $0.minutes > $1.minutes }) { slice in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Palette.color(slot: slice.colorSlot, palette: .standard))
                            .frame(width: 9, height: 9)
                        Text(slice.name)
                            .italic(standing.namesHidden)
                            .foregroundStyle(standing.namesHidden ? .secondary : .primary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(Duration.format(minutes: slice.minutes))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .padding(.vertical, 1)
                    .padding(.horizontal, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(hoveredID == slice.id ? Color.primary.opacity(0.06) : .clear)
                    )
                    .onHover { hoveredID = $0 ? slice.id : nil }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.leading, 40)
        .padding([.trailing, .bottom], 12)
        .padding(.top, 4)
    }
}

// MARK: - The group

/// Which of your groups is on screen, and the way into another.
private struct GroupPicker: View {
    let onAdd: () -> Void

    @Environment(Friends.self) private var friends

    var body: some View {
        HStack(spacing: 10) {
            if friends.groups.count > 1 {
                let picker = Picker("Group", selection: Binding(
                    get: { friends.selectedCode ?? "" },
                    set: { friends.select($0) }
                )) {
                    ForEach(friends.groups) { Text($0.title).tag($0.code) }
                }
                .labelsHidden()
                // Past a few, the segments won't fit across the window.
                if friends.groups.count <= 4 {
                    picker.pickerStyle(.segmented)
                } else {
                    picker.pickerStyle(.menu).fixedSize()
                }
            }
            Spacer(minLength: 0)
            Button(action: onAdd) {
                Label("Add Group", systemImage: "plus")
            }
            .help("Start or join another group")
        }
    }
}

/// The group on screen: its code, its settings and the way out, on a glass panel at the
/// bottom of the window. Collapsed to one slim line, like History, as you need it seldom.
struct GroupPanel: View {
    let group: Friends.Membership

    @Environment(Friends.self) private var friends
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// TIMEPIE_SHOW_GROUP_CODE opens on it, for a test run.
    @State private var expanded = ProcessInfo.processInfo.environment["TIMEPIE_SHOW_GROUP_CODE"] != nil
    @State private var labelDraft = ""
    @State private var confirmingLeave = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                // Closing keeps what you typed, as Return would.
                if expanded { commitDrafts() }
                withAnimation(reduceMotion ? Motion.reduced : Motion.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Text("Code")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? "Hide the group code and settings" : "The group code, its name, and leaving")

            if expanded {
                settings
                    .padding([.horizontal, .bottom], 14)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .glassPanel(cornerRadius: 18)
        .onAppear { labelDraft = group.label ?? "" }
        // Someone else renamed the group: follow them, unless you're typing a name yourself.
        .onChange(of: group.label) { old, new in
            if labelDraft == (old ?? "") { labelDraft = new ?? "" }
        }
        // Leaving the screen, or this group, keeps what you typed, as Return would.
        .onDisappear(perform: commitDrafts)
        .confirmationDialog("Leave \(group.title)?", isPresented: $confirmingLeave) {
            Button("Leave Group", role: .destructive) { Task { await friends.leave() } }
        } message: {
            Text("Your weeks are removed from the group. You can join again with the code. Your friends stay on All.")
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(Friends.display(code: group.code))
                    .font(.system(size: 17, weight: .semibold, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize()
                Spacer()
                Button(copied ? "Copied" : "Copy Code") { copy(group.code) }
                if let url = friends.pageURL {
                    Button("Open in Browser") { NSWorkspace.shared.open(url) }
                        .help("The same group as a web page, for checking on your phone")
                }
            }

            LabeledContent("Group name") {
                TextField(Friends.display(code: group.code), text: $labelDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 180)
                    .onSubmit { friends.setLabel(group: group.code, to: labelDraft) }
            }
            .help("Everyone in the group sees this name")

            Toggle("Hide my activity names in this group", isOn: Binding(
                get: { group.hideNames },
                set: { friends.setHideNames($0, group: group.code) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .help("The group still sees your total and the coloured slices, but not what they're called")

            HStack {
                Text("Right-click yourself in the list to change your name here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Leave Group", role: .destructive) { confirmingLeave = true }
            }
        }
    }

    private func commitDrafts() {
        friends.setLabel(group: group.code, to: labelDraft)
    }

    private func copy(_ code: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Friends.display(code: code), forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

/// Start a group, or join one with a code: the first, or one more.
private struct JoinGroupCard: View {
    let onDone: () -> Void
    /// Back to the group on screen. Nil when there isn't one.
    let onCancel: (() -> Void)?

    @Environment(Friends.self) private var friends

    @State private var name = ""
    @State private var code = ""

    private var hasName: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.2.fill")
                .font(.system(size: 34))
                .foregroundStyle(.tint)
                .symbolRenderingMode(.hierarchical)

            VStack(spacing: 6) {
                Text("Start or join a group")
                    .font(.title3.weight(.semibold))
                Text("Start a group and invite your friends, or join theirs with its code. Only weekly totals are shared, never the individual entries.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LabeledContent("Your name") {
                TextField("Shown to the group", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 200)
            }
            .frame(maxWidth: 300)

            Button {
                Task { if await friends.startGroup(name: name) { onDone() } }
            } label: {
                Text("Start a Group").frame(minWidth: 140)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!hasName || friends.isWorking)

            HStack(spacing: 10) {
                Rectangle().fill(.quaternary).frame(height: 1)
                Text("or join one").font(.caption).foregroundStyle(.secondary).fixedSize()
                Rectangle().fill(.quaternary).frame(height: 1)
            }
            .frame(maxWidth: 300)

            HStack(spacing: 8) {
                TextField("Group code", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .frame(maxWidth: 140)
                    .onSubmit(join)
                Button("Join", action: join)
                    .disabled(!hasName || code.isEmpty || friends.isWorking)
            }

            if friends.isWorking {
                ProgressView().controlSize(.small)
            }

            if let onCancel {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quinary))
        // The name you go by with your friends, if you have any.
        .onAppear { name = defaultName(friends) }
    }

    private func join() {
        guard hasName, !code.isEmpty else { return }
        Task { if await friends.join(code: code, name: name) { onDone() } }
    }
}

/// The name you go by with your friends, or else your first name.
@MainActor
private func defaultName(_ friends: Friends) -> String {
    friends.me?.name ?? friends.groups.last?.name
        ?? NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
}

/// Asks one of your friends into the group, from the + menu.
private struct InviteMenu: View {
    let group: Friends.Membership

    @Environment(Friends.self) private var friends

    var body: some View {
        let candidates = friends.invitable(to: group.code)
        Menu("Invite to \(group.title)") {
            ForEach(candidates) { friend in
                Button(friend.name) { Task { await friends.invite(friend.id, to: group.code) } }
            }
            if candidates.isEmpty {
                // Friends are only those on All without a group's name beside them.
                Text(friends.friendList.isEmpty
                     ? "No friends yet. People from your groups become friends once they update TimePie."
                     : "All your friends are in this group already.")
            }
        }
    }
}

// MARK: - You and your friends

/// The first time here: two ways in.
private struct WelcomeCard: View {
    @Binding var adding: FriendsView.Adding?

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.2.fill")
                .font(.system(size: 34))
                .foregroundStyle(.tint)
                .symbolRenderingMode(.hierarchical)
            VStack(spacing: 6) {
                Text("Compare weeks with friends")
                    .font(.title3.weight(.semibold))
                Text("Add friends one by one to see them all on All, or start a group for a team or a club. Only weekly totals are shared, never the individual entries.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button { adding = .friend } label: { Text("Add a Friend").frame(minWidth: 120) }
                    .buttonStyle(.borderedProminent)
                Button { adding = .group } label: { Text("Start or Join a Group").frame(minWidth: 120) }
            }
            .controlSize(.large)
        }
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quinary))
    }
}

/// Send your friend code, or enter a friend's.
private struct AddFriendCard: View {
    let onDone: () -> Void

    @Environment(Friends.self) private var friends

    @State private var name = ""
    @State private var myCode: String?
    @State private var code = ""
    @State private var copied = false

    private var hasName: Bool { friends.me != nil || !name.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Text("Add a friend")
                    .font(.title3.weight(.semibold))
                Text("Send your friend code to a friend, or enter theirs. Each code works once, for a week.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if friends.me == nil {
                LabeledContent("Your name") {
                    TextField("Shown to your friends", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 200)
                }
                .frame(maxWidth: 300)
            }

            if let myCode {
                HStack(spacing: 12) {
                    Text(Friends.display(code: myCode))
                        .font(.system(size: 20, weight: .semibold, design: .monospaced))
                        .textSelection(.enabled)
                    Button(copied ? "Copied" : "Copy Code") { copy(myCode) }
                }
            } else {
                Button {
                    Task { myCode = await friends.makeFriendCode(name: name) }
                } label: {
                    Text("Make My Friend Code").frame(minWidth: 160)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!hasName || friends.isWorking)
            }

            HStack(spacing: 10) {
                Rectangle().fill(.quaternary).frame(height: 1)
                Text("or enter theirs").font(.caption).foregroundStyle(.secondary).fixedSize()
                Rectangle().fill(.quaternary).frame(height: 1)
            }
            .frame(maxWidth: 300)

            HStack(spacing: 8) {
                TextField("Friend code", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .frame(maxWidth: 140)
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(!hasName || code.isEmpty || friends.isWorking)
            }

            if friends.isWorking {
                ProgressView().controlSize(.small)
            }

            Button(myCode == nil ? "Cancel" : "Done", action: onDone)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.quinary))
        .onAppear { name = defaultName(friends) }
    }

    private func add() {
        guard hasName, !code.isEmpty else { return }
        Task {
            guard await friends.addFriend(code: code, name: name) else { return }
            friends.select(nil)
            onDone()
        }
    }

    private func copy(_ code: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Friends.display(code: code), forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}
