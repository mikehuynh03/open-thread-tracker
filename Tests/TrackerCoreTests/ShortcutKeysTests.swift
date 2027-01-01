import Testing
@testable import TrackerCore

/// Stands for macOS: which keys are taken now, by their place, with the number each was taken with.
private final class Keyboard {
    var taken: [Int: UInt32] = [:]
    var down: Set<Int> = []
    var refused: Set<Int> = []
    var asked = 0

    func keys() -> ShortcutKeys<Int> {
        ShortcutKeys(register: { n, id in
            self.asked += 1
            guard !self.refused.contains(n) else { return nil }
            #expect(self.taken[n] == nil)
            self.taken[n] = id
            return n
        }, unregister: { self.taken[$0] = nil }, isDown: { self.down.contains($0) })
    }
}

private func same(_ press: (n: Int, card: Int)?, _ n: Int, of card: Int) -> Bool { press?.n == n && press?.card == card }

@Test func aCardTakesAsManyKeysAsItHasButtonsAndGivesThemBack() throws {
    let keyboard = Keyboard()
    var keys = keyboard.keys()
    keys.take(2, for: 7)
    #expect(keyboard.taken.keys.sorted() == [1, 2])
    #expect(same(keys.pressed(try #require(keyboard.taken[2])), 2, of: 7))
    keys.released(try #require(keyboard.taken[2]))
    keys.take(5, for: 7)
    #expect(keyboard.taken.keys.sorted() == [1, 2, 3])
    keys.take(0, for: 7)
    #expect(keyboard.taken.isEmpty)
}

@Test func theSameTakeTwiceTakesNothingTwice() {
    let keyboard = Keyboard()
    var keys = keyboard.keys()
    keys.take(2, for: 7)
    keys.take(2, for: 7)
    #expect(keyboard.asked == 2)
}

@Test func aPressThatWaitedInLineNamesTheCardItWasMeantFor() throws {
    let keyboard = Keyboard()
    var keys = keyboard.keys()
    keys.take(2, for: 7)
    let old = try #require(keyboard.taken[1])
    keys.take(2, for: 8)
    keyboard.down = [1]
    #expect(same(keys.pressed(old), 1, of: 7))
    // Its release may never come, and the new card needs the key.
    #expect(same(keys.pressed(try #require(keyboard.taken[1])), 1, of: 8))
    keyboard.down = []
    keys.take(0, for: 8)
    keys.released(old)
    #expect(keyboard.taken.isEmpty)
}

@Test func aHeldKeyStaysTakenUntilItComesUp() throws {
    let keyboard = Keyboard()
    var keys = keyboard.keys()
    keys.take(2, for: 7)
    let first = try #require(keyboard.taken[1])
    keyboard.down = [1]
    #expect(same(keys.pressed(first), 1, of: 7))
    #expect(keys.isWaiting)
    keys.take(0, for: 7)
    #expect(keys.isWaiting)
    #expect(keyboard.taken == [1: first])
    #expect(keys.pressed(first) == nil)
    keyboard.down = []
    keys.released(first)
    #expect(!keys.isWaiting)
    #expect(keyboard.taken.isEmpty)
}

@Test func aHeldKeyBelongsToTheNextCardOnceItWasUp() throws {
    let keyboard = Keyboard()
    var keys = keyboard.keys()
    keys.take(2, for: 7)
    let first = try #require(keyboard.taken[1])
    keyboard.down = [1]
    #expect(keys.pressed(first) != nil)
    keys.take(0, for: 7)
    keys.take(2, for: 8)
    #expect(keyboard.taken[1] == first)
    #expect(keys.pressed(first) == nil)
    keyboard.down = []
    keys.released(first)
    #expect(same(keys.pressed(try #require(keyboard.taken[1])), 1, of: 8))
}

@Test func aLostReleaseBeforeTheCardFoldsLeavesNoKeyTaken() throws {
    let keyboard = Keyboard()
    var keys = keyboard.keys()
    keys.take(2, for: 7)
    keyboard.down = [1, 2]
    #expect(keys.pressed(try #require(keyboard.taken[1])) != nil)
    // The 2 is down too, but he never pressed Control+Option+2.
    keyboard.down = [2]
    keys.take(0, for: 7)
    #expect(!keys.isWaiting)
    #expect(keyboard.taken.isEmpty)
}

@Test func aTapAlreadyUpWhenHeardDoesNotHoldTheNextPress() throws {
    let keyboard = Keyboard()
    var keys = keyboard.keys()
    keys.take(1, for: 7)
    let first = try #require(keyboard.taken[1])
    #expect(same(keys.pressed(first), 1, of: 7))
    keyboard.down = [1]
    #expect(same(keys.pressed(first), 1, of: 7))
    #expect(keys.pressed(first) == nil)
}

@Test func aKeyWhoseReleaseIsLostWorksAgainOnTheSameCard() throws {
    let keyboard = Keyboard()
    var keys = keyboard.keys()
    keys.take(1, for: 7)
    let first = try #require(keyboard.taken[1])
    keyboard.down = [1]
    #expect(same(keys.pressed(first), 1, of: 7))
    #expect(keys.isWaiting)
    keyboard.down = []
    keys.check()
    #expect(!keys.isWaiting)
    keyboard.down = [1]
    #expect(same(keys.pressed(first), 1, of: 7))
}

@Test func aLostReleaseGivesTheKeyBackEvenIfNoOtherCardComes() throws {
    let keyboard = Keyboard()
    var keys = keyboard.keys()
    keys.take(1, for: 7)
    keyboard.down = [1]
    let first = try #require(keyboard.taken[1])
    #expect(keys.pressed(first) != nil)
    keys.take(0, for: 7)
    #expect(keys.isWaiting)
    keys.check()
    #expect(keyboard.taken == [1: first])
    keyboard.down = []
    keys.check()
    #expect(!keys.isWaiting)
    #expect(keyboard.taken.isEmpty)
}

@Test func afterALostReleaseTheKeyGoesToTheLatestCard() throws {
    let keyboard = Keyboard()
    var keys = keyboard.keys()
    keys.take(2, for: 7)
    let first = try #require(keyboard.taken[1])
    keyboard.down = [1]
    #expect(keys.pressed(first) != nil)
    keys.take(0, for: 7)
    keys.take(1, for: 8)
    #expect(keys.isWaiting)
    #expect(keyboard.taken == [1: first])
    #expect(keys.pressed(first) == nil)
    keyboard.down = []
    keys.check()
    #expect(!keys.isWaiting)
    let second = try #require(keyboard.taken[1])
    keyboard.down = [1]
    #expect(same(keys.pressed(second), 1, of: 8))
    // A late release from the old card must leave the new press alone.
    keys.released(first)
    keys.take(0, for: 8)
    #expect(keyboard.taken == [1: second])
    #expect(keys.pressed(second) == nil)
    keyboard.down = []
    keys.released(second)
    #expect(keyboard.taken.isEmpty)
}

@Test func aRefusedKeyLeavesTheOthers() {
    let keyboard = Keyboard()
    keyboard.refused = [1]
    var keys = keyboard.keys()
    keys.take(2, for: 7)
    #expect(keyboard.taken.keys.sorted() == [2])
    keys.take(0, for: 7)
    #expect(keyboard.taken.isEmpty)
}
