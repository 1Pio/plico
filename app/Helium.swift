import AppKit
import Security

final class Helium {
  private(set) var profile: URL
  let pid: pid_t
  let isDaily: Bool
  private let output = DispatchQueue(label: "local.plico.native")
  private var registration: DispatchSourceFileSystemObject?
  private var legacyObserver: NSObjectProtocol?
  private var disconnected: (() -> Void)?
  private var lastRequest: String?

  private static func official(_ pid: pid_t) -> Bool {
    var code: SecCode?
    var requirement: SecRequirement?
    let identity =
      "anchor apple generic and identifier \"net.imput.helium\" and certificate leaf[subject.OU] = \"S4Q33XPHB4\""
    let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
    guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
      SecRequirementCreateWithString(identity as CFString, [], &requirement) == errSecSuccess,
      let requirement
    else { return false }
    return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
  }

  init?(root: URL, origin: String) {
    guard origin == HeliumFiles.origin else { return nil }
    let parent = getppid()
    let ps = Process()
    let pipe = Pipe()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = ["-ww", "-p", String(parent), "-o", "command="]
    ps.standardOutput = pipe
    guard (try? ps.run()) != nil else { return nil }
    let command = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    ps.waitUntilExit()
    guard ps.terminationStatus == 0, parent > 1, getppid() == parent else { return nil }
    pid = parent
    if let raw = command.components(separatedBy: " --user-data-dir=").dropFirst().first?.components(
      separatedBy: " --"
    ).first {
      let p = URL(fileURLWithPath: raw, isDirectory: true)
      let marker = p.appendingPathComponent(".plico-isolated")
      guard command.hasPrefix("/Applications/Helium.app/Contents/MacOS/Helium "),
        p.resolvingSymlinksInPath().path == raw,
        p.deletingLastPathComponent().path
          == root.appendingPathComponent(".local/helium-lab").path,
        p.lastPathComponent.range(of: "^(demo|probe)-[a-zA-Z0-9_-]+$", options: .regularExpression)
          != nil,
        marker.resolvingSymlinksInPath().path == marker.path,
        FileManager.default.fileExists(atPath: marker.path)
      else { return nil }
      profile = p
      isDaily = false
    } else {
      guard !command.contains("--user-data-dir"), !command.contains("--headless"),
        !command.contains("--guest"), !command.contains("--incognito"),
        Bundle.main.bundleIdentifier == "cc.helwig.plico",
        HeliumRegistration.paths.matchesBundle, !HeliumRegistration.legacyRunning,
        Self.official(parent), AXIsProcessTrusted()
      else { return nil }
      profile = HeliumRegistration.paths.root.appendingPathComponent("Helium")
      isDaily = true
    }
  }
  private func end() {
    registration?.cancel()
    registration = nil
    if let legacyObserver { NSWorkspace.shared.notificationCenter.removeObserver(legacyObserver) }
    legacyObserver = nil
    let finish = disconnected
    disconnected = nil
    finish?()
  }
  private func claim(_ scope: String) -> Bool {
    guard AXIsProcessTrusted(), !HeliumRegistration.legacyRunning,
      let fd = try? HeliumRegistration.paths.acquire()
    else { return false }
    let watcher = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: fd, eventMask: [.rename, .delete, .write, .revoke], queue: .main)
    watcher.setEventHandler { [weak self] in self?.end() }
    watcher.setCancelHandler { close(fd) }
    registration = watcher
    watcher.resume()
    legacyObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
    ) { [weak self] _ in
      if HeliumRegistration.legacyRunning { self?.end() }
    }
    profile = profile.appendingPathComponent(scope)
    return HeliumRegistration.isEnabled && !HeliumRegistration.legacyRunning
  }
  private func accept(_ snapshot: Snapshot, scope: String, receive: (Snapshot) -> Void) {
    guard disconnected != nil else { return }
    if isDaily {
      guard getppid() == pid, AXIsProcessTrusted(), registration != nil || claim(scope) else {
        end()
        return
      }
    }
    if let id = snapshot.request {
      guard id == lastRequest else { return }
      lastRequest = nil
    }
    receive(snapshot)
    if !ready && snapshot.valid {
      ready = true
      write(["type": "ready", "protocol": 1, "epoch": snapshot.epoch])
    }
  }
  private var ready = false

  func start(receive: @escaping (Snapshot) -> Void, disconnected: @escaping () -> Void) {
    self.disconnected = disconnected
    DispatchQueue.global(qos: .userInitiated).async { [self] in
      func read(_ n: Int) -> Data? {
        var data = Data()
        while data.count < n {
          guard let d = try? FileHandle.standardInput.read(upToCount: n - data.count), !d.isEmpty
          else { return nil }
          data.append(d)
        }
        return data
      }
      defer { DispatchQueue.main.async { self.end() } }
      var latest: Snapshot?
      var scopeID: String?
      while let header = read(4) {
        let n = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        guard n > 0, n < 1_048_576, let data = read(n),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          obj["protocol"] as? Int == 1
        else { break }
        if obj["type"] as? String == "icon" {
          guard let s = latest, obj["epoch"] as? String == s.epoch,
            obj["window"] as? String == s.window, obj["revision"] as? Int == s.revision,
            let id = obj["id"] as? String, let tab = s.tabs.first(where: { $0.id == id }),
            let encoded = obj["data"] as? String, encoded.count <= 44000,
            let bytes = Data(base64Encoded: encoded)
          else { continue }
          DispatchQueue.main.async { SiteIcons.shared.store(bytes, for: tab.host) }
          continue
        }
        guard obj["type"] as? String == "snapshot",
          let scope = obj["profile"] as? String, UUID(uuidString: scope) != nil,
          scopeID == nil || scopeID == scope,
          let s = try? JSONDecoder().decode(Snapshot.self, from: data),
          UUID(uuidString: s.epoch) != nil, latest == nil || latest?.epoch == s.epoch,
          s.revision >= (latest?.revision ?? 0),
          s.request.map({ UUID(uuidString: $0) != nil }) ?? true
        else { break }
        if s.window.isEmpty {
          guard !s.focused, s.active.isEmpty, s.lanes.isEmpty, s.error != nil else { break }
        } else {
          guard s.valid, (Int(s.window) ?? 0) > 0, (1...1000).contains(s.tabs.count),
            s.tabs.allSatisfy({ (Int($0.id) ?? 0) > 0 }),
            s.lanes.allSatisfy({ $0.slot == 0 ? $0.id.hasPrefix("loose:") : (Int($0.id) ?? 0) > 0 }
            ),
            let x = s.left, let y = s.top, let w = s.width, let h = s.height,
            (-100_000...100_000).contains(x), (-100_000...100_000).contains(y),
            (1...100_000).contains(w), (1...100_000).contains(h)
          else { break }
        }
        scopeID = scope
        latest = s
        DispatchQueue.main.async { self.accept(s, scope: scope, receive: receive) }
      }
    }
  }
  func send(_ request: Request) {
    guard disconnected != nil else { return }
    if isDaily {
      guard registration != nil, getppid() == pid, HeliumRegistration.isEnabled,
        !HeliumRegistration.legacyRunning, AXIsProcessTrusted()
      else {
        end()
        return
      }
    }
    lastRequest = request.request
    output.async { [self] in
      guard let json = try? JSONEncoder().encode(request),
        var obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
      else { return }
      obj["protocol"] = 1
      transmit(obj)
    }
  }
  private func write(_ obj: [String: Any]) {
    output.async { self.transmit(obj) }
  }
  private func transmit(_ obj: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: obj), data.count < 1_048_576 else {
      DispatchQueue.main.async { self.end() }
      return
    }
    var length = UInt32(data.count).littleEndian
    var frame = Data(bytes: &length, count: 4)
    frame.append(data)
    do { try FileHandle.standardOutput.write(contentsOf: frame) } catch {
      DispatchQueue.main.async { self.end() }
    }
  }
}
