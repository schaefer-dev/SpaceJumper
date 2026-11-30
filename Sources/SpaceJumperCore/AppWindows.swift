import Foundation

/// One window of an app in a layer that `countsLayer` accepts, as
/// `SpaceServer.windows(ofProcess:)` reports it.
public struct AppWindow: Equatable, Sendable {
    /// Whether a window in this layer counts as one of the app's windows:
    /// normal (0), floating (3) and modal panel (8). A dialog such as
    /// Zotero's Import window is in layer 8; with only layer 0 counted,
    /// clicking it on the current Space switched to the main window's Space.
    /// Menus (101), the status bar (25) and higher layers do not count.
    public static func countsLayer(_ layer: Int) -> Bool {
        (0...8).contains(layer)
    }

    public let id: UInt32
    /// `SLSCopySpacesForWindows`; empty for some ordered-out windows.
    public let spaces: [UInt64]
    /// Ordered in on its Space (window attribute 0x2). False for a minimized
    /// window, a window of a hidden app and an ordered-out window, which can
    /// still report a Space.
    public let isShown: Bool

    public init(id: UInt32, spaces: [UInt64], isShown: Bool) {
        self.id = id
        self.spaces = spaces
        self.isShown = isShown
    }
}

/// Where to switch when an app is activated, as macOS does with "When
/// switching to an application, switch to a Space with open windows for the
/// application". Pure functions, so they can be tested.
public enum ActivationTarget {
    /// The Space of the app's frontmost shown window and the display that has
    /// it, or nil when a shown window is already on a current Space or no
    /// window is shown. `windows` is in front-to-back order; `currentSpaces`
    /// holds the current Space of every display. When an app whose only
    /// window is minimized is activated, macOS does not switch either
    /// (checked on macOS 27.0.1).
    public static func find(windows: [AppWindow], displays: [DisplaySpaces],
                            currentSpaces: Set<UInt64>) -> (space: UInt64, display: DisplaySpaces)? {
        let shown = windows.filter { $0.isShown && !$0.spaces.isEmpty }
        if shown.contains(where: { !currentSpaces.isDisjoint(with: $0.spaces) }) { return nil }
        for window in shown {
            for space in window.spaces {
                if let display = displays.first(where: { $0.spaces.contains { $0.id == space } }) {
                    return (space, display)
                }
            }
        }
        return nil
    }
}

/// One window with the process that owns it, as `SpaceServer.allWindows()`
/// reports it.
public struct OwnedWindow: Equatable, Sendable {
    public let pid: Int32
    public let window: AppWindow

    public init(pid: Int32, window: AppWindow) {
        self.pid = pid
        self.window = window
    }
}

/// Which app should hold the front-process role after a switch when
/// WindowServer's own pick would be wrong. WindowServer lets an app take the
/// focus with a window that is on every Space of the display, whichever Space
/// the switch went to: Zen Browser keeps a 2×1 px helper window on every
/// Space while it is in the background, stayed the front process through
/// every switch, and the Dock then switched back to a Space with one of its
/// real windows about 0.44 s later (macOS 27.2.1). Being made the front
/// process also raises that app's front real window, and the Dock follows a
/// window raised onto a Space it does not lie on — so the hand-off may only
/// go to an app whose own front real window is on the switched-to Space, or
/// to one without any real window at all, which raises nothing. Pure
/// function, so it can be tested.
public enum FrontAppHandoff {
    /// The process to make front after `space` was made current, or nil when
    /// WindowServer's pick is right and nothing should change. `windows` are
    /// every process's windows in front-to-back order, `displaySpaces` the
    /// Spaces of the switched display. A window on every one of them belongs
    /// to no single Space: when that is the frontmost shown window on
    /// `space` and its owner has no real window there, the hand-off goes to
    /// the owner of the frontmost real window whose own front real window
    /// lies on `space`, or, on a Space without such a window, to the owner of
    /// the first all-Spaces window whose owner has no real window anywhere.
    public static func target(windows: [OwnedWindow], space: UInt64, displaySpaces: [UInt64]) -> Int32? {
        // On a display with a single Space every window is on all of them.
        guard displaySpaces.count > 1 else { return nil }
        let every = Set(displaySpaces)
        func onEverySpace(_ window: OwnedWindow) -> Bool { Set(window.window.spaces).isSuperset(of: every) }
        // The frontmost shown window that belongs to a Space, per process:
        // activating the process raises that window, and the Dock follows it.
        var firstReal: [Int32: OwnedWindow] = [:]
        for window in windows where window.window.isShown && !onEverySpace(window) {
            if firstReal[window.pid] == nil { firstReal[window.pid] = window }
        }
        func raises(_ pid: Int32) -> Bool { firstReal[pid]?.window.spaces.contains(space) ?? false }
        guard !raises(pid: frontOn) else { return nil }

/// Tells whether a Space change is in progress, so that an app activation
/// can be told apart from the user's: making a Space current also makes
/// WindowServer bring an app of the new Space to the front (macOS 27.0.1),
/// often one with no window there, such as Finder. That activation arrived
/// 6–14 ms before `activeSpaceDidChangeNotification`, whatever started the
/// change (SpaceJumper, the Dock, Mission Control).
public struct SpaceChangeTracker: Sendable {
    /// How long after the announcement an activation still counts as part of
    /// the change, in case it arrives late.
    public static let grace: TimeInterval = 0.1

    /// The current Spaces of all displays as of the last announcement.
    public private(set) var announced: Set<UInt64>
    private var announcedAt: Date?

    public init(current: Set<UInt64>) {
        announced = current
    }

    /// Records `activeSpaceDidChangeNotification`.
    public mutating func spaceDidChange(to current: Set<UInt64>, at time: Date) {
        announced = current
        announcedAt = time
    }

    /// Takes WindowServer's current Spaces without a grace period, for a
    /// periodic check in case an announcement was missed.
    public mutating func resynchronize(_ current: Set<UInt64>) {
        announced = current
    }

    /// Whether a Space change is in progress: WindowServer reports other
    /// current Spaces than the last announcement, or the announcement came
    /// less than `grace` ago.
    public func isChanging(current: Set<UInt64>, at time: Date) -> Bool {
        if current != announced { return true }
        guard let announcedAt else { return false }
        return time.timeIntervalSince(announcedAt) < Self.grace
    }
}
