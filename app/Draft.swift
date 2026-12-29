import Foundation

enum Motion {
  case left, right, up, down, stack, moveLeft, moveRight, moveUp, moveDown, sort, older, olderBack
  var command: (UInt32, Int32) {
    switch self {
    case .left: return (1, -1)
    case .right: return (1, 1)
    case .up: return (2, -1)
    case .down: return (2, 1)
    case .stack: return (3, 0)
    case .moveLeft: return (4, -1)
    case .moveRight: return (4, 1)
    case .moveUp: return (5, -1)
    case .moveDown: return (5, 1)
    case .sort: return (6, 0)
    case .older: return (7, 1)
    case .olderBack: return (7, -1)
    }
  }
}

final class Draft {
  private var source: Snapshot
  private let tabs: [Tab]
  private let ids: [String: UInt32]
  private var recent: [UInt32]
  private var initial: [UInt32]
  private var pairs: [UInt32]
  private var memory: [UInt32]
  private var choice: UInt32
  private(set) var layout: [Lane]
  var candidate: String { choice == 0 ? "" : tabs[Int(choice) - 1].id }
  var changed: Bool { pairs != initial }
  init(_ snapshot: Snapshot, recent history: [String]) {
    source = snapshot
    layout = snapshot.lanes
    let all = snapshot.tabs
    tabs = all
    let mapping = Dictionary(
      uniqueKeysWithValues: all.enumerated().map { ($0.element.id, UInt32($0.offset + 1)) })
    ids = mapping
    choice = mapping[snapshot.active] ?? 0
    recent = history.compactMap { mapping[$0] }
    var arr = [UInt32]()
    var last = Array(repeating: UInt32(0), count: max(10, snapshot.lanes.map(\.slot).max() ?? 0))
    let rank = Dictionary(
      uniqueKeysWithValues: history.enumerated().map { ($0.element, $0.offset) })
    for lane in snapshot.lanes.sorted(by: { $0.slot < $1.slot }) {
      if lane.slot > 0,
        let newest = lane.tabs.min(by: { (rank[$0.id] ?? Int.max) < (rank[$1.id] ?? Int.max) })
      {
        last[lane.slot - 1] = mapping[newest.id]!
      }
      for tab in lane.tabs {
        arr.append(mapping[tab.id]!)
        arr.append(UInt32(lane.slot))
      }
    }
    memory = last
    initial = arr
    pairs = arr
  }
  func pick(_ id: String) {
    guard let n = ids[id] else { return }
    choice = n
    if let group = layout.first(where: { $0.tabs.contains { $0.id == id } }), group.slot > 0 {
      memory[group.slot - 1] = n
    }
  }
  func removeSelection() -> Bool {
    guard pairs.count >= 4,
      let i = stride(from: 0, to: pairs.count, by: 2).first(where: { pairs[$0] == choice }),
      let original = stride(from: 0, to: initial.count, by: 2).first(where: {
        initial[$0] == choice
      })
    else { return false }
    let id = candidate
    let removed = choice
    if i + 2 < pairs.count && pairs[i + 3] == pairs[i + 1] {
      choice = pairs[i + 2]
    } else if i >= 2 && pairs[i - 1] == pairs[i + 1] {
      choice = pairs[i - 2]
    } else {
      advance(.right)
    }
    guard choice != removed else { return false }
    source.removeTab(id)
    recent.removeAll { $0 == removed }
    initial.removeSubrange(original...original + 1)
    pairs.removeSubrange(i...i + 1)
    materialize()
    pick(candidate)
    return true
  }
  func advance(_ motion: Motion, slot: Int = 0) {
    guard choice > 0 else { return }
    let (op, arg) = motion.command
    let next = Engine.step(
      &pairs, memory: &memory, recent: recent, choice: choice, op: op,
      arg: slot > 0 ? Int32(slot) : arg)
    guard next > 0, next <= tabs.count else { return }
    choice = next
    if (4...6).contains(op) { materialize() }
  }
  private func materialize() {
    guard changed else {
      layout = source.lanes
      return
    }
    var buckets = [Int: [Tab]]()
    for i in stride(from: 0, to: pairs.count, by: 2) {
      buckets[Int(pairs[i + 1]), default: []].append(tabs[Int(pairs[i]) - 1])
    }
    var result = [Lane]()
    var loose = buckets.removeValue(forKey: 0) ?? []
    let lastLoose = source.lanes.lastIndex { $0.slot == 0 }
    if lastLoose == nil && !loose.isEmpty {
      result.append(Lane(id: "loose:0", name: "", color: "grey", slot: 0, tabs: loose))
    }
    for (i, var lane) in source.lanes.enumerated() {
      if lane.slot == 0 {
        let n = i == lastLoose ? loose.count : min(lane.tabs.count, loose.count)
        lane.tabs = Array(loose.prefix(n))
        loose.removeFirst(n)
      } else {
        lane.tabs = buckets.removeValue(forKey: lane.slot) ?? []
      }
      if !lane.tabs.isEmpty { result.append(lane) }
    }
    let colors = ["blue", "green", "orange", "purple", "cyan", "pink", "yellow", "red", "grey"]
    for i in buckets.keys.sorted() {
      let lane = Lane(
        id: "new:\(i)", name: "Stack \(i)", color: colors[(i - 1) % colors.count], slot: i,
        tabs: buckets[i]!)
      let pos = result.firstIndex { $0.slot > i } ?? result.count
      result.insert(lane, at: pos)
    }
    layout = result
  }
}
