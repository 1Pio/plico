import Foundation

@main struct RegistrationTest {
  static func main() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
      "plico-test-" + UUID().uuidString)
    let source = dir.appendingPathComponent("source")
    let lab = HeliumFiles(support: dir, source: source, binary: Bundle.main.executableURL!)
    try fm.createDirectory(
      at: lab.browser, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try fm.copyItem(at: URL(fileURLWithPath: "app/helium"), to: source)
    precondition(!lab.enabled && !lab.connected)
    try lab.enable()
    try lab.enable()
    precondition(lab.enabled && lab.matchesBundle && !lab.connected)
    let fd = try lab.acquire()
    precondition(lab.connected)
    do {
      _ = try lab.acquire()
      preconditionFailure("Duplicate profile lock")
    } catch HeliumSetupError.busy {}
    close(fd)
    precondition(!lab.connected)
    let original = try Data(contentsOf: lab.host)
    var next = try Data(contentsOf: source.appendingPathComponent("model.mjs"))
    next.append(10)
    try next.write(to: source.appendingPathComponent("model.mjs"))
    precondition(!lab.matchesBundle)
    try lab.enable()
    precondition(lab.matchesBundle)
    let installed = try Data(contentsOf: lab.extensionURL.appendingPathComponent("model.mjs"))
    precondition(next == installed)
    try Data("changed".utf8).write(to: lab.extensionURL.appendingPathComponent("bridge.mjs"))
    precondition(!lab.matchesBundle)
    do {
      try lab.enable()
      preconditionFailure("Modified bridge replaced")
    } catch HeliumSetupError.changed {}
    try Data("changed".utf8).write(to: lab.host)
    do {
      try lab.disable()
      preconditionFailure("Modified registration removed")
    } catch HeliumSetupError.changed {}
    precondition(!lab.matchesBundle)
    do {
      try lab.enable()
      preconditionFailure("Modified registration overwritten")
    } catch HeliumSetupError.changed {}
    try original.write(to: lab.host)
    let moved = dir.appendingPathComponent("backup.json")
    try fm.moveItem(at: lab.host, to: moved)
    try fm.createSymbolicLink(at: lab.host, withDestinationURL: moved)
    precondition(!lab.enabled)
    precondition(!lab.matchesBundle)
    do {
      try lab.enable()
      preconditionFailure("Linked registration overwritten")
    } catch HeliumSetupError.changed {}
    print(
      "Passed isolated host registration, refresh, exclusive lock, ownership and symlink checks")
  }
}
