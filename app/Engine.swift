enum Engine {
  static func enter() {
    #if BLOOD
      precondition(blood_thread_enter() == 0)
    #endif
  }
  static func leave() {
    #if BLOOD
      blood_thread_leave()
    #endif
  }
  static func step(
    _ pairs: inout [UInt32], memory: inout [UInt32], recent: [UInt32],
    choice: UInt32, op: UInt32, arg: Int32
  ) -> UInt32 {
    #if BLOOD
      let result: UInt32
      if op == 7 {
        result = plico_recent(recent, recent.count, choice, arg)
      } else {
        let n = pairs.count
        let m = memory.count
        result = plico_step(&pairs, n, choice, &memory, m, op, arg)
      }
      return blood_last_trap_code() == 0 ? result : 0
    #else
      return portable(&pairs, memory: &memory, recent: recent, choice: choice, op: op, arg: arg)
    #endif
  }

  #if !BLOOD || COMPARE
    static func portable(
      _ pairs: inout [UInt32], memory: inout [UInt32], recent: [UInt32],
      choice: UInt32, op: UInt32, arg: Int32
    ) -> UInt32 {
      let delta = Int(arg)
      if op == 7 {
        guard let i = recent.firstIndex(of: choice) else { return 0 }
        return recent[(i + recent.count + delta) % recent.count]
      }
      let count = pairs.count / 2
      guard let i = (0..<count).first(where: { pairs[2 * $0] == choice }) else { return 0 }
      func slot(_ k: Int) -> Int { Int(pairs[k * 2 + 1]) }
      let source = slot(i)
      func lane(_ group: Int) -> Range<Int> {
        let start = (0..<count).first { slot($0) >= group } ?? count
        return start..<((start..<count).first { slot($0) > group } ?? count)
      }
      func select(_ k: Int) -> UInt32 {
        let id = pairs[k * 2]
        if slot(k) > 0 && slot(k) <= memory.count { memory[slot(k) - 1] = id }
        return id
      }
      func remembered(_ group: Int) -> Int {
        let range = lane(group)
        guard !range.isEmpty else { return i }
        guard group > 0 && group <= memory.count else { return range.lowerBound }
        return range.first { pairs[2 * $0] == memory[group - 1] } ?? range.lowerBound
      }
      let span = lane(source)
      func across(_ d: Int) -> Int {
        let edge = source == 0 ? i : d > 0 ? span.upperBound - 1 : span.lowerBound
        let k = (edge + count + d) % count
        return slot(k) == 0 ? k : slot(k) == source ? i : remembered(slot(k))
      }
      func move(_ to: Int, _ target: Int) {
        pairs.removeSubrange((2 * i)..<(2 * i + 2))
        pairs.insert(contentsOf: [choice, UInt32(target)], at: 2 * to)
      }
      switch op {
      case 1: return select(across(delta))
      case 2, 5:
        guard source != 0 else { return choice }
        let k = span.lowerBound + (i - span.lowerBound + span.count + delta) % span.count
        if op == 2 { return select(k) }
        move(k, source)
        return choice
      case 3: return lane(delta).isEmpty ? choice : select(remembered(delta))
      case 4, 6:
        if op == 4 && source == 0 && (delta < 0 || i + 1 < span.upperBound) {
          if i + delta >= 0 { move(i + delta, source) }
          return choice
        }
        let target = op == 6 ? delta : source + delta
        let destination = lane(target)
        guard target != source, target >= 0, target <= 4096,
          target <= 10 || (op == 4 ? target <= slot(count - 1) : !destination.isEmpty)
        else { return choice }
        let k = i + 1 < span.upperBound ? i + 1 : i > span.lowerBound ? i - 1 : across(1)
        let returning = op == 6 && slot(k) == target
        let next = op == 6 ? select(k) : choice
        if source > 0 && source <= memory.count && memory[source - 1] == choice {
          memory[source - 1] = 0
        }
        let edge = target == 0 ? destination.upperBound : destination.lowerBound
        move(edge > i ? edge - 1 : edge, target)
        if target > 0 && target <= memory.count { memory[target - 1] = returning ? next : choice }
        return next
      default: return 0
      }
    }
  #endif
}
