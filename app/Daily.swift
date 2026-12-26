#if DAILY
  import AppKit
  import ApplicationServices
  import ServiceManagement
  import SwiftUI

  enum Preferences {
    static let defaults = UserDefaults.standard
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Application Support/Plico")
    static func recovery(_ browser: String) -> URL {
      root.appendingPathComponent("Recovery/" + browser)
    }
    static func saving(_ browser: String) -> Bool { defaults.bool(forKey: "save" + browser) }
    static var showLocation: Bool { defaults.object(forKey: "showLocation") as? Bool ?? true }
  }

  final class BrowserConnection {
    let session: Session
    let input: Input
    private var identity: String?

    private var histories = [String: Checkpoints]()
    private var board: Overlay?
    private var ribbon: Overlay?
    var report: ((String) -> Void)?
    var suspended = false
    init(_ browser: String, pid: pid_t) {
      session = Session(browser, Checkpoints(browser: browser))
      input = Input(pid, session)
      session.render = { [weak self] main, mini in self?.display(main, mini) }
      SiteIcons.shared.changed = { [weak self] in self?.board?.board.needsDisplay = true }
    }
    func stop() {
      suspended = true
      input.stop()
      session.send = nil
      session.disconnect()
      for history in histories.values { history.flush() }
      SiteIcons.shared.clear()
    }
    private func display(_ main: Scene?, _ mini: Scene?) {
      guard !suspended else {
        board?.hide()
        ribbon?.hide()
        return
      }
      if let main {
        ribbon?.hide()
        if board == nil {
          let overlay = Overlay()
          overlay.board.select = { [weak session] id in session?.click(id) }
          overlay.board.step = { [weak session] direction in session?.scroll(direction) }
          board = overlay
        }
        board?.show(main)
      } else {
        board?.hide()
        if let mini, Preferences.showLocation || !mini.status.isEmpty {
          if ribbon == nil { ribbon = Overlay(ribbon: true) }
          ribbon?.show(mini)
        } else {
          ribbon?.hide()
        }
      }
    }
    func receive(_ state: Snapshot) {
      guard !suspended else { return }
      guard state.valid, let profile = state.profile, !profile.isEmpty,
        state.error == nil || state.focused
      else {
        session.disconnect()
        report?(
          state.error == nil
            ? "Waiting for a normal window"
            : session.browser == "Ardia" ? state.error! : "Check the browser and reconnect.")
        return
      }
      if profile != identity {
        session.disconnect()
        SiteIcons.shared.clear()
        identity = profile
        let browser = session.browser
        if histories.count >= 8 && histories[profile] == nil {
          for history in histories.values { history.flush() }
          histories.removeAll()
        }
        if histories[profile] == nil {
          var history = Checkpoints(browser: browser)
          if Preferences.saving(browser) {
            do {
              history = try Checkpoints(
                encryptedDirectory: Preferences.recovery(browser), browser: browser,
                profile: profile)
              history.onFailure = { [weak self] in self?.storageFailure() }
            } catch { storageFailure() }
          }
          histories[profile] = history
        }
        session.history = histories[profile]!
      }
      session.receive(state)
      if session.browser == "Ardia" && state.focused { SiteIcons.shared.load(state.tabs) }
      if let error = state.error {
        report?(session.browser == "Ardia" ? error : "Check Helium and retry.")
      } else if state.focused && input.paired() {
        report?("Connected")
      } else {
        report?("Waiting for a matching browser window")
      }
    }
    private func storageFailure() {
      Preferences.defaults.set(true, forKey: "storageError" + session.browser)
      report?("Recovery is in memory only. Check Keychain access.")
    }
  }

  final class DailyController: NSObject, NSApplicationDelegate, NSMenuDelegate, ObservableObject {
    private var status: NSStatusItem?
    private var window: NSWindow?
    private var ardia: Ardia?
    private var connection: BrowserConnection?
    private var watchers = [NSObjectProtocol]()
    private var host: Helium?
    private var demo: Process?
    private var previousPID: pid_t?
    private var started = false

    private var generation = 0
    @Published var page = 0
    @Published var forget = ""
    @Published var message = ""
    @Published var state = "Off"
    @Published var trusted = false
    @Published var enabled = Preferences.defaults.bool(forKey: "Ardia")
    @Published var bridge = false
    @Published var heliumStatus = "Off"
    @Published var location = Preferences.showLocation
    @Published var login = false
    @Published var cli = false
    @Published var legacy = false
    var inHost: Bool { host != nil }
    func runHost(_ bridge: Helium) -> Never {
      guard bridge.isDaily, AXIsProcessTrusted() else { exit(77) }
      host = bridge
      let c = BrowserConnection("Helium", pid: bridge.pid)
      guard c.input.install() else { exit(77) }
      connection = c
      c.session.send = bridge.send
      bridge.start(
        receive: { [weak c] s in c?.receive(s) },
        disconnected: { [weak self] in
          self?.connection?.stop()
          Engine.leave()
          exit(0)
        })
      NSApp.run()
      exit(0)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
      if inHost { return }
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
      item.button?.image = NSImage(
        systemSymbolName: "square.stack.3d.up", accessibilityDescription: "Plico")
      let menu = NSMenu()
      menu.delegate = self
      item.menu = menu
      status = item
      let workspace = NSWorkspace.shared.notificationCenter
      for event in [
        NSWorkspace.didActivateApplicationNotification,
        NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didWakeNotification,
      ] {
        watchers.append(
          workspace.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
            self?.activity()
          })
      }
      started = true
      refresh()
      if action != "--background" && (!trusted || (!enabled && !bridge)) { showSettings() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool)
      -> Bool
    {
      if !inHost { showSettings() }
      return true
    }
    func applicationDidBecomeActive(_ notification: Notification) {
      if started { refresh() }
    }
    func applicationWillTerminate(_ notification: Notification) {
      disconnect()
      for watcher in watchers { NSWorkspace.shared.notificationCenter.removeObserver(watcher) }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
      refresh()
      menu.removeAllItems()
      for label in ["Ardia   " + state, "Helium   " + heliumStatus] {
        menu.addItem(withTitle: label, action: nil, keyEquivalent: "")
      }
      menu.addItem(.separator())
      for (label, action, key) in [
        ("Settings…", #selector(showSettings), ","),
        ("Practice with sample tabs", #selector(practice), ""),
        ("Reconnect", #selector(reconnect), ""),
      ] {
        menu.addItem(withTitle: label, action: action, keyEquivalent: key).target = self
      }
      menu.addItem(.separator())
      menu.addItem(
        withTitle: bridge ? "Quit Menu App (Helium stays enabled)" : "Quit Plico",
        action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q")
    }
    func refresh() {
      trusted = AXIsProcessTrusted()
      bridge = HeliumRegistration.isEnabled
      legacy = HeliumRegistration.legacyRunning
      heliumStatus =
        !bridge
        ? (legacy ? "Original companion running" : "Off")
        : (legacy
          ? "Disable the original extension"
          : !trusted
            ? "Needs Accessibility"
            : HeliumRegistration.isConnected ? "Connected" : "Waiting for extension")
      if bridge && !HeliumRegistration.paths.matchesBundle {
        heliumStatus = "Bridge needs an update. Disconnect and set up again"
      }
      cli = Ardia.cliAvailable
      login = SMAppService.mainApp.status == .enabled
      activity()
    }
    func disconnect() {
      generation += 1
      connection?.stop()
      connection = nil
      ardia?.stop()
      ardia = nil
      previousPID = nil
      SiteIcons.shared.fetch = nil
    }
    func activity() {
      guard !inHost else { return }
      guard enabled, trusted, cli, AXIsProcessTrusted() else {
        if connection != nil { disconnect() }
        state =
          !enabled
          ? "Off"
          : (!trusted || !AXIsProcessTrusted()
            ? "Needs Accessibility" : "Enable Command Line in Ardia")
        return
      }
      let front = NSWorkspace.shared.frontmostApplication
      if let previousPID,
        NSRunningApplication(processIdentifier: previousPID)?.bundleIdentifier != Ardia.bundleID
      {
        disconnect()
      }
      guard let front, front.bundleIdentifier == Ardia.bundleID else {
        if let c = connection, !c.suspended {
          c.suspended = true
          c.session.resign()
          c.session.disconnect()
          ardia?.suspend()
        }
        if connection == nil {
          state = "Ready when Ardia is active"
        } else if state == "Connected" {
          state = "Connected · standing by"
        }
        return
      }
      let pid = front.processIdentifier
      if previousPID != pid { disconnect() }
      if let c = connection {
        if c.suspended {
          c.suspended = false
          state = "Connecting…"
          ardia?.start()
        }
        return
      }
      let c = BrowserConnection("Ardia", pid: pid)
      guard c.input.install() else {
        state = "Shortcut access unavailable. Recheck Accessibility."
        return
      }
      do {
        let current = generation
        let dir = Preferences.root.appendingPathComponent("Ardia")
        guard dir.resolvingSymlinksInPath().path == dir.path else {
          throw CocoaError(.fileWriteNoPermission)
        }
        try FileManager.default.createDirectory(
          at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let a = try Ardia.daily(pid: pid, directory: dir) { [weak self, weak c] snapshot in
          DispatchQueue.main.async {
            guard let self, current == self.generation,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            else { return }
            c?.receive(snapshot)
          }
        }
        c.report = { [weak self] result in if self?.state != result { self?.state = result } }
        c.input.refresh = { [weak a] in a?.refresh() }
        c.session.send = a.send
        SiteIcons.shared.fetch = { [weak a] tabs in a?.iconsFor(tabs) }
        connection = c
        ardia = a
        previousPID = pid
        state = "Connecting…"
        a.start()
      } catch {
        c.stop()
        state = "Cannot verify Ardia or its Command Line plugin."
      }
    }
    @objc func reconnect() {
      message = ""
      disconnect()
      refresh()
      if bridge && !HeliumRegistration.isConnected {
        message = "Click Plico in Helium to reconnect."
      }
    }
    @objc func practice() {
      if let demo, demo.isRunning {
        NSRunningApplication(processIdentifier: demo.processIdentifier)?.activate()
        return
      }
      let p = Process()
      p.executableURL = Bundle.main.executableURL
      p.arguments = ["--demo"]
      do {
        try p.run()
        demo = p
      } catch { message = "Could not open practice." }
    }
    @objc func showSettings() {
      refresh()
      if window == nil {
        let controller = NSHostingController(rootView: SetupView(model: self))
        let w = NSWindow(contentViewController: controller)
        w.title = "Plico"
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.isReleasedWhenClosed = false
        w.center()
        window = w
        NotificationCenter.default.addObserver(
          self, selector: #selector(closed(_:)), name: NSWindow.willCloseNotification, object: w)
      }
      NSApp.activate()
      window?.makeKeyAndOrderFront(nil)
    }
    @objc private func closed(_ n: Notification) {
      NotificationCenter.default.removeObserver(
        self, name: NSWindow.willCloseNotification, object: window)
      window = nil
    }
    func checkSetup() {
      let view = NSHostingView(rootView: SetupView(model: self))
      view.frame = NSRect(x: 0, y: 0, width: 525, height: 568)
      let testWindow = NSWindow(
        contentRect: view.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
      testWindow.contentView = view
      view.layoutSubtreeIfNeeded()
      precondition(view.fittingSize.width == 525 && view.fittingSize.height == 568)
      print("Setup layout passed. No permissions requested.")
    }
    func permission() {
      let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
      _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
      if let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
      {
        NSWorkspace.shared.open(url)
      }
      message =
        "Allow Plico in Accessibility, then return here. If needed, quit and reopen the app."
    }
    func toggleArdia() {
      enabled.toggle()
      Preferences.defaults.set(enabled, forKey: "Ardia")
      reconnect()
    }
    func toggleBridge() {
      do {
        if bridge {
          try HeliumRegistration.disable()
          message = "Remove or disable Plico in Helium's Extensions page."
        } else {
          try HeliumRegistration.enable()
          revealBridge()
        }
      } catch { message = error.localizedDescription }
      refresh()
    }
    var bridgeInstructions: String {
      HeliumRegistration.paths.migrated
        ? "In helium://extensions reload Plico once. Then click the extension to reconnect."
        : "In helium://extensions enable Developer mode, then Load unpacked and select the revealed folder."
    }
    func revealBridge() {
      NSWorkspace.shared.activateFileViewerSelecting([HeliumRegistration.extensionURL])
      message = bridgeInstructions
    }
    func toggleLogin() {
      do {
        if login {
          try SMAppService.mainApp.unregister()
        } else {
          try SMAppService.mainApp.register()
        }
        if SMAppService.mainApp.status == .requiresApproval {
          SMAppService.openSystemSettingsLoginItems()
        }
      } catch { message = "Check Login Items in System Settings and the app's install location." }
      refresh()
    }
    func toggleHistory(_ browser: String, forget: Bool = false) {
      if browser == "Helium" && (bridge || HeliumRegistration.isConnected) {
        message = "Disconnect Helium before changing its storage."
        return
      }
      if browser == "Ardia" { disconnect() }
      defer {
        refresh()
        objectWillChange.send()
      }
      do {
        let save = !Preferences.saving(browser) && !forget
        if forget {
          try Checkpoints.forget(
            encryptedDirectory: Preferences.recovery(browser), browser: browser)
        } else if save {
          try Checkpoints.enable(browser: browser)
        }
        Preferences.defaults.set(save, forKey: "save" + browser)
        Preferences.defaults.removeObject(forKey: "storageError" + browser)
        message =
          save
          ? "Encrypted recovery enabled."
          : forget
            ? "Recovery data removed."
            : "New snapshots stay in memory. Saved files remain until forgotten."
      } catch { message = "Couldn't change recovery storage. Check Keychain access and try again." }
    }
  }
#endif
