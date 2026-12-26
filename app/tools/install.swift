import AppKit

let fm = FileManager.default
let id = "cc.helwig.plico"
let args = CommandLine.arguments
let home = fm.homeDirectoryForCurrentUser
let destination = home.appendingPathComponent("Applications")
let support = home.appendingPathComponent("Library/Application Support/Plico/Rollback")
let source = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(
  "build/Daily/Plico.app")
let installed = destination.appendingPathComponent("Plico.app")

func checked(_ folder: URL) throws {
  guard folder.path == folder.resolvingSymlinksInPath().path, let bundle = Bundle(url: folder),
    bundle.bundleIdentifier == id,
    bundle.executableURL?.lastPathComponent == "Plico"
  else { throw CocoaError(.fileReadCorruptFile) }
  let tool = Process()
  tool.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
  tool.arguments = ["--verify", "--strict", folder.path]
  try tool.run()
  tool.waitUntilExit()
  guard tool.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
}
func makeDirectory(_ path: URL) throws {
  guard path.path == path.resolvingSymlinksInPath().path else {
    throw CocoaError(.fileWriteNoPermission)
  }
  try fm.createDirectory(
    at: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
}
func install(_ src: URL, at app: URL, backups: URL) throws {
  try checked(src)
  try makeDirectory(app.deletingLastPathComponent())
  let existing = fm.fileExists(atPath: app.path)
  if existing { try checked(app) }
  let stage = backups.appendingPathComponent(UUID().uuidString)
  try makeDirectory(stage)
  let candidate = stage.appendingPathComponent("Plico.app")
  try fm.copyItem(at: src, to: candidate)
  try checked(candidate)
  let mode = UInt32(existing ? RENAME_SWAP : RENAME_EXCL)
  guard renamex_np(candidate.path, app.path, mode) == 0 else { throw CocoaError(.fileWriteUnknown) }
  do { try checked(app) } catch {
    guard renamex_np(app.path, candidate.path, mode) == 0 else {
      throw CocoaError(.fileWriteUnknown)
    }
    throw error
  }
  print("Verified", app.path)
  if existing { print("Previous build retained at", candidate.path) }
}

if args.dropFirst().first == "--test" {
  let root = source.deletingLastPathComponent().appendingPathComponent(
    "install-test-" + UUID().uuidString)
  let target = root.appendingPathComponent("Applications/Plico.app")
  let backup = root.appendingPathComponent("backups")
  try install(source, at: target, backups: backup)
  try install(source, at: target, backups: backup)
  let backups = try fm.contentsOfDirectory(at: backup, includingPropertiesForKeys: nil).map {
    $0.appendingPathComponent("Plico.app")
  }.filter { fm.fileExists(atPath: $0.path) }
  precondition(backups.count == 1)
  try install(backups[0], at: target, backups: backup)
  let other = root.appendingPathComponent("Unrelated.app")
  try makeDirectory(other)
  precondition((try? install(source, at: other, backups: backup)) == nil)
  print("PASS fresh install, update, signed rollback, foreign target refusal")
} else {
  guard
    NSRunningApplication.runningApplications(withBundleIdentifier: id).allSatisfy({
      $0.isTerminated
    })
  else {
    print("Disconnect Helium and quit all instances of Plico first.")
    exit(1)
  }
  var build = source
  if args.count > 1 {
    guard args.count == 3, args[1] == "--rollback", UUID(uuidString: args[2]) != nil else {
      exit(64)
    }
    build = support.appendingPathComponent(args[2] + "/Plico.app")
  }
  do { try install(build, at: installed, backups: support) } catch {
    print(
      "Installation stopped. Verify the source, destination and signature.",
      error.localizedDescription)
    exit(1)
  }
}
