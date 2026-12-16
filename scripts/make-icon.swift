// 画 Deep Clean 的应用图标，输出 AppIcon.icns。
// 用法：swift scripts/make-icon.swift scripts/AppIcon.icns [预览.png]
// 全部用代码画（不用 SF Symbols：它的许可不允许用在应用图标里）。
// 画满整个 1024×1024 正方形，由 macOS 26 自己套上圆角外形和玻璃边；
// 如果自己画圆角或者在外形之外画投影，系统会把图标缩小塞进一个灰色底框里。
import AppKit

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns"
let preview = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// 四角星（"清理干净"的闪光）。
func sparkle(center c: CGPoint, radius r: CGFloat, pinch: CGFloat = 0.16) -> NSBezierPath {
    let tips = [CGPoint(x: c.x, y: c.y + r), CGPoint(x: c.x + r, y: c.y),
                CGPoint(x: c.x, y: c.y - r), CGPoint(x: c.x - r, y: c.y)]
    let k = r * pinch
    let controls = [CGPoint(x: c.x + k, y: c.y + k), CGPoint(x: c.x + k, y: c.y - k),
                    CGPoint(x: c.x - k, y: c.y - k), CGPoint(x: c.x - k, y: c.y + k)]
    let path = NSBezierPath()
    path.move(to: tips[0])
    for i in 0..<4 {
        path.curve(to: tips[(i + 1) % 4], controlPoint1: controls[i], controlPoint2: controls[i])
    }
    path.close()
    return path
}

func circle(_ c: CGPoint, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
}

func drawIcon() {
    let full = CGRect(x: 0, y: 0, width: 1024, height: 1024)

    // 底板：由浅蓝到深蓝的渐变
    NSGradient(colors: [color(0x5AD8FF), color(0x2F6BEB), color(0x1B2F9E)],
               atLocations: [0, 0.55, 1], colorSpace: .sRGB)!
        .draw(in: full, angle: -90)
    // 上半部一层柔光
    NSGradient(colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0)])!
        .draw(in: CGRect(x: 0, y: 512, width: 1024, height: 512), angle: -90)

    // 磁盘盘片
    let disk = CGPoint(x: 490, y: 470)
    NSGraphicsContext.saveGraphicsState()
    let diskShadow = NSShadow()
    diskShadow.shadowColor = color(0x0A1460, 0.35)
    diskShadow.shadowOffset = CGSize(width: 0, height: -14)
    diskShadow.shadowBlurRadius = 30
    diskShadow.set()
    color(0xFFFFFF).setFill()
    circle(disk, 250).fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    circle(disk, 250).addClip()
    NSGradient(colors: [color(0xFFFFFF), color(0xDCE8FF)])!
        .draw(in: CGRect(x: disk.x - 250, y: disk.y - 250, width: 500, height: 500), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // 盘片上的磁道
    for (r, a) in [(205.0, 0.10), (160.0, 0.08), (115.0, 0.07)] {
        let ring = circle(disk, CGFloat(r))
        ring.lineWidth = 6
        color(0x2F6BEB, CGFloat(a)).setStroke()
        ring.stroke()
    }

    // 中心轴
    NSGradient(colors: [color(0x5AD8FF), color(0x2A5BE0)])!.draw(in: circle(disk, 62), angle: -90)
    color(0xFFFFFF).setFill()
    circle(disk, 20).fill()

    // 闪光：用一层柔和的深蓝投影把星星和盘片分开
    let big = sparkle(center: CGPoint(x: 720, y: 690), radius: 160)
    NSGraphicsContext.saveGraphicsState()
    let glow = NSShadow()
    glow.shadowColor = color(0x10239A, 0.55)
    glow.shadowOffset = CGSize(width: 0, height: -6)
    glow.shadowBlurRadius = 22
    glow.set()
    color(0xFFFFFF).setFill()
    big.fill()
    NSGraphicsContext.restoreGraphicsState()

    let small = sparkle(center: CGPoint(x: 800, y: 470), radius: 62)
    color(0xFFFFFF, 0.92).setFill()
    small.fill()

    let tiny = sparkle(center: CGPoint(x: 250, y: 760), radius: 44)
    color(0xFFFFFF, 0.75).setFill()
    tiny.fill()
}

func png(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let scale = CGFloat(size) / 1024
    NSGraphicsContext.current?.cgContext.scaleBy(x: scale, y: scale)
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = URL(filePath: NSTemporaryDirectory()).appending(path: "AppIcon-\(UUID().uuidString).iconset")
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: iconset) }

for base in [16, 32, 128, 256, 512] {
    try png(size: base).write(to: iconset.appending(path: "icon_\(base)x\(base).png"))
    try png(size: base * 2).write(to: iconset.appending(path: "icon_\(base)x\(base)@2x.png"))
}
if let preview {
    try png(size: 1024).write(to: URL(filePath: preview))
}

let task = Process()
task.executableURL = URL(filePath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", output]
try task.run()
task.waitUntilExit()
guard task.terminationStatus == 0 else { fatalError("iconutil 失败") }
print("已生成 \(output)")
