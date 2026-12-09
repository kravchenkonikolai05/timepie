import SwiftUI

/// The layout of a wide window: the week as a stripe across the top, the tasks and one
/// chosen panel side by side below it. Below `minWidth` the window keeps its narrow, one-column layout.
enum WideLayout {
    /// Past this width the narrow layout starts turning into the wide one: the donut
    /// opens out into the stripe step by step as the window gets wider.
    static let morphStart: CGFloat = 620
    /// From this width on it's the wide layout all the way.
    static let morphEnd: CGFloat = 1000
    /// From this width the panel has room, and the menu opens stats, friends and the
    /// log there instead of in place of the week.
    static let minWidth: CGFloat = 820
    /// Space at the window's edges and between the columns.
    static let margin: CGFloat = 20

    /// The panel's width once the layout is all the way wide, at least enough to lay out.
    static func panelWidth(for width: CGFloat) -> CGFloat {
        max(320, width - tasksWidth(for: width) - 2 * margin)
    }

    /// How far the narrow layout has turned into the wide one: 0 to 1.
    static func progress(for width: CGFloat) -> Double {
        Double(min(1, max(0, (width - morphStart) / (morphEnd - morphStart))))
    }

    /// The tasks keep about the width they have in a narrow window; the panel gets the rest.
    static func tasksWidth(for width: CGFloat) -> CGFloat {
        min(max(width * 0.42, 460), 560)
    }
}

/// What the panel beside the tasks shows in a wide window. Remembered between launches.
enum SidePanel: String, CaseIterable, Identifiable {
    case stats, friends, log

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stats: "Stats"
        case .friends: "Friends"
        case .log: "Log"
        }
    }

    static let storageKey = "widePanel"
}
