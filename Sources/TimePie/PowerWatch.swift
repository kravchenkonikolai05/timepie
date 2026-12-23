import AppKit

/// Stops a running timer when the Mac goes to sleep or shuts down, so the time it's off
/// doesn't count. It logs what ran until then. Watched here rather than in the window,
/// because the timer keeps running with the window closed. A setting can turn this off.
@MainActor
final class PowerWatch {
    private let clock: RunningClock
    private var observers: [NSObjectProtocol] = []

    init(clock: RunningClock) {
        self.clock = clock
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.willPowerOffNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, Settings.stopsTimerOnSleep else { return }
                    self.clock.stop()
                }
            })
        }
    }
}
