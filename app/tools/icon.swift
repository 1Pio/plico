import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
  NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}
func tile(_ rect: NSRect, _ radius: CGFloat, _ a: NSColor, _ b: NSColor) {
  let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
  NSGradient(starting: a, ending: b)!.draw(in: shape, angle: -76)
  shape.lineWidth = 8
  color(1, 1, 1, 0.38).setStroke()
  shape.stroke()
}
for side in [16, 32, 128, 256, 512] {
  for scale in 1...2 {
    let dim = side * scale
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: dim, pixelsHigh: dim, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform()
    t.scale(by: CGFloat(dim) / 1024)
    t.concat()
    tile(
      NSRect(x: 104, y: 104, width: 816, height: 816), 190, color(0.22, 0.33, 0.54),
      color(0.05, 0.07, 0.14))
    tile(
      NSRect(x: 184, y: 410, width: 656, height: 204), 102, color(0.56, 0.86, 1),
      color(0.19, 0.42, 0.94))
    tile(
      NSRect(x: 385, y: 222, width: 254, height: 580), 88, color(0.95, 0.99, 1, 0.98),
      color(0.58, 0.81, 1, 0.86))
    for x in [289, 735] {
      color(1, 1, 1, 0.85).setFill()
      NSBezierPath(ovalIn: NSRect(x: x - 30, y: 482, width: 60, height: 60)).fill()
    }
    tile(
      NSRect(x: 405, y: 426, width: 214, height: 172), 62, color(0.25, 0.58, 1),
      color(0.08, 0.27, 0.72))
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(side)x\(side)" + (scale == 2 ? "@2x" : "") + ".png"
    try rep.representation(using: .png, properties: [:])!.write(
      to: folder.appendingPathComponent(name))
  }
}
