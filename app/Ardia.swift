import AppKit
import CryptoKit
import Security

private enum ArdiaFailure: String, Error {
  case scope = "Cannot verify the Ardia process or data directory"
  case signing =
    "Cannot verify Ardia signatures. Reinstall the official browser and Command Line plugin."
  case plugin = "Install Ardia's Command Line plugin in Settings > Plugins."
  case changed = "Ardia changed. Reopen the navigator to try again."
  case unavailable = "Enable Command Line in Ardia Settings > Plugins and reconnect."
  case shape = "Unsupported Ardia group or split arrangement"
  case partial = "Ardia only applied part of the change. Check the refreshed layout."
  case rejected = "Ardia refused the change"
}

private struct ArdiaWorkspace: Decodable {
  struct Window: Decodable {
    let id, kind, profile: String
    let activeTab: String?
    let focused: Bool
    let spaces: [Space]
  }
  struct Space: Decodable {
    let profile: String
    let shown: Bool
    let topApps, pinned, tabs: [Item]
  }
  struct Item: Decodable {
    let id, type: String
    let url, title, customTitle, name, label, color, split, pin: String?
    let pinned, muted: Bool?
    let items: [Item]?
  }
  let windows: [Window]
}

private struct ArdiaView {
  var snapshot: Snapshot
  var profile: String
  var items: [String: ArdiaWorkspace.Item] = [:]
  var root: [String] = []
  var protected: Set<String> = []
  var nested: Set<String> = []

  mutating func append(
    _ nodes: [ArdiaWorkspace.Item], parent: ArdiaWorkspace.Item? = nil,
    path: [String] = [], slots: inout [String: Int]
  ) throws {
    var continuing = false
    for node in nodes {
      guard items.count < 5000, path.count < 32, !node.id.isEmpty, node.id.utf8.count <= 256,
        !node.id.hasPrefix("$"), items.updateValue(node, forKey: node.id) == nil
      else { throw ArdiaFailure.shape }
      if parent == nil { root.append(node.id) }
      switch node.type {
      case "tab":
        if node.split != nil || node.pin != nil || node.pinned == true { protected.insert(node.id) }
        if parent == nil {
          if snapshot.lanes.last?.slot != 0 {
            snapshot.lanes.append(
              Lane(id: "loose:\(snapshot.lanes.count)", name: "", color: "grey", slot: 0, tabs: []))
          }
        } else if let group = parent, !continuing {
          var slot = slots[group.id] ?? 0
          if slot == 0 {
            let taken = Set(slots.values).union(snapshot.lanes.map(\.slot))
            slot = (1...(taken.count + 1)).first(where: { !taken.contains($0) })!
            slots[group.id] = slot
          }
          let part = snapshot.lanes.contains { $0.id == group.id }
          let id = part ? "\(group.id):\(snapshot.lanes.count)" : group.id
          if part {
            let taken = Set(slots.values).union(snapshot.lanes.map(\.slot))
            guard let overflow = (11...4096).first(where: { !taken.contains($0) }) else {
              throw ArdiaFailure.shape
            }
            slot = overflow
          }
          continuing = true
          snapshot.lanes.append(
            Lane(
              id: id,
              name: path.joined(separator: " › "), color: group.color ?? "grey", slot: slot,
              tabs: []))
        }
        let tab = Tab(
          id: node.id, title: node.customTitle ?? node.title ?? "", url: node.url ?? "",
          pinned: node.pinned ?? false)
        snapshot.lanes[snapshot.lanes.count - 1].tabs.append(tab)
      case "folder", "group":
        continuing = false
        if let parent { nested.formUnion([parent.id, node.id]) }
        if node.type == "folder" { nested.insert(node.id) }
        let label = node.label ?? node.name ?? ""
        try append(
          node.items ?? [], parent: node, path: path + [label.isEmpty ? "Untitled" : label],
          slots: &slots)
      default: throw ArdiaFailure.shape
      }
    }
  }
}

final class Ardia {
  private typealias Op = [String: Any]
  private let queue = DispatchQueue(label: "cc.helwig.plico.ardia", qos: .userInitiated)
  private let onQueue = DispatchSpecificKey<Bool>()
  private let profile: URL
  private let pid: Int32
  private let qualification: Bool
  private let panelOwned: Bool
  private let receive: (Snapshot) -> Void
  private let epoch = UUID().uuidString
  static let bundleID = "com.ardia.browser"
  private static let support = URL.applicationSupportDirectory.appendingPathComponent("Ardia")
  private static let dataDirectory = URL.applicationSupportDirectory.appendingPathComponent(
    bundleID)
  private static let installedCLI = support.appendingPathComponent(
    "ProgramsV3/cli/current/bin/ardia")
  static var cliAvailable: Bool {
    FileManager.default.isExecutableFile(atPath: installedCLI.path)
  }
  private let directory: URL
  private let daily: Bool
  private var cli: URL {
    Self.installedCLI.resolvingSymlinksInPath()
  }
  private var sequence = 0
  private var view: ArdiaView?
  private var events: Process?
  private var refreshPending = false
  private var wanted = false
  private var retry: DispatchWorkItem?
  private var delay = 1
  private var slots = [String: Int]()
  private var slotsFile: URL

  static func daily(pid: Int32, directory: URL, receive: @escaping (Snapshot) -> Void) throws
    -> Ardia
  {
    try Ardia(
      profile: dataDirectory, pid: pid, directory: directory, qualification: false,
      panelOwned: false,
      receive: receive)
  }

  static func installationStatus() -> String {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    guard
      let app = apps.first(where: {
        ownsEndpoint(dataDirectory, pid: $0.processIdentifier)
      })
    else { return apps.isEmpty ? "stopped" : "no matching endpoint" }
    do {
      let client = try daily(
        pid: app.processIdentifier,
        directory: FileManager.default.homeDirectoryForCurrentUser
      ) { _ in }
      _ = try client.signedCLI()
      return "verified"
    } catch { return "signature or path mismatch" }
  }

  convenience init(
    profile: URL, pid: Int32, qualification: Bool = false, panelOwned: Bool = false,
    receive: @escaping (Snapshot) -> Void
  ) throws {
    try self.init(
      profile: profile, pid: pid, directory: nil, qualification: qualification,
      panelOwned: panelOwned, receive: receive)
  }

  private init(
    profile: URL, pid: Int32, directory: URL?, qualification: Bool, panelOwned: Bool,
    receive: @escaping (Snapshot) -> Void
  ) throws {
    self.profile = profile.standardizedFileURL
    self.pid = pid
    self.qualification = qualification
    self.panelOwned = panelOwned
    self.receive = receive
    daily = directory != nil
    self.directory = directory ?? profile.deletingLastPathComponent()
    slotsFile = self.directory.appendingPathComponent("slots.json")
    queue.setSpecific(key: onQueue, value: true)
    guard pid > 1 else { throw ArdiaFailure.scope }
    if daily {
      guard let directory, directory.isFileURL,
        directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().path,
        !directory.path.hasPrefix(profile.path + "/"), directory.path != profile.path
      else { throw ArdiaFailure.scope }
    } else {
      try validate()
      let process = Process()
      let output = Pipe()
      process.executableURL = URL(fileURLWithPath: "/bin/ps")
      process.arguments = ["-ww", "-p", String(pid), "-o", "command="]
      process.standardOutput = output
      try process.run()
      let command = String(
        decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      process.waitUntilExit()
      let prefix =
        "/Applications/Ardia.app/Contents/MacOS/Ardia --data-dir " + self.profile.path + " "
      guard process.terminationStatus == 0, command.hasPrefix(prefix),
        !qualification || command == prefix + "--background --no-onboarding\n"
      else { throw ArdiaFailure.scope }
    }
  }

  private func loadSlots(_ scope: String) throws {
    let fileName = daily ? "slots-" + Self.digest(scope) + ".json" : "slots.json"
    let file = directory.appendingPathComponent(fileName)
    guard file.path == file.resolvingSymlinksInPath().path else { throw ArdiaFailure.scope }
    guard slotsFile != file || slots.isEmpty else { return }
    slotsFile = file
    slots = [:]
    if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 512_000,
      let data = try? Data(contentsOf: file), data.count <= 512_000,
      let saved = try? JSONDecoder().decode([String: Int].self, from: data),
      saved.keys.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 }),
      saved.values.allSatisfy({ (1...4096).contains($0) }), Set(saved.values).count == saved.count
    {
      slots = saved
    }
  }

  private static func digest(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  private func saveSlots(_ updated: [String: Int]) throws {
    guard updated != slots else { return }
    guard slotsFile.path == slotsFile.resolvingSymlinksInPath().path else {
      throw ArdiaFailure.scope
    }
    try JSONEncoder().encode(updated).write(to: slotsFile, options: .atomic)
    slots = updated
  }

  private static func ownsEndpoint(_ directory: URL, pid: pid_t) -> Bool {
    let lock = directory.appendingPathComponent("ardia.lock")
    let socket = directory.appendingPathComponent("ArdiaControl.sock")
    var info = stat()
    guard directory.path == directory.resolvingSymlinksInPath().path,
      lstat(lock.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
      info.st_size > 0, info.st_size <= 32,
      let content = try? String(contentsOf: lock, encoding: .utf8),
      Int32(content.trimmingCharacters(in: .whitespacesAndNewlines)) == pid,
      lstat(socket.path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == getuid()
    else { return false }
    return true
  }
  private func validate() throws {
    let root = profile.deletingLastPathComponent()
    func owns(_ file: URL) -> Bool {
      guard file.path == file.resolvingSymlinksInPath().path,
        let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 32,
        let content = try? String(contentsOf: file, encoding: .utf8)
      else { return false }
      return Int32(content.trimmingCharacters(in: .whitespacesAndNewlines)) == pid
    }
    guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
      app.bundleIdentifier == Self.bundleID, profile.path == profile.resolvingSymlinksInPath().path
    else { throw ArdiaFailure.scope }
    if daily {
      guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
      else { throw ArdiaFailure.scope }
    } else {
      guard profile.path.hasSuffix("/.local/ardia-lab/profile"),
        app.executableURL?.path == "/Applications/Ardia.app/Contents/MacOS/Ardia",
        [".plico-lab", "pid", "profile/ardia.lock", "slots.json"].allSatisfy({
          let path = root.appendingPathComponent($0)
          return path.resolvingSymlinksInPath().path == path.path
        }),
        FileManager.default.fileExists(atPath: root.appendingPathComponent(".plico-lab").path),
        owns(root.appendingPathComponent("pid"))
      else { throw ArdiaFailure.scope }
    }
    guard Self.ownsEndpoint(profile, pid: pid) else { throw ArdiaFailure.unavailable }
  }

  private static func requirement(_ identifier: String) throws -> SecRequirement {
    let rule =
      "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = U5L5T3NGVV and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
    var requirement: SecRequirement?
    guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
      let requirement
    else { throw ArdiaFailure.signing }
    return requirement
  }

  private struct Stamp: Equatable {
    let inode: UInt64
    let size: Int64
    let seconds: Int
    let nanos: Int
    init(_ url: URL) throws {
      var info = stat()
      guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
        info.st_mode & 0o022 == 0
      else { throw ArdiaFailure.signing }
      inode = info.st_ino
      size = info.st_size
      seconds = info.st_ctimespec.tv_sec
      nanos = info.st_ctimespec.tv_nsec
    }
  }
  private var tools: [Stamp] = []
  private var verified: URL?
  private let signingLock = NSLock()
  private func signedCLI() throws -> URL {
    signingLock.lock()
    defer { signingLock.unlock() }
    let executable = cli
    let folder = executable.deletingLastPathComponent()
    let core = folder.appendingPathComponent("ardia-core")
    guard
      folder.deletingLastPathComponent().deletingLastPathComponent().path
        == Self.support.appendingPathComponent("ProgramsV3/cli").path,
      executable.lastPathComponent == "ardia", folder.lastPathComponent == "bin",
      FileManager.default.isExecutableFile(atPath: executable.path)
    else { throw ArdiaFailure.plugin }
    let files = [executable, core]
    let stamps = try files.map(Stamp.init)
    if verified == executable && tools == stamps { return executable }
    var app: SecCode?
    guard
      SecCodeCopyGuestWithAttributes(
        nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &app) == errSecSuccess,
      let app,
      try SecCodeCheckValidity(app, [], Self.requirement(Self.bundleID)) == errSecSuccess
    else { throw ArdiaFailure.signing }
    for file in files {
      var code: SecStaticCode?
      guard SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code,
        try SecStaticCodeCheckValidity(code, [], Self.requirement(file.lastPathComponent))
          == errSecSuccess
      else { throw ArdiaFailure.signing }
    }
    guard try files.map(Stamp.init) == stamps else { throw ArdiaFailure.signing }
    verified = executable
    tools = stamps
    return executable
  }

  private func process(_ args: [String]) throws -> Process {
    try validate()
    let p = Process()
    p.executableURL = try signedCLI()
    p.arguments = ["--data-dir", profile.path, "--json"] + args
    p.environment = [
      "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "ARDIA_DATA_DIR": profile.path,
      "ARDIA_TELEMETRY": "0",
    ]
    p.standardInput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    return p
  }

  private func run(_ args: [String], input: Data? = nil) throws -> Data {
    let p = try process(["--timeout", "3"] + args)
    let output = Pipe()
    p.standardOutput = output
    let pipe = input == nil ? nil : Pipe()
    if let pipe { p.standardInput = pipe }
    let exited = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in exited.signal() }
    try p.run()
    defer { if p.isRunning { p.terminate() } }
    let deadline = DispatchTime.now() + 4
    func wait(_ fd: Int32, _ event: Int32) throws {
      var poller = pollfd(fd: fd, events: Int16(event), revents: 0)
      let now = DispatchTime.now()
      guard now < deadline,
        poll(&poller, 1, Int32((deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000))
          > 0
      else { throw ArdiaFailure.unavailable }
    }
    if let input, let pipe {
      let writer = pipe.fileHandleForWriting
      let fd = writer.fileDescriptor
      guard input.count < 1_000_000, fcntl(fd, F_SETNOSIGPIPE, 1) != -1,
        fcntl(fd, F_SETFL, O_NONBLOCK) != -1
      else { throw ArdiaFailure.shape }
      try input.withUnsafeBytes { bytes in
        guard let base = bytes.baseAddress else { return }
        var offset = 0
        while offset < input.count {
          try wait(fd, POLLOUT)
          let n = Darwin.write(fd, base.advanced(by: offset), input.count - offset)
          guard n > 0 else { throw ArdiaFailure.rejected }
          offset += n
        }
      }
      try writer.close()
    }
    var data = Data()
    let reader = output.fileHandleForReading
    var buffer = [UInt8](repeating: 0, count: 65536)
    while true {
      try wait(reader.fileDescriptor, POLLIN)
      let n = Darwin.read(reader.fileDescriptor, &buffer, buffer.count)
      if n == 0 { break }
      guard n > 0, data.count + n <= 8_388_608 else { throw ArdiaFailure.shape }
      data.append(contentsOf: buffer.prefix(n))
    }
    guard exited.wait(timeout: deadline) == .success else { throw ArdiaFailure.unavailable }
    if p.terminationStatus == 2 { throw ArdiaFailure.unavailable }
    guard p.terminationStatus == 0 else { throw ArdiaFailure.rejected }
    return data
  }

  private let icons = DispatchQueue(label: "cc.helwig.plico.icons", qos: .utility)
  private var attempted = [String: Date]()
  func iconsFor(_ tabs: [Tab]) {
    queue.async { [self] in
      guard let stream = events, let profileID = view?.profile else { return }
      let now = Date()
      attempted = attempted.filter { now.timeIntervalSince($0.value) < 30 }
      for tab in tabs where attempted[tab.host] == nil && attempted.count < 96 {
        attempted[tab.host] = now
        icons.async { [weak self] in
          guard let self,
            self.queue.sync(execute: {
              self.events === stream && self.view?.profile == profileID
                && self.view?.items[tab.id]?.url == tab.url
            }),
            let payload = try? JSONSerialization.data(withJSONObject: [
              "url": tab.url, "profile": profileID,
            ]),
            let data = try? self.run(["call", "favicons.get", "--params", "-"], input: payload),
            let obj = try? JSONSerialization.jsonObject(with: data) as? Op,
            obj["profile"] as? String == profileID, obj["mime"] as? String == "image/png",
            let raw = obj["data"] as? String, raw.count <= 44000, let png = Data(base64Encoded: raw)
          else { return }
          self.queue.async { [weak self] in
            guard let self, self.events === stream, self.view?.profile == profileID,
              self.view?.items[tab.id]?.url == tab.url
            else { return }
            DispatchQueue.main.async { SiteIcons.shared.store(png, for: tab.host) }
          }
        }
      }
    }
  }
  func start() {
    queue.async { [self] in
      wanted = true
      connect()
    }
  }
  func refresh() {
    queue.async { [self] in
      guard wanted else { return }
      if events == nil { connect() } else { schedule() }
    }
  }

  private func connect() {
    guard wanted, events == nil else { return }
    retry?.cancel()
    retry = nil
    do {
      let process = try process([
        "events", "tab.opened", "tab.closed", "tab.activated", "tab.navigated", "tab.moved",
        "pin.added", "pin.removed", "profile.switched", "window.opened", "window.closed",
        "window.focused",
        "split.created", "split.closed", "tab.crashed", "system.wake", "app.activated",
        "app.deactivated",
      ])
      let pipe = Pipe()
      process.standardOutput = pipe
      pipe.fileHandleForReading.readabilityHandler = { [weak self, weak process] handle in
        if handle.availableData.isEmpty {
          handle.readabilityHandler = nil
          return
        }
        self?.queue.async { [weak self, weak process] in
          guard let self, let process, self.events === process else { return }
          self.schedule()
        }
      }
      process.terminationHandler = { [weak self] ended in
        pipe.fileHandleForReading.readabilityHandler = nil
        self?.lost(ended)
      }
      try process.run()
      events = process
      publish()
    } catch {
      failure(error, nil)
      reconnect()
    }
  }

  private func reconnect() {
    guard daily, wanted, retry == nil else { return }
    let work = DispatchWorkItem { [weak self] in self?.connect() }
    retry = work
    queue.asyncAfter(deadline: .now() + Double(delay), execute: work)
    delay = min(delay * 2, 30)
  }
  func suspend() {
    queue.async { [self] in endEvents() }
  }
  func stop() {
    if DispatchQueue.getSpecific(key: onQueue) != nil {
      endEvents()
    } else {
      queue.sync { endEvents() }
    }
  }
  private func endEvents() {
    wanted = false
    retry?.cancel()
    retry = nil
    delay = 1
    view = nil
    attempted.removeAll()
    let stream = events
    events = nil
    if let stream, stream.isRunning { stream.terminate() }
  }
  deinit { endEvents() }

  private func lost(_ process: Process) {
    queue.async { [self] in
      guard events === process else { return }
      events = nil
      failure(ArdiaFailure.unavailable, nil)
      reconnect()
    }
  }

  private func schedule() {
    guard !refreshPending, events != nil else { return }
    refreshPending = true
    queue.asyncAfter(deadline: .now() + 0.025) { [self] in
      refreshPending = false
      if events != nil { publish() }
    }
  }
  private struct Geometry: Decodable {
    let frame: [Double]
    let visible: Bool
    let miniaturized: Bool
  }
  private func current() throws -> ArdiaView {
    let workspace = try JSONDecoder().decode(ArdiaWorkspace.self, from: run(["call", "workspace"]))
    let focused = workspace.windows.filter(\.focused)
    guard focused.count == 1, let w = focused.first, w.kind == "normal",
      !w.profile.isEmpty, w.profile.utf8.count <= 256,
      let space = w.spaces.first(where: { $0.shown && $0.profile == w.profile }),
      let active = w.activeTab
    else { throw ArdiaFailure.changed }
    let scope = Self.digest(w.profile)
    var snapshot = Snapshot(
      epoch: epoch, revision: sequence + 1, window: w.id, active: active, lanes: [], focused: true)
    snapshot.profile = scope
    let count = workspace.windows.filter { $0.kind == "normal" }.count
    snapshot.windowCount = count
    if count > 1 {
      let query = try JSONSerialization.data(withJSONObject: ["window": w.id])
      let geometry = try JSONDecoder().decode(
        Geometry.self, from: run(["call", "windows.geometry", "--params", "-"], input: query))
      let frame = geometry.frame
      guard geometry.visible, !geometry.miniaturized, frame.count == 4,
        frame.allSatisfy({ $0.isFinite && abs($0) <= 100_000 }), frame[2] > 0, frame[3] > 0
      else { throw ArdiaFailure.changed }
      snapshot.left = Int(frame[0].rounded())
      snapshot.top = Int(
        (CGDisplayBounds(CGMainDisplayID()).height - frame[1] - frame[3]).rounded())
      snapshot.width = Int(frame[2].rounded())
      snapshot.height = Int(frame[3].rounded())
    }
    var result = ArdiaView(snapshot: snapshot, profile: w.profile)
    try loadSlots(scope + "-" + w.id)
    var updated = slots
    try result.append(space.topApps + space.pinned + space.tabs, slots: &updated)
    guard result.snapshot.valid, result.items[active]?.type == "tab" else {
      throw ArdiaFailure.changed
    }
    updated = updated.filter { result.items[$0.key] != nil }
    try saveSlots(updated)
    return result
  }

  private func failure(_ error: Error, _ request: String?) {
    sequence += 1
    var s =
      view?.snapshot
      ?? Snapshot(
        epoch: epoch, revision: sequence, window: "", active: "", lanes: [], focused: false)
    s.focused = false
    s.revision = sequence
    s.request = request
    s.error = (error as? ArdiaFailure)?.rawValue ?? ArdiaFailure.unavailable.rawValue
    view = nil
    receive(s)
  }

  private func publish(_ request: String? = nil, error: ArdiaFailure? = nil) {
    do {
      let fresh = try current()
      delay = 1
      if request == nil, error == nil, let view,
        view.snapshot.sameTargets(fresh.snapshot)
      {
        guard view.snapshot.lanes != fresh.snapshot.lanes else { return }
        var renamed = fresh
        renamed.snapshot.revision = view.snapshot.revision
        self.view = renamed
        receive(renamed.snapshot)
        return
      }
      deliver(fresh, request, error)
    } catch { failure(error, request) }
  }

  func send(_ request: Request) {
    queue.async { [self] in
      guard events?.isRunning == true else {
        failure(ArdiaFailure.unavailable, request.request)
        return
      }
      if request.type == "refresh" {
        publish(request.request)
        return
      }
      do {
        guard let previous = view, previous.snapshot.epoch == request.epoch,
          previous.snapshot.revision == request.revision,
          previous.snapshot.window == request.window,
          !request.request.isEmpty, request.request.utf8.count <= 256
        else { throw ArdiaFailure.changed }
        let live = try current()
        guard previous.snapshot.sameTargets(live.snapshot), live.profile == previous.profile,
          qualification
            || NSWorkspace.shared.frontmostApplication?.processIdentifier
              == (panelOwned ? getpid() : pid)
        else { throw ArdiaFailure.changed }
        let operations: [Op]
        switch request.type {
        case "commit", "restore":
          operations = try plan(request, live)
        case "close", "mute":
          guard let tab = live.items[request.active], tab.type == "tab",
            tab.url == previous.items[request.active]?.url,
            request.type != "close" || !live.protected.contains(tab.id)
          else {
            throw ArdiaFailure.changed
          }
          let action =
            request.type == "close" ? "tab.close" : tab.muted == true ? "tab.unmute" : "tab.mute"
          operations = [["op": action, "tabs": [request.active]]]
        default: throw ArdiaFailure.rejected
        }
        guard !operations.isEmpty, operations.count <= 500 else { throw ArdiaFailure.shape }
        let input = try JSONSerialization.data(withJSONObject: ["ops": operations])
        let data = try run(["call", "apply", "--params", "-"], input: input)
        guard let reply = try JSONSerialization.jsonObject(with: data) as? Op,
          reply["ok"] as? Bool == true, reply["applied"] as? Int == operations.count,
          let results = reply["results"] as? [Op], results.count == operations.count
        else { throw ArdiaFailure.partial }
        var created: [String: String] = [:]
        for (i, op) in operations.enumerated() {
          if let group = results[i]["group"] as? String, op["op"] as? String == "group.create",
            let ref = (op["tabs"] as? [String])?.first, let first = resolve(ref, results),
            let lane = request.lanes.first(where: {
              $0.tabs.first.map { created[$0.id] ?? $0.id } == first
            }
            )
          {
            created[lane.id] = group
            if !slots.values.contains(lane.slot) {
              var updated = slots
              updated[group] = lane.slot
              try saveSlots(updated)
            }
          }
          if op["op"] as? String == "open", let tab = (results[i]["tabs"] as? [String])?.first,
            let missing = request.lanes.flatMap(\.tabs).first(where: {
              live.items[$0.id] == nil && created[$0.id] == nil
            })
          {
            created[missing.id] = tab
          }
        }
        if request.type == "commit", operations.count == 1,
          let windows = reply["windows"] as? [Op],
          windows.contains(where: {
            $0["id"] as? String == live.snapshot.window
              && $0["activeTab"] as? String == request.active
          })
        {
          var selected = live
          selected.snapshot.active = request.active
          deliver(selected, request.request)
          return
        }
        let after = try current()
        guard after.snapshot.window == live.snapshot.window, after.profile == live.profile else {
          throw ArdiaFailure.changed
        }
        if request.type == "close" {
          guard after.items[request.active] == nil else { throw ArdiaFailure.partial }
        } else if request.type == "mute" {
          guard let muted = after.items[request.active]?.muted,
            muted != live.items[request.active]?.muted
          else { throw ArdiaFailure.partial }
        } else if request.type == "commit" || request.type == "restore" {
          let ids = Set(request.lanes.flatMap(\.tabs).map { created[$0.id] ?? $0.id })
          let wanted = request.lanes.flatMap { lane in
            lane.tabs.map {
              [created[$0.id] ?? $0.id, lane.slot == 0 ? "" : created[lane.id] ?? lane.id]
            }
          }
          let observed = after.snapshot.lanes.flatMap { lane in
            lane.tabs.filter { ids.contains($0.id) }.map { [$0.id, lane.slot == 0 ? "" : lane.id] }
          }
          guard wanted == observed, ids.count == after.snapshot.tabs.count,
            after.snapshot.active == (created[request.active] ?? request.active)
          else { throw ArdiaFailure.partial }
        }
        deliver(after, request.request)
      } catch { publish(request.request, error: error as? ArdiaFailure ?? .unavailable) }
    }
  }

  private func resolve(_ ref: String, _ results: [Op]) -> String? {
    guard ref.hasPrefix("$") else { return ref }
    guard let index = Int(ref.dropFirst()), results.indices.contains(index) else { return nil }
    return (results[index]["tabs"] as? [String])?.first
  }

  private func plan(_ request: Request, _ live: ArdiaView) throws -> [Op] {
    var desired = live.snapshot
    desired.lanes = request.lanes.filter { !$0.tabs.isEmpty }
    desired.active = request.active
    guard desired.valid, !desired.tabs.isEmpty else { throw ArdiaFailure.shape }
    var ops = [Op]()
    var mapped = [String: String]()
    let current = live.snapshot
    let target = Set(desired.tabs.map(\.id))
    let known = Set(current.tabs.map(\.id))
    guard known.isSubset(of: target), request.type == "restore" || target == known else {
      throw ArdiaFailure.changed
    }
    var base = current
    base.active = desired.active
    if !desired.sameLayout(base) {
      guard live.nested.isEmpty, !live.items.values.contains(where: { $0.split != nil }),
        desired.tabs.filter(\.pinned).map(\.id) == current.tabs.filter(\.pinned).map(\.id)
      else { throw ArdiaFailure.shape }
      for tab in desired.tabs where !known.contains(tab.id) {
        guard request.type == "restore", tab.restorable, !tab.pinned, !tab.id.hasPrefix("$") else {
          throw ArdiaFailure.shape
        }
        mapped[tab.id] = "$\(ops.count)"
        ops.append([
          "op": "open", "window": request.window, "profile": live.profile, "urls": [tab.url],
        ])
      }
      let groups = Dictionary(
        uniqueKeysWithValues: current.lanes.filter { $0.slot != 0 }.map { ($0.id, $0) })
      var roots: [(id: String, group: Bool)] = []
      for lane in desired.lanes {
        let ids = lane.tabs.map(\.id)
        if lane.slot == 0 {
          for id in ids {
            if !live.root.contains(id), known.contains(id) {
              guard !live.protected.contains(id) else { throw ArdiaFailure.shape }
              ops.append(["op": "tab.move", "tabs": [id], "group": NSNull()])
            }
            roots.append((mapped[id] ?? id, false))
          }
          continue
        }
        let existing = groups[lane.id]
        let old = existing?.tabs.map(\.id) ?? []
        let refs = ids.map { mapped[$0] ?? $0 }
        let group: String
        if let existing {
          group = existing.id
          if old != ids {
            let oldIDs = Set(old)
            let incoming = ids.filter { !oldIDs.contains($0) }
            guard live.protected.isDisjoint(with: ids) else { throw ArdiaFailure.shape }
            if !incoming.isEmpty {
              ops.append([
                "op": "tab.move", "tabs": incoming.map { mapped[$0] ?? $0 }, "group": group,
              ])
            }
          }
        } else {
          guard lane.id == "new:\(lane.slot)" || request.type == "restore",
            !lane.id.hasPrefix("$"), live.protected.isDisjoint(with: ids)
          else { throw ArdiaFailure.shape }
          group = "$\(ops.count)"
          ops.append([
            "op": "group.create", "tabs": refs, "name": lane.label,
            "color": lane.color == "gray" ? "grey" : lane.color, "pinned": false,
            "window": request.window,
            "profile": live.profile,
          ])
        }
        let retained = Set(ids)
        if request.type == "restore", existing != nil {
          for (id, next) in zip(ids, refs.dropFirst()).reversed() {
            if let restored = mapped[id] {
              ops.append(["op": "tab.move", "tabs": [restored], "before": next])
            }
          }
        } else if old.filter(retained.contains) != ids {
          for (first, next) in zip(refs, refs.dropFirst()) {
            ops.append(["op": "tab.move", "tabs": [next], "after": first])
          }
        }
        roots.append((group, true))
      }
      let originalPins = live.root.filter { live.items[$0]?.pinned == true }
      guard Array(roots.prefix(originalPins.count).map(\.id)) == originalPins else {
        throw ArdiaFailure.shape
      }
      roots.removeFirst(originalPins.count)
      let rootIDs = Set(roots.map(\.id))
      var order = live.root.filter(rootIDs.contains)
      for (index, entry) in roots.enumerated() {
        if order.indices.contains(index), order[index] == entry.id,
          index == 0 || !entry.group
        {
          continue
        }
        guard !live.protected.contains(entry.id) else { throw ArdiaFailure.shape }
        var op: Op =
          entry.group
          ? ["op": "group.move", "group": entry.id] : ["op": "tab.move", "tabs": [entry.id]]
        if index > 0 {
          op["after"] = roots[index - 1].id
        } else if let first = order.first {
          op["before"] = first
        }
        if op["after"] != nil || op["before"] != nil { ops.append(op) }
        order.removeAll { $0 == entry.id }
        order.insert(entry.id, at: index)
      }
    }
    ops.append(["op": "tab.activate", "tab": mapped[request.active] ?? request.active])
    return ops
  }

  private func deliver(_ result: ArdiaView, _ request: String?, _ error: ArdiaFailure? = nil) {
    var fresh = result
    fresh.snapshot.request = request
    fresh.snapshot.error = error?.rawValue
    sequence += 1
    view = fresh
    receive(fresh.snapshot)
  }
}
