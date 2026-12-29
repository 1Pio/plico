import Foundation

struct Tab: Codable, Equatable {
  var id, title, url: String
  var pinned: Bool
  var host: String {
    let host = URL(string: url)?.host ?? "Local page"
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }
  var restorable: Bool {
    guard let u = URL(string: url), let scheme = u.scheme, ["http", "https"].contains(scheme),
      let host = u.host, !host.isEmpty
    else { return false }
    return u.user == nil && u.password == nil
  }
}

struct Lane: Codable, Equatable {
  var id, name, color: String
  var slot: Int
  var tabs: [Tab]
  var label: String { slot == 0 ? "Loose" : name.isEmpty ? "Stack \(slot)" : name }
}

struct Snapshot: Codable, Equatable {
  var epoch: String
  var revision: Int
  var window, active: String
  var lanes: [Lane]
  var focused: Bool
  var request: String? = nil
  var error: String? = nil
  var left: Int? = nil, top: Int? = nil, width: Int? = nil, height: Int? = nil
  var profile: String? = nil
  var windowCount: Int? = nil
  var tabs: [Tab] { lanes.flatMap(\.tabs) }
  var valid: Bool {
    guard !epoch.isEmpty, !window.isEmpty, epoch.utf8.count <= 256, window.utf8.count <= 256,
      profile.map({ !$0.isEmpty && $0.utf8.count <= 256 }) ?? true,
      windowCount.map({ (1...4096).contains($0) }) ?? true,
      revision >= 0, lanes.count <= 4096,
      lanes.allSatisfy({
        !$0.id.isEmpty && $0.id.utf8.count <= 256 && $0.name.utf8.count <= 4096
          && $0.color.utf8.count <= 256 && (0...4096).contains($0.slot)
      }),
      Set(lanes.map(\.id)).count == lanes.count
    else { return false }
    let groups = lanes.filter { $0.slot > 0 }
    guard Set(groups.map(\.slot)).count == groups.count else { return false }
    let all = tabs
    return all.count <= 8192 && Set(all.map(\.id)).count == all.count
      && all.allSatisfy {
        !$0.id.isEmpty && $0.id.utf8.count <= 256 && $0.title.utf8.count <= 16384
          && $0.url.utf8.count <= 65536
      } && (all.isEmpty ? active.isEmpty : all.contains { $0.id == active })
  }
  mutating func removeTab(_ id: String) {
    var remaining = [Lane]()
    for var lane in lanes {
      lane.tabs.removeAll { $0.id == id }
      guard !lane.tabs.isEmpty else { continue }
      if lane.slot == 0 && remaining.last?.slot == 0 {
        remaining[remaining.count - 1].tabs += lane.tabs
      } else {
        remaining.append(lane)
      }
    }
    lanes = remaining
  }
  func matchesClose(of id: String, in next: Snapshot) -> Bool {
    var expected = self
    expected.removeTab(id)
    if active == id { expected.active = next.active }
    guard expected.lanes.count == next.lanes.count else { return false }
    for i in expected.lanes.indices where expected.lanes[i].slot == 0 && next.lanes[i].slot == 0 {
      expected.lanes[i].id = next.lanes[i].id
    }
    return expected.sameTargets(next)
  }
  func sameTargets(_ other: Snapshot) -> Bool {
    focused == other.focused && windowCount == other.windowCount
      && left == other.left && top == other.top && width == other.width && height == other.height
      && sameLayout(other) && zip(tabs, other.tabs).allSatisfy { $0.url == $1.url }
  }
  func sameLayout(_ other: Snapshot) -> Bool {
    guard profile == other.profile, window == other.window, epoch == other.epoch,
      active == other.active,
      lanes.count == other.lanes.count
    else { return false }
    return zip(lanes, other.lanes).allSatisfy { a, b in
      a.id == b.id && a.slot == b.slot && a.name == b.name && a.color == b.color
        && a.tabs.count == b.tabs.count
        && zip(a.tabs, b.tabs).allSatisfy { $0.id == $1.id && $0.pinned == $1.pinned }
    }
  }
}

struct Request: Codable {
  var type, epoch: String
  var revision: Int
  var window, request, active: String
  var lanes: [Lane]
  var query: String

  init(
    type: String, epoch: String, revision: Int, window: String, request: String, active: String,
    lanes: [Lane], query: String
  ) {
    self.type = type
    self.epoch = epoch
    self.revision = revision
    self.window = window
    self.request = request
    self.active = active
    self.lanes = lanes
    self.query = query
  }
  init(
    _ type: String, _ base: Snapshot, target: String? = nil, layout: [Lane]? = nil,
    query: String = ""
  ) {
    self.init(
      type: type, epoch: base.epoch, revision: base.revision, window: base.window,
      request: UUID().uuidString,
      active: target ?? base.active, lanes: layout ?? base.lanes, query: query)
  }
}
