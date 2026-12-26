import AppKit
import Carbon

struct Shortcut: Hashable {
  let code: Int
  let modifiers: Int

  init(_ code: Int, _ modifiers: Int = cmdKey) {
    self.code = code
    self.modifiers = modifiers
  }
  var chord: Chord {
    Chord(
      code: code, cmd: modifiers & cmdKey != 0, shift: modifiers & shiftKey != 0,
      ctrl: modifiers & controlKey != 0, alt: modifiers & optionKey != 0)
  }

  static let sorting = Set(Chord.digits.map { Shortcut($0, cmdKey | shiftKey) })
  static let conflict = Shortcut(40, cmdKey | shiftKey)
  static func bindings(_ browser: String, _ mode: Mode) -> Set<Shortcut> {
    if mode == .search || mode == .edit || mode == .recovery { return [] }
    var keys = Set([
      Shortcut(11), Shortcut(46), Shortcut(15, cmdKey | optionKey),
      Shortcut(48, controlKey), Shortcut(48, controlKey | shiftKey),
    ])
    for key in [4, 37, 38, 40, 123, 124, 125, 126] + Chord.digits {
      keys.insert(Shortcut(key))
      keys.insert(Shortcut(key, cmdKey | shiftKey))
    }
    if browser == "Helium" {
      keys.formUnion([Shortcut(17), Shortcut(41), Shortcut(8, cmdKey | shiftKey)])
    }
    if mode != .hidden { keys.insert(Shortcut(13)) }
    if mode == .held || mode == .recent {
      let modifier = mode == .held ? cmdKey : controlKey
      for code in [53, 36] {
        keys.insert(Shortcut(code, modifier))
        keys.insert(Shortcut(code, modifier | shiftKey))
      }
    }
    return keys
  }
}

final class ShortcutRegistry {
  static let signature: OSType = 0x504C_434F
  private var handler: EventHandlerRef?
  private var entries = [Shortcut: (id: UInt32, ref: EventHotKeyRef)]()
  private static var counter: UInt32 = 0
  var onKey: ((Shortcut, Bool) -> Void)?
  var failed = Set<Shortcut>()
  var registered: Set<Shortcut> { Set(entries.keys) }
  func identifier(for key: Shortcut) -> UInt32? { entries[key]?.id }

  func start() -> Bool {
    if handler != nil { return true }
    var events = [UInt32(kEventHotKeyPressed), UInt32(kEventHotKeyReleased)].map {
      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: $0)
    }
    let callback: EventHandlerUPP = { _, event, pointer in
      guard let event, let pointer else { return OSStatus(eventNotHandledErr) }
      let owner = Unmanaged<ShortcutRegistry>.fromOpaque(pointer).takeUnretainedValue()
      var keyID = EventHotKeyID()
      let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &keyID)
      guard status == noErr, keyID.signature == ShortcutRegistry.signature,
        let entry = owner.entries.first(where: { $0.value.id == keyID.id })
      else { return OSStatus(eventNotHandledErr) }
      owner.onKey?(entry.key, GetEventKind(event) == UInt32(kEventHotKeyPressed))
      return noErr
    }
    return InstallEventHandler(
      GetApplicationEventTarget(), callback, 2, &events,
      Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
  }

  func replace(_ desired: Set<Shortcut>) {
    for key in registered.subtracting(desired) {
      if let item = entries.removeValue(forKey: key) { UnregisterEventHotKey(item.ref) }
    }
    failed.removeAll()
    guard handler != nil else { return }
    for key in desired.subtracting(registered) {
      Self.counter &+= 1
      let id = EventHotKeyID(signature: Self.signature, id: Self.counter)
      var ref: EventHotKeyRef?
      let result = RegisterEventHotKey(
        UInt32(key.code), UInt32(key.modifiers), id,
        GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
      if result == noErr, let ref {
        entries[key] = (Self.counter, ref)
      } else {
        failed.insert(key)
      }
    }
  }
  func stop() {
    replace([])
    if let handler { RemoveEventHandler(handler) }
    handler = nil
  }
  deinit { stop() }
}

final class PanelShortcuts {
  private let registry = ShortcutRegistry()
  private var observers = [NSObjectProtocol]()
  init(_ panel: NSPanel, _ session: Session) {
    guard registry.start() else { return }
    registry.onKey = { [weak panel, weak session] key, down in
      guard let session, panel?.isKeyWindow == true, NSApp.isActive, !IsSecureEventInputEnabled()
      else { return }
      if down { _ = session.press(key.chord) } else { _ = session.release(key.code) }
    }
    let center = NotificationCenter.default
    for name in [
      NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
      NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
    ] {
      observers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self, weak panel] _ in
          self?.update(panel)
        })
    }
    update(panel)
  }
  private func update(_ panel: NSPanel?) {
    registry.replace(panel?.isKeyWindow == true && NSApp.isActive ? Shortcut.sorting : [])
    if !registry.failed.isEmpty {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self, weak panel] in
        guard panel?.isKeyWindow == true, NSApp.isActive else { return }
        self?.registry.replace(Shortcut.sorting)
      }
    }
  }
  deinit {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
  }
}

final class Input {
  let pid: pid_t
  let session: Session
  private let keys = ShortcutRegistry()
  private var observers = [NSObjectProtocol]()
  private var local: Any?
  private weak var panel: NSPanel?
  private var blur: NSObjectProtocol?
  private var clock: Timer?
  private var held = Set<Shortcut>()
  private var installed = false
  private var activeFlags = NSEvent.ModifierFlags()
  private var retry: DispatchWorkItem?
  private var desired = Set<Shortcut>()
  var conflict: Bool { !keys.failed.isEmpty }
  var refresh: (() -> Void)?

  init(_ pid: pid_t, _ session: Session) {
    self.pid = pid
    self.session = session
    session.authorized = { [weak self] in self?.paired() == true }
    session.inputChanged = { [weak self] in self?.update() }
    keys.onKey = { [weak self] key, down in self?.handle(key, down) }
  }

  private var front: Bool {
    installed && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
      && !IsSecureEventInputEnabled()
  }
  func paired() -> Bool {
    guard front, let state = session.base, state.focused, !state.active.isEmpty else {
      return false
    }
    return true
  }

  func install() -> Bool {
    if installed { return true }
    guard keys.start() else { return false }
    installed = true
    let center = NSWorkspace.shared.notificationCenter
    for name in [
      NSWorkspace.didActivateApplicationNotification,
      NSWorkspace.didDeactivateApplicationNotification, NSWorkspace.didWakeNotification,
    ] {
      observers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
          guard let self else { return }
          if note.name == NSWorkspace.didDeactivateApplicationNotification {
            if (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
              .processIdentifier == self.pid
            {
              self.releaseAll()
              self.session.resign()
            }
          } else if self.front {
            self.refresh?()
            self.session.draw()
          } else {
            self.session.resign()
            self.releaseAll()
          }
        })
    }
    local = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) {
      [weak self] event in
      guard let self, let panel = self.panel, event.window === panel, panel.isKeyWindow,
        self.paired()
      else { return event }
      if event.type == .flagsChanged {
        self.modifiers(event.modifierFlags)
        return event
      }
      let code = Int(event.keyCode)
      if event.type == .keyUp { return self.session.release(code) ? nil : event }
      let flags = event.modifierFlags
      let editing = self.session.mode == .search || self.session.mode == .edit
      let chord = Chord(
        code: code, cmd: flags.contains(.command), shift: flags.contains(.shift),
        ctrl: flags.contains(.control), alt: flags.contains(.option), repeated: event.isARepeat,
        text: editing ? event.characters ?? "" : "")
      return self.session.press(chord) ? nil : event
    }
    update()
    return true
  }

  func focus(_ window: NSPanel?) {
    guard window !== panel else { return }
    if let blur { NotificationCenter.default.removeObserver(blur) }
    blur = nil
    let old = panel
    panel = window
    if let window {
      blur = NotificationCenter.default.addObserver(
        forName: NSWindow.didResignKeyNotification, object: window, queue: .main
      ) { [weak self] _ in
        guard let self, self.panel != nil else { return }
        self.cancelPanel()
      }
      window.makeKey()
      window.makeFirstResponder(window.contentView?.subviews.last)
    } else if old?.isKeyWindow == true {
      old?.resignKey()
    }
  }
  func cancelPanel() {
    focus(nil)
    session.resign()
    session.draw()
  }

  private func releaseAll() {
    retry?.cancel()
    retry = nil
    clock?.invalidate()
    clock = nil
    held.removeAll()
    activeFlags = []
    desired.removeAll()
    keys.replace([])
  }
  private func update() {
    guard installed, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
      releaseAll()
      return
    }
    if clock == nil && session.base?.focused == true { schedule(fast: false) }
    if session.base?.focused != true {
      clock?.invalidate()
      clock = nil
      activeFlags = []
    }
    let required: Set<Shortcut>
    if paired() {
      required = Shortcut.bindings(session.browser, session.mode)
    } else if session.browser == "Ardia" && front && session.base == nil {
      required = [Shortcut.conflict]
    } else {
      required = []
    }
    guard required != desired else { return }
    desired = required
    held.formIntersection(required)
    keys.replace(required)
    retry?.cancel()
    if conflict {
      let work = DispatchWorkItem { [weak self] in
        guard let self, self.paired() else { return }
        self.keys.replace(self.desired)
      }
      retry = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }
  }

  private func schedule(fast: Bool) {
    clock?.invalidate()
    let timer = Timer(timeInterval: fast ? 0.008 : 0.1, repeats: true) { [weak self] _ in
      guard let self else { return }
      guard self.paired() else {
        if !self.desired.isEmpty || self.session.mode != .hidden {
          self.session.resign()
          self.activeFlags = []
          self.held.removeAll()
          self.schedule(fast: false)
        }
        self.update()
        return
      }
      if self.desired.isEmpty && self.session.mode == .hidden { self.update() }
      self.modifiers(NSEvent.modifierFlags)
    }
    timer.tolerance = fast ? 0.001 : 0.02
    RunLoop.main.add(timer, forMode: .common)
    clock = timer
  }

  private func modifiers(_ raw: NSEvent.ModifierFlags) {
    let flags = raw.intersection([.command, .control, .shift, .option])
    guard flags != activeFlags else { return }
    let wasHeld = !activeFlags.intersection([.command, .control]).isEmpty
    let isHeld = !flags.intersection([.command, .control]).isEmpty
    activeFlags = flags
    if wasHeld != isHeld { schedule(fast: isHeld) }
    session.modifiers(
      cmd: flags.contains(.command), ctrl: flags.contains(.control),
      plain: flags.intersection([.shift, .option]).isEmpty)
    if !isHeld { held.removeAll() }
  }

  private func handle(_ key: Shortcut, _ down: Bool) {
    guard paired(), desired.contains(key) else {
      update()
      return
    }
    if !down {
      held.remove(key)
      _ = session.release(key.code)
      modifiers(NSEvent.modifierFlags)
      return
    }
    var k = key.chord
    k.repeated = !held.insert(key).inserted
    var flags = NSEvent.ModifierFlags()
    if k.cmd { flags.insert(.command) }
    if k.shift { flags.insert(.shift) }
    if k.alt { flags.insert(.option) }
    if k.ctrl { flags.insert(.control) }
    modifiers(flags)
    _ = session.press(k)
    modifiers(NSEvent.modifierFlags)
  }

  func stop() {
    installed = false
    for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    observers.removeAll()
    if let local { NSEvent.removeMonitor(local) }
    local = nil
    focus(nil)
    releaseAll()
    keys.stop()
    session.resign()
  }
  deinit { stop() }
}
