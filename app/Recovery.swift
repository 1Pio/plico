import CryptoKit
import Foundation
import LocalAuthentication
import Security

private enum StorageError: Error {
  case key(OSStatus)
  case unsafeLocation, invalidArchive, limit
}

private enum LocalKey {
  static func query(_ browser: String) throws -> [String: Any] {
    guard ["Ardia", "Helium"].contains(browser) else { throw StorageError.unsafeLocation }
    return [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "cc.helwig.plico.recovery.v1",
      kSecAttrAccount as String: browser,
      kSecAttrSynchronizable as String: false,
    ]
  }
  static func open(_ browser: String, create: Bool = false) throws -> SymmetricKey {
    var attributes = try query(browser)
    var lookup = attributes
    lookup[kSecReturnData as String] = true
    if !create {
      let context = LAContext()
      context.interactionNotAllowed = true
      lookup[kSecUseAuthenticationContext as String] = context
    }
    var item: CFTypeRef?
    let status = SecItemCopyMatching(lookup as CFDictionary, &item)
    if status == errSecSuccess, let data = item as? Data, data.count == 32 {
      return SymmetricKey(data: data)
    }
    guard status == errSecItemNotFound, create else { throw StorageError.key(status) }
    let key = SymmetricKey(size: .bits256)
    attributes[kSecAttrLabel as String] = "Plico recovery (" + browser + ")"
    attributes[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
    let added = SecItemAdd(attributes as CFDictionary, nil)
    guard added == errSecSuccess else { throw StorageError.key(added) }
    return key
  }
}

private struct Archive {
  let file: URL
  let key: SymmetricKey?
  let context: Data
  static let limit = 16_000_000

  static func check(_ directory: URL) throws {
    let path = directory.standardizedFileURL
    var info = stat()
    guard path.path == path.resolvingSymlinksInPath().path,
      lstat(path.path, &info) == 0, info.st_uid == geteuid(),
      info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o077 == 0
    else { throw StorageError.unsafeLocation }
  }
  init(_ directory: URL, browser: String = "", profile: String = "", key: SymmetricKey? = nil)
    throws
  {
    let dir = directory.standardizedFileURL
    guard dir.path == dir.resolvingSymlinksInPath().path else { throw StorageError.unsafeLocation }
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    try Self.check(dir)
    self.key = key
    context = Data(("Plico v1\u{0}" + browser + "\u{0}" + profile).utf8)
    let id = SHA256.hash(data: context).map { String(format: "%02x", $0) }.joined()
    file = dir.appendingPathComponent(key == nil ? "locations.json" : id + ".plico")
  }
  func load() throws -> Data? {
    let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    if fd == -1 && errno == ENOENT { return nil }
    guard fd >= 0 else { throw StorageError.unsafeLocation }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? handle.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
      info.st_size > 0, info.st_size <= Self.limit,
      let data = try handle.read(upToCount: Self.limit + 1), data.count == info.st_size
    else { throw StorageError.invalidArchive }
    guard let key else { return data }
    return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: context)
  }
  func write(_ data: Data) throws {
    let bytes: Data
    if let key {
      guard let sealed = try AES.GCM.seal(data, using: key, authenticating: context).combined
      else { throw StorageError.invalidArchive }
      bytes = sealed
    } else {
      bytes = data
    }
    guard bytes.count <= Self.limit else { throw StorageError.limit }
    try Self.check(file.deletingLastPathComponent())
    try bytes.write(to: file, options: .atomic)
  }
}

final class Checkpoints {
  private struct History: Codable {
    var windows: [Snapshot] = []
    var losses: [Snapshot] = []
  }
  private var history = History()
  private let writer = DispatchQueue(label: "cc.helwig.plico.checkpoints", qos: .utility)
  private let archive: Archive?
  private let browser: String
  private let profile: String?
  private var lastLoss: ContinuousClock.Instant?
  private var writeID = 0
  private let latestWrite = NSLock()
  var onFailure: (() -> Void)?

  init(browser: String = "") {
    self.browser = browser
    profile = nil
    archive = nil
  }
  convenience init(directory: URL) throws {
    try self.init(Archive(directory), browser: "", profile: nil)
  }
  static func enable(browser: String) throws {
    _ = try LocalKey.open(browser, create: true)
  }
  static func forget(encryptedDirectory: URL, browser: String) throws {
    let query = try LocalKey.query(browser)
    let manager = FileManager.default
    if manager.fileExists(atPath: encryptedDirectory.path) {
      try Archive.check(encryptedDirectory)
      let files = try manager.contentsOfDirectory(
        at: encryptedDirectory, includingPropertiesForKeys: nil)
      for url in files
      where url.lastPathComponent.range(of: "^[0-9a-f]{64}\\.plico$", options: .regularExpression)
        != nil
      {
        try manager.trashItem(at: url, resultingItemURL: nil)
      }
    }
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw StorageError.key(status)
    }
  }
  convenience init(encryptedDirectory: URL, browser: String, profile: String) throws {
    let key = try LocalKey.open(browser)
    try self.init(
      Archive(encryptedDirectory, browser: browser, profile: profile, key: key), browser: browser,
      profile: profile)
  }
  #if PLICO_RECOVERY_TEST
    convenience init(testDirectory: URL, browser: String, profile: String, key: SymmetricKey) throws
    {
      try self.init(
        Archive(testDirectory, browser: browser, profile: profile, key: key), browser: browser,
        profile: profile)
    }
  #endif
  private init(_ archive: Archive, browser: String, profile: String?) throws {
    guard profile.map({ !$0.isEmpty && $0.utf8.count <= 256 }) ?? true else {
      throw StorageError.unsafeLocation
    }
    self.archive = archive
    self.browser = browser
    self.profile = profile
    guard let data = try archive.load() else { return }
    if archive.key == nil {
      let rows = try JSONDecoder().decode([Snapshot].self, from: data)
      history.windows = Array(rows.prefix(1))
      history.losses = Array(rows.dropFirst())
    } else {
      history = try JSONDecoder().decode(History.self, from: data)
    }
    guard history.windows.count <= 8, history.losses.count <= 8,
      (history.windows + history.losses).allSatisfy({
        $0.valid && (profile == nil || $0.profile == profile)
      })
    else { throw StorageError.invalidArchive }
  }
  private func sameWindow(_ old: Snapshot, _ now: Snapshot) -> Bool {
    guard old.profile == now.profile else { return false }
    if old.epoch == now.epoch || browser == "Ardia" { return old.window == now.window }
    if old.profile == nil { return old.window == now.window }
    return old.windowCount == 1 && now.windowCount == 1
  }
  func observe(_ state: Snapshot) {
    guard state.valid, state.error == nil, profile == nil || state.profile == profile else {
      return
    }
    var row = state
    row.request = nil
    if archive?.key != nil {
      for i in row.lanes.indices {
        for j in row.lanes[i].tabs.indices where !row.lanes[i].tabs[j].restorable {
          row.lanes[i].tabs[j].url = ""
          row.lanes[i].tabs[j].title = ""
        }
      }
    }
    if let i = history.windows.firstIndex(where: { sameWindow($0, state) }) {
      let old = history.windows[i]
      if state.epoch == old.epoch {
        guard state.revision >= old.revision else { return }
        if row.lanes == old.lanes && state.windowCount == old.windowCount {
          history.windows[i] = row
          return
        }
      }
      history.windows.remove(at: i)
      let ids = Set(row.tabs.map(\.id))
      let lost: Bool
      if old.epoch != state.epoch && browser != "Ardia" {
        var counts = Dictionary(grouping: row.tabs, by: \.url).mapValues(\.count)
        lost = old.tabs.contains { tab in
          counts[tab.url, default: 0] -= 1
          return counts[tab.url, default: 0] < 0
        }
      } else {
        lost = old.tabs.contains { !ids.contains($0.id) }
      }
      if lost {
        let now = ContinuousClock.now
        let bulk =
          lastLoss.map { $0.duration(to: now) < .seconds(2) } == true
          && history.losses.first.map {
            $0.epoch == old.epoch && sameWindow($0, old)
              && Set(old.tabs.map(\.id)).isSubset(of: $0.tabs.map(\.id))
          } == true
          && old.epoch == state.epoch && ids.isSubset(of: old.tabs.map(\.id))
        history.losses.insert(old, at: bulk ? 1 : 0)
        lastLoss = now
        history.losses = Array(history.losses.prefix(8))
      }
    }
    history.windows.insert(row, at: 0)
    history.windows = Array(history.windows.prefix(8))
    guard let archive else { return }
    let generation = latestWrite.withLock {
      writeID &+= 1
      return writeID
    }
    writer.async { [self, history] in
      guard latestWrite.withLock({ generation == writeID }) else { return }
      do {
        let data: Data
        if archive.key == nil {
          data = try JSONEncoder().encode(Array(history.windows.prefix(1)) + history.losses)
        } else {
          let encoder = JSONEncoder()
          var retained = history
          var encoded = try encoder.encode(retained)
          while encoded.count + 28 > Archive.limit {
            if retained.windows.count > 1 {
              retained.windows.removeLast()
            } else if !retained.losses.isEmpty {
              retained.losses.removeLast()
            } else {
              throw StorageError.limit
            }
            encoded = try encoder.encode(retained)
          }
          data = encoded
        }
        try archive.write(data)
      } catch {
        DispatchQueue.main.async { [weak self] in self?.onFailure?() }
      }
    }
  }
  func flush() { writer.sync {} }
  func options(for current: Snapshot) -> [Snapshot] {
    guard current.valid, current.error == nil, profile == nil || profile == current.profile else {
      return []
    }
    return history.losses.compactMap { reconcile($0, current) }
  }
  private func reconcile(_ old: Snapshot, _ current: Snapshot) -> Snapshot? {
    guard sameWindow(old, current) else { return nil }
    let rekey = old.epoch != current.epoch && browser != "Ardia"
    let live = Dictionary(uniqueKeysWithValues: current.tabs.map { ($0.id, $0) })
    let byURL = Dictionary(grouping: current.tabs, by: \.url)
    let groups = Dictionary(
      uniqueKeysWithValues: current.lanes.filter { $0.slot > 0 }.map { ($0.id, $0) })
    let memberships = Dictionary(
      uniqueKeysWithValues: current.lanes.flatMap { lane in
        lane.tabs.map { ($0.id, lane.slot == 0 ? "" : lane.id) }
      })
    var used = Set<String>()
    var missing = [String]()
    var out = current
    out.active = old.active
    out.lanes = old.lanes
    for i in out.lanes.indices {
      let original = old.lanes[i]
      var group: String?
      for j in original.tabs.indices {
        let tab = original.tabs[j]
        let match: Tab?
        if rekey {
          guard (byURL[tab.url]?.count ?? 0) <= 1 else { return nil }
          match = byURL[tab.url]?.first
        } else {
          match = live[tab.id]
        }
        if let match {
          guard used.insert(match.id).inserted, tab.pinned == match.pinned,
            let lane = memberships[match.id], (original.slot == 0) == lane.isEmpty,
            group == nil || group == lane
          else { return nil }
          group = lane
          out.lanes[i].tabs[j] = match
          if tab.id == old.active { out.active = match.id }
        } else {
          guard tab.restorable, !tab.pinned, live[tab.id] == nil, missing.count < 100 else {
            return nil
          }
          missing.append(tab.url)
        }
      }
      guard original.slot != 0 else { continue }
      if let group {
        guard let liveGroup = groups[group], rekey || group == original.id,
          liveGroup.slot == original.slot, liveGroup.name == original.name,
          liveGroup.color == original.color
        else { return nil }
        out.lanes[i].id = group
      } else if groups[original.id] != nil {
        return nil
      }
    }
    guard !missing.isEmpty,
      Set(missing).isDisjoint(with: current.tabs.filter { !used.contains($0.id) }.map(\.url))
    else { return nil }
    for var lane in current.lanes {
      lane.tabs.removeAll { used.contains($0.id) }
      if lane.tabs.isEmpty { continue }
      if let index = out.lanes.firstIndex(where: { $0.id == lane.id }) {
        guard out.lanes[index].slot == lane.slot else { return nil }
        out.lanes[index].tabs += lane.tabs
      } else {
        out.lanes.append(lane)
      }
    }
    guard out.valid, out.tabs.filter({ live[$0.id] != nil }).map(\.id) == current.tabs.map(\.id),
      out.tabs.filter(\.pinned).map(\.id) == current.tabs.filter(\.pinned).map(\.id)
    else { return nil }
    return out
  }
}
