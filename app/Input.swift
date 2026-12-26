import AppKit
import Carbon

final class Input {
  let pid: pid_t
  let session: Session
  private var tap: CFMachPort?
  private var notification: NSObjectProtocol?
  init(_ pid: pid_t, _ session: Session) {
    self.pid = pid
    self.session = session
    session.authorized = { [weak self] in self?.paired() == true }
  }
  var refresh: (() -> Void)?
  private var verifying = false
  private var verified = false
  private var source: CFRunLoopSource?
  func paired() -> Bool {
    if verifying { return verified }
    guard let state = session.base, state.focused,
      let tap, CGEvent.tapIsEnabled(tap: tap),
      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
      !IsSecureEventInputEnabled()
    else { return false }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.018)
    func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
      var value: CFTypeRef?
      guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else {
        return nil
      }
      return value
    }
    guard let raw = attribute(app, kAXFocusedWindowAttribute),
      CFGetTypeID(raw) == AXUIElementGetTypeID()
    else { return false }
    let focused = raw as! AXUIElement
    guard attribute(focused, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
      let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement],
      windows.contains(where: { CFEqual($0, focused) })
    else { return false }
    if session.browser == "Ardia", let n = state.windowCount, n != windows.count {
      refresh?()
      return false
    }
    guard let x = state.left, let y = state.top, let width = state.width, let height = state.height
    else {
      return windows.count == 1
    }
    func matches(_ window: AXUIElement) -> Bool? {
      var point = CGPoint.zero
      var size = CGSize.zero
      guard let pos = attribute(window, kAXPositionAttribute),
        CFGetTypeID(pos) == AXValueGetTypeID(), AXValueGetValue(pos as! AXValue, .cgPoint, &point),
        let dimensions = attribute(window, kAXSizeAttribute),
        CFGetTypeID(dimensions) == AXValueGetTypeID(),
        AXValueGetValue(dimensions as! AXValue, .cgSize, &size)
      else { return nil }
      return abs(point.x - CGFloat(x)) < 4 && abs(point.y - CGFloat(y)) < 4
        && abs(size.width - CGFloat(width)) < 4 && abs(size.height - CGFloat(height)) < 4
    }
    guard matches(focused) == true else {
      refresh?()
      return false
    }
    if session.browser == "Ardia", windows.count > 1 {
      for other in windows where !CFEqual(other, focused) {
        if matches(other) != false { return false }
      }
    }
    return true
  }
  func stop() {
    if let notification { NSWorkspace.shared.notificationCenter.removeObserver(notification) }
    notification = nil
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    source = nil
    if let tap {
      CGEvent.tapEnable(tap: tap, enable: false)
      CFMachPortInvalidate(tap)
    }
    tap = nil
    session.resign()
  }
  deinit { stop() }
  func install() -> Bool {
    if let tap { return CGEvent.tapIsEnabled(tap: tap) }
    guard AXIsProcessTrusted() else { return false }
    let mask = [
      CGEventType.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown,
    ].reduce(CGEventMask(0)) {
      $0 | (1 << $1.rawValue)
    }
    let callback: CGEventTapCallBack = { _, type, e, ptr in
      guard let ptr else { return Unmanaged.passUnretained(e) }
      let owner = Unmanaged<Input>.fromOpaque(ptr).takeUnretainedValue()
      if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        owner.session.resign()
        if let tap = owner.tap { CGEvent.tapEnable(tap: tap, enable: true) }
      } else if owner.handle(type, e) {
        return nil
      }
      return Unmanaged.passUnretained(e)
    }
    guard
      let t = CGEvent.tapCreateForPid(
        pid: pid, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
        callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
    else { return false }
    tap = t
    source = CFMachPortCreateRunLoopSource(nil, t, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    notification = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] _ in
      guard let self else { return }
      if self.paired() { self.session.draw() } else { self.session.resign() }
    }
    return true
  }
  func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
    if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
      if session.mode != .hidden || session.pending != nil {
        session.resign()
        session.draw()
      }
      return false
    }
    let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
    if type == .keyUp { return session.release(code) }
    let flags = event.flags
    let cmd = flags.contains(.maskCommand)
    let ctrl = flags.contains(.maskControl)
    let alt = flags.contains(.maskAlternate)
    let shift = flags.contains(.maskShift)
    if !cmd && !ctrl && session.mode == .hidden && type != .flagsChanged { return false }
    if type == .flagsChanged && !cmd && !ctrl && session.mode == .hidden {
      session.modifiers(cmd: false)
      return false
    }
    if type == .flagsChanged && !cmd && !ctrl && session.mode != .held && session.mode != .recent
      && session.mode != .latched
    {
      return false
    }
    verified = paired()
    verifying = true
    defer { verifying = false }
    if type == .flagsChanged {
      guard paired() else {
        session.resign()
        return false
      }
      session.modifiers(cmd: cmd, ctrl: ctrl, plain: !alt && !shift)
      return false
    }
    let reserved = code == 40 && cmd && shift && !alt && !ctrl && session.browser == "Ardia"

    guard verified else {
      session.resign()
      return reserved
    }
    let text =
      session.mode == .search || session.mode == .edit
      ? NSEvent(cgEvent: event)?.characters ?? "" : ""
    return session.press(
      Chord(
        code: code, cmd: cmd, shift: shift, ctrl: ctrl, alt: alt,
        repeated: event.getIntegerValueField(.keyboardEventAutorepeat) != 0, text: text))
      || reserved
  }
}
