/// Which of Control+Option+1 to 3 are taken, and for which card. A key he holds down stays as it is until it comes up,
/// or macOS would repeat its character into the app he is in. How a key is taken comes from outside, so tests need no keyboard.
public struct ShortcutKeys<Key> {
    private struct Taken {
        let id: UInt32
        let key: Key
        var pressed = false
    }
    private let register: (_ n: Int, _ id: UInt32) -> Key?
    private let unregister: (Key) -> Void
    private let isDown: (_ n: Int) -> Bool
    private var count = 0
    private var card = 0
    private var taken: [Int: Taken] = [:]

    /// `register` gives nil for a key that is refused.
    public init(register: @escaping (_ n: Int, _ id: UInt32) -> Key?, unregister: @escaping (Key) -> Void, isDown: @escaping (_ n: Int) -> Bool) {
        self.register = register
        self.unregister = unregister
        self.isDown = isDown
    }

    /// The keys 1 up to `count`, at most 3. 0 gives all back.
    public mutating func take(_ count: Int, for card: Int) {
        (self.count, self.card) = (count, card)
        for n in 1...3 { settle(n) }
    }

    /// A lost release would block the next press even on the same card.
    public var isWaiting: Bool { taken.contains { n, key in key.pressed || key.id != wanted(n) } }

    public mutating func check() {
        for n in taken.keys { settle(n) }
    }

    /// Which key went down, and the card it was taken for. Nil while he still holds it from before.
    public mutating func pressed(_ id: UInt32) -> (n: Int, card: Int)? {
        let n = Int(id % 4)
        // It may have waited in line while its key was given back. No release has to follow then.
        if taken[n]?.id == id {
            let down = isDown(n)
            if down, taken[n]?.pressed == true { return nil }
            taken[n]?.pressed = down
        }
        return (n, Int(id / 4))
    }

    public mutating func released(_ id: UInt32) {
        let n = Int(id % 4)
        guard taken[n]?.id == id else { return }
        taken[n]?.pressed = false
        settle(n)
    }

    private func wanted(_ n: Int) -> UInt32? {
        // The card is part of the number, so a press that is still on its way when the card changes names the one he meant.
        n <= count ? UInt32(card * 4 + n) : nil
    }

    private mutating func settle(_ n: Int) {
        if taken[n]?.pressed == true {
            if isDown(n) { return }
            taken[n]?.pressed = false
        }
        let id = wanted(n)
        guard taken[n]?.id != id else { return }
        if let old = taken.removeValue(forKey: n) { unregister(old.key) }
        if let id, let key = register(n, id) { taken[n] = Taken(id: id, key: key) }
    }
}
