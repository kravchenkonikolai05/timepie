import SwiftUI

@main
struct TimePieApp: App {
    @State private var store: Store
    @State private var friends: Friends
    @State private var clock: RunningClock
    @State private var updates = Updates()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let power: PowerWatch
    private let edgeDot: EdgeDot

    static let mainWindow = "main"

    init() {
        let store = Store()
        _store = State(initialValue: store)
        let friends = Friends()
        _friends = State(initialValue: friends)
        let clock = RunningClock(store: store)
        _clock = State(initialValue: clock)
        power = PowerWatch(clock: clock)
        edgeDot = EdgeDot(store: store, clock: clock, friends: friends)
    }

    var body: some Scene {
        WindowGroup("TimePie", id: Self.mainWindow) {
            ContentView()
                .environment(store)
                .environment(friends)
                .environment(clock)
                .environment(updates)
                .task { await updates.watch() }
                .background(FullScreenBlocker())
        }
        .defaultSize(width: 460, height: 620)
        .commands {
            CommandGroup(replacing: .newItem) { }

            // SwiftData would have supplied undo; with a plain store it is ours to provide.
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { store.undo() }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!store.canUndo)
            }

            CommandGroup(after: .saveItem) {
                Button("Export JSON…") { Export.run(store: store) }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                Button("Reveal Data File in Finder") { Export.revealStoreFile(store: store) }
            }
        }
    }
}

/// Opts the hosting window out of full screen: the green button zooms instead, and
/// View › Enter Full Screen (and ⌃⌘F) go inert. SwiftUI has no scene modifier for this
/// on macOS 14, so we reach the NSWindow once it exists.
private struct FullScreenBlocker: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { WindowHook() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class WindowHook: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.collectionBehavior.remove(.fullScreenPrimary)
            window.collectionBehavior.insert(.fullScreenNone)
            // TIMEPIE_WINDOW_SIZE=1280x780 opens the window at that size, for a test run.
            if let size = ProcessInfo.processInfo.environment["TIMEPIE_WINDOW_SIZE"]?
                .split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
                window.setFrame(NSRect(x: 0, y: 0, width: size[0], height: size[1]), display: true)
            }
        }
    }
}
