import Testing
@testable import SpaceJumperCore

private func owned(_ pid: Int32, _ id: UInt32, _ spaces: [UInt64], shown: Bool = true) -> OwnedWindow {
    OwnedWindow(pid: pid, window: AppWindow(id: id, spaces: spaces, isShown: shown))
}

private let displaySpaces: [UInt64] = [1, 475, 600, 610]

private func handOff(_ windows: [OwnedWindow], space: UInt64 = 475, fallback: Int32 = 5) -> Int32? {
    FrontAppHandoff.target(windows: windows, space: space, displaySpaces: displaySpaces, fallbackPid: fallback)
}

@Suite struct FrontAppHandoffTests {
    /// An app whose window belongs to the Space takes the focus in
    /// WindowServer's own pick; nothing must change.
    @Test func nothingToHandOffWhenTheFrontWindowBelongsToTheSpace() {
        #expect(handOff([owned(8, 1, [475])]) == nil)
        #expect(handOff([owned(8, 1, [475]), owned(9, 2, displaySpaces)]) == nil)
        #expect(handOff([]) == nil)
    }

    /// Zen Browser's 2×1 px window on every Space: it would keep the focus,
    /// so the front goes to the owner of the frontmost window of the Space.
    @Test func pastAWindowOnEverySpace() {
        #expect(handOff([owned(9, 1, displaySpaces), owned(8, 2, [475]), owned(7, 3, [475])]) == 8)
    }

    @Test func handOffLooksAtTheSpaceSwitchedTo() {
        // The other app's window is on 475, not on 610: only the sticky
        // window is on 610, which therefore goes to the fallback.
        #expect(handOff([owned(9, 1, displaySpaces), owned(8, 2, [475])], space: 610) == 5)
    }

    @Test func ignoresWindowsThatAreNotShown() {
        #expect(handOff([owned(9, 1, displaySpaces, shown: false), owned(8, 2, [475])]) == nil)
        #expect(handOff([owned(9, 1, displaySpaces), owned(8, 2, [475], shown: false)]) == 5)
    }

    /// An empty Space belongs to Finder, as macOS makes Finder the front
    /// process there.
    @Test func anEmptySpaceGoesToTheFallback() {
        #expect(handOff([owned(9, 1, displaySpaces)]) == 5)
        // Without a fallback, or with the sticky owner as the fallback,
        // nothing better is known.
        #expect(handOff([owned(9, 1, displaySpaces)], fallback: 0) == nil)
        #expect(handOff([owned(5, 1, displaySpaces)], fallback: 5) == nil)
    }

    /// The sticky owner also has a window of its own on the Space:
    /// WindowServer's pick of it is right, and the Dock has no reason to
    /// chase it.
    @Test func theStickyOwnerKeepsTheFrontWhenItAlsoOwnsARealWindow() {
        #expect(handOff([owned(9, 1, displaySpaces), owned(9, 2, [475])]) == nil)
    }

    /// A window on some, but not all, Spaces of the display belongs to
    /// Spaces as a real window does.
    @Test func aWindowOnSomeSpacesIsARealWindow() {
        #expect(handOff([owned(8, 1, [475, 600])]) == nil)
    }

    /// On a display with one Space every window is on all of them; no switch
    /// on it can bounce.
    @Test func aSingleSpaceDisplayNeedsNoHandOff() {
        #expect(FrontAppHandoff.target(windows: [owned(9, 1, [1])], space: 1, displaySpaces: [1],
                                       fallbackPid: 5) == nil)
    }
}
