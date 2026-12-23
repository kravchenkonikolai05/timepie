import Foundation
import Observation

/// The one running timer, shared by the window and the dot at the screen's edge.
/// Nothing is logged until it stops, but the timer itself is remembered, so quitting or
/// a crash picks it back up still running.
@MainActor
@Observable
final class RunningClock {
    struct Running: Codable, Equatable {
        let activityID: UUID
        let startedAt: Date
    }

    private(set) var running: Running? {
        didSet { persist() }
    }

    @ObservationIgnored private let store: Store
    private static let key = "runningTimer"

    init(store: Store) {
        self.store = store
        if let data = UserDefaults.standard.data(forKey: Self.key) {
            running = try? JSONDecoder().decode(Running.self, from: data)
        }
        // A remembered timer whose activity has since gone is dropped, not resumed.
        if let id = running?.activityID, !exists(id) { drop() }
    }

    /// One timer at a time: starting a new one logs and closes the old.
    func toggle(_ id: UUID) {
        let wasRunning = running?.activityID == id
        stop()
        if !wasRunning { running = Running(activityID: id, startedAt: Date()) }
    }

    /// Stops the timer and logs what it ran.
    func stop() {
        guard let timer = running else { return }
        running = nil
        guard exists(timer.activityID) else { return }
        store.logSession(timer.activityID, from: timer.startedAt, to: Date())
    }

    /// Lets the timer go without logging it, for when its activity is deleted.
    func drop() { running = nil }

    func elapsedSeconds(for id: UUID, at now: Date) -> Int {
        guard let timer = running, timer.activityID == id else { return 0 }
        return max(0, Int(now.timeIntervalSince(timer.startedAt)))
    }

    /// The running timer as the group sees it.
    var shared: Friends.MyTimer? {
        guard let timer = running,
              let activity = store.activities.first(where: { $0.id == timer.activityID }) else { return nil }
        return Friends.MyTimer(name: activity.name, colorSlot: activity.colorSlot, startedAt: timer.startedAt)
    }

    private func exists(_ id: UUID) -> Bool {
        store.activities.contains { $0.id == id }
    }

    private func persist() {
        if let running, let data = try? JSONEncoder().encode(running) {
            UserDefaults.standard.set(data, forKey: Self.key)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.key)
        }
    }
}
