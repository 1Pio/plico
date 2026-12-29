import Foundation

private final class Inbox {
  private let lock = NSCondition()
  private var received: [Snapshot] = []

  func push(_ value: Snapshot) {
    lock.lock()
    received.append(value)
    lock.signal()
    lock.unlock()
  }
  func next(_ predicate: (Snapshot) -> Bool) -> Snapshot {
    lock.lock()
    defer { lock.unlock() }
    let end = Date(timeIntervalSinceNow: 8)
    while true {
      while !received.isEmpty {
        let state = received.removeFirst()
        precondition(state.valid, state.error ?? "invalid workspace")
        if predicate(state) { return state }
      }
      precondition(lock.wait(until: end), "Ardia event timed out")
    }
  }
}

@main
struct ArdiaRegression {
  static func main() throws {
    Engine.enter()
    defer { Engine.leave() }
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      .appendingPathComponent(".local/ardia-lab")
    let profile = root.appendingPathComponent("profile")
    let pid = try String(contentsOf: root.appendingPathComponent("pid"), encoding: .utf8)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let inbox = Inbox()
    let client = try Ardia(
      profile: profile, pid: Int32(pid)!, qualification: true, receive: inbox.push)
    let invalidProfile = root.appendingPathComponent("missing")
    precondition(
      (try? Ardia(
        profile: invalidProfile, pid: Int32(pid)!, qualification: true, receive: inbox.push)) == nil
    )
    client.start()
    defer { client.stop() }
    let baseline = inbox.next { _ in true }
    precondition(baseline.profile?.utf8.count == 64)
    precondition((baseline.windowCount ?? 0) > 0)
    if baseline.windowCount != 1 {
      precondition(
        baseline.left != nil && baseline.top != nil && (baseline.width ?? 0) > 0
          && (baseline.height ?? 0) > 0)
    }
    let prefix = "Plico-" + UUID().uuidString.prefix(6)
    let names = [prefix + "-A", prefix + "-B"]
    func command(_ args: [String]) throws {
      let p = Process()
      p.executableURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        ".local/bin/ardia")
      p.arguments = ["--data-dir", profile.path] + args
      p.standardOutput = FileHandle.nullDevice
      try p.run()
      p.waitUntilExit()
      precondition(p.terminationStatus == 0)
    }
    func send(_ request: Request, stale: Bool = false, line: UInt = #line) -> Snapshot {
      client.send(request)
      let result = inbox.next { $0.request == request.request }
      precondition(
        stale == (result.error != nil),
        "Operation at line \(line), revision \(request.revision) to \(result.revision): \(result.error ?? "accepted obsolete command")"
      )
      return result
    }
    let ops = names.enumerated().map { i, name in
      [
        "op": "group.create", "name": name, "color": i == 0 ? "blue" : "green", "pinned": false,
        "urls": (0...2).map { "https://example.com/#\(name)-\($0)" },
      ] as [String: Any]
    }
    let data = try JSONSerialization.data(withJSONObject: ["ops": ops])
    try command(["call", "apply", "--params", String(decoding: data, as: UTF8.self)])
    let created = inbox.next { s in
      names.allSatisfy { name in s.lanes.contains { $0.name == name && $0.tabs.count == 3 } }
    }
    var state = send(Request("commit", baseline), stale: true)
    let a = created.lanes.firstIndex { $0.name == names[0] }!
    let b = created.lanes.firstIndex { $0.name == names[1] }!
    var omitted = state.lanes
    omitted[a].tabs.removeFirst()
    state = send(Request("restore", state, layout: omitted), stale: true)
    precondition(state.sameLayout(created))
    state = send(Request("commit", state, target: state.lanes[a].tabs[0].id))
    let folder = root.appendingPathComponent("regression-" + UUID().uuidString)
    let snapshots = try Checkpoints(directory: folder)
    let driver = Session("Ardia", snapshots)
    func publish(_ state: Snapshot) {
      var fresh = state
      fresh.request = nil
      driver.receive(fresh)
    }
    var sent = 0
    driver.send = { req in
      sent += 1
      state = send(req)
      driver.receive(state)
    }
    publish(state)
    let previous = state.lanes[a].tabs
    driver.modifiers(cmd: true)
    precondition(driver.press(Chord(code: 40, shift: true)))
    precondition(driver.release(40))
    precondition(sent == 0)
    driver.modifiers(cmd: false)
    precondition(
      sent == 1
        && state.lanes[a].tabs.map(\.id) == [previous[1].id, previous[2].id, previous[0].id])
    precondition(state.tabs.count == created.tabs.count)
    print("Cmd+Shift+K consumed by Session, wrap + Ardia commit verified")
    var draft = state.lanes
    draft[a].tabs.swapAt(0, 1)
    draft[b].tabs.insert(draft[a].tabs.removeLast(), at: 1)
    state = send(Request("commit", state, layout: draft))
    publish(state)
    let before = state
    try command(["groups", "close", state.lanes[a].id])
    state = inbox.next { s in !s.lanes.contains { $0.name == names[0] } }
    publish(state)
    snapshots.flush()
    let reopened = try Checkpoints(directory: folder)
    precondition(reopened.options(for: state).first?.lanes.map(\.id) == before.lanes.map(\.id))
    precondition(driver.press(Chord(code: 15, alt: true)))
    precondition(driver.mode == .recovery)
    precondition(driver.press(Chord(code: 36, cmd: false)))
    precondition(sent == 2)
    print("Persisted checkpoint, recovery preview + Return verified")
    precondition(state.lanes.map(\.slot) == before.lanes.map(\.slot))
    precondition(state.lanes.flatMap(\.tabs).map(\.url) == before.tabs.map(\.url))
    precondition(state.lanes[a].color == "blue" && state.lanes[a].name == names[0])
    let saved = state
    let group = state.lanes[b]
    state = send(Request("commit", state, target: group.tabs[0].id))
    publish(state)
    func key(_ code: Int) {
      precondition(driver.press(Chord(code: code)) && driver.release(code))
    }
    driver.modifiers(cmd: true)
    key(38)
    precondition(driver.draft?.candidate == group.tabs[1].id)
    key(13)
    precondition(driver.mode == .held && driver.draft?.candidate == group.tabs[2].id)
    precondition(state.active == group.tabs[0].id && state.tabs.count == saved.tabs.count - 1)
    precondition(!state.tabs.contains { $0.id == group.tabs[1].id })
    key(40)
    precondition(driver.draft?.candidate == state.active)
    key(13)
    precondition(driver.mode == .held && !state.tabs.contains { $0.id == group.tabs[0].id })
    let successor = state.active
    driver.modifiers(cmd: false)
    precondition(driver.mode == .hidden && state.active == successor && sent == 4)
    print("Cmd W closed background and active tabs in Ardia without interrupting navigation")
    precondition(driver.press(Chord(code: 15, alt: true)) && driver.mode == .recovery)
    precondition(driver.press(Chord(code: 36, cmd: false)) && sent == 5)
    precondition(state.lanes[b].tabs.map(\.url) == saved.lanes[b].tabs.map(\.url))
    print("Recovered two consecutive closes at the front of an Ardia group")
    let middle = state
    state = send(Request("close", state, target: state.lanes[b].tabs[1].id))
    state = send(Request("restore", state, target: middle.active, layout: middle.lanes))
    precondition(state.lanes[b].tabs.map(\.url) == saved.lanes[b].tabs.map(\.url))
    state = send(Request("commit", state, target: baseline.active))
    for lane in state.lanes where names.contains(lane.name) {
      precondition(lane.tabs.allSatisfy { $0.url.hasPrefix("https://example.com/#" + prefix) })
      try command(["groups", "close", lane.id])
    }
    let end = inbox.next { s in s.tabs.map(\.id) == baseline.tabs.map(\.id) }
    precondition(end.sameLayout(baseline))
    client.suspend()
    client.start()
    let resumed = inbox.next { $0.revision > end.revision && $0.error == nil }
    precondition(resumed.sameLayout(end) && resumed.profile == end.profile)
    print("Validated profile scope, restore rejection and resumed Ardia event stream")
    print(
      "Passed live events, stale rejection, activation, intra/inter-group moves, whole-group and middle-tab recovery, exact cleanup"
    )
  }
}
