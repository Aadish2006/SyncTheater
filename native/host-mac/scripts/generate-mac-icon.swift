import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
  fputs("Usage: swift generate-mac-icon.swift <output-iconset-dir>\n", stderr)
  exit(1)
}

let outDir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func renderIcon(px: Int) -> Data? {
  guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: px,
    pixelsHigh: px,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
  ) else { return nil }

  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

  let s = CGFloat(px)
  let rect = CGRect(x: 0, y: 0, width: s, height: s)

  // Rounded macOS squircle background (#283C3E)
  let corner = s * 0.225
  let bgPath = NSBezierPath(roundedRect: rect.insetBy(dx: s * 0.04, dy: s * 0.04), xRadius: corner, yRadius: corner)
  bgPath.addClip()

  NSColor(calibratedRed: 0.157, green: 0.235, blue: 0.243, alpha: 1).setFill()
  bgPath.fill()

  // Layered sage mountain silhouette at bottom
  let ridge = NSBezierPath()
  ridge.move(to: CGPoint(x: 0, y: s * 0.35))
  ridge.curve(to: CGPoint(x: s * 0.55, y: s * 0.38), controlPoint1: CGPoint(x: s * 0.22, y: s * 0.46), controlPoint2: CGPoint(x: s * 0.42, y: s * 0.32))
  ridge.curve(to: CGPoint(x: s, y: s * 0.42), controlPoint1: CGPoint(x: s * 0.78, y: s * 0.45), controlPoint2: CGPoint(x: s * 0.9, y: s * 0.44))
  ridge.line(to: CGPoint(x: s, y: 0))
  ridge.line(to: CGPoint(x: 0, y: 0))
  ridge.close()
  NSColor(calibratedRed: 0.204, green: 0.314, blue: 0.325, alpha: 1).setFill()
  ridge.fill()

  // Outer Coral acoustic arc (#EE9B8C)
  let center = CGPoint(x: s * 0.5, y: s * 0.5)
  let coralArc = NSBezierPath()
  coralArc.lineCapStyle = .round
  coralArc.lineWidth = s * 0.045
  coralArc.appendArc(withCenter: center, radius: s * 0.26, startAngle: 20, endAngle: 160)
  NSColor(calibratedRed: 0.933, green: 0.608, blue: 0.549, alpha: 1).setStroke()
  coralArc.stroke()

  // Inner Sky acoustic arc (#A2CFDC)
  let skyArc = NSBezierPath()
  skyArc.lineCapStyle = .round
  skyArc.lineWidth = s * 0.045
  skyArc.appendArc(withCenter: center, radius: s * 0.19, startAngle: 22, endAngle: 158)
  NSColor(calibratedRed: 0.635, green: 0.812, blue: 0.863, alpha: 1).setStroke()
  skyArc.stroke()

  // Mint circular speaker medallion (#84C38B)
  let rMed = s * 0.145
  let circle = NSBezierPath(ovalIn: CGRect(x: center.x - rMed, y: center.y - rMed, width: rMed * 2, height: rMed * 2))
  NSColor(calibratedRed: 0.518, green: 0.765, blue: 0.545, alpha: 1).setFill()
  circle.fill()

  // White speaker glyph
  let spk = NSBezierPath()
  spk.move(to: CGPoint(x: center.x - s * 0.075, y: center.y - s * 0.035))
  spk.line(to: CGPoint(x: center.x - s * 0.028, y: center.y - s * 0.035))
  spk.line(to: CGPoint(x: center.x + s * 0.028, y: center.y - s * 0.082))
  spk.line(to: CGPoint(x: center.x + s * 0.028, y: center.y + s * 0.082))
  spk.line(to: CGPoint(x: center.x - s * 0.028, y: center.y + s * 0.035))
  spk.line(to: CGPoint(x: center.x - s * 0.075, y: center.y + s * 0.035))
  spk.close()
  NSColor.white.setFill()
  spk.fill()

  let wave = NSBezierPath()
  wave.lineCapStyle = .round
  wave.lineWidth = s * 0.024
  wave.appendArc(withCenter: CGPoint(x: center.x + s * 0.045, y: center.y), radius: s * 0.045, startAngle: -45, endAngle: 45)
  NSColor.white.setStroke()
  wave.stroke()

  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
  ("icon_16x16.png", 16),
  ("icon_16x16@2x.png", 32),
  ("icon_32x32.png", 32),
  ("icon_32x32@2x.png", 64),
  ("icon_128x128.png", 128),
  ("icon_128x128@2x.png", 256),
  ("icon_256x256.png", 256),
  ("icon_256x256@2x.png", 512),
  ("icon_512x512.png", 512),
  ("icon_512x512@2x.png", 1024),
]

for (filename, size) in specs {
  if let png = renderIcon(px: size) {
    try png.write(to: outDir.appendingPathComponent(filename))
  }
}
