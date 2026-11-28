/// Identity index for the ordered chat window. Payloads stay in the caller's
/// array so a recalled or updated message cannot diverge from a second store.
public struct MessageIndex<Identifier: Hashable> {
    private var slots: [Identifier: Int] = [:]
    private var head = 0
    private var tail = 0

    public init() {}

    public func position(of id: Identifier) -> Int? {
        slots[id].map { $0 - head }
    }

    public mutating func reset(capacity: Int = 0) {
        slots.removeAll(keepingCapacity: capacity > 0)
        slots.reserveCapacity(capacity)
        head = 0
        tail = 0
    }

    @discardableResult
    public mutating func append(_ id: Identifier) -> Bool {
        guard slots[id] == nil else { return false }
        slots[id] = tail
        tail += 1
        return true
    }

    /// Returns the indices of new identifiers in a page with the oldest first.
    /// Absolute slots avoid reindexing all retained messages on a prepend.
    public mutating func prepend(_ page: [Identifier]) -> [Int] {
        var seen: Set<Identifier> = []
        let fresh = page.indices.filter { slots[page[$0]] == nil && seen.insert(page[$0]).inserted }
        head -= fresh.count
        for (offset, index) in fresh.enumerated() { slots[page[index]] = head + offset }
        return fresh
    }
}
