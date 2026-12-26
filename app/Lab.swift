import AppKit
import QuartzCore

func sample() -> Snapshot {
  func lane(_ slot: Int, _ name: String, _ color: String, _ items: [(String, String)]) -> Lane {
    let tabs = items.enumerated().map { i, pair in
      Tab(id: "\(slot)-\(i)", title: pair.0, url: "https://\(pair.1)/\(slot)/\(i)", pinned: false)
    }
    for tab in tabs {
      let dir = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Sites")
      if let data = try? Data(contentsOf: dir.appendingPathComponent(tab.host + ".png")) {
        SiteIcons.shared.store(data, for: tab.host)
      }
    }
    return Lane(
      id: slot == 0 ? "loose:0" : "group-\(slot)", name: name, color: color, slot: slot, tabs: tabs)
  }
  return Snapshot(
    epoch: "preview", revision: 1, window: "preview", active: "1-0",
    lanes: [
      lane(
        0, "", "grey",
        [
          ("Glass studies", "google.com"), ("Reference library", "notion.com"),
          ("New releases", "youtube.com"), ("OpenStreetMap", "openstreetmap.org"),
          ("Framer", "framer.com"), ("Design systems", "figma.com"),
        ]),
      lane(
        1, "Studio", "blue",
        [
          ("Are.na", "are.na"), ("Space Grotesk", "fonts.google.com"),
          ("Human Interface Guidelines", "apple.com"), ("Typography", "figma.com"),
        ]),
      lane(
        2, "Build", "orange",
        [
          ("Plico", "github.com"), ("Release notes", "notion.com"), ("SwiftUI", "apple.com"),
        ]),
      lane(
        3, "Reading", "green",
        [
          ("The New York Times", "nytimes.com"), ("Dieter Rams", "wikipedia.org"),
        ]),
    ], focused: true)
}

func runLab(_ session: Session, _ overlay: Overlay, _ output: URL) throws {
  let initial = sample()
  let search = Session("Helium", Checkpoints())
  search.receive(initial)
  precondition(search.press(Chord(code: 17)) && search.mode == .search)
  let clickInput = Input(0, search)
  precondition(!clickInput.handle(.leftMouseDown, CGEvent(source: nil)!))
  precondition(search.mode == .hidden)
  search.authorized = { true }
  precondition(search.press(Chord(code: 41)) && search.mode == .edit)
  var navigated = initial
  navigated.lanes[1].tabs[0].title = "Updated title"
  precondition(navigated.sameTargets(initial))
  search.receive(navigated)
  precondition(search.mode == .edit)
  navigated.lanes[1].tabs[0].url = "https://example.org/new"
  navigated.revision += 1
  search.receive(navigated)
  precondition(search.mode == .hidden && !search.press(Chord(code: 0, cmd: false, text: "a")))
  let burst = Session("Ardia", Checkpoints())
  var sent = [Request]()
  burst.send = { sent.append($0) }
  burst.receive(initial)
  for _ in 0..<2 {
    burst.modifiers(cmd: true)
    precondition(burst.press(Chord(code: 37)))
    burst.modifiers(cmd: false)
  }
  precondition(sent.count == 1 && sent.first?.active == "2-0")
  var ack = initial
  ack.revision += 1
  ack.active = sent[0].active
  ack.request = sent[0].request
  burst.receive(ack)
  precondition(sent.count == 2 && sent[1].active == "3-0")
  precondition(burst.press(Chord(code: 4)))
  burst.resign()
  ack.active = sent[1].active
  ack.request = sent[1].request
  ack.revision += 1
  burst.receive(ack)
  precondition(sent.count == 2)
  print("PASS search cancellation, queued navigation and focus loss")
  var state = initial
  var requests = 0
  var scene: Scene?
  session.render = { s, _ in scene = s }
  session.send = { req in
    requests += 1
    precondition(
      req.window == state.window && req.revision == state.revision && req.epoch == state.epoch)
    state.revision += 1
    state.active = req.active
    state.lanes = req.lanes
    state.request = req.request
    session.receive(state)
    state.request = nil
  }
  session.receive(initial)
  func down(_ k: Int, _ shifted: Bool = false) {
    precondition(session.press(Chord(code: k, shift: shifted)))
    precondition(session.release(k))
  }
  func hold() { session.modifiers(cmd: true) }
  func up() { session.modifiers(cmd: false) }
  hold()
  down(40, true)
  precondition(session.draft?.layout[1].tabs.last?.id == "1-0" && requests == 0)
  down(53)
  up()
  precondition(requests == 0 && state == initial)
  hold()
  down(38)
  down(37)
  precondition(scene?.candidate == "2-0")
  down(4)
  precondition(scene?.candidate == "1-1")
  up()
  precondition(state.active == "1-1")
  hold()
  down(19, true)
  precondition(session.draft?.candidate == "1-2")
  up()
  precondition(state.lanes[2].tabs.first?.id == "1-1")
  hold()
  down(18)
  down(4, true)
  up()
  precondition(state.lanes[0].tabs.last?.id == "1-2")
  hold()
  down(37, true)
  up()
  precondition(state.lanes[1].tabs.first?.id == "1-2")
  let before = state
  state.lanes.remove(at: 2)
  state.revision += 1
  session.receive(state)
  session.history.flush()
  precondition(session.press(Chord(code: 15, alt: true)))
  precondition(session.mode == .recovery && scene?.lanes == before.lanes)
  down(36)
  precondition(state.lanes == before.lanes)
  hold()
  down(40, true)
  state.revision += 1
  state.lanes[1].tabs.reverse()
  session.receive(state)
  let count = requests
  up()
  precondition(requests == count && session.mode == .hidden)
  precondition(!session.press(Chord(code: 17)))
  precondition(!session.press(Chord(code: 37, cmd: false, alt: true)))
  var invalid = state
  invalid.lanes.append(invalid.lanes[0])
  precondition(!invalid.valid)
  session.modifiers(cmd: false, ctrl: true)
  downRecent(session)
  session.modifiers(cmd: false)
  precondition(state.active != before.active)
  state = initial
  state.revision = 100
  session.receive(state)
  hold()
  down(19)
  down(38)
  let board = overlay.board
  var model = [Double]()
  var pixels = [Double]()
  let canvas = NSSize(width: 1120, height: 540)
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(canvas.width * 2), pixelsHigh: Int(canvas.height * 2),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  rep.size = canvas
  func paint() {
    let g = board.strip!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let bitmap = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap.cgContext, flipped: true)
    let t = NSAffineTransform()
    t.translateX(by: 0, yBy: canvas.height)
    t.scaleX(by: 1, yBy: -1)
    t.concat()
    NSColor.clear.setFill()
    NSRect(origin: .zero, size: canvas).fill(using: .copy)
    let shift = NSAffineTransform()
    shift.translateX(by: round((canvas.width - g.size.width) / 2), yBy: canvas.height / 2 - g.axis)
    shift.concat()
    let path = NSBezierPath(cgPath: g.outline())
    NSGradient(
      starting: NSColor(white: 0.235, alpha: 0.98), ending: NSColor(white: 0.135, alpha: 0.98))!
      .draw(in: path, angle: 90)
    board.draw(board.bounds)
  }
  func capture(_ name: String) throws {
    overlay.show(scene!, visible: false)
    overlay.panel.contentView?.layoutSubtreeIfNeeded()
    let strip = board.strip!
    precondition(strip.focus.midY == strip.axis && strip.bar.contains(strip.focus))
    precondition(
      strip.rows.isEmpty
        || strip.rows.first(where: { $0.tab.id == scene!.candidate })?.rect == strip.focus)
    paint()
    try rep.representation(using: .png, properties: [:])!.write(
      to: output.deletingLastPathComponent().appendingPathComponent(name + ".png"), options: .atomic
    )
  }
  try capture("build")
  down(18)
  try capture("stack")
  down(38)
  try capture("within")
  try capture("preview")
  down(38)
  try capture("down")
  down(38)
  try capture("bottom")
  precondition(board.strip.list.maxY == board.strip.bar.maxY)
  down(40)
  down(40, true)
  try capture("move")
  down(53)
  up()
  hold()
  down(4)
  try capture("loose")
  down(4)
  try capture("left")
  down(19, true)
  try capture("send")
  down(53)
  up()
  hold()
  down(37)
  let compact = NSSize(width: 390, height: 520)
  let full = NSSize(width: 1440, height: 900)
  let width = Strip(scene!, within: full).bar.width
  for _ in 0..<40 {
    down(37)
    precondition(Strip(scene!, within: full).bar.width == width)
    let layout = Strip(scene!, within: compact)
    precondition(
      layout.bar.contains(layout.focus) && layout.size.width <= compact.width
        && layout.size.height <= compact.height)
  }
  for i in 0..<125 {
    autoreleasepool {
      let start = CACurrentMediaTime()
      down(i % 3 == 0 ? 37 : 38)
      overlay.show(scene!, visible: false)
      let end = CACurrentMediaTime()
      paint()
      if i >= 5 {
        model.append((end - start) * 1000)
        pixels.append((CACurrentMediaTime() - start) * 1000)
      }
    }
  }
  for (label, values) in [("step", model), ("offscreen pixels", pixels)] {
    let sorted = values.sorted()
    print(
      String(format: "%@ n=%d p50=%.3f p95=%.3f ms", label, sorted.count, sorted[59], sorted[113]))
  }
  print(
    "PASS • Shift K captured • Escape • wrap • MRU • sort • cross-stack • stale draft • recovery • native Cmd T • Option L"
  )
}
private func downRecent(_ session: Session) {
  precondition(session.press(Chord(code: 48, cmd: false, ctrl: true)))
}

func measure(_ session: Session, finish: @escaping () -> Void) {
  func line(_ s: String) {
    print(s)
    fflush(stdout)
  }
  session.acknowledged = { s in
    if s.error != nil {
      line("ERROR")
      finish()
      return
    }
    line("ACK \(DispatchTime.now().uptimeNanoseconds)")
  }
  session.ready = {
    line("READY")
    DispatchQueue.global(qos: .userInitiated).async {
      while let input = readLine(), ["l", "h", "L", "H"].contains(input) {
        DispatchQueue.main.async {
          let start = DispatchTime.now().uptimeNanoseconds
          session.modifiers(cmd: true)
          for turn in 0..<(input == input.uppercased() ? 13 : 1) {
            let code = (input.lowercased() == "l") == (turn % 2 == 0) ? 37 : 4
            _ = session.press(Chord(code: code))
            _ = session.release(code)
          }
          session.modifiers(cmd: false)
          line("START \(start)")
        }
      }
      DispatchQueue.main.async { finish() }
    }
  }
}
