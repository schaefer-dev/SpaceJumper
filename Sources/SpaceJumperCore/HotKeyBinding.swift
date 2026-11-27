import Carbon.HIToolbox

/// One global shortcut and what it does. The app registers these with
/// `RegisterEventHotKey`; key codes and modifiers are Carbon's.
public struct HotKeyBinding: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case move(Direction)
        case desktop(Int)
        case instantDesktop(Int)
        /// Jump to the app with this bundle identifier.
        case app(String)
    }

    /// As shown in the menu and the log, e.g. "⌃←" or "⌃3".
    public let name: String
    public let keyCode: Int
    public let prefix: ModifierPrefix?
    public let action: Action

    public var modifiers: Int { prefix?.carbonModifiers ?? 0 }

    /// The `CGEventFlags` of the key-down event the keyboard sends for this
    /// shortcut. F-keys add the function flag, and arrows also add numeric pad.
    public var keyboardEventFlags: UInt64 {
        let flags = prefix?.eventFlags ?? 0
        if Self.arrowKeyCodes.contains(keyCode) { return flags | EventFlag.function | EventFlag.numericPad }
        if Self.functionKeyCodes.contains(keyCode) { return flags | EventFlag.function }
        return flags
    }

    static let arrowKeyCodes: Set<Int> = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow]

    /// Key codes of the digits 1–9 on an ANSI keyboard, in order.
    static let digitKeyCodes = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                                kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
    private static let functionKeyCodes = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5,
                                           kVK_F6, kVK_F7, kVK_F8, kVK_F9]

    /// Prefix-← and prefix-→.
    public static func arrowKeys(_ prefix: ModifierPrefix) -> [HotKeyBinding] {
        [HotKeyBinding(name: "\(prefix.symbols)←", keyCode: kVK_LeftArrow, prefix: prefix, action: .move(.left)),
         HotKeyBinding(name: "\(prefix.symbols)→", keyCode: kVK_RightArrow, prefix: prefix, action: .move(.right))]
    }

    /// Prefix-1 … prefix-9, or F1–F9 for instant jumps.
    public static func desktopKeys(_ prefix: ModifierPrefix, useFunctionKeys: Bool = false) -> [HotKeyBinding] {
        if useFunctionKeys {
            return functionKeyCodes.enumerated().map { index, keyCode in
                let number = index + 1
                return HotKeyBinding(name: "F\(number)", keyCode: keyCode, prefix: nil, action: .instantDesktop(number))
            }
        }
        return digitKeyCodes.enumerated().map { index, keyCode in
            HotKeyBinding(name: "\(prefix.symbols)\(index + 1)", keyCode: keyCode, prefix: prefix, action: .desktop(index + 1))
        }
    }

    /// Prefix-letter for each app shortcut. `keyCode` gives the key that types
    /// a letter on the current keyboard layout; a letter without a key is left out.
    public static func appKeys(_ prefix: ModifierPrefix, _ shortcuts: [AppShortcut],
                               keyCode: (Character) -> Int?) -> [HotKeyBinding] {
        shortcuts.compactMap { shortcut in
            keyCode(shortcut.letter).map {
                HotKeyBinding(name: "\(prefix.symbols)\(shortcut.letter)", keyCode: $0, prefix: prefix,
                              action: .app(shortcut.bundleIdentifier))
            }
        }
    }

    /// The bindings for the groups the user has switched on.
    public static func enabled(prefix: ModifierPrefix, arrowKeys arrows: Bool, desktopKeys desktops: Bool,
                               useFunctionKeys: Bool = false) -> [HotKeyBinding] {
        (arrows ? arrowKeys(prefix) : []) + (desktops ? desktopKeys(prefix, useFunctionKeys: useFunctionKeys) : [])
    }
}
