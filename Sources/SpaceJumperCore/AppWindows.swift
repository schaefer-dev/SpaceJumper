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
/// real windows about 0.44 s later (macOS 27.2.1). Pure function, so it can
/// be tested.
public enum FrontAppHandoff {
    /// The process to make front after `space` was made current, or nil when
    /// WindowServer's pick is right and nothing should change. `windows` are
    /// every process's windows in front-to-back order, `displaySpaces` the
    /// Spaces of the switched display. A window on every one of them belongs
    /// to no single Space: when that is the frontmost shown window on
    /// `space`, the hand-off goes to the owner of the frontmost window that
    /// does belong to `space`, or to `fallbackPid` (Finder) when none does,
    /// as macOS gives an empty Space to Finder.
    public static func target(windows: [OwnedWindow], space: UInt64, displaySpaces: [UInt64],
                              fallbackPid: Int32) -> Int32? {
        // On a display with a single Space every window is on all of them.
        guard displaySpaces.count > 1 else { return nil }
        let every = Set(displaySpaces)
        func onEverySpace(_ window: OwnedWindow) -> Bool { Set(window.window.spaces).isSuperset(of: every) }
        let onSpace = windows.filter { $0.window.isShown && $0.window.spaces.contains(space) }
        guard let front = onSpace.first, onEverySpace(front) else { return nil }
        if let real = onSpace.first(where: { !onEverySpace($0) }) {
            return real.pid == front.pid ? nil : real.pid
        }
        return fallbackPid != 0 && fallbackPid != front.pid ? fallbackPid : nil
    }
}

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
