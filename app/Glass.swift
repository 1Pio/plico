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
        if lane.slot == 0 { return "Loose, tab \(row+1) of \(lane.tabs.count)" }
        let prefix = lane.name.isEmpty ? "" : "\(lane.slot)   "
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
    var previews: [Tab] {
      var icons = Array(lane.tabs.prefix(4))
      if index >= 4 { icons[3] = tab }
      return icons
    }
    var numberWidth: CGFloat { 29 + CGFloat(String(lane.slot).count - 1) * 8 }
    func mark(_ i: Int) -> CGFloat { rect.minX + numberWidth + 13 + CGFloat(i) * 26 }
  }
  var bar = NSRect.zero
  var list = NSRect.zero
  var footer = NSRect.zero
  var cells = [Cell]()
  var rows = [Cell]()
  var focus = NSRect.zero
  var selected = 0
  var before = false
  var after = false
  var size = NSSize.zero
  var axis: CGFloat { bar.midY }
  static let pitch: CGFloat = 50
  static let edge: CGFloat = 12
  static let inset: CGFloat = 8
  static let height = pitch + inset * 2
  static let expansion: CGFloat = 216

  init(_ scene: Scene, within area: NSSize) {
    let cap = max(240, area.width - 48)
    let row = Self.pitch
    let pad = Self.inset
    let margin = Self.edge
    let side = max(0, min(6, Int((area.height / 2 - 90) / row)))
    if scene.query != nil {
      let hits = scene.lanes.flatMap { lane in
        lane.tabs.indices.map { Cell(lane: lane, index: $0, rect: .zero) }
      }
      let idx = hits.firstIndex { $0.tab.id == scene.candidate } ?? 0
      let n = min(hits.count, side + 1)
      let first = min(max(0, idx - n / 2), hits.count - n)
      size = NSSize(width: min(cap, 470), height: 60 + CGFloat(n) * row)
      bar = NSRect(x: 0, y: 0, width: size.width, height: 54)
      list = NSRect(origin: .zero, size: size)
      for (i, var hit) in hits.dropFirst(first).prefix(n).enumerated() {
        hit.rect = NSRect(
          x: pad, y: 52 + CGFloat(i) * row, width: size.width - 2 * pad, height: row)
        if hit.tab.id == scene.candidate { focus = hit.rect }
        rows.append(hit)
      }
      return
    }
    let lanes = scene.columns
    var x = margin
    var chosen = 0
    for lane in lanes {
      let loose = lane.slot == 0
      let picked = lane.tabs.firstIndex { $0.id == scene.candidate }
      let representative =
        loose
        ? 0
        : picked ?? lane.tabs.firstIndex {
          $0.id == scene.moved || $0.id == scene.active
        } ?? 0
      if !loose && !cells.isEmpty { x += cells.last?.lane.slot == 0 ? 22 : 9 }
      for i in 0..<(loose ? lane.tabs.count : 1) {
        let index = loose ? i : representative
        let open = picked == index
        let extra = max(0, lane.tabs.count - 4)
        let tail: CGFloat = extra > 0 ? 14 + CGFloat(String(extra).count) * 7 : 0
        let item = Cell(lane: lane, index: index, rect: .zero)
        let rest: CGFloat =
          loose ? 44 : item.numberWidth + 10 + CGFloat(min(4, lane.tabs.count)) * 26 + tail
        let width = open ? min(cap - 2 * margin, rest + Self.expansion) : rest
        if open {
          chosen = cells.count
          selected = index
        }
        cells.append(
          Cell(lane: lane, index: index, rect: NSRect(x: x, y: 0, width: width, height: row)))
        x += width
      }
    }
    guard !cells.isEmpty else {
      size = NSSize(width: 210, height: Self.height)
      bar = NSRect(origin: .zero, size: size)
      return
    }
    let lane = cells[chosen].lane
    let count = lane.tabs.count
    let group = lane.slot != 0
    let first = group ? max(0, selected - side) : selected
    let last = group ? min(count - 1, selected + side) : selected
    let top = group ? 37 + CGFloat(selected - first) * row : pad
    let bottom = pad + CGFloat(last - selected) * row
    let total = x + margin
    let width = min(cap, max(scene.recovery ? 356 : 0, total))
    size = NSSize(width: width, height: top + row + bottom)
    let shift =
      total <= width
      ? round((width - total) / 2)
      : min(0, max(width - total, round(width / 2 - cells[chosen].rect.midX)))
    bar = NSRect(x: 0, y: top - pad, width: width, height: Self.height)
    for i in cells.indices {
      cells[i].rect = cells[i].rect.offsetBy(dx: shift, dy: top)
    }
    focus = cells[chosen].rect
    before = shift < 0
    after = shift + total > width
    if group {
      list = NSRect(x: focus.minX - pad, y: 0, width: focus.width + 2 * pad, height: size.height)
      for i in first...last {
        rows.append(
          Cell(lane: lane, index: i, rect: focus.offsetBy(dx: 0, dy: CGFloat(i - selected) * row)))
      }
    }
    if scene.recovery {
      let w = min(width, 336)
      footer = NSRect(x: round((width - w) / 2), y: size.height + 17, width: w, height: 38)
      size.height = footer.maxY
    }
    cells.removeAll { $0.rect.minX < margin - 0.5 || $0.rect.maxX > width - margin + 0.5 }
  }

  func hit(_ point: NSPoint) -> String? {
    for row in rows where row.rect.contains(point) { return row.tab.id }
    for cell in cells where cell.rect.contains(point) {
      if cell.lane.slot > 0 {
        for (i, tab) in cell.previews.enumerated() where abs(point.x - cell.mark(i)) < 13 {
          return tab.id
        }
      }
      return cell.tab.id
    }
    return nil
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
    store(NSImage(cgImage: cg, size: NSSize(width: w, height: h)), for: host)
  }
  func store(_ image: NSImage, for host: String) {
    images.setObject(image, forKey: host as NSString)
    changed?()
  }
  func image(_ host: String) -> NSImage? { images.object(forKey: host as NSString) }
}

private enum Surface { case rail, column, recovery }

private final class Ink: NSView {
  override var isFlipped: Bool { true }
  weak var board: Board?
  var surface = Surface.rail
  var origin = NSPoint.zero
  override func draw(_ dirtyRect: NSRect) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let t = NSAffineTransform()
    t.translateX(by: -origin.x, yBy: -origin.y)
    t.concat()
    board?.paint(surface)
  }
}

private final class Plane: NSView {
  override var isFlipped: Bool { true }
}

private final class Selection: NSView {
  let wash = CAGradientLayer()
  override func makeBackingLayer() -> CALayer { wash }
}

private final class Sheet: NSGlassEffectView {
  let ink = Ink()
  let selection = Selection()
  private let base = Plane()

  init(_ surface: Surface, radius: CGFloat) {
    super.init(frame: .zero)
    style = .clear

    cornerRadius = radius
    base.wantsLayer = true
    selection.wantsLayer = true
    selection.layer?.cornerCurve = .continuous
    base.addSubview(selection)
    ink.surface = surface
    ink.wantsLayer = true
    ink.autoresizingMask = [.width, .height]
    base.addSubview(ink)
    contentView = base
    isHidden = true
  }
  required init?(coder: NSCoder) { fatalError() }
  override func layout() {
    super.layout()
    ink.frame = base.bounds
  }
  func reset() {
    ink.layer?.removeAnimation(forKey: "arrive")
    ink.layer?.removeAnimation(forKey: "step")
    selection.layer?.removeAnimation(forKey: "slide")
  }
  func place(
    _ rect: NSRect, focus: NSRect, offset: CGPoint, animate: Bool, enter: Bool, contrast: Bool,
    solid: Bool
  ) {
    if rect.isEmpty {
      if !isHidden {
        reset()
        isHidden = true
      }
      return
    }
    let appeared = isHidden
    let wasHidden = selection.isHidden
    let alpha: CGFloat = solid ? 1 : contrast ? 0.83 : 0.66
    let tint = NSColor(srgbRed: 0.1, green: 0.11, blue: 0.13, alpha: alpha)
    if tintColor != tint { tintColor = tint }
    if frame != rect { frame = rect }
    isHidden = false
    ink.origin = rect.origin
    ink.needsDisplay = true
    selection.isHidden = focus.isEmpty
    if !focus.isEmpty {
      let desired = focus.offsetBy(dx: -rect.minX, dy: -rect.minY).insetBy(dx: 0, dy: 1)
      let delta = selection.frame.midX - desired.midX
      selection.frame = desired
      selection.layer?.cornerRadius = ink.surface == .rail ? 22 : 16
      selection.wash.colors = [
        NSColor.white.withAlphaComponent(contrast ? 0.32 : 0.19).cgColor,
        NSColor.white.withAlphaComponent(contrast ? 0.23 : 0.115).cgColor,
      ]
      selection.wash.startPoint = CGPoint(x: 0.25, y: 0)
      selection.wash.endPoint = CGPoint(x: 0.75, y: 1)
      if animate && !wasHidden && !appeared && !enter && abs(delta) > 1 && abs(delta) < 90 {
        let a = CABasicAnimation(keyPath: "transform.translation.x")
        a.fromValue = max(-18, min(18, delta))
        a.toValue = 0
        a.duration = 0.085
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 0.82, 0.22, 1)
        selection.layer?.add(a, forKey: "slide")
      } else if !animate || appeared || wasHidden || abs(delta) >= 90 {
        selection.layer?.removeAnimation(forKey: "slide")
      }
    }
    guard animate else {
      reset()
      return
    }
    if appeared || enter {
      let a = CABasicAnimation(keyPath: "opacity")
      a.fromValue = 0.72
      a.toValue = 1
      a.duration = 0.085
      a.timingFunction = CAMediaTimingFunction(name: .easeOut)
      ink.layer?.add(a, forKey: "arrive")
    }
    if offset != .zero {
      let a = CABasicAnimation(
        keyPath: offset.y != 0 ? "transform.translation.y" : "transform.translation.x")
      a.fromValue = offset.y != 0 ? offset.y : offset.x
      a.toValue = 0
      a.duration = 0.095
      a.timingFunction = CAMediaTimingFunction(controlPoints: 0.14, 0.84, 0.28, 1)
      ink.layer?.add(a, forKey: "step")
    }
  }
}

final class Board: NSView {
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var isFlipped: Bool { true }
  private let rail = Sheet(.rail, radius: 32)
  private let column = Sheet(.column, radius: 24)
  private let recovery = Sheet(.recovery, radius: 19)
  var scene: Scene!
  var strip: Strip!
  var select: ((String) -> Void)?
  var step: ((Int) -> Void)?
  private var contrast = false
  private var previousStep: CFTimeInterval = 0
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    focusRingType = .none
    for sheet in [rail, column, recovery] {
      sheet.ink.board = self
      addSubview(sheet)
    }
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
  }
  required init?(coder: NSCoder) { fatalError() }
  func stop() {
    layer?.removeAnimation(forKey: "reveal")
    scene = nil
    strip = nil
    previousStep = 0
    for sheet in [rail, column, recovery] { sheet.reset() }
    setAccessibilityLabel(nil)
  }
  func refreshIcons() {
    guard scene != nil else { return }
    rail.ink.needsDisplay = true
    column.ink.needsDisplay = true
  }
  func update(_ s: Scene, _ g: Strip, motion: Bool, time: CFTimeInterval = CACurrentMediaTime()) {
    let old = strip
    let entering = scene == nil
    let change =
      scene?.candidate != s.candidate || scene?.moved != s.moved || strip?.focus != g.focus
    let quick = change && time - previousStep < 0.05
    if change { previousStep = time }
    let animate = motion && !quick
    if let layer = layer {
      if entering && animate {
        let a = CABasicAnimation(keyPath: "transform.scale")
        a.fromValue = 0.982
        a.toValue = 1
        a.duration = 0.105
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.18, 0.88, 0.25, 1)
        layer.add(a, forKey: "reveal")
      } else if !animate {
        layer.removeAnimation(forKey: "reveal")
      }
    }
    var offset = CGPoint.zero
    if change, let old, !g.rows.isEmpty, s.query == nil {
      if old.rows.first?.lane.id == g.rows.first?.lane.id {
        let d = g.selected - old.selected
        if abs(d) == 1 { offset.y = CGFloat(d) * 9 }
      } else {
        let d = g.focus.midX - old.focus.midX
        if abs(d) > 1 { offset.x = d > 0 ? 7 : -7 }
      }
    }
    scene = s
    strip = g
    contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    let title = s.lanes.lazy.flatMap(\.tabs).first { $0.id == s.candidate }?.title ?? ""
    setAccessibilityLabel(
      [s.browser, s.location, title, s.status].filter { !$0.isEmpty }.joined(separator: ", "))
    rail.place(
      s.query == nil && (g.list.isEmpty || g.cells.count > 1 || g.before || g.after)
        ? g.bar : .zero, focus: g.list.isEmpty ? g.focus : .zero, offset: .zero,
      animate: animate, enter: entering, contrast: contrast, solid: solid)
    column.place(
      g.list, focus: g.focus, offset: offset, animate: animate, enter: entering, contrast: contrast,
      solid: solid)
    recovery.place(
      g.footer, focus: .zero, offset: .zero, animate: animate, enter: entering, contrast: contrast,
      solid: solid)
  }
  private func rounded(_ rect: NSRect, _ r: CGFloat, _ c: NSColor) {
    c.setFill()
    NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
  }
  private func text(
    _ value: String, _ x: CGFloat, _ mid: CGFloat, _ width: CGFloat, _ size: CGFloat,
    _ weight: NSFont.Weight = .regular, _ alpha: CGFloat = 1, _ color: NSColor = .white,
    align: NSTextAlignment = .left, numeric: Bool = false
  ) {
    guard width > 0, !value.isEmpty else { return }
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    style.alignment = align
    let font =
      numeric
      ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
      : NSFont.systemFont(ofSize: size, weight: weight)
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font, .foregroundColor: color.withAlphaComponent(contrast ? 1 : alpha),
      .paragraphStyle: style,
    ]
    let height = ceil(font.ascender - font.descender + font.leading)
    (value as NSString).draw(
      in: NSRect(x: x, y: round(mid - height / 2), width: width, height: height + 3),
      withAttributes: attributes)
  }
  private func icon(
    _ name: String, _ x: CGFloat, _ y: CGFloat, _ side: CGFloat, _ color: NSColor = .white
  ) {
    guard
      let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(paletteColors: [color]))
    else { return }
    let ratio = min(side / image.size.width, side / image.size.height)
    let w = image.size.width * ratio
    let h = image.size.height * ratio
    image.draw(
      in: NSRect(x: round(x - w / 2), y: round(y - h / 2), width: w, height: h), from: .zero,
      operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
  }
  private func site(_ tab: Tab, _ x: CGFloat, _ y: CGFloat, _ side: CGFloat) {
    let host = tab.host
    let r = NSRect(x: round(x - side / 2), y: round(y - side / 2), width: side, height: side)
    if let image = SiteIcons.shared.image(host) {
      let scale = side / max(1, max(image.size.width, image.size.height))
      let fit = r.insetBy(
        dx: (side - image.size.width * scale) / 2, dy: (side - image.size.height * scale) / 2)
      image.draw(
        in: fit, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
        hints: [.interpolation: NSImageInterpolation.high.rawValue])
    } else if host == "Local page" {
      icon("globe", x, y, side, .white.withAlphaComponent(0.8))
    } else {
      let hash = host.utf8.reduce(7) { ($0 &* 31 &+ Int($1)) % 360 }
      let tint = NSColor(
        calibratedHue: CGFloat(hash) / 360, saturation: 0.34, brightness: 0.97, alpha: 1)
      rounded(r, side * 0.28, tint)
      text(
        String(host.prefix(1)).uppercased(), r.minX, r.midY, side, side * 0.59, .bold, 0.86, .black,
        align: .center)
    }
    if scene.moved == tab.id {
      rounded(NSRect(x: x - 5, y: r.maxY + 3, width: 10, height: 3), 1.5, .white)
    } else if scene.active == tab.id {
      rounded(
        NSRect(x: x - 2, y: r.maxY + 3, width: 4, height: 4), 2, .white.withAlphaComponent(0.88))
    }
  }
  private func detail(_ cell: Strip.Cell) {
    let r = cell.rect
    let tab = cell.tab
    let chosen = scene.candidate == tab.id
    let loose = cell.lane.slot == 0
    let x = r.minX + 50
    let label = tab.title.isEmpty ? tab.host : tab.title
    let suffix = scene.query != nil ? cell.lane.label : loose ? "Loose" : ""
    let end: CGFloat = tab.pinned ? 31 : 16
    let w = r.maxX - x - end
    let trailing = suffix.isEmpty ? 0 : min(w * 0.43, loose ? 40 : 115)
    site(tab, r.minX + 26, r.midY, chosen ? 23 : 20)
    text(
      label, x, r.midY - 8, w - trailing, chosen ? 14 : 13.5, chosen ? .semibold : .medium,
      chosen ? 1 : 0.91)
    text(tab.host, x, r.midY + 9, w - trailing, 11.5, .regular, chosen ? 0.85 : 0.73)
    if !suffix.isEmpty {
      text(suffix, x + w - trailing, r.midY, trailing, 11.5, .medium, 0.72, align: .right)
    }
    if tab.pinned { icon("pin.fill", r.maxX - 16, r.midY, 11, .white.withAlphaComponent(0.7)) }
  }
  #if !DAILY
    func validatePresentation(_ g: Strip) {
      let sheet = g.list.isEmpty ? rail : column
      precondition(!sheet.isHidden && sheet.contentView?.bounds.size == sheet.ink.bounds.size)
      precondition(sheet.ink.bounds.size == sheet.frame.size)
      if !g.focus.isEmpty {
        let actual = convert(sheet.selection.bounds, from: sheet.selection)
        precondition(abs(actual.midY - g.focus.midY) < 0.5 && abs(actual.midX - g.focus.midX) < 0.5)
        let p = NSPoint(x: g.focus.midX, y: g.focus.midY)
        if let root = window?.contentView {
          precondition(root.hitTest(convert(p, to: root.superview)) === self)
        }
      }
    }
    var motionActive: Bool {
      layer?.animation(forKey: "reveal") != nil
        || [rail, column, recovery].contains {
          $0.ink.layer?.animation(forKey: "step") != nil
            || $0.ink.layer?.animation(forKey: "arrive") != nil
            || $0.selection.layer?.animation(forKey: "slide") != nil
        }
    }
    func drawForeground() {
      if scene.query == nil { paint(.rail) }
      if !strip.list.isEmpty { paint(.column) }
      if scene.recovery { paint(.recovery) }
    }
  #endif
  fileprivate func paint(_ surface: Surface) {
    guard let s = scene, let g = strip else { return }
    switch surface {
    case .recovery:
      text(
        s.status, g.footer.minX + 10, g.footer.midY, g.footer.width - 20, 12.5, .medium, 0.95,
        align: .center, numeric: true)
    case .column:
      if let query = s.query {
        icon("magnifyingglass", 26, 27, 17)
        text(
          query.isEmpty ? "Search tabs or the web" : query, 46, 27, g.size.width - 70, 16, .medium,
          query.isEmpty ? 0.68 : 1)
        if !g.rows.isEmpty {
          rounded(
            NSRect(x: 18, y: 49, width: g.list.width - 36, height: 0.5), 0,
            .white.withAlphaComponent(0.18))
        }
      } else if let lane = g.rows.first?.lane {
        let x = g.list.minX + 21
        let w = CGFloat(String(lane.slot).count) * 8 + 11
        text(String(lane.slot), x, 21, w, 13, .bold, 1, hue(lane.color), numeric: true)
        text(
          lane.name.isEmpty ? "Stack" : lane.name, x + w, 21, g.list.width - 124 - w, 12.5,
          .semibold,
          0.87)
        text(
          "\(g.selected+1) / \(lane.tabs.count)", g.list.maxX - 104, 21, 83, 12, .medium, 0.72,
          align: .right, numeric: true)
      }
      for cell in g.rows { detail(cell) }
    case .rail:
      if g.cells.isEmpty {
        text(
          s.status.isEmpty ? "No open tabs" : s.status, 15, g.axis, g.bar.width - 30, 13, .medium,
          0.9, align: .center)
      }
      var lastLoose = false
      for cell in g.cells {
        let r = cell.rect
        let lane = cell.lane
        if lastLoose && lane.slot > 0 {
          rounded(
            NSRect(x: r.minX - 11, y: g.axis - 12, width: 1, height: 24), 0.5,
            .white.withAlphaComponent(0.22))
        }
        lastLoose = lane.slot == 0
        if cell.tab.id == s.candidate {
          if lastLoose { detail(cell) }
        } else if lastLoose {
          site(cell.tab, r.midX, r.midY, 22)
        } else {
          rounded(r.insetBy(dx: 0, dy: 5), 15, .white.withAlphaComponent(contrast ? 0.18 : 0.085))
          text(
            String(lane.slot), r.minX + 5, g.axis, cell.numberWidth - 5, 13, .semibold, 1,
            hue(lane.color), align: .center, numeric: true)
          for (i, tab) in cell.previews.enumerated() {
            site(tab, cell.mark(i), g.axis, 18)
          }
          if lane.tabs.count > 4 {
            let trailing = cell.mark(3) + 14
            text(
              "+\(lane.tabs.count-4)", trailing, g.axis, r.maxX - trailing - 6, 11, .medium, 0.78,
              align: .center, numeric: true)
          }
        }
      }
      if g.before { icon("chevron.left", 9, g.axis, 10, .white.withAlphaComponent(0.73)) }
      if g.after {
        icon("chevron.right", g.bar.maxX - 9, g.axis, 10, .white.withAlphaComponent(0.73))
      }
    }
  }
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let g = strip else { return nil }
    let p = convert(point, from: superview)
    return g.bar.contains(p) || g.list.contains(p) || g.footer.contains(p) ? self : nil
  }
  override func mouseDown(with event: NSEvent) {
    if let window, window.canBecomeKey {
      window.makeKey()
      window.makeFirstResponder(self)
    }
    let point = convert(event.locationInWindow, from: nil)
    if let hit = strip?.hit(point) { select?(hit) }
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

final class Overlay {
  let board = Board(frame: .zero)
  let panel: NSPanel
  private let glass = NSGlassEffectContainerView()
  private var display: NSScreen?
  init(interactive: Bool = false) {
    panel = NavigatorPanel(
      contentRect: .zero,
      styleMask: interactive ? [.borderless] : [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.animationBehavior = .none
    panel.isReleasedWhenClosed = false
    panel.isMovable = false
    glass.spacing = 14
    glass.wantsLayer = true
    glass.layer?.shadowColor = NSColor.white.cgColor
    glass.layer?.shadowRadius = 0.5
    glass.layer?.shadowOffset = CGSize(width: 0, height: 0.6)
    glass.layer?.shadowOpacity = 0.58
    glass.contentView = board
    let base = NSView()
    panel.contentView = base
    base.addSubview(glass)
    panel.initialFirstResponder = board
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
    let layout = Strip(s, within: area.size)
    let size = layout.size
    let y = area.midY + layout.axis - size.height + 22
    let rect = NSRect(
      x: round(area.midX - size.width / 2),
      y: round(max(area.minY + 4, min(area.maxY - size.height - 4, y))), width: size.width,
      height: size.height
    ).insetBy(dx: -4, dy: -4)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if panel.frame != rect { panel.setFrame(rect, display: false) }
    glass.frame = NSRect(origin: CGPoint(x: 4, y: 4), size: size)
    board.update(
      s, layout, motion: visible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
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
    guard display != nil || panel.isVisible else { return }
    display = nil
    if panel.isVisible { panel.orderOut(nil) }
    board.stop()
  }
}
