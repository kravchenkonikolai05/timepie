import Foundation
import Observation

/// Comparing weeks with your friends, all of them at once, and in groups.
///
/// Nothing leaves the computer until you add a friend or start or join a group. From then
/// on, every change pushes a summary of your last twelve weeks to your friends and to each
/// group you're in — a total and the slices, with the activity names left out if you'd
/// rather — and never the entries themselves. The server replaces your summary whole on
/// each push, so it can't drift from here.
///
/// Who you are to your friends, which groups you're in, and for each the id and secret
/// token that let only this app change your row, sit beside the data file in friends.json.
@MainActor
@Observable
final class Friends {
    /// One group you're in, and how you appear in it.
    struct Membership: Codable, Equatable, Identifiable {
        var code: String
        var memberID: UUID
        var token: String
        var name: String
        var hideNames: Bool = false
        /// The group's name, shared by everyone in it, as last heard from the server.
        var label: String?
        /// Whether `label` has been to the server. Not so for one named in 1.4.0, when names
        /// stayed on this computer.
        var labelShared: Bool?

        var id: String { code }
        var title: String {
            let trimmed = label?.trimmingCharacters(in: .whitespaces) ?? ""
            return trimmed.isEmpty ? Friends.display(code: code) : trimmed
        }
    }

    /// You, the same to all your friends and groups. Made the first time you add a friend
    /// or enter a group, or on the first launch of 2.9.0 if you were in groups already.
    struct Person: Codable, Equatable {
        var id: UUID
        var token: String
        var name: String
        /// Keeps your activity names from your friends. Groups have their own setting.
        var hideNames: Bool = false
        /// Whether everyone you shared a group with has been made a friend. Done once,
        /// when 2.9.0 first runs; from then on friends and groups are separate.
        var connected: Bool = true
    }

    /// A friend asking you into one of their groups.
    struct Invite: Decodable, Equatable, Identifiable {
        var code: String
        var name: String?
        var from: String?

        var id: String { code }
        var title: String {
            let trimmed = name?.trimmingCharacters(in: .whitespaces) ?? ""
            return trimmed.isEmpty ? Friends.display(code: code) : trimmed
        }
    }

    /// friends.json. Before there could be several groups it held one Membership alone,
    /// and before 2.9.0 it had no `me`.
    private struct SavedFile: Codable {
        var groups: [Membership]
        var selected: String?
        var me: Person?
    }

    struct SliceSummary: Codable, Equatable {
        /// Nil when its owner keeps their activity names to themselves.
        var name: String?
        var minutes: Int
        var colorSlot: Int
    }

    /// One person's week. `week` is their own Monday, as a calendar date.
    struct WeekSummary: Codable, Equatable {
        var week: String
        var total: Int
        var slices: [SliceSummary]
    }

    struct Member: Codable, Identifiable, Equatable {
        var id: String
        /// The person behind a group's row. Nil for apps from before 2.9.0, and for a friend,
        /// whose `id` is already their person id.
        var person: String?
        var name: String
        var weeks: [WeekSummary]
        var live: Live?
    }

    /// A timer someone has running right now.
    struct Live: Codable, Equatable {
        /// Nil when its owner keeps their activity names to themselves.
        var name: String?
        var colorSlot: Int
        /// How long it had run when the server answered, by the server's clock.
        var seconds: Int
        /// When it started on this computer's clock. Filled in on arrival, so the clocks
        /// never have to agree.
        var startedAt: Date?
    }

    /// The timer running in this app, if any.
    struct MyTimer: Equatable {
        var name: String
        var colorSlot: Int
        var startedAt: Date
    }

    static let server = URL(string: ProcessInfo.processInfo.environment["TIMEPIE_SERVER"]
                            ?? "https://timepie-friends.timepie.workers.dev")!
    private static let weeksShared = 12
    /// How often a running timer tells the groups it's still going. The server forgets one
    /// it hasn't heard from in a while, so a timer that dies with its app doesn't linger.
    private static let liveHeartbeat: Swift.Duration = .seconds(60)

    /// In the order of the tabs, which you can change.
    private(set) var groups: [Membership] = []
    /// The group on screen. Nil for All, everyone you're friends with.
    private(set) var selectedCode: String?
    private(set) var me: Person?
    /// Your friends' weeks, as the server last said.
    private(set) var friendList: [Member] = []
    private(set) var invites: [Invite] = []
    private var membersByGroup: [String: [Member]] = [:]
    /// The last thing that went wrong, worded for the person reading it.
    private(set) var problem: String?
    private(set) var isWorking = false
    /// What this app would send right now, names and all. Your own row is drawn from
    /// this rather than the server's copy, so it's never a push behind.
    private(set) var mine: [WeekSummary] = []
    /// The timer running here, shown on your own row and sent to each group.
    private(set) var myTimer: MyTimer?

    private let fileURL: URL
    private var pushTask: Task<Void, Never>?
    /// Groups still owed the latest summary.
    private var pushPending: Set<String> = []
    /// Groups you renamed that the server hasn't heard about yet.
    private var namePending: Set<String> = []
    private var liveTask: Task<Void, Never>?

    /// Stands in for a group code in `pushPending`: what your friends see. Codes are upper
    /// case, so it can't clash.
    private static let meKey = "me"

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Store.defaultFileURL()
            .deletingLastPathComponent()
            .appendingPathComponent("friends.json")
        if let data = try? Data(contentsOf: self.fileURL) {
            if let saved = try? JSONDecoder().decode(SavedFile.self, from: data) {
                groups = saved.groups
                me = saved.me
                // Coming from before 2.9.0, open on All, where everyone now is.
                selectedCode = saved.me == nil ? nil : saved.selected
            } else if let one = try? JSONDecoder().decode(Membership.self, from: data) {
                groups = [one]
            }
        }
        if current == nil { selectedCode = nil }
        // In groups from before 2.9.0: become a person, and friends with everyone in them.
        // The global board, if you were on it, is gone with this file's old shape.
        if me == nil, let latest = groups.last {
            me = Person(id: UUID(), token: Friends.makeToken(), name: latest.name, connected: false)
            save()
        }
    }

    var current: Membership? {
        groups.first { $0.code == selectedCode }
    }

    /// Everyone in the group on screen, as the server last said.
    var members: [Member] {
        selectedCode.flatMap { membersByGroup[$0] } ?? []
    }

    /// "ABCDEF" reads as "ABC-DEF".
    nonisolated static func display(code: String) -> String {
        code.count == 6 ? "\(code.prefix(3))-\(code.suffix(3))" : code
    }

    var pageURL: URL? {
        current.map { Friends.server.appendingPathComponent("g/\($0.code)") }
    }

    /// Nil for All.
    func select(_ code: String?) {
        guard code != selectedCode, code == nil || groups.contains(where: { $0.code == code }) else { return }
        selectedCode = code
        problem = nil
        save()
        Task { await refresh() }
    }

    /// Moves a group's tab to where another one is, or to the end.
    func move(group code: String, to target: String?) {
        guard code != target, let from = groups.firstIndex(where: { $0.code == code }) else { return }
        let group = groups.remove(at: from)
        let to = target.flatMap { t in groups.firstIndex { $0.code == t } } ?? groups.endIndex
        // Dropped on a tab further right, it goes after that tab.
        groups.insert(group, at: to >= from && to < groups.endIndex ? to + 1 : to)
        save()
    }

    // MARK: - You and your friends

    /// Makes you a person for your friends, if you aren't one yet.
    private func becomeMe(name: String) {
        guard me == nil else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        me = Person(id: UUID(), token: Friends.makeToken(), name: trimmed.isEmpty ? "Me" : trimmed)
        save()
        // The groups you're in learn who you are on their next push.
        schedulePush(to: [Friends.meKey] + groups.map(\.code), after: 0)
    }

    /// A code for a friend to enter, good for a week. A new one replaces the last.
    func makeFriendCode(name: String) async -> String? {
        var code: String?
        await run {
            self.becomeMe(name: name)
            try await self.pushMe()
            let made: [String: String] = try await self.meRequest("POST", "codes")
            code = made["code"]
        }
        return code
    }

    /// True once you're friends.
    @discardableResult
    func addFriend(code raw: String, name: String) async -> Bool {
        let code = raw.uppercased().filter { $0.isLetter || $0.isNumber }
        guard code.count == 6 else {
            problem = "A friend code is six letters and numbers, like ABC-DEF."
            return false
        }
        return await run {
            self.becomeMe(name: name)
            try await self.pushMe()
            let _: Ignored = try await self.meRequest("POST", "friends", body: ["code": code])
            try await self.fetchFriends()
        }
    }

    func removeFriend(_ id: String) async {
        await run {
            let _: Ignored = try await self.meRequest("DELETE", "friends/\(id)")
            self.friendList.removeAll { $0.id == id }
        }
    }

    func setMyName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard var changed = me, !trimmed.isEmpty, trimmed != changed.name else { return }
        changed.name = trimmed
        me = changed
        save()
        schedulePush(to: [Friends.meKey], after: 0)
    }

    func setMyHideNames(_ hide: Bool) {
        guard var changed = me, changed.hideNames != hide else { return }
        changed.hideNames = hide
        me = changed
        save()
        schedulePush(to: [Friends.meKey], after: 0)
        if myTimer != nil { Task { await sendLive(to: [Friends.meKey]) } }
    }

    /// Your friends who aren't in the group yet.
    func invitable(to code: String) -> [Member] {
        let inside = Set((membersByGroup[code] ?? []).compactMap(\.person))
        return friendList.filter { !inside.contains($0.id) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// True once the invite is on its way to them.
    @discardableResult
    func invite(_ friend: String, to code: String) async -> Bool {
        await run {
            let _: Ignored = try await self.meRequest("POST", "invites", body: ["group": code, "to": friend])
        }
    }

    /// True once you're in the group.
    @discardableResult
    func accept(_ invite: Invite) async -> Bool {
        let joined = await join(code: invite.code, name: me?.name ?? groups.last?.name ?? "")
        if joined { invites.removeAll { $0.code == invite.code } }
        return joined
    }

    func decline(_ invite: Invite) async {
        invites.removeAll { $0.code == invite.code }
        _ = try? await meRequest("DELETE", "invites/\(invite.code)") as Ignored
    }

    // MARK: - Joining and leaving

    /// True once you're in the new group.
    @discardableResult
    func startGroup(name: String) async -> Bool {
        await run {
            let created: [String: String] = try await self.request("POST", "api/groups")
            guard let code = created["code"] else { throw Problem("The server didn't send a code.") }
            try await self.enter(code: code, name: name)
        }
    }

    /// True once you're in the group, including when you already were.
    @discardableResult
    func join(code raw: String, name: String) async -> Bool {
        let code = raw.uppercased().filter { $0.isLetter || $0.isNumber }
        guard code.count == 6 else {
            problem = "A group code is six letters and numbers, like ABC-DEF."
            return false
        }
        if groups.contains(where: { $0.code == code }) {
            select(code)
            return true
        }
        return await run {
            // Fetched first, so a mistyped code fails here rather than on the first push.
            let group: GroupResponse = try await self.request("GET", "api/groups/\(code)")
            self.membersByGroup[code] = group.members
            try await self.enter(code: code, name: name)
        }
    }

    private func enter(code: String, name: String) async throws {
        becomeMe(name: name)
        try await pushMe()
        groups.append(Membership(code: code, memberID: UUID(), token: Friends.makeToken(),
                                 name: name.trimmingCharacters(in: .whitespaces)))
        selectedCode = code
        save()
        try await push(code)
        if myTimer != nil { await sendLive(to: [code]) }
        try await fetch(code)
    }

    /// Leaves the group on screen; the next one takes its place.
    func leave() async {
        guard let group = current else { return }
        // Even if the server can't be reached, this app stops sharing.
        _ = try? await request(
            "DELETE", "api/groups/\(group.code)/members/\(group.memberID.uuidString)",
            token: group.token) as Ignored
        forget(group.code)
        problem = nil
    }

    func rename(group code: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        update(code) { $0.name = trimmed.isEmpty ? $0.name : trimmed }
    }

    /// Names the group for everyone in it. An empty name goes back to showing the code.
    func setLabel(group code: String, to label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespaces)
        guard let i = groups.firstIndex(where: { $0.code == code }),
              trimmed != (groups[i].label ?? "") else { return }
        groups[i].label = trimmed.isEmpty ? nil : trimmed
        save()
        namePending.insert(code)
        Task { await run { try await self.sendPendingNames() } }
    }

    func setHideNames(_ hide: Bool, group code: String) {
        update(code) { $0.hideNames = hide }
        if myTimer != nil { Task { await sendLive(to: [code]) } }
    }

    /// Changes what a group sees of you, and tells it.
    private func update(_ code: String, _ change: (inout Membership) -> Void) {
        guard let i = groups.firstIndex(where: { $0.code == code }) else { return }
        var group = groups[i]
        change(&group)
        guard group != groups[i] else { return }
        groups[i] = group
        save()
        schedulePush(to: [code], after: 0)
    }

    /// Drops a group from this app, whether you left it or it's gone from the server.
    private func forget(_ code: String) {
        groups.removeAll { $0.code == code }
        membersByGroup[code] = nil
        pushPending.remove(code)
        namePending.remove(code)
        if selectedCode == code { selectedCode = nil }
        save()
    }

    // MARK: - Keeping in step

    /// Called whenever the data changes. Pushes are gathered up for a moment, so a run of
    /// quick clicks sends one request rather than a dozen.
    func storeChanged(_ store: Store, after delay: Double = 2, force: Bool = false) {
        let summaries = Friends.summaries(of: store)
        // Reordering or folding a folder changes nothing anyone else can see.
        guard force || summaries != mine else { return }
        mine = summaries
        schedulePush(to: groups.map(\.code) + (me == nil ? [] : [Friends.meKey]), after: delay)
    }

    private func schedulePush(to codes: [String], after delay: Double) {
        pushPending.formUnion(codes)
        guard !pushPending.isEmpty else { return }
        pushTask?.cancel()
        pushTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await run { try await self.pushPendingGroups() }
        }
    }

    /// Starts or stops showing your running timer to every group. While it runs it's re-sent
    /// every so often; stopping it is sent at once. Nothing here goes through `problem`:
    /// a missed beat is made up by the next one.
    func setTimer(_ timer: MyTimer?) {
        guard timer != myTimer else { return }
        myTimer = timer
        // Waits out the one before, so a beat still in flight can't land after a stop.
        let previous = liveTask
        previous?.cancel()
        liveTask = Task {
            await previous?.value
            while !Task.isCancelled {
                await sendLive(to: [Friends.meKey] + groups.map(\.code))
                guard myTimer != nil else { return }
                try? await Task.sleep(for: Friends.liveHeartbeat)
            }
        }
    }

    private func sendLive(to codes: [String]) async {
        for code in codes {
            if code == Friends.meKey {
                guard let me else { continue }
                let live = myTimer.map {
                    Live(name: me.hideNames ? nil : $0.name, colorSlot: Palette.shared(slot: $0.colorSlot),
                         seconds: max(0, Int(Date().timeIntervalSince($0.startedAt))))
                }
                _ = try? await meRequest("PUT", "live", body: LiveBody(live: live)) as Ignored
                continue
            }
            guard let group = groups.first(where: { $0.code == code }) else { continue }
            let live = myTimer.map {
                Live(name: group.hideNames ? nil : $0.name, colorSlot: Palette.shared(slot: $0.colorSlot),
                     seconds: max(0, Int(Date().timeIntervalSince($0.startedAt))))
            }
            _ = try? await request(
                "PUT", "api/groups/\(code)/members/\(group.memberID.uuidString)/live",
                body: LiveBody(live: live), token: group.token) as Ignored
        }
    }

    /// Fetches your friends and every group's weeks and name, the one on screen first, and
    /// sends anything an earlier attempt didn't get through.
    func refresh() async {
        guard me != nil || !groups.isEmpty else { return }
        await run {
            // One unreachable group shouldn't keep the others stale.
            var firstProblem: Error?
            func attempt(_ work: () async throws -> Void) async {
                do { try await work() } catch { firstProblem = firstProblem ?? error }
            }
            await attempt { try await self.pushPendingGroups() }
            await attempt { try await self.connectGroupmates() }
            if self.selectedCode == nil { await attempt { try await self.fetchFriends() } }
            let current = self.selectedCode.map { [$0] } ?? []
            for code in current + self.groups.map(\.code).filter({ $0 != self.selectedCode }) {
                await attempt { try await self.fetch(code) }
            }
            if self.selectedCode != nil { await attempt { try await self.fetchFriends() } }
            // After fetching, so a name from 1.4.0 found just now goes up straight away.
            await attempt { try await self.sendPendingNames() }
            if let firstProblem { throw firstProblem }
        }
    }

    /// Tries every group still owed a push, then reports the first thing that failed.
    private func pushPendingGroups() async throws {
        var firstProblem: Error?
        // You first, so the groups' rows can say who you are.
        let codes = pushPending.sorted { a, b in a == Friends.meKey || (b != Friends.meKey && a < b) }
        for code in codes {
            do { try await push(code) } catch { firstProblem = firstProblem ?? error }
        }
        if let firstProblem { throw firstProblem }
    }

    private func push(_ code: String) async throws {
        if code == Friends.meKey { return try await pushMe() }
        guard let group = groups.first(where: { $0.code == code }) else {
            pushPending.remove(code)
            return
        }
        pushPending.insert(code)
        let weeks = group.hideNames ? Friends.hidingNames(mine) : mine
        do {
            let _: Ignored = try await request(
                "PUT", "api/groups/\(code)/members/\(group.memberID.uuidString)",
                body: PushBody(name: group.name, weeks: weeks, person: me?.id.uuidString,
                               personToken: me?.token),
                token: group.token)
        } catch let problem as Problem where problem.status == 404 {
            forget(code)
            throw Problem("\(group.title) no longer exists.")
        }
        pushPending.remove(code)
    }

    private func sendPendingNames() async throws {
        var firstProblem: Error?
        for code in namePending.sorted() {
            guard let group = groups.first(where: { $0.code == code }) else {
                namePending.remove(code)
                continue
            }
            do {
                let _: Ignored = try await request("PUT", "api/groups/\(code)",
                                                   body: ["name": group.label ?? ""], token: group.token)
                namePending.remove(code)
                if let i = groups.firstIndex(where: { $0.code == code }) {
                    groups[i].labelShared = true
                    save()
                }
            } catch {
                firstProblem = firstProblem ?? error
            }
        }
        if let firstProblem { throw firstProblem }
    }

    private func fetch(_ code: String) async throws {
        guard let group = groups.first(where: { $0.code == code }) else { return }
        do {
            let response: GroupResponse = try await request("GET", "api/groups/\(group.code)")
            let now = Date()
            membersByGroup[group.code] = response.members.map { member in
                var member = member
                if let seconds = member.live?.seconds {
                    member.live?.startedAt = now.addingTimeInterval(-Double(seconds))
                }
                return member
            }
            // A rename still on its way here wins over the name it's replacing.
            guard !namePending.contains(code), let i = groups.firstIndex(where: { $0.code == code }) else { return }
            if response.name == nil, groups[i].label != nil, groups[i].labelShared != true {
                // Named back when names stayed on this computer: share it now.
                namePending.insert(code)
            } else if groups[i].label != response.name || groups[i].labelShared != true {
                groups[i].label = response.name
                groups[i].labelShared = true
                save()
            }
        } catch let problem as Problem where problem.status == 404 {
            // The group is gone from the server; nothing to stay in.
            forget(group.code)
            throw Problem("\(group.title) no longer exists.")
        }
    }

    private func pushMe() async throws {
        guard let me else {
            pushPending.remove(Friends.meKey)
            return
        }
        pushPending.insert(Friends.meKey)
        let weeks = me.hideNames ? Friends.hidingNames(mine) : mine
        let _: Ignored = try await meRequest("PUT", nil, body: PushBody(name: me.name, weeks: weeks))
        pushPending.remove(Friends.meKey)
    }

    private func fetchFriends() async throws {
        guard me != nil else { return }
        let response: FriendsResponse = try await meRequest("GET", "friends")
        friendList = Friends.startingTimers(response.friends)
        invites = response.invites
    }

    /// The once-only move from 2.8: everyone you share a group with becomes a friend.
    /// The groups must know who you are first, so they're pushed before.
    private func connectGroupmates() async throws {
        guard var changed = me, !changed.connected else { return }
        try await pushMe()
        for group in groups { try await push(group.code) }
        let _: Ignored = try await meRequest("POST", "connect")
        changed.connected = true
        me = changed
        save()
    }

    /// Running timers count up from when they started on this computer's clock, so the
    /// clocks never have to agree.
    private static func startingTimers(_ members: [Member]) -> [Member] {
        let now = Date()
        return members.map { member in
            var member = member
            if let seconds = member.live?.seconds {
                member.live?.startedAt = now.addingTimeInterval(-Double(seconds))
            }
            return member
        }
    }

    /// Everyone in the group on screen for one week, highest total first. Your own row
    /// uses what's on this computer, and is there even before the first push lands.
    func standings(week: Date) -> [Standing] {
        let key = DayStamp.string(from: WeekMath.weekStart(for: week))
        let mine = current?.memberID.uuidString
        var rows = members.filter { $0.id != mine }.map {
            Standing(id: $0.id, name: $0.name, isMe: false,
                     week: $0.weeks.first { $0.week == key }, live: $0.live)
        }
        if let group = current {
            rows.append(myStanding(name: group.name, hideNames: group.hideNames, id: group.memberID, week: key))
        }
        return Friends.ranked(rows)
    }

    /// All your friends for one week, highest total first, and you.
    ///
    /// People in your groups who aren't your friends are here too, with the group they're
    /// from. Those whose app is from before 2.9.0 have no person id: someone in two groups
    /// is in each as a different row, and the same weeks to the minute tell it's one person.
    func everyone(week: Date) -> [Standing] {
        let key = DayStamp.string(from: WeekMath.weekStart(for: week))
        var rows = friendList.map {
            Standing(id: $0.id, name: $0.name, isMe: false,
                     week: $0.weeks.first { $0.week == key }, live: $0.live, isFriend: true)
        }
        let myRows = Set(groups.map(\.memberID.uuidString))
        // Friends and you are here already, by person id.
        var seen = Set(friendList.map(\.id))
        if let me { seen.insert(me.id.uuidString) }
        for group in groups {
            let members = membersByGroup[group.code] ?? []
            // Someone who updated past 2.9.0 got a new row in the group; their old one
            // stays behind with old weeks, under the same name.
            let updated = Set(members.filter { $0.person != nil }.map { $0.name.lowercased() })
            for member in members
            where !myRows.contains(member.id)
                && (member.person != nil || !updated.contains(member.name.lowercased()))
                && seen.insert(member.person ?? Friends.fingerprint(member)).inserted {
                rows.append(Standing(id: member.id, name: member.name, isMe: false,
                                     week: member.weeks.first { $0.week == key }, live: member.live,
                                     group: group.title))
            }
        }
        if let me {
            rows.append(myStanding(name: me.name, hideNames: me.hideNames, id: me.id, week: key))
        }
        return Friends.ranked(rows)
    }

    /// The same person in two groups: their weeks, totals and slices to the minute. Names
    /// can differ from group to group, so they only count with nothing logged.
    private static func fingerprint(_ member: Member) -> String {
        guard !member.weeks.isEmpty else { return "name:" + member.name.lowercased() }
        return member.weeks.map { week in
            "\(week.week)=\(week.total):" + week.slices.map { "\($0.minutes)" }.sorted().joined(separator: ",")
        }.sorted().joined(separator: ";")
    }

    private func myStanding(name: String, hideNames: Bool, id: UUID, week key: String) -> Standing {
        let weeks = hideNames ? Friends.hidingNames(mine) : mine
        let live = myTimer.map {
            Live(name: hideNames ? nil : $0.name, colorSlot: Palette.shared(slot: $0.colorSlot),
                 seconds: 0, startedAt: $0.startedAt)
        }
        return Standing(id: id.uuidString, name: name, isMe: true, week: weeks.first { $0.week == key }, live: live)
    }

    private static func ranked(_ rows: [Standing]) -> [Standing] {
        var rows = rows
        rows.sort {
            $0.total != $1.total ? $0.total > $1.total
                : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        // Equal totals share a place; nobody places with nothing logged.
        var place = 0
        for i in rows.indices {
            if i == 0 || rows[i].total != rows[i - 1].total { place = i + 1 }
            rows[i].place = rows[i].total > 0 ? place : nil
        }
        return rows
    }

    struct Standing: Identifiable {
        let id: String
        let name: String
        let isMe: Bool
        let week: WeekSummary?
        let live: Live?
        /// On All: a friend you can remove, rather than someone from a group.
        var isFriend = false
        /// On All: the group someone not yet a friend is from.
        var group: String?
        var place: Int?

        var total: Int { week?.total ?? 0 }
        var namesHidden: Bool { week?.slices.contains { $0.name == nil } ?? false }

        /// Ready for the donut. The ids only need to be stable within one person's week.
        var slices: [Slice] {
            (week?.slices ?? []).enumerated().map { i, s in
                Slice(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", i))!,
                      name: s.name ?? "Hidden", minutes: s.minutes, colorSlot: s.colorSlot)
            }
        }
    }

    // MARK: - Summaries

    static func summaries(of store: Store) -> [WeekSummary] {
        let thisWeek = WeekMath.weekStart(for: Date())
        return (0..<weeksShared).compactMap { back in
            let start = WeekMath.addWeeks(-back, to: thisWeek)
            let end = WeekMath.weekEnd(for: start)
            let total = store.totalMinutes(from: start, to: end)
            guard total > 0 else { return nil }
            let slices = store.activities(forWeek: start).compactMap { activity -> SliceSummary? in
                let minutes = store.minutes(activityID: activity.id, from: start, to: end)
                guard minutes > 0 else { return nil }
                return SliceSummary(name: activity.name, minutes: minutes,
                                    colorSlot: Palette.shared(slot: activity.colorSlot))
            }
            return WeekSummary(week: DayStamp.string(from: start), total: total, slices: slices)
        }
    }

    /// The same weeks for a group you keep your activity names from.
    static func hidingNames(_ weeks: [WeekSummary]) -> [WeekSummary] {
        weeks.map { week in
            var week = week
            week.slices = week.slices.map { SliceSummary(name: nil, minutes: $0.minutes, colorSlot: $0.colorSlot) }
            return week
        }
    }

    // MARK: - Plumbing

    private func save() {
        if groups.isEmpty && me == nil {
            try? FileManager.default.removeItem(at: fileURL)
        } else if let data = try? JSONEncoder().encode(SavedFile(groups: groups, selected: selectedCode, me: me)) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private static func makeToken() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    /// Runs one piece of network work, turning whatever goes wrong into `problem`.
    /// True when it all went through.
    @discardableResult
    private func run(_ work: @escaping () async throws -> Void) async -> Bool {
        isWorking = true
        defer { isWorking = false }
        do {
            try await work()
            problem = nil
            return true
        } catch is CancellationError {
        } catch let p as Problem {
            problem = p.message
        } catch let e as URLError where e.code == .cancelled {
        } catch {
            problem = "Can't reach the TimePie server. Check your internet connection."
        }
        return false
    }

    private func request<T: Decodable>(_ method: String, _ path: String,
                                       body: (any Encodable)? = nil,
                                       token: String? = nil,
                                       query: [URLQueryItem] = []) async throws -> T {
        var url = Friends.server.appendingPathComponent(path)
        if !query.isEmpty { url.append(queryItems: query) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 15
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw Problem(message ?? "The server said no (\(status)).", status: status)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// A request about you, with your token. A nil path is you yourself.
    private func meRequest<T: Decodable>(_ method: String, _ path: String?,
                                         body: (any Encodable)? = nil) async throws -> T {
        guard let me else { throw Problem("Add a friend first.") }
        let base = "api/people/\(me.id.uuidString)"
        return try await request(method, path.map { "\(base)/\($0)" } ?? base, body: body, token: me.token)
    }

    private struct GroupResponse: Decodable {
        var name: String?
        var members: [Member]
    }

    private struct FriendsResponse: Decodable {
        var friends: [Member]
        var invites: [Invite]
    }

    private struct PushBody: Encodable {
        var name: String
        var weeks: [WeekSummary]
        /// Who you are, for groups to tell your friends. The token proves it.
        var person: String?
        var personToken: String?
    }

    private struct LiveBody: Encodable {
        var live: Live?

        // Encoded by hand so a stopped timer goes out as an explicit null, and the start
        // time on this computer's clock stays here.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            if let live {
                var inner = c.nestedContainer(keyedBy: LiveKeys.self, forKey: .live)
                try inner.encode(live.name, forKey: .name)
                try inner.encode(live.colorSlot, forKey: .colorSlot)
                try inner.encode(live.seconds, forKey: .seconds)
            } else {
                try c.encodeNil(forKey: .live)
            }
        }
        private enum CodingKeys: String, CodingKey { case live }
        private enum LiveKeys: String, CodingKey { case name, colorSlot, seconds }
    }

    /// A response whose body doesn't matter.
    private struct Ignored: Codable {}

    private struct Problem: Error {
        let message: String
        var status = 0
        init(_ message: String, status: Int = 0) {
            self.message = message
            self.status = status
        }
    }
}
