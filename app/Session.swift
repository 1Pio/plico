import AppKit
import QuartzCore

enum Mode { case hidden, held, latched, recent, recovery, search, edit }

extension Mode {
  var takesFocus: Bool { self == .latched || self == .search || self == .edit || self == .recovery }
}

struct Chord {
  static let digits = [18, 19, 20, 21, 23, 22, 26, 28, 25]
  static let navigation = Set([4, 37, 38, 40, 123, 124, 125, 126] + digits)
  let code: Int
  var cmd = true
  var shift = false
  var ctrl = false
  var alt = false
  var repeated = false
  var text = ""
}

final class Session {
  let browser: String
  var history: Checkpoints
  var send: ((Request) -> Void)?
  var render: ((Scene?) -> Void)?
  var inputChanged: (() -> Void)?
  var authorized: () -> Bool = { true }
  private(set) var base: Snapshot?
  private(set) var pending: String?
  private(set) var mode = Mode.hidden
  private(set) var draft: Draft?
  private var recent = [String]()
  private var recentWindow: String?
  private var recentProfile: String?
  private var query = ""
  private var replaceQuery = false
  private var selectedHit: String?
  private var moved: String?
  private var checkpoints = [Snapshot]()
  private var index = 0
  private var reveal: DispatchWorkItem?
  private var timeout: DispatchWorkItem?
  private var command = false
  private var control = false
  private var tapped = false
  private var deferredNavigation = [Chord]()
  private var committedTarget: String?
  private var closing = [String]()
  private var keepPage = false
  private var heldKeys = Set<Int>()
  var ready: (() -> Void)?
  var acknowledged: ((Snapshot) -> Void)?
  init(_ browser: String, _ history: Checkpoints) {
    self.browser = browser
    self.history = history
  }
  func receive(_ s: Snapshot) {
    guard s.valid else {
      disconnect()
      return
    }
    if let r = s.request, r != pending { return }
    if let old = base {
      guard s.epoch == old.epoch, s.revision >= old.revision else { return }
      if old.window != s.window || !s.focused || old.profile != s.profile {
        deferredNavigation.removeAll()
      }
      if !s.focused {
        cancel(redraw: false)
      } else if !old.sameTargets(s) {
        let expected = closing.first.map { old.matchesClose(of: $0, in: s) } ?? false
        if !expected { cancel(redraw: false) }
      }
    }
    let reply = pending != nil && pending == s.request
    if reply {
      pending = nil
      timeout?.cancel()
    }
    if recentProfile != s.profile || recentWindow != s.window {
      recent.removeAll()
      recentWindow = s.window
      recentProfile = s.profile
    }
    base = s
    history.observe(s)
    let all = s.tabs.map(\.id)
    let live = Set(all)
    recent.removeAll { !live.contains($0) || $0 == s.active }
    if !s.active.isEmpty { recent.insert(s.active, at: 0) }
    let seen = Set(recent)
    recent += all.filter { !seen.contains($0) }
    if s.error != nil { cancel(redraw: false) }
    if reply, let id = closing.first {
      if live.contains(id) || !authorized() {
        cancel(redraw: false)
      } else {
        closing.removeFirst()
        if let next = closing.first {
          issue(Request("close", s, target: next))
          return
        }
        if mode == .hidden {
          finishSelection()
          return
        }
      }
    }
    draw()
    if reply {
      let queued = deferredNavigation
      deferredNavigation.removeAll()
      let target = committedTarget
      committedTarget = nil
      acknowledged?(s)
      if !queued.isEmpty, s.error == nil, s.focused, s.active == target, authorized() {
        for k in queued { _ = handle(k, s) }
        if !command && mode == .held { commit() }
      }
    }
    if let onReady = ready {
      ready = nil
      onReady()
    }
  }
  func disconnect() {
    timeout?.cancel()
    pending = nil
    committedTarget = nil
    deferredNavigation.removeAll()
    base = nil
    cancel()
  }
  func cancel(redraw: Bool = true) {
    reveal?.cancel()
    tapped = false
    mode = .hidden
    closing.removeAll()
    keepPage = false
    draft = nil
    moved = nil
    selectedHit = nil
    query = ""
    replaceQuery = false
    checkpoints.removeAll()
    if redraw { draw() }
  }
  func resign() {
    command = false
    control = false
    heldKeys.removeAll()
    deferredNavigation.removeAll()
    cancel(redraw: false)
    render?(nil)
  }
  private func begin(_ next: Mode) {
    guard let s = base, pending == nil || (!closing.isEmpty && mode != .hidden) else { return }
    if draft == nil { draft = Draft(s, recent: recent) }
    mode = next
  }
  private func issue(_ request: Request) {
    guard pending == nil, authorized() else {
      cancel()
      return
    }
    committedTarget = request.type == "commit" && draft?.changed == false ? request.active : nil
    pending = request.request
    if closing.isEmpty { cancel() } else { draw() }
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.pending == request.request else { return }
      self.disconnect()
    }
    timeout = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    send?(request)
  }
  private func closeSelection(_ s: Snapshot) {
    guard let d = draft, let tab = s.tabs.first(where: { $0.id == d.candidate }),
      !tab.pinned, closing.count < 64
    else { return }
    guard d.removeSelection() else {
      if pending == nil && s.tabs.count == 1 { issue(Request("close", s, target: tab.id)) }
      return
    }
    keepPage = true
    closing.append(tab.id)
    if pending == nil {
      issue(Request("close", s, target: tab.id))
    } else {
      draw()
    }
  }
  private func finishSelection() {
    guard let s = base, let d = draft else { return }
    let target = keepPage ? s.active : d.candidate
    if d.changed || target != s.active {
      issue(Request("commit", s, target: target, layout: d.changed ? d.layout : s.lanes))
    } else {
      cancel()
    }
  }
  func commit() {
    guard let s = base, draft != nil, mode != .hidden else {
      cancel()
      return
    }
    if mode == .recovery {
      guard checkpoints.indices.contains(index) else {
        cancel()
        return
      }
      let old = checkpoints[index]
      issue(Request("restore", s, target: old.active, layout: old.lanes))
    } else if mode == .search || mode == .edit {
      if let hit = selectedHit {
        issue(Request("commit", s, target: hit))
      } else if !query.isEmpty {
        issue(Request(mode == .edit ? "edit" : "search", s, query: query))
      } else {
        cancel()
      }
    } else if !closing.isEmpty {
      mode = .hidden
      draw()
    } else {
      finishSelection()
    }
  }
  func modifiers(cmd: Bool, ctrl: Bool = false, plain: Bool = true) {
    let wasCmd = command
    let wasCtrl = control
    command = cmd
    control = ctrl
    reveal?.cancel()
    if !cmd && wasCmd {
      if mode == .held || mode == .latched && tapped { commit() }
      tapped = false
    }
    if !ctrl && wasCtrl && mode == .recent { commit() }
    if cmd && !wasCmd && plain && !ctrl {
      tapped = mode == .latched
      if mode == .hidden {
        let work = DispatchWorkItem { [weak self] in
          guard let self, self.authorized(), self.command, self.mode == .hidden else { return }
          self.begin(.held)
          self.draw()
        }
        reveal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
      }
    }
  }
  func release(_ key: Int) -> Bool { heldKeys.remove(key) != nil }
  func press(_ k: Chord) -> Bool {
    reveal?.cancel()
    tapped = false
    guard let s = base, authorized() else {
      resign()
      return false
    }
    if pending != nil, !closing.isEmpty, mode != .hidden {
      let navigate = (k.cmd || mode == .latched) && Chord.navigation.contains(k.code)
      let action = k.cmd && !k.shift && (k.code == 11 || k.code == 13)
      guard k.code == 53 || k.code == 36 || (!k.ctrl && !k.alt && (navigate || action)) else {
        return k.cmd || k.ctrl
      }
    } else if pending != nil {
      if k.code == 53 {
        deferredNavigation.removeAll()
        if !closing.isEmpty { cancel() }
        return true
      }
      if k.cmd && !k.ctrl && !k.alt && Chord.navigation.contains(k.code) {
        if !k.shift, committedTarget != nil, deferredNavigation.count < 64 {
          deferredNavigation.append(k)
        }
        heldKeys.insert(k.code)
        return true
      }
      deferredNavigation.removeAll()
      return k.cmd && (k.code == 13 || k.code == 46 || k.code == 11)
    }
    let captured = handle(k, s)
    if captured { heldKeys.insert(k.code) }
    return captured
  }
  private func handle(_ k: Chord, _ s: Snapshot) -> Bool {
    if k.code == 53 && mode != .hidden {
      cancel()
      return true
    }
    if k.code == 36 && mode != .hidden {
      if !k.repeated {
        keepPage = false
        commit()
      }
      return true
    }
    if mode == .search || mode == .edit {
      if k.cmd && k.code == 0 {
        replaceQuery = true
        return true
      }
      if replaceQuery && (k.code == 51 || k.cmd && k.code == 9 || !k.text.isEmpty) {
        query = ""
        replaceQuery = false
      }
      if k.cmd && k.code == 9 {
        if let value = NSPasteboard.general.string(forType: .string),
          value.utf8.count + query.utf8.count <= 8192
        {
          query += value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
      } else if k.code == 51 {
        if k.cmd { query = "" } else if !query.isEmpty { query.removeLast() }
      } else if k.code == 125 || k.code == 126 {
        let hits = matches(s).flatMap(\.tabs)
        let pos = selectedHit.flatMap { id in hits.firstIndex { $0.id == id } } ?? -1
        let next = k.code == 125 ? pos + 1 : pos - 1
        selectedHit = hits.indices.contains(next) ? hits[next].id : nil
        draw()
        return true
      } else if k.cmd || k.ctrl {
        cancel()
        return false
      } else if !k.text.isEmpty
        && k.text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        && query.utf8.count + k.text.utf8.count < 8192
      {
        query += k.text
      }
      selectedHit = nil
      draw()
      return true
    }
    if mode == .recovery {
      if [123, 124, 125, 126].contains(k.code) {
        index =
          (index + ([123, 126].contains(k.code) ? -1 : 1) + checkpoints.count) % checkpoints.count
        draw()
        return true
      }
      cancel()
    }
    if k.alt {
      if k.cmd && !k.ctrl && !k.shift && k.code == 15 {
        checkpoints = history.options(for: s)
        guard !checkpoints.isEmpty else {
          NSSound.beep()
          return true
        }
        index = 0
        begin(.recovery)
        draw()
        return true
      }
      cancel()
      return false
    }
    if k.ctrl && !k.cmd && k.code == 48 {
      begin(.recent)
      keepPage = false
      draft?.advance(k.shift ? .olderBack : .older)
      draw()
      return true
    }
    if k.ctrl {
      cancel()
      return false
    }
    if k.cmd && k.code == 17 && !k.shift {
      cancel()
      if browser != "Helium" { return false }
      begin(.search)
      draw()
      return true
    }
    if k.cmd && !k.shift && k.code == 41 && browser == "Helium" {
      begin(.edit)
      replaceQuery = true
      query = s.tabs.first { $0.id == s.active }?.url ?? ""
      draw()
      return true
    }
    if k.cmd && k.shift && k.code == 8 && browser == "Helium" {
      if let url = s.tabs.first(where: { $0.id == s.active })?.url {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
      }
      cancel()
      return true
    }
    if k.cmd && !k.shift && k.code == 11 {
      if !k.repeated {
        if mode == .latched {
          commit()
        } else {
          begin(.latched)
          draw()
        }
      }
      return true
    }
    if k.cmd && !k.shift && k.code == 13 && mode != .hidden {
      if !k.repeated { closeSelection(s) }
      return true
    }
    if k.cmd && !k.shift && k.code == 46 {
      if !k.repeated { issue(Request("mute", s, target: draft?.candidate)) }
      return true
    }
    let arrows = [123, 124, 126, 125]
    let numbers = Chord.digits
    let key = [4, 37, 40, 38].firstIndex(of: k.code)
    let direction = arrows.firstIndex(of: k.code) ?? (k.cmd || mode == .latched ? key : nil)
    let slot = k.cmd || mode == .latched ? numbers.firstIndex(of: k.code) : nil
    if (k.cmd || mode == .latched) && (direction != nil || slot != nil) {
      let previous = draft?.candidate
      if mode != .latched { begin(.held) }
      if k.shift { moved = draft?.candidate }
      if let i = direction {
        let actions: [Motion] =
          k.shift ? [.moveLeft, .moveRight, .moveUp, .moveDown] : [.left, .right, .up, .down]
        draft?.advance(actions[i])
      } else if let i = slot {
        draft?.advance(k.shift ? .sort : .stack, slot: i + 1)
      }
      if draft?.candidate != previous || k.shift { keepPage = false }
      draw()
      return true
    }
    if mode != .hidden { cancel() }
    return false
  }
  private func matches(_ s: Snapshot) -> [Lane] {
    s.lanes.compactMap { l in
      var a = l
      a.tabs = a.tabs.filter {
        query.isEmpty
          || ($0.title + " " + $0.host + " " + l.label).localizedCaseInsensitiveContains(query)
      }
      return a.tabs.isEmpty ? nil : a
    }
  }
  func scroll(_ delta: Int) {
    guard mode == .held || mode == .latched, let d = draft,
      let lane = d.layout.first(where: { $0.tabs.contains(where: { $0.id == d.candidate }) })
    else { return }
    keepPage = false
    d.advance(lane.slot == 0 ? (delta > 0 ? .right : .left) : (delta > 0 ? .down : .up))
    draw()
  }
  func click(_ id: String) {
    guard authorized(), mode != .recovery, mode != .hidden, !closing.contains(id),
      let s = base, s.tabs.contains(where: { $0.id == id })
    else { return }
    keepPage = false
    if mode == .search || mode == .edit { selectedHit = id } else { draft?.pick(id) }
    commit()
  }
  func draw() {
    inputChanged?()
    guard mode != .hidden, let s = base, authorized(), let d = draft else {
      render?(nil)
      return
    }
    var scene = Scene(
      browser: browser, lanes: d.layout, active: s.active, candidate: d.candidate, status: "")
    scene.moved = d.changed ? moved : nil
    if mode == .recovery {
      let row = checkpoints[index]
      scene.lanes = row.lanes
      scene.candidate = row.active
      let count = row.tabs.count - s.tabs.count
      scene.status =
        "\(index+1) of \(checkpoints.count)    ·    Return to restore \(count) \(count == 1 ? "tab":"tabs")"
      scene.recovery = true
    } else if mode == .search || mode == .edit {
      scene.query = query
      scene.lanes = matches(s)
      scene.candidate = selectedHit ?? ""
    }
    if s.error != nil { scene.status = "Browser changed. Check the layout before retrying." }
    render?(scene)
  }
}
