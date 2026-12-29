import AppKit
import CryptoKit

enum HeliumSetupError: String, LocalizedError {
  case conflict =
    "Disable the older Plico Helium Companion extension in Helium first. Leave it installed for rollback."
  case unsupported =
    "Open the installed Plico app and start Helium once before setting up the bridge."
  case changed =
    "The Helium bridge files have changed or are linked. Plico left them untouched."
  case busy =
    "This Helium connection is already in use. Only enable Plico in one Helium profile at a time."
  var errorDescription: String? { rawValue }
}

struct HeliumFiles {
  static let name = "cc.helwig.plico"
  static let origin = "chrome-extension://baedceamflgfanjingjiinnhmhfjopbk/"
  static let files = ["manifest.json", "bridge.mjs", "model.mjs"]
  let support: URL
  let source: URL
  let binary: URL
  var root: URL { support.appendingPathComponent("Plico") }
  var legacyFolder: URL { support.appendingPathComponent("Plico Helium Companion/extension") }
  var migrated: Bool {
    fm.fileExists(atPath: legacyFolder.appendingPathComponent(".plico-bridge").path)
  }
  var extensionURL: URL { migrated ? legacyFolder : root.appendingPathComponent("Helium Bridge") }
  var browser: URL { support.appendingPathComponent("net.imput.helium") }
  var host: URL { browser.appendingPathComponent("NativeMessagingHosts/\(Self.name).json") }
  private let fm = FileManager.default

  private func canonical(_ url: URL) -> Bool {
    url.path == url.resolvingSymlinksInPath().path
      && (try? fm.destinationOfSymbolicLink(atPath: url.path)) == nil
  }
  private func contents(_ url: URL) throws -> Data {
    guard canonical(url), let attrs = try? fm.attributesOfItem(atPath: url.path),
      attrs[.type] as? FileAttributeType == .typeRegular,
      let n = attrs[.size] as? NSNumber, n.intValue <= 1_048_576
    else { throw HeliumSetupError.changed }
    return try Data(contentsOf: url)
  }
  private func registration() throws -> Data {
    try JSONSerialization.data(
      withJSONObject: [
        "name": Self.name, "type": "stdio", "description": "Plico", "path": binary.path,
        "allowed_origins": [Self.origin],
      ], options: [.sortedKeys])
  }
  var enabled: Bool {
    guard let actual = try? contents(host) else { return false }
    return actual == (try? registration())
  }

  private func digest(_ folder: URL) throws -> Data {
    var hashes = [String: String]()
    for file in Self.files {
      let data = try contents(folder.appendingPathComponent(file))
      hashes[file] = Data(SHA256.hash(data: data)).base64EncodedString()
      if file == "manifest.json" {
        guard let manifest = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let encoded = manifest["key"] as? String, let bytes = Data(base64Encoded: encoded)
        else { throw HeliumSetupError.changed }
        let id = SHA256.hash(data: bytes).prefix(16).flatMap { [$0 >> 4, $0 & 15] }.map { $0 + 97 }
        guard Self.origin == "chrome-extension://" + String(decoding: id, as: UTF8.self) + "/"
        else { throw HeliumSetupError.changed }
      }
    }
    return try JSONSerialization.data(withJSONObject: hashes, options: [.sortedKeys])
  }

  var matchesBundle: Bool {
    guard enabled, let expected = try? digest(source), let bridge = try? digest(extensionURL),
      let marker = try? contents(extensionURL.appendingPathComponent(".plico-bridge"))
    else { return false }
    return expected == bridge && bridge == marker
  }

  func enable() throws {
    guard canonical(binary), fm.isExecutableFile(atPath: binary.path),
      fm.fileExists(atPath: browser.path)
    else {
      throw HeliumSetupError.unsupported
    }
    let hosts = host.deletingLastPathComponent()
    guard [root, browser, hosts, extensionURL, host].allSatisfy(canonical),
      !fm.fileExists(atPath: host.path) || enabled
    else { throw HeliumSetupError.changed }
    let expected = try digest(source)
    let installed = fm.fileExists(atPath: extensionURL.path)
    let marker = ".plico-bridge"
    let previous = installed ? try digest(extensionURL) : nil
    if installed {
      guard try contents(extensionURL.appendingPathComponent(marker)) == previous else {
        throw HeliumSetupError.changed
      }
    }
    for directory in [root, hosts] {
      try fm.createDirectory(
        at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    if previous != expected {
      let temp = root.appendingPathComponent("Helium Bridge-" + UUID().uuidString)
      try fm.createDirectory(
        at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      for file in Self.files {
        try fm.copyItem(
          at: source.appendingPathComponent(file), to: temp.appendingPathComponent(file))
      }
      try expected.write(to: temp.appendingPathComponent(marker), options: .withoutOverwriting)
      guard try digest(temp) == expected,
        renamex_np(temp.path, extensionURL.path, UInt32(installed ? RENAME_SWAP : RENAME_EXCL)) == 0
      else {
        throw HeliumSetupError.changed
      }
    }
    if !enabled { try registration().write(to: host, options: .withoutOverwriting) }
    guard enabled else { throw HeliumSetupError.changed }
  }

  func disable() throws {
    guard enabled else { throw HeliumSetupError.changed }
    try fm.trashItem(at: host, resultingItemURL: nil)
  }

  func acquire() throws -> Int32 {
    guard enabled else { throw HeliumSetupError.changed }
    let fd = open(host.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw HeliumSetupError.changed }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
      close(fd)
      throw HeliumSetupError.busy
    }
    return fd
  }
  var connected: Bool {
    do {
      close(try acquire())
      return false
    } catch HeliumSetupError.busy { return true } catch { return false }
  }
}

enum HeliumRegistration {
  static let paths = HeliumFiles(
    support: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Application Support"),
    source: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Helium"),
    binary: Bundle.main.executableURL ?? Bundle.main.bundleURL)
  static var legacyRunning: Bool {
    NSRunningApplication.runningApplications(withBundleIdentifier: "cc.helwig.plico.companion")
      .contains { !$0.isTerminated }
  }
  static var isEnabled: Bool { paths.enabled }
  static var isConnected: Bool { paths.connected }
  static var extensionURL: URL { paths.extensionURL }
  static func enable() throws {
    guard Bundle.main.bundleIdentifier == "cc.helwig.plico" else {
      throw HeliumSetupError.unsupported
    }
    guard !legacyRunning else { throw HeliumSetupError.conflict }
    try paths.enable()
  }
  static func disable() throws {
    guard Bundle.main.bundleIdentifier == "cc.helwig.plico" else {
      throw HeliumSetupError.unsupported
    }
    try paths.disable()
  }
}
