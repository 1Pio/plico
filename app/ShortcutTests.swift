#if !DAILY
  import AppKit
  import Carbon

  func checkKeyboard(_ initial: Snapshot) {
    let browser = Shortcut.bindings("Ardia", .hidden)
    let helium = Shortcut.bindings("Helium", .hidden)
    precondition(!browser.contains(Shortcut(17)) && helium.contains(Shortcut(17)))
    precondition(!browser.contains(Shortcut(13)) && !helium.contains(Shortcut(13)))
    precondition(!browser.contains(Shortcut(37, optionKey)))
    precondition(Shortcut.sorting.isSubset(of: browser))
    precondition(Shortcut.bindings("Helium", .search).isEmpty)
    precondition(Shortcut.bindings("Helium", .edit).isEmpty)
    precondition(browser.contains(.conflict))
    let key = Shortcut(21, cmdKey | shiftKey)
    let registry = ShortcutRegistry()
    precondition(registry.start())
    let session = Session("Ardia", Checkpoints())
    session.receive(initial)
    precondition(session.press(Chord(code: 11)))
    precondition(session.press(Chord(code: 21, cmd: false, shift: true)))
    precondition(session.draft?.layout.last?.slot == 4)
    precondition(session.draft?.layout.last?.tabs.first?.id == initial.active)
    session.resign()
    precondition(session.mode == .hidden && session.draft == nil)
    var events = 0
    registry.onKey = { incoming, down in
      precondition(incoming == key)
      events += 1
      if down {
        precondition(session.press(incoming.chord))
      } else {
        precondition(session.release(incoming.code))
      }
    }
    func send(_ number: UInt32, _ down: Bool) {
      var event: EventRef?
      let kind = down ? kEventHotKeyPressed : kEventHotKeyReleased
      precondition(
        CreateEvent(
          nil, OSType(kEventClassKeyboard), UInt32(kind),
          GetCurrentEventTime(), EventAttributes(kEventAttributeNone), &event) == noErr)
      guard let event else { preconditionFailure("Missing Carbon event") }
      defer { ReleaseEvent(event) }
      var hotkey = EventHotKeyID(signature: ShortcutRegistry.signature, id: number)
      precondition(
        SetEventParameter(
          event, EventParamName(kEventParamDirectObject),
          EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &hotkey) == noErr)
      _ = SendEventToEventTarget(event, GetApplicationEventTarget())
    }
    registry.replace([key])
    guard let id = registry.identifier(for: key) else {
      precondition(registry.failed.contains(key))
      print("Exclusive Cmd Shift 4 unavailable on this machine")
      return
    }
    session.modifiers(cmd: true)
    send(id, true)
    send(id, false)
    precondition(events == 2 && session.draft?.layout.last?.slot == 4)
    precondition(session.draft?.layout.last?.tabs.first?.id == initial.active)
    registry.replace([])
    precondition(registry.registered.isEmpty)
    registry.replace([key])
    precondition(registry.identifier(for: key) != nil && registry.identifier(for: key) != id)
    send(id, true)
    precondition(events == 2)
    registry.stop()
    precondition(registry.registered.isEmpty)
    print(
      "PASS native shortcut registration, process-local Carbon delivery, Cmd Shift 4, unregistration and stale event refusal"
    )
  }
#endif
