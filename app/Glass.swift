import AppKit
import ImageIO
import QuartzCore

func hue(_ color: String) -> NSColor {
  let palette: [String: NSColor] = [
    "blue": .systemBlue, "purple": .systemPurple, "cyan": .systemTeal, "green": .systemGreen,
    "yellow": .systemYellow, "pink": .systemPink, "orange": .systemOrange, "red": .systemRed,
  ]
  return (palette[color] ?? .systemGray).blended(withFraction: 0.32, of: .white) ?? .white
}

struct Scene {
  var browser: String
  var lanes: [Lane]
  var active: String
  var candidate: String
  var status: String
  var moved: String? = nil
  var query: String? = nil
  var recovery = false
  var columns: [Lane] {
    let loose = lanes.filter { $0.slot == 0 }.flatMap(\.tabs)
    let groups = lanes.filter { $0.slot != 0 && !$0.tabs.isEmpty }.sorted { $0.slot < $1.slot }
    return (loose.isEmpty ? [] : [Lane(id: "loose", name: "", color: "", slot: 0, tabs: loose)])
      + groups
  }
  var location: String {
    for lane in columns {
      if let row = lane.tabs.firstIndex(where: { $0.id == candidate }) {
        if lane.slot == 0 { return "Tab  \(row+1) of \(lane.tabs.count)" }
        let prefix = "\(lane.slot)   "
        return "\(prefix)\(lane.label)    /    \(row+1) of \(lane.tabs.count)"
      }
    }
    return "No open tabs"
  }
}

struct Strip {
  struct Cell {
    let lane: Lane
    let index: Int
    var rect: NSRect
    var tab: Tab { lane.tabs[index] }
  }
  var bar = NSRect.zero
  var list = NSRect.zero
  var cells = [Cell]()
  var rows = [Cell]()
  var focus = NSRect.zero
  var selected = 0
  var before = false
  var after = false
  var size = NSSize.zero
  var axis: CGFloat { bar.midY }
  static let pitch: CGFloat = 46
  init(_ scene: Scene, within area: NSSize, ribbon: Bool = false) {
    if ribbon {
      size = NSSize(width: 260, height: 30)
      bar = NSRect(origin: .zero, size: size)
      return
    }
    let lanes = scene.columns
    let cap = max(280, area.width - 50)
    let row = Self.pitch
    let side = max(1, min(6, Int((area.height / 2 - 105) / row)))
    let search = scene.query != nil
    if search {
      let hits = scene.lanes.flatMap { lane in
        lane.tabs.indices.map { Cell(lane: lane, index: $0, rect: .zero) }
      }
      let idx = hits.firstIndex { $0.tab.id == scene.candidate } ?? 0
      let n = min(hits.count, side + 1)
      let first = min(max(0, idx - n / 2), hits.count - n)
      size = NSSize(width: min(cap, 440), height: 54 + CGFloat(n) * row)
      bar = NSRect(x: 0, y: 0, width: size.width, height: 54)
      list = NSRect(origin: .zero, size: size)
      for (i, var hit) in hits.dropFirst(first).prefix(n).enumerated() {
        hit.rect = NSRect(x: 6, y: 47 + CGFloat(i) * row, width: size.width - 12, height: row)
        rows.append(hit)
      }
      return
    }
    var x: CGFloat = 10
    var chosen = 0
    for lane in lanes {
      let loose = lane.slot == 0
      let picked = lane.tabs.firstIndex { $0.id == scene.candidate }
      for i in 0..<(loose ? lane.tabs.count : 1) {
        let index = loose ? i : (picked ?? 0)
        let open = picked == index
        let mini = CGFloat(
          32 + min(4, lane.tabs.count) * 24 + (lane.tabs.count > 4 ? 25 : 0)
            + (lane.slot > 9 ? 12 : 0))
        let width: CGFloat = open ? min(cap - 30, loose ? 230 : mini + 188) : (loose ? 42 : mini)
        if open {
          chosen = cells.count
          selected = index
        }
        cells.append(
          Cell(lane: lane, index: index, rect: NSRect(x: x, y: 0, width: width, height: row)))
        x += width + (loose ? 0 : 5)
      }
      if loose && lanes.count > 1 { x += 6 }
    }
    guard !cells.isEmpty else {
      size = NSSize(width: 210, height: 56)
      bar = NSRect(origin: .zero, size: size)
      return
    }
    let lane = cells[chosen].lane
    let count = lane.tabs.count
    let group = lane.slot != 0
    let first = group ? max(0, selected - side) : selected
    let last = group ? min(count - 1, selected + side) : selected
    let top = group ? 30 + CGFloat(selected - first) * row : 6
    let bottom = group ? 6 + CGFloat(last - selected) * row : 6
    let total = x + (lanes.last?.slot == 0 ? 10 : 5)
    let width = min(cap, max(scene.recovery ? 390 : 0, total))
    let info: CGFloat = scene.recovery ? 34 : 0
    size = NSSize(width: width, height: top + row + bottom + info)
    let shift =
      total <= width
      ? round((width - total) / 2)
      : min(0, max(width - total, round(width / 2 - cells[chosen].rect.midX)))
    bar = NSRect(x: 0, y: top - 6, width: width, height: row + 12)
    for i in cells.indices {
      cells[i].rect = cells[i].rect.offsetBy(dx: shift, dy: top)
    }
    focus = cells[chosen].rect
    before = shift < 0
    after = shift + total > width
    if group {
      list = NSRect(x: focus.minX - 5, y: 0, width: focus.width + 10, height: top + row + bottom)
      for i in first...last {
        rows.append(
          Cell(lane: lane, index: i, rect: focus.offsetBy(dx: 0, dy: CGFloat(i - selected) * row)))
      }
    }
  }
}

final class SiteIcons {
  static let shared = SiteIcons()
  func clear() { images.removeAllObjects() }
  private let images = NSCache<NSString, NSImage>()
  var fetch: (([Tab]) -> Void)?
  var changed: (() -> Void)?
  init() { images.countLimit = 192 }
  func load(_ tabs: [Tab]) {
    var seen = Set<String>()
    let needed = tabs.filter {
      $0.restorable && seen.insert($0.host).inserted
        && images.object(forKey: $0.host as NSString) == nil
    }
    if !needed.isEmpty { fetch?(Array(needed.prefix(48))) }
  }
  func store(_ data: Data, for host: String) {
    guard data.count <= 32768, data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
      let source = CGImageSourceCreateWithData(data as CFData, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let w = properties[kCGImagePropertyPixelWidth] as? Int,
      let h = properties[kCGImagePropertyPixelHeight] as? Int,
      (1...128).contains(w), (1...128).contains(h),
      let cg = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { return }
    images.setObject(
      NSImage(cgImage: cg, size: NSSize(width: w, height: h)), forKey: host as NSString)
    changed?()
  }
  func image(_ host: String) -> NSImage? { images.object(forKey: host as NSString) }
}

final class Board: NSView {
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var isFlipped: Bool { true }
  var scene: Scene!
  var strip: Strip!
  var select: ((String) -> Void)?
  var step: ((Int) -> Void)?
  var ribbon = false
  private var hits = [(NSRect, String)]()
  func stop() {
    scene = nil
    hits.removeAll()
  }
  func rounded(_ rect: NSRect, _ r: CGFloat, _ c: NSColor) {
    c.setFill()
    NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
  }
  func text(
    _ str: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ size: CGFloat,
    _ weight: NSFont.Weight = .regular, _ alpha: CGFloat = 1, _ color: NSColor = .white,
    align: NSTextAlignment = .left
  ) {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    style.alignment = align
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: size, weight: weight),
      .foregroundColor: color.withAlphaComponent(alpha), .paragraphStyle: style,
    ]
    (str as NSString).draw(
      in: NSRect(x: x, y: y, width: max(0, w), height: size + 6), withAttributes: attrs)
  }
  func icon(_ system: String, _ x: CGFloat, _ y: CGFloat, _ color: NSColor, side: CGFloat = 15) {
    guard
      let image = NSImage(systemSymbolName: system, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(paletteColors: [color]))
    else { return }
    image.draw(
      in: NSRect(x: x, y: y, width: side, height: side), from: .zero, operation: .sourceOver,
      fraction: 1, respectFlipped: true, hints: nil)
  }
  func update(_ s: Scene, _ layout: Strip) {
    scene = s
    strip = layout
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(
      s.browser + "   " + s.location + "   "
        + (s.lanes.lazy.flatMap(\.tabs).first { $0.id == s.candidate }?.title ?? ""))
    needsDisplay = true
  }
  func site(_ tab: Tab, _ x: CGFloat, _ y: CGFloat, _ side: CGFloat) {
    let host = tab.host
    let r = NSRect(x: round(x - side / 2), y: round(y - side / 2), width: side, height: side)
    if let image = SiteIcons.shared.image(host) {
      image.draw(
        in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
        hints: [.interpolation: NSImageInterpolation.high.rawValue])
    } else if host == "Local page" {
      icon("globe", r.minX, r.minY, .white.withAlphaComponent(0.86), side: side)
    } else {
      let hash = host.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) % 360 }
      let tint = NSColor(
        calibratedHue: CGFloat(hash) / 360, saturation: 0.42, brightness: 0.96, alpha: 1)
      rounded(r, side * 0.25, tint)
      text(
        String(host.prefix(1)).uppercased(), r.minX, r.midY - side * 0.38, side, side * 0.61, .bold,
        0.86, .black, align: .center)
    }
    if scene.moved == tab.id {
      let ring = NSBezierPath(roundedRect: r.insetBy(dx: -2.5, dy: -2.5), xRadius: 6, yRadius: 6)
      NSColor(srgbRed: 0.48, green: 0.78, blue: 1, alpha: 0.98).setStroke()
      ring.lineWidth = 1.2
      ring.stroke()
    }
    if tab.id == scene.active {
      rounded(
        NSRect(x: x - 1.75, y: r.maxY + 3, width: 3.5, height: 3.5), 2,
        .white.withAlphaComponent(0.84))
    }
  }
  func detail(_ cell: Strip.Cell) {
    let r = cell.rect
    let tab = cell.tab
    let chosen = tab.id == scene.candidate
    if chosen {
      let pill = r.insetBy(dx: 1, dy: 1)
      rounded(pill, 15, NSColor.white.withAlphaComponent(0.12))
      let stroke = NSBezierPath(roundedRect: pill, xRadius: 15, yRadius: 15)
      NSColor(srgbRed: 0.43, green: 0.71, blue: 1, alpha: 0.94).setStroke()
      stroke.lineWidth = 1.4
      stroke.stroke()
    }
    site(tab, r.minX + 22, r.midY, 21)
    let label = tab.title.isEmpty ? tab.host : tab.title
    let suffix = scene.query == nil || cell.lane.slot == 0 ? "" : cell.lane.label
    let w = suffix.isEmpty ? 0 : 94
    text(label, r.minX + 41, r.midY - 16, r.width - 55, 13, .semibold, chosen ? 1 : 0.93)
    text(tab.host, r.minX + 41, r.midY + 1, r.width - 55 - CGFloat(w), 11.5, .regular, 0.65)
    if !suffix.isEmpty {
      text(
        suffix, r.maxX - 13 - CGFloat(w), r.midY + 1, CGFloat(w), 11, .medium, 0.62, align: .right)
    }
    if tab.pinned { icon("pin.fill", r.minX + 5, r.minY + 3, .white, side: 9) }
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let s = scene, let g = strip else { return }
    hits.removeAll(keepingCapacity: true)
    if ribbon {
      let lane = s.lanes.first { $0.tabs.contains(where: { $0.id == s.candidate }) }
      rounded(NSRect(x: 13, y: 12, width: 6, height: 6), 3, hue(lane?.color ?? ""))
      text(s.status.isEmpty ? s.location : s.status, 27, 7, bounds.width - 37, 12, .medium, 0.94)
      return
    }
    if let query = s.query {
      icon("magnifyingglass", 17, 16, .white, side: 16)
      text(
        query.isEmpty ? "Search tabs or the web" : query, 44, 13, bounds.width - 63, 16, .medium,
        query.isEmpty ? 0.65 : 1)
    } else if g.cells.isEmpty {
      text(
        s.status.isEmpty ? "No open tabs" : s.status, 15, 20, bounds.width - 30, 13, .medium, 0.9,
        align: .center)
    } else {
      let clip = g.bar.insetBy(dx: 8, dy: 0)
      var divider = false
      for cell in g.cells {
        let r = cell.rect
        guard r.minX >= clip.minX - 1 && r.maxX <= clip.maxX + 1 else { continue }
        let lane = cell.lane
        if lane.slot > 0 && !divider {
          divider = true
          if g.cells.first?.lane.slot == 0 && r.minX > 20 && cell.tab.id != s.candidate {
            rounded(
              NSRect(x: r.minX - 6, y: r.midY - 11, width: 1, height: 22), 0.5,
              .white.withAlphaComponent(0.15))
          }
        }
        if cell.tab.id == s.candidate {
          if lane.slot == 0 {
            detail(cell)
            hits.append((r, cell.tab.id))
          }
        } else if lane.slot == 0 {
          site(cell.tab, r.midX, r.midY, 21)
          hits.append((r, cell.tab.id))
        } else {
          let extra: CGFloat = lane.slot > 9 ? 12 : 0
          rounded(r.insetBy(dx: 0, dy: 4), 13, NSColor.white.withAlphaComponent(0.075))
          text(
            String(lane.slot), r.minX + 3, r.midY - 8, 24 + extra, 13, .semibold, 0.94,
            hue(lane.color), align: .center)
          for (index, tab) in lane.tabs.prefix(4).enumerated() {
            let x = r.minX + 38 + extra + CGFloat(index) * 24
            site(tab, x, r.midY, 17)
            hits.append((NSRect(x: x - 12, y: r.minY, width: 24, height: r.height), tab.id))
          }
          if lane.tabs.count > 4 {
            text(
              "+\(lane.tabs.count-4)", r.maxX - 32, r.midY - 7, 30, 11, .medium, 0.75,
              align: .center)
          }
          hits.append((r, cell.tab.id))
        }
      }
      if g.before { icon("chevron.left", 2, g.axis - 5, .white, side: 10) }
      if g.after { icon("chevron.right", g.bar.maxX - 12, g.axis - 5, .white, side: 10) }
      if let lane = g.rows.first?.lane {
        let x = g.list.minX
        let offset: CGFloat = lane.slot > 9 ? 12 : 0
        text(String(lane.slot), x + 16, 9, 18 + offset, 12, .bold, 0.98, hue(lane.color))
        text(lane.label, x + 33 + offset, 9, g.list.width - 133 - offset, 12, .semibold, 0.85)
        text(
          "\(g.selected+1) / \(lane.tabs.count)", g.list.maxX - 93, 9, 76, 12, .medium, 0.64,
          align: .right)
      }
      if s.recovery {
        text(
          s.status, 10, g.size.height - 24, g.size.width - 20, 12, .medium, 1, .white,
          align: .center)
      }
    }
    for cell in g.rows {
      detail(cell)
      hits.append((cell.rect, cell.tab.id))
    }
  }
  override func mouseDown(with event: NSEvent) {
    if let window, window.canBecomeKey {
      window.makeKey()
      window.makeFirstResponder(self)
    }
    let point = convert(event.locationInWindow, from: nil)
    if let hit = hits.first(where: { $0.0.contains(point) }) { select?(hit.1) }
  }
  override func scrollWheel(with event: NSEvent) {
    if event.phase == .began || event.phase.isEmpty && event.momentumPhase.isEmpty {
      step?(event.scrollingDeltaY > 0 ? -1 : 1)
    }
  }
}

final class NavigatorPanel: NSPanel {
  var acceptsKeys = false
  override var canBecomeKey: Bool { acceptsKeys || !styleMask.contains(.nonactivatingPanel) }
}

extension Strip {
  func outline(ribbon: Bool = false, search: Bool = false, recovery: Bool = false) -> CGPath {
    func rounded(_ r: NSRect, _ radius: CGFloat) -> CGPath {
      CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
    if search { return rounded(list, 21) }
    var path = rounded(bar, ribbon ? 15 : 29)
    if !list.isEmpty { path = path.union(rounded(list, 21)) }
    if recovery {
      let w = min(size.width, 380)
      path = path.union(
        rounded(
          NSRect(x: round((size.width - w) / 2), y: size.height - 30, width: w, height: 30), 15))
    }
    return path
  }
}

private final class Flipped: NSView {
  override var isFlipped: Bool { true }
}

final class Overlay {
  let board = Board()
  let panel: NSPanel
  private let root = Flipped()
  private let material = Flipped()
  private let blur = NSVisualEffectView()
  private let glass = NSGlassEffectView()
  private let veil = NSView()
  private let mask = CAShapeLayer()
  private var previous = [NSRect]()
  private var display: NSScreen?
  private let inset: CGFloat = 18

  init(ribbon: Bool = false, interactive: Bool = false) {
    board.ribbon = ribbon
    panel = NavigatorPanel(
      contentRect: .zero,
      styleMask: interactive ? [.borderless] : [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.ignoresMouseEvents = ribbon
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.animationBehavior = .none
    panel.isReleasedWhenClosed = false
    panel.isMovable = false
    panel.contentView = root
    root.wantsLayer = true
    root.layer?.shadowOffset = CGSize(width: 0, height: -3)
    root.layer?.shadowOpacity = 0.25
    root.layer?.shadowRadius = 9
    material.wantsLayer = true
    material.layer?.mask = mask
    blur.material = .hudWindow
    blur.blendingMode = .behindWindow
    blur.state = .active
    glass.style = .regular
    glass.tintColor = NSColor(white: 0.18, alpha: 0.23)
    veil.wantsLayer = true
    root.addSubview(material)
    material.addSubview(blur)
    material.addSubview(glass)
    material.addSubview(veil)
    root.addSubview(board)
  }
  func focusKeys(_ input: Input, enabled: Bool) {
    (panel as? NavigatorPanel)?.acceptsKeys = enabled
    input.focus(enabled ? panel : nil)
  }
  func show(_ s: Scene, visible: Bool = true) {
    let screen =
      display ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen
      .main!
    display = screen
    let area = screen.visibleFrame
    let layout = Strip(s, within: area.size, ribbon: board.ribbon)
    let size = layout.size
    let y = board.ribbon ? area.maxY - size.height - 7 : area.midY + layout.axis - size.height + 22
    let rect = NSRect(
      x: round(area.midX - size.width / 2),
      y: round(max(area.minY + 4, min(area.maxY - size.height - 4, y))), width: size.width,
      height: size.height
    ).insetBy(dx: -inset, dy: -inset)
    let bounds = NSRect(origin: .zero, size: size)
    let shape = [layout.bar, layout.list, bounds]
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if panel.frame != rect { panel.setFrame(rect, display: false) }
    if shape != previous {
      previous = shape
      let frame = bounds.offsetBy(dx: inset, dy: inset)
      material.frame = frame
      board.frame = frame
      blur.frame = bounds
      let simple = layout.list.isEmpty && !s.recovery
      glass.frame = simple ? bounds : bounds.insetBy(dx: -24, dy: -24)
      glass.cornerRadius = simple ? (board.ribbon ? 15 : 29) : 0
      veil.frame = bounds
      let outline = layout.outline(
        ribbon: board.ribbon, search: s.query != nil, recovery: s.recovery)
      mask.frame = bounds
      mask.contentsScale = screen.backingScaleFactor
      mask.path = outline
      var offset = CGAffineTransform(translationX: inset, y: inset)
      root.layer?.shadowPath = outline.copy(using: &offset)
    }
    let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    veil.layer?.backgroundColor = NSColor(white: 0.135, alpha: solid ? 1 : 0.32).cgColor
    board.update(s, layout)
    CATransaction.commit()
    if visible && !panel.isVisible {
      if panel.canBecomeKey {
        panel.makeKeyAndOrderFront(nil)
      } else {
        panel.orderFrontRegardless()
      }
    }
  }
  func hide() {
    display = nil
    board.stop()
    panel.orderOut(nil)
  }
}
