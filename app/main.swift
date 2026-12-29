import AppKit

let args = CommandLine.arguments
#if DAILY
  let action = args.dropFirst().first ?? "--settings"
#else
  let action = args.dropFirst().first ?? "--demo"
#endif
let root = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
  .deletingLastPathComponent()
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Engine.enter()
#if DAILY
  let control = DailyController()
  if action == "--check-settings" {
    control.checkSetup()
    Engine.leave()
    exit(0)
  }
  if action == "--refresh-bridge" {
    if HeliumRegistration.isEnabled && !HeliumRegistration.paths.matchesBundle {
      do {
        let lock = try HeliumRegistration.paths.acquire()
        defer { close(lock) }
        try HeliumRegistration.enable()
        guard HeliumRegistration.paths.matchesBundle else { throw HeliumSetupError.changed }
        print("Verified Helium bridge update. Reload Plico in helium://extensions.")
      } catch {
        fputs(error.localizedDescription + "\n", stderr)
        exit(65)
      }
    }
    Engine.leave()
    exit(0)
  }
  if action == "--diagnose" {
    print(
      "Shortcuts: native registrations", "Ardia CLI:", Ardia.cliAvailable,
      "Helium registered:", HeliumRegistration.isEnabled, "legacy active:",
      HeliumRegistration.legacyRunning)
    print(
      "Ardia endpoint and signatures:", Ardia.installationStatus(),
      "Ardia enabled:", control.enabled, "Helium files match:",
      HeliumRegistration.paths.matchesBundle,
      "Helium connected:", HeliumRegistration.isConnected)
    Engine.leave()
    exit(0)
  }
  if action.hasPrefix("chrome-extension://") {
    guard let host = Helium(root: root, origin: action), host.isDaily else { exit(65) }
    control.runHost(host)
  }
  if action != "--demo" && action != "--check-demo" {
    app.delegate = control
    app.run()
    exit(0)
  }
#endif
let demoTest = action == "--check-demo"
let demo = action == "--demo" || demoTest
let benchmark = action == "--measure-ardia"
let test = action == "--test"
let checkIcons = action == "--check-icons"
let panelTest = action == "--check-panel" || checkIcons
let manual = action == "--panel" || panelTest
let ardia = action == "--ardia" || benchmark || manual
let helium = Helium(root: root, origin: action)
if helium?.isDaily == true { exit(65) }
guard demo || benchmark || test || ardia || helium != nil else { exit(64) }
let folder =
  helium?.profile
  ?? (ardia
    ? root.appendingPathComponent(".local/ardia-lab")
    : root.appendingPathComponent(".local/next-demo/\(UUID().uuidString)"))
let history =
  try demo ? Checkpoints() : Checkpoints(directory: folder.appendingPathComponent("Plico"))
let session = Session(helium == nil ? "Ardia" : "Helium", history)
var adapter: Ardia?
var input: Input?
var monitor: Any?
var panelKeys: PanelShortcuts?
var activity: NSObjectProtocol?
var termination: NSObjectProtocol?
var board: Overlay?
func finish() {
  history.flush()
  adapter?.stop()
  Engine.leave()
  exit(0)
}

func ownKeyboard() {
  if let board, !demoTest && !panelTest { panelKeys = PanelShortcuts(board.panel, session) }
  monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { event in
    guard demoTest || (board?.panel.isKeyWindow == true && app.isActive) else { return event }
    let f = event.modifierFlags
    if event.type == .flagsChanged {
      if f.contains(.control) || session.mode == .recent {
        session.modifiers(cmd: false, ctrl: f.contains(.control))
      }
      return event
    }
    let code = Int(event.keyCode)
    if event.type == .keyUp { return session.release(code) ? nil : event }
    if f.contains(.command) && code == 12
      || code == 53 && session.mode == .latched && session.draft?.changed != true
    {
      finish()
    }
    if session.pending != nil && session.mode == .hidden { return nil }
    let direct =
      !f.contains(.option) && !f.contains(.control)
      && Chord.navigation.contains(code)
    return session.press(
      Chord(
        code: code, cmd: direct || f.contains(.command), shift: f.contains(.shift),
        ctrl: f.contains(.control), alt: f.contains(.option), repeated: event.isARepeat))
      ? nil : event
  }
}

func display(_ s: Scene?) {
  if let s {
    if board == nil { board = Overlay(interactive: demo || manual) }
    board?.board.select = { session.click($0) }
    board?.board.step = { direction in
      session.scroll(direction)
    }
    board?.show(s, visible: !benchmark && !demoTest && !panelTest)
    if let input { board?.focusKeys(input, enabled: session.mode.takesFocus) }
  } else {
    if let input { board?.focusKeys(input, enabled: false) }
    board?.hide()
  }
}
SiteIcons.shared.changed = { board?.board.refreshIcons() }
session.render = display
if test {
  #if !DAILY
    checkKeyboard(sample())
    runLab(session, Overlay())
  #endif
  finish()
} else if demo {
  if !demoTest { app.setActivationPolicy(.regular) }
  var fixture = sample()
  fixture.active = "0-4"
  session.receive(fixture)
  var updating = false
  session.send = { r in
    updating = true
    if r.type == "close" {
      if fixture.tabs.count > 1 {
        fixture.removeTab(r.active)
        if fixture.active == r.active {
          fixture.active = session.draft?.candidate ?? fixture.tabs[0].id
        }
      }
    } else {
      fixture.active = r.active
      fixture.lanes = r.lanes
    }
    fixture.revision += 1
    fixture.request = r.request
    session.receive(fixture)
    if session.mode == .hidden { _ = session.press(Chord(code: 11)) }
    updating = false
  }
  session.render = { s in
    if let s {
      display(s)
    } else if session.pending == nil && !updating {
      _ = session.press(Chord(code: 11))
    }
  }
  _ = session.press(Chord(code: 11))
  ownKeyboard()
  if demoTest {
    func keyPress(_ key: Int, _ text: String) {
      for kind in [NSEvent.EventType.keyDown, .keyUp] {
        let event = NSEvent.keyEvent(
          with: kind, location: .zero, modifierFlags: key == 36 || key == 38 ? [] : [.command],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: board!.panel.windowNumber,
          context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false,
          keyCode: UInt16(key))!
        app.sendEvent(event)
      }
      precondition(session.mode == .latched)
    }
    for (key, text) in [(19, "2"), (38, "j"), (36, "\r"), (40, "k"), (36, "\r"), (36, "\r")] {
      keyPress(key, text)
      if key == 19 { precondition(session.draft?.candidate == "2-0") }
      if key == 38 { precondition(session.draft?.candidate == "2-1") }
    }
    precondition(fixture.active == "2-0" && board?.panel.canBecomeKey == true)
    for mask: NSEvent.ModifierFlags in [[.command, .shift], [.shift]] {
      for kind in [NSEvent.EventType.keyDown, .keyUp] {
        app.sendEvent(
          NSEvent.keyEvent(
            with: kind, location: .zero, modifierFlags: mask,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: board!.panel.windowNumber,
            context: nil, characters: "$", charactersIgnoringModifiers: "4", isARepeat: false,
            keyCode: 21)!)
      }
      precondition(
        session.draft?.layout.last?.slot == 4
          && session.draft?.layout.last?.tabs.first?.id == fixture.active)
      precondition(session.press(Chord(code: 53, cmd: false)))
      precondition(session.mode == .latched && session.draft?.changed == false)
    }
    keyPress(38, "j")
    keyPress(13, "w")
    precondition(fixture.active == "2-0" && !fixture.tabs.contains { $0.id == "2-1" })
    precondition(board?.board.scene?.candidate == "2-2" && board?.board.scene?.active == "2-0")
    keyPress(40, "k")
    keyPress(13, "w")
    precondition(fixture.active == "2-2" && !fixture.tabs.contains { $0.id == "2-0" })
    precondition(board?.board.scene?.candidate == "2-2")
    print(
      "PASS Practice focus, repeated selections, Cmd Shift 4, Shift 4 and Cmd W on background and active tabs"
    )
    finish()
  }
  DispatchQueue.main.async {
    app.activate()
    board?.panel.makeKeyAndOrderFront(nil)
    board?.panel.makeFirstResponder(board?.board)
  }
} else {
  let pid: Int32
  if let helium {
    pid = helium.pid
    session.send = helium.send
  } else {
    let pidText = try String(contentsOf: folder.appendingPathComponent("pid"), encoding: .utf8)
    guard let id = Int32(pidText.trimmingCharacters(in: .whitespacesAndNewlines)) else { exit(65) }
    pid = id
    adapter = try Ardia(
      profile: folder.appendingPathComponent("profile"), pid: id,
      qualification: benchmark || panelTest, panelOwned: manual
    ) { s in
      DispatchQueue.main.async {
        session.receive(s)
        if s.error == nil { SiteIcons.shared.load(s.tabs) }
      }
    }
    SiteIcons.shared.fetch = { tabs in adapter?.iconsFor(tabs) }
    session.send = adapter!.send
  }
  if manual {
    if !panelTest { app.setActivationPolicy(.regular) }
    session.render = { s in
      if let s {
        display(s)
      } else if session.pending == nil, session.base != nil, session.authorized() {
        _ = session.press(Chord(code: 11))
      }
    }
    session.ready = {
      if panelTest {
        precondition(session.mode == .latched && board?.panel.canBecomeKey == true)
        if checkIcons {
          SiteIcons.shared.changed = {
            print("Decoded Ardia site icon in panel")
            finish()
          }
          DispatchQueue.main.asyncAfter(deadline: .now() + 8) { exit(1) }
          return
        }
        print("Ardia workspace rendered in focusable panel.")
        finish()
      }
      ownKeyboard()
      app.activate()
      board?.panel.makeKeyAndOrderFront(nil)
      board?.panel.makeFirstResponder(board?.board)
    }
  } else if benchmark {
    measure(session, finish: finish)
  } else {
    input = Input(pid, session)
    if input?.install() != true {
      fputs("Could not install shortcut handler.\n", stderr)
    }
  }
  if let helium {
    helium.start(receive: session.receive, disconnected: finish)
  } else if benchmark || manual {
    adapter?.start()
  } else {
    let workspace = NSWorkspace.shared
    func updateActivity() {
      if workspace.frontmostApplication?.processIdentifier == pid {
        adapter?.start()
      } else {
        session.resign()
        adapter?.suspend()
      }
    }
    activity = workspace.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { _ in updateActivity() }
    termination = workspace.notificationCenter.addObserver(
      forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
    ) { n in
      if (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
        .processIdentifier == pid
      {
        finish()
      }
    }
    updateActivity()
  }
}
app.run()
