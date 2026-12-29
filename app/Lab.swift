import AppKit
import QuartzCore

func sample() -> Snapshot {
  func lane(
    _ slot: Int, _ name: String, _ color: String, _ items: [(String, String, String, NSColor)]
  ) -> Lane {
    let tabs = items.enumerated().map { i, item in
      let (title, host, symbol, tint) = item
      if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(paletteColors: [tint]))
      {
        SiteIcons.shared.store(icon, for: host)
      }
      return Tab(
        id: "\(slot)-\(i)", title: title, url: "https://\(host)/\(slot)/\(i)", pinned: false)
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
          ("Glass studies", "google.com", "magnifyingglass", .systemCyan),
          ("Reference library", "notion.com", "book.closed.fill", .white),
          ("New releases", "youtube.com", "play.fill", .systemRed),
          ("OpenStreetMap", "openstreetmap.org", "map.fill", .systemGreen),
          ("Framer", "framer.com", "square.3.layers.3d", .white),
          ("Design systems", "figma.com", "swatchpalette.fill", .systemPink),
        ]),
      lane(
        1, "Studio", "blue",
        [
          ("Are.na", "are.na", "asterisk", .white),
          ("Space Grotesk", "fonts.google.com", "textformat", .systemOrange),
          ("Human Interface Guidelines", "apple.com", "apple.logo", .white),
          ("Typography", "figma.com", "swatchpalette.fill", .systemPink),
        ]),
      lane(
        2, "Build", "orange",
        [
          ("Plico", "github.com", "chevron.left.forwardslash.chevron.right", .systemMint),
          ("Release notes", "notion.com", "book.closed.fill", .white),
          ("SwiftUI", "apple.com", "apple.logo", .white),
        ]),
      lane(
        3, "Reading", "green",
        [
          ("The New York Times", "nytimes.com", "newspaper.fill", .white),
          ("Dieter Rams", "wikipedia.org", "globe.europe.africa.fill", .systemTeal),
        ]),
    ], focused: true)
}

#if !DAILY
  func runLab(_ session: Session, _ overlay: Overlay) {
    let initial = sample()
    qualifyClose(initial, overlay)
    let search = Session("Helium", Checkpoints())
    search.receive(initial)
    precondition(search.press(Chord(code: 17)) && search.mode == .search)
    let clickInput = Input(0, search)
    clickInput.cancelPanel()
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
    session.render = { s in scene = s }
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
    precondition(scene == nil)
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
    precondition(requests == 0 && state == initial && scene == nil)
    hold()
    down(38)
    down(37)
    precondition(scene?.candidate == "2-0")
    down(4)
    precondition(scene?.candidate == "1-1")
    up()
    precondition(state.active == "1-1" && scene == nil)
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
      shift.translateX(
        by: round((canvas.width - g.size.width) / 2), yBy: canvas.height / 2 - g.axis)
      shift.concat()
      board.drawForeground()
    }
    func checkLayout() {
      overlay.show(scene!, visible: false)
      overlay.panel.contentView?.layoutSubtreeIfNeeded()
      let strip = board.strip!
      board.validatePresentation(strip)
      precondition(strip.focus.midY == strip.axis && strip.bar.contains(strip.focus))
      precondition(strip.hit(CGPoint(x: strip.focus.midX, y: strip.focus.midY)) == scene!.candidate)
      precondition(
        strip.rows.isEmpty
          || strip.rows.first(where: { $0.tab.id == scene!.candidate })?.rect == strip.focus)
      paint()
    }
    checkLayout()
    down(18)
    checkLayout()
    down(38)
    checkLayout()
    down(38)
    checkLayout()
    down(38)
    checkLayout()
    precondition(board.strip.list.maxY == board.strip.bar.maxY)
    down(40)
    down(40, true)
    checkLayout()
    down(53)
    up()
    hold()
    down(4)
    checkLayout()
    down(4)
    checkLayout()
    down(19, true)
    checkLayout()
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
    qualifySurfaces(overlay, initial)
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
        String(format: "%@ n=%d p50=%.3f p95=%.3f ms", label, sorted.count, sorted[59], sorted[113])
      )
    }
    print(
      "PASS • Shift K captured • Escape • wrap • MRU • sort • cross-stack • stale draft • recovery • native Cmd T • Option L"
    )
  }
  private func downRecent(_ session: Session) {
    precondition(session.press(Chord(code: 48, cmd: false, ctrl: true)))
  }

#endif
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

#if !DAILY
  private func qualifyClose(_ initial: Snapshot, _ overlay: Overlay) {
    var state = initial
    state.active = "0-3"
    let session = Session("Helium", Checkpoints())
    var sent = [Request]()
    var dismissals = 0
    session.send = { sent.append($0) }
    session.render = { scene in
      if let scene {
        overlay.show(scene, visible: false)
        overlay.panel.contentView?.layoutSubtreeIfNeeded()
        overlay.board.validatePresentation(overlay.board.strip)
      } else {
        dismissals += 1
        overlay.hide()
      }
    }
    func key(_ code: Int, shift: Bool = false) {
      precondition(session.press(Chord(code: code, shift: shift)))
      precondition(session.release(code))
    }
    func confirm(_ i: Int) {
      let request = sent[i]
      precondition(request.type == "close" && request.revision == state.revision)
      state.removeTab(request.active)
      state.revision += 1
      state.request = nil
      session.receive(state)
      var reply = state
      reply.request = request.request
      session.receive(reply)
    }
    session.receive(state)
    session.modifiers(cmd: true)
    key(37)
    let baseline = dismissals
    key(13)
    precondition(session.press(Chord(code: 13, repeated: true)))
    precondition(sent.count == 1 && sent[0].active == "0-4")
    precondition(overlay.board.scene?.candidate == "0-5" && session.mode == .held)
    confirm(0)
    precondition(dismissals == baseline && overlay.board.scene?.active == state.active)
    session.modifiers(cmd: false)
    precondition(sent.count == 1 && session.mode == .hidden && overlay.board.scene == nil)

    session.modifiers(cmd: true)
    key(18)
    key(38)
    key(13)
    key(13)
    precondition(sent.count == 2 && sent[1].active == "1-1")
    precondition(overlay.board.scene?.candidate == "1-3")
    key(40)
    precondition(overlay.board.scene?.candidate == "1-0")
    confirm(1)
    precondition(sent.count == 3 && sent[2].active == "1-2" && session.mode == .held)
    session.modifiers(cmd: false)
    precondition(overlay.board.scene == nil && sent.count == 3)
    confirm(2)
    precondition(sent.count == 4 && sent[3].type == "commit" && sent[3].active == "1-0")
    precondition(sent[3].revision == state.revision && sent[3].lanes == state.lanes)
    session.disconnect()

    session.receive(state)
    session.modifiers(cmd: true)
    key(37)
    key(13)
    session.modifiers(cmd: false)
    confirm(4)
    precondition(sent.count == 5 && session.pending == nil && session.mode == .hidden)
    state = initial
    state.active = "0-3"
    session.disconnect()
    session.receive(state)
    session.modifiers(cmd: true)
    key(18)
    key(38, shift: true)
    key(38)
    key(13)
    confirm(5)
    session.modifiers(cmd: false)
    precondition(sent.count == 7 && sent[6].type == "commit" && sent[6].active == state.active)
    precondition(sent[6].lanes[1].tabs.map(\.id) == ["1-1", "1-0", "1-3"])
    session.disconnect()

    for reason in ["escape", "blur", "reorder", "refusal", "page"] {
      session.receive(state)
      session.modifiers(cmd: true)
      key(37)
      key(13)
      key(13)
      let count = sent.count
      var reply = state
      reply.request = sent.last!.request
      reply.revision += 1
      if reason != "refusal" { reply.removeTab(sent.last!.active) }
      if reason == "escape" { key(53) }
      if reason == "blur" { session.resign() }
      if reason == "reorder" { reply.lanes[0].tabs.reverse() }
      if reason == "page" { reply.active = "1-0" }
      session.receive(reply)
      session.modifiers(cmd: false)
      precondition(sent.count == count && session.mode == .hidden && session.pending == nil)
      session.disconnect()
    }
    print(
      "PASS Cmd W held across live changes, rapid closes, release, repeat, focus loss and stale replies"
    )
  }

  private func qualifySurfaces(_ overlay: Overlay, _ snapshot: Snapshot) {
    let board = overlay.board
    var s = Scene(
      browser: "Ardia", lanes: snapshot.lanes, active: snapshot.active, candidate: "1-1", status: ""
    )
    func check() {
      overlay.show(s, visible: false)
      overlay.panel.contentView?.layoutSubtreeIfNeeded()
      board.validatePresentation(board.strip)
    }
    for id in ["1-0", "2-2", "0-5", "1-3", "1-1", "0-2"] {
      s.candidate = id
      check()
      precondition(board.strip.hit(CGPoint(x: board.strip.focus.midX, y: board.strip.axis)) == id)
      precondition(!board.motionActive)
    }
    s.query = "synthetic"
    s.candidate = "2-1"
    check()
    s.lanes = []
    s.candidate = ""
    check()
    precondition(board.strip.rows.isEmpty && board.strip.focus.isEmpty)
    s.query = nil
    s.lanes = [snapshot.lanes[1]]
    s.candidate = "1-2"
    s.recovery = true
    check()
    precondition(!board.strip.footer.isEmpty && board.strip.footer.minY > board.strip.list.maxY)
    s.recovery = false
    s.lanes[0].slot = 4096
    s.lanes[0].name = String(repeating: "Long group ", count: 100)
    for i in 4..<90 {
      var tab = snapshot.lanes[1].tabs[0]
      tab.id = "overflow-\(i)"
      s.lanes[0].tabs.append(tab)
    }
    s.candidate = "overflow-45"
    check()
    precondition(board.strip.rows.count <= 13 && board.strip.selected == 45)
    let narrow = Strip(s, within: NSSize(width: 360, height: 450))
    precondition(
      narrow.list.contains(narrow.focus) && narrow.bar.contains(narrow.focus)
        && narrow.rows.count <= 7)
    s.lanes.insert(snapshot.lanes[0], at: 0)
    s.active = s.candidate
    s.candidate = "0-0"
    let collapsed = Strip(s, within: NSSize(width: 1200, height: 720))
    let stack = collapsed.cells.last!
    precondition(stack.previews.map(\.id) == ["1-0", "1-1", "1-2", s.active])
    precondition(collapsed.hit(CGPoint(x: stack.mark(3), y: collapsed.axis)) == s.active)
    overlay.hide()
    precondition(board.scene == nil && board.strip == nil)
    s.lanes = snapshot.lanes
    s.candidate = "1-0"
    board.update(s, Strip(s, within: NSSize(width: 1200, height: 720)), motion: true, time: 1.0)
    precondition(board.motionActive)
    for i in 0..<20 {
      s.candidate = i % 2 == 0 ? "1-1" : "1-0"
      board.update(
        s, Strip(s, within: NSSize(width: 1200, height: 720)), motion: true,
        time: 1.01 + Double(i) * 0.016)
    }
    precondition(board.scene.candidate == "1-0" && !board.motionActive)
    board.stop()
    board.update(s, Strip(s, within: NSSize(width: 1200, height: 720)), motion: false)
    precondition(!board.motionActive)
    board.stop()
    print(
      "PASS native glass geometry, hit testing, search, recovery, overflow, rapid reversal and reduced motion"
    )
  }
#endif
