import Foundation

/// A thread's entries in order, split into turns at the entries that start one, with the rows and
/// the facts made of each turn kept until one of its entries changes: a batch that changes the
/// running turn makes that turn again, not the whole thread. The first turns can wait for their
/// rows, read for their facts alone.
public struct ThreadTurns<Row, Facts> {
  public struct Turn {
    /// Where the turn's entries lie in `entries`, and its rows in `rows`, where none are while the
    /// turn waits for them.
    public fileprivate(set) var entries: Range<Int>
    public fileprivate(set) var rows: Range<Int>
    public let facts: Facts
  }

  public private(set) var entries: [ThreadEntry] = []
  public private(set) var rows: [Row] = []
  public private(set) var turns: [Turn] = []
  /// How many of the first turns wait for their rows, which `makeRows` makes.
  public private(set) var waiting = 0
  /// Each entry's place in `entries`, by its id.
  private var places: [String: Int] = [:]
  private let starts: (ThreadEntry) -> Bool
  private let make: (ArraySlice<ThreadEntry>) -> (rows: [Row], facts: Facts)
  private let facts: ((ArraySlice<ThreadEntry>) -> Facts)?

  /// `starts` says whether an entry starts a turn; the first entry always does. `make` makes a
  /// turn's rows and facts from its entries alone, and `facts` its facts alone, for a turn that
  /// waits for its rows.
  public init(
    starts: @escaping (ThreadEntry) -> Bool, make: @escaping (ArraySlice<ThreadEntry>) -> (rows: [Row], facts: Facts),
    facts: ((ArraySlice<ThreadEntry>) -> Facts)? = nil
  ) {
    self.starts = starts
    self.make = make
    self.facts = facts
  }

  /// Reads the thread's entries again as a whole, as after a snapshot or an earlier page: a turn
  /// whose entries are as they were keeps its rows and facts. With `rowsForLast`, only the turns
  /// that hold that many of the latest entries get their rows, and those before them wait; without
  /// it, every turn gets them. False when no entry changed and no row was made.
  @discardableResult
  public mutating func read(_ thread: ThreadState?, rowsForLast latest: Int? = nil) -> Bool {
    let next = thread?.entries ?? []
    guard next != entries else {
      guard latest == nil, waiting > 0 else { return false }
      makeRows()
      return true
    }
    var kept: [String: (turn: Turn, rows: Bool)] = [:]
    for (index, turn) in turns.enumerated() { kept[entries[turn.entries.lowerBound].id] = (turn, index >= waiting) }
    let before = (entries: entries, rows: rows)
    entries = next
    places = Dictionary(next.indices.map { (next[$0].id, $0) }, uniquingKeysWith: { _, last in last })
    rows = []
    turns = []
    waiting = 0
    let ranges = split(from: 0)
    var firstWithRows = 0
    if let latest, facts != nil {
      let start = max(0, next.count - latest)
      firstWithRows = ranges.lastIndex { $0.lowerBound <= start } ?? 0
    }
    for (index, range) in ranges.enumerated() {
      let was = kept[next[range.lowerBound].id].flatMap { was in
        was.turn.entries.count == range.count && before.entries[was.turn.entries].elementsEqual(next[range])
          ? was : nil
      }
      if index < firstWithRows, let facts {
        turns.append(Turn(entries: range, rows: 0..<0, facts: was?.turn.facts ?? facts(next[range])))
        waiting += 1
      } else if let was, was.rows {
        append(range, rows: before.rows[was.turn.rows], facts: was.turn.facts)
      } else {
        let made = make(next[range])
        append(range, rows: made.rows[...], facts: made.facts)
      }
    }
    return true
  }

  /// Makes the rows of the latest `count` turns still waiting for them, all of them by default, and
  /// puts them before the rows there.
  public mutating func makeRows(turns count: Int = .max) {
    let first = waiting - min(count, waiting)
    guard first < waiting else { return }
    var made: [Row] = []
    for index in first..<waiting {
      let turn = turns[index]
      let result = make(entries[turn.entries])
      turns[index] = Turn(entries: turn.entries, rows: made.count..<made.count + result.rows.count, facts: result.facts)
      made += result.rows
    }
    rows.insert(contentsOf: made, at: 0)
    for index in waiting..<turns.count {
      turns[index].rows = turns[index].rows.lowerBound + made.count..<turns[index].rows.upperBound + made.count
    }
    waiting = first
  }

  /// Takes the entries a batch changed, by id, and those it added at the end of the thread, and
  /// makes again only the turns they are in, after the rows still waiting. False when no entry
  /// changed and no row was made.
  @discardableResult
  public mutating func update(_ thread: ThreadState, changed ids: some Sequence<String>) -> Bool {
    let madeWaiting = waiting > 0
    makeRows()
    let count = entries.count
    guard thread.order.count >= count else { return read(thread) }
    // The first turn split again from its start to the end, and the turns made again in place.
    var from: Int?
    var remade: Set<Int> = []
    var changed = false
    for id in ids {
      guard let at = places[id], at < count else { continue }
      guard let entry = thread.byId[id] else { return read(thread) }
      guard entry != entries[at] else { continue }
      changed = true
      let turn = turnIndex(at)
      // A turn that starts or stops here moves where the one before it ends.
      if starts(entry) != starts(entries[at]) {
        from = min(from ?? turn, max(0, turn - 1))
      } else {
        remade.insert(turn)
      }
      entries[at] = entry
    }
    if thread.order.count > count {
      for id in thread.order[count...] {
        guard let entry = thread.byId[id] else { return read(thread) }
        places[id] = entries.count
        entries.append(entry)
      }
      changed = true
      // The last turn takes the new entries, which may start turns of their own.
      from = min(from ?? max(0, turns.count - 1), max(0, turns.count - 1))
    }
    guard changed else { return madeWaiting }
    let end = from ?? turns.count
    for index in remade.sorted() where index < end { remake(index) }
    if let from { resplit(from) }
    return true
  }

  /// Makes a turn again over the same entries, moving the rows of the turns after it.
  private mutating func remake(_ index: Int) {
    let turn = turns[index]
    let made = make(entries[turn.entries])
    rows.replaceSubrange(turn.rows, with: made.rows)
    let moved = made.rows.count - turn.rows.count
    turns[index] = Turn(
      entries: turn.entries, rows: turn.rows.lowerBound..<turn.rows.lowerBound + made.rows.count, facts: made.facts)
    guard moved != 0 else { return }
    for later in turns.indices.dropFirst(index + 1) {
      turns[later].rows = turns[later].rows.lowerBound + moved..<turns[later].rows.upperBound + moved
    }
  }

  /// Splits the entries again from the start of turn `index` to the end, making each turn there.
  private mutating func resplit(_ index: Int) {
    let start = index < turns.count ? turns[index].entries.lowerBound : 0
    let rowStart = index < turns.count ? turns[index].rows.lowerBound : 0
    turns.removeSubrange(min(index, turns.count)...)
    rows.removeSubrange(rowStart...)
    for range in split(from: start) {
      let made = make(entries[range])
      append(range, rows: made.rows[...], facts: made.facts)
    }
  }

  private mutating func append(_ range: Range<Int>, rows made: ArraySlice<Row>, facts: Facts) {
    let first = rows.count
    rows.append(contentsOf: made)
    turns.append(Turn(entries: range, rows: first..<rows.count, facts: facts))
  }

  /// The turns from `start` to the end of the entries, each from an entry that starts one.
  private func split(from start: Int) -> [Range<Int>] {
    guard start < entries.count else { return [] }
    var ranges: [Range<Int>] = []
    var first = start
    for at in entries.indices.dropFirst(start + 1) where starts(entries[at]) {
      ranges.append(first..<at)
      first = at
    }
    ranges.append(first..<entries.count)
    return ranges
  }

  /// The turn holding the entry at `at`.
  private func turnIndex(_ at: Int) -> Int {
    var low = 0
    var high = turns.count - 1
    while low < high {
      let middle = (low + high + 1) / 2
      if turns[middle].entries.lowerBound <= at { low = middle } else { high = middle - 1 }
    }
    return low
  }
}
