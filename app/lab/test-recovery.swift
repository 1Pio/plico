import CryptoKit
import Foundation

@main
struct RecoveryTests {
  static func main() throws {
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
      .appendingPathComponent("plico-synthetic-" + UUID().uuidString)
    let key = SymmetricKey(size: .bits256)
    func encrypted(
      _ browser: String = "Helium", _ profile: String = "fixture", _ custom: SymmetricKey? = nil
    ) throws -> Checkpoints {
      try Checkpoints(testDirectory: root, browser: browser, profile: profile, key: custom ?? key)
    }
    func tab(_ i: Int) -> Tab {
      Tab(
        id: String(i), title: "Reference \(i)", url: "https://example.org/sample/\(i)",
        pinned: false)
    }
    let loose = Lane(id: "loose:0", name: "", color: "grey", slot: 0, tabs: [tab(1)])
    let group = Lane(
      id: "90", name: "Reference", color: "green", slot: 3, tabs: [tab(2), tab(3), tab(4)])
    let all = Snapshot(
      epoch: "epoch", revision: 1, window: "12", active: "3", lanes: [loose, group], focused: true,
      profile: "fixture", windowCount: 1)
    var loss = all
    loss.revision += 1
    loss.active = "1"
    loss.lanes.removeLast()
    var partial = all
    partial.revision += 2
    partial.active = "2"
    partial.lanes[1].tabs.remove(at: 1)
    let original = try encrypted()
    original.observe(all)
    original.flush()
    let firstFile = try FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil
    ).first!
    let bytes = try Data(contentsOf: firstFile)
    precondition(firstFile.pathExtension == "plico")
    for fragment in ["example.org", "Reference", "fixture"] {
      precondition(bytes.range(of: Data(fragment.utf8)) == nil)
    }
    let disk = try encrypted()
    disk.observe(loss)
    precondition(disk.options(for: loss).first?.lanes == all.lanes)
    precondition(disk.options(for: loss).first?.active == all.active)
    disk.flush()
    let reopened = try encrypted()
    precondition(reopened.options(for: loss).first?.lanes == all.lanes)
    let sibling = try encrypted("Helium", "other")
    precondition(sibling.options(for: loss).isEmpty)
    var other = all
    other.profile = "other"
    sibling.observe(other)
    sibling.flush()
    let secondFile = try FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil
    ).first(where: { $0 != firstFile })!
    try bytes.write(to: secondFile)
    precondition((try? encrypted("Helium", "other")) == nil)
    precondition((try? encrypted("Helium", "fixture", SymmetricKey(size: .bits256))) == nil)
    var damaged = bytes
    damaged[damaged.count / 2] ^= 1
    try damaged.write(to: firstFile)
    precondition((try? encrypted()) == nil)
    let after = try Data(contentsOf: firstFile)
    precondition(after == damaged)
    let redacted = try encrypted("Ardia")
    var embedded = all
    embedded.lanes[1].tabs[0].url = "https://name:unusable@example.org"
    embedded.lanes[1].tabs[0].title = "do not store"
    redacted.observe(embedded)
    redacted.flush()
    let context = Data("Plico v1\u{0}Ardia\u{0}fixture".utf8)
    let fileName = SHA256.hash(data: context).map { String(format: "%02x", $0) }.joined() + ".plico"
    let box = try AES.GCM.SealedBox(
      combined: Data(contentsOf: root.appendingPathComponent(fileName)))
    let opened = try AES.GCM.open(box, using: key, authenticating: context)
    precondition(opened.range(of: Data("unusable".utf8)) == nil)
    precondition(opened.range(of: Data("do not store".utf8)) == nil)
    let link = root.appendingPathComponent("alias")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
    precondition(
      (try? Checkpoints(testDirectory: link, browser: "Helium", profile: "fixture", key: key))
        == nil)
    let lab = root.appendingPathComponent("lab")
    let local = try Checkpoints(directory: lab)
    local.observe(all)
    local.observe(loss)
    local.flush()
    let laboratory = try Checkpoints(directory: lab)
    precondition(laboratory.options(for: loss).first?.lanes == all.lanes)
    let memory = Checkpoints(browser: "Helium")
    memory.observe(all)
    var changed = loss
    changed.profile = "other"
    memory.observe(changed)
    changed = loss
    changed.window = "88"
    memory.observe(changed)
    memory.observe(partial)
    precondition(memory.options(for: changed).isEmpty)
    let recovered = memory.options(for: partial).first
    precondition(recovered?.lanes == all.lanes)
    changed = partial
    changed.profile = "other"
    precondition(memory.options(for: changed).isEmpty)
    changed = partial
    changed.lanes[1].name = "Changed"
    precondition(memory.options(for: changed).isEmpty)
    changed = partial
    changed.lanes[1].tabs.reverse()
    precondition(memory.options(for: changed).isEmpty)
    changed = partial
    changed.lanes[1].tabs.append(tab(5))
    precondition(memory.options(for: changed).first?.lanes[1].tabs == group.tabs + [tab(5)])
    var relaunched = partial
    relaunched.epoch = "restarted"
    relaunched.window = "93"
    relaunched.active = "22"
    relaunched.lanes[0].tabs[0].id = "11"
    relaunched.lanes[1].id = "99"
    relaunched.lanes[1].tabs[0].id = "22"
    relaunched.lanes[1].tabs[1].id = "44"
    let fresh = Checkpoints(browser: "Helium")
    fresh.observe(all)
    fresh.observe(relaunched)
    let replay = fresh.options(for: relaunched).first
    precondition(replay?.lanes[1].id == "99")
    precondition(replay?.tabs.map(\.id) == ["11", "22", "3", "44"])
    precondition(replay?.active == "3" && replay?.window == "93")
    changed = relaunched
    changed.windowCount = 2
    precondition(fresh.options(for: changed).isEmpty)
    changed = relaunched
    changed.lanes[0].tabs[0].id = "3"
    precondition(fresh.options(for: changed).isEmpty)
    changed = relaunched
    var ambiguous = changed.lanes[1].tabs[0]
    ambiguous.id = "66"
    changed.lanes[1].tabs.append(ambiguous)
    precondition(fresh.options(for: changed).isEmpty)
    let ardia = Checkpoints(browser: "Ardia")
    ardia.observe(all)
    changed = partial
    changed.epoch = "another"
    changed.windowCount = 2
    ardia.observe(changed)
    precondition(ardia.options(for: changed).first?.lanes == all.lanes)
    changed.window = "different"
    precondition(ardia.options(for: changed).isEmpty)
    for url in [
      "file:///tmp/private", "javascript:void(0)", "https://a:b@example.com/",
      "data:text/plain,Hello", "about:blank",
    ] {
      var broken = all
      broken.lanes[1].tabs[1].url = url
      let test = Checkpoints()
      test.observe(broken)
      test.observe(loss)
      precondition(test.options(for: loss).isEmpty)
    }
    let pin = Checkpoints()
    var unsafe = all
    unsafe.lanes[1].tabs[1].pinned = true
    pin.observe(unsafe)
    pin.observe(partial)
    precondition(pin.options(for: partial).isEmpty)
    let replaced = Checkpoints()
    var lastMissing = all
    lastMissing.lanes[1].tabs.removeLast()
    lastMissing.revision += 1
    replaced.observe(all)
    replaced.observe(lastMissing)
    precondition(replaced.options(for: lastMissing).count == 1)
    var restored = all
    restored.revision += 2
    restored.lanes[1].tabs[2].id = "2002"
    replaced.observe(restored)
    precondition(replaced.options(for: restored).isEmpty)
    let many = Checkpoints()
    for i in 1...20 {
      var next = all
      next.revision = i
      next.lanes[1].tabs = (21...((20 - i) + 21)).map(tab)
      next.active = "1"
      many.observe(next)
    }
    var final = loss
    final.revision = 21
    many.observe(final)
    precondition(many.options(for: final).count == 8)
    precondition(many.options(for: final).first?.tabs.count == 21)
    print(
      "PASS encrypted recovery, authentication, tampering, lab reload, profile/window isolation, group order, restart, ambiguity, unsafe URLs and retention"
    )
  }
}
