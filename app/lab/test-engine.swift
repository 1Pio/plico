@main
struct CompareEngines {
  static func main() {
    Engine.enter()
    defer { Engine.leave() }
    var seed: UInt64 = 20_261_227
    func random(_ n: Int) -> Int {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Int(seed >> 32) % n
    }
    for fixture in 0..<256 {
      let limit = fixture % 2 == 0 ? 10 : 21
      let size = random(64) + 1
      var slots = (1...size).map { _ in UInt32(max(0, random(limit + 6) - 5)) }.sorted()
      if fixture == 0 { slots = slots.map { _ in 0 } }
      let recent = (1...size).map { UInt32($0) }
      var pairs = zip(recent, slots).flatMap { [$0, $1] }
      var memory = [UInt32](repeating: 0, count: limit)
      var choice = UInt32(random(size) + 1)
      var testPairs = pairs
      var testMemory = memory
      for iteration in 0..<128 {
        let op = UInt32(random(7) + 1)
        let arg: Int32 = op == 3 || op == 6 ? Int32(random(10) + 1) : random(2) == 0 ? -1 : 1
        let alt = Engine.portable(
          &testPairs, memory: &testMemory, recent: recent, choice: choice, op: op, arg: arg)
        choice = Engine.step(
          &pairs, memory: &memory, recent: recent, choice: choice, op: op, arg: arg)
        precondition(
          choice > 0 && choice == alt && testPairs == pairs && memory == testMemory,
          "Engine mismatch in fixture \(fixture) sequence \(iteration)")
      }
    }
    print("PASS 32,768 Swift and Blood steps including recency, sparse and overflow stacks")
  }
}
