import CoreGraphics
import Foundation
import SkyLightBridge

/// What `SpaceSwitcher` needs from WindowServer. `SkyLightServer` is the real
/// one; tests pass a fake that records the calls.
public protocol SpaceServer: AnyObject {
    /// The raw result of `SLSCopyManagedDisplaySpaces`.
    func managedDisplaySpaces() -> [[String: Any]]
    /// The identifier of the display with the active menu bar.
    func activeMenuBarDisplay() -> String?
    func showSpaces(_ spaces: [UInt64])
    func setCurrentSpace(_ space: UInt64, display: String)
    func hideSpaces(_ spaces: [UInt64])
    /// Draws `space` shifted `x` points to the right of its place; 0 puts it back.
    func setSpaceOffset(_ space: UInt64, x: Double)
    /// Freezes the screen for a cross-fade; nil if WindowServer refused.
    func freezeScreen() -> Int32?
    /// Dissolves the frozen screen into the current one over `duration`.
    func dissolveScreen(_ freeze: Int32, duration: TimeInterval)
    /// Removes overlays from cross-fades that are pending or in progress.
    func finishCrossFades()
    /// The width in points of the display with this identifier.
    func displayWidth(_ display: String) -> Double
    /// The windows of a process in the layers `AppWindow.countsLayer` accepts,
    /// front to back, with their
    /// Spaces and whether they are shown.
    func windows(ofProcess pid: Int32) -> [AppWindow]
    /// The shown windows of every process in the layers
    /// `AppWindow.countsLayer` accepts, front to back, with their owners and
    /// Spaces. Ordered-out windows are left out: they cannot have the focus.
    func allWindows() -> [OwnedWindow]
    /// Makes the process the front process (see `SLBSetFrontProcess`).
    func setFrontProcess(_ pid: Int32)
    /// The macOS keyboard shortcuts that are switched on, without names.
    func enabledSystemShortcuts() -> [SystemShortcut]
    /// SkyLight's internal name of a shortcut, e.g. "WindowTileLeftHalf".
    func systemShortcutName(_ id: Int32) -> String?
    /// Whether WindowServer would trigger the shortcut for a key-down event
    /// with this key code and these `CGEventFlags`.
    func eventTriggers(_ id: Int32, keyCode: Int, flags: UInt64) -> Bool
}

public struct SkyLightUnavailable: Error, CustomStringConvertible {
    public let description: String
}

/// `SpaceServer` through SkyLight: bridged window-management operations for
/// the switch, plain SkyLight functions for the queries.
public final class SkyLightServer: SpaceServer {
    /// The main queue owns fade state. Tokens keep old callbacks from touching a reused handle.
    private var crossFades: [Int32: UUID] = [:]

    public init() throws {
        var error: NSString?
        guard SLBLoad(&error) else {
            throw SkyLightUnavailable(description: (error as String?) ?? "SkyLight could not be loaded.")
        }
    }

    public func managedDisplaySpaces() -> [[String: Any]] {
        (SLBCopyManagedDisplaySpaces() as? [[String: Any]]) ?? []
    }

    public func activeMenuBarDisplay() -> String? {
        SLBActiveMenuBarDisplay()
    }

    public func showSpaces(_ spaces: [UInt64]) {
        SLBShowSpaces(spaces.map { NSNumber(value: $0) })
    }

    public func setCurrentSpace(_ space: UInt64, display: String) {
        SLBSetCurrentSpace(display, space)
    }

    public func hideSpaces(_ spaces: [UInt64]) {
        SLBHideSpaces(spaces.map { NSNumber(value: $0) })
    }

    public func setSpaceOffset(_ space: UInt64, x: Double) {
        SLBSetSpaceOffset(space, x)
    }

    public func freezeScreen() -> Int32? {
        let transition = SLBFreezeScreenForFade()
        return transition == 0 ? nil : transition
    }

    /// How long the frozen screen waits before it dissolves, so that the
    /// asynchronous bridged operations have completed the switch underneath.
    static let dissolveDelay: TimeInterval = 0.15

    public func dissolveScreen(_ freeze: Int32, duration: TimeInterval) {
        let token = UUID()
        crossFades[freeze] = token
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.dissolveDelay) {
            guard self.crossFades[freeze] == token else { return }
            SLBDissolveScreen(freeze, duration)
            DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.1) {
                guard self.crossFades[freeze] == token else { return }
                self.crossFades.removeValue(forKey: freeze)
                SLBReleaseTransition(freeze)
            }
        }
    }

    public func finishCrossFades() {
        let handles = crossFades.keys
        crossFades.removeAll()
        handles.forEach(SLBReleaseTransition)
    }

    public func displayWidth(_ display: String) -> Double {
        SLBDisplayWidth(display)
    }

    public func windows(ofProcess pid: Int32) -> [AppWindow] {
        // In front-to-back order. IDs and owners need no Screen Recording permission.
        let info = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        let ids = info.compactMap { window -> UInt32? in
            guard (window[kCGWindowOwnerPID as String] as? Int32) == pid,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  AppWindow.countsLayer(layer) else { return nil }
            return (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value
        }
        return windows(with: ids.map { ($0, pid) }).map(\.window)
    }

    public func allWindows() -> [OwnedWindow] {
        let info = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        var listed: [(id: UInt32, pid: Int32)] = []
        for window in info {
            guard let layer = window[kCGWindowLayer as String] as? Int, AppWindow.countsLayer(layer),
                  let pid = window[kCGWindowOwnerPID as String] as? Int32,
                  let id = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
            listed.append((id, pid))
        }
        // Ordered-out windows are left out: they cannot have the focus.
        return windows(with: listed).filter(\.window.isShown)
    }

    public func setFrontProcess(_ pid: Int32) {
        if !SLBSetFrontProcess(UInt32(bitPattern: pid)) {
            log.error("setFrontProcess(\(pid)) failed: WindowServer refused or the symbol is missing")
        }
    }

    /// The Spaces and shown state of `listed` (front to back); one Space
    /// query per window, a few milliseconds for a desktop full of windows.
    private func windows(with listed: [(id: UInt32, pid: Int32)]) -> [OwnedWindow] {
        let attributes = SLBCopyWindowAttributes(listed.map { NSNumber(value: $0.id) })
        return listed.map { window in
            OwnedWindow(pid: window.pid,
                        window: AppWindow(id: window.id, spaces: SLBCopySpacesForWindow(window.id).map(\.uint64Value),
                                          isShown: (attributes[NSNumber(value: window.id)]?.uint64Value ?? 0) & 0x2 != 0))
        }
    }

    public func enabledSystemShortcuts() -> [SystemShortcut] {
        SLBCopyEnabledSymbolicHotKeys().compactMap { entry in
            guard let id = entry["id"]?.int32Value, let keyCode = entry["keyCode"]?.intValue,
                  let flags = entry["flags"]?.uint64Value else { return nil }
            return SystemShortcut(id: id, keyCode: keyCode, flags: flags)
        }
    }

    public func systemShortcutName(_ id: Int32) -> String? {
        SLBSymbolicHotKeyName(id)
    }

    public func eventTriggers(_ id: Int32, keyCode: Int, flags: UInt64) -> Bool {
        SLBEventMatchesSymbolicHotKey(UInt16(keyCode), flags, id)
    }

    /// Tells WindowServer whether to switch Spaces when an app is activated,
    /// as System Settings does after changing `AppleSpacesSwitchOnActivate`;
    /// the preference alone takes effect only when the Dock restarts. Needs a
    /// `SkyLightServer` to have loaded SkyLight.
    public static func setSwitchesOnAppActivation(_ on: Bool) -> Bool {
        SLBSetSwitchesOnAppActivation(on)
    }

    // The menu bar (see `MenuBarReveal`). Like the call above, these need a
    // `SkyLightServer` to have loaded SkyLight.

    @discardableResult
    public static func setMenuBarOverride(display: UInt32, _ on: Bool) -> Bool {
        SLBSetMenuBarOverride(display, on)
    }

    public static func menuBarOverride(display: UInt32) -> Bool {
        SLBMenuBarOverride(display)
    }

    /// 0 hidden to 1 shown, for the current Space.
    public static func menuBarReveal() -> Double {
        SLBMenuBarReveal()
    }

    public static func currentSpace() -> UInt64 {
        SLBActiveSpace()
    }

    public static func observeMenuBarReveals(_ handler: @escaping (UInt64) -> Void) {
        SLBObserveMenuBarReveals(handler)
    }

    @discardableResult
    public static func setMenuBarAutohide(_ on: Bool) -> Bool {
        SLBSetMenuBarAutohide(on)
    }
}
