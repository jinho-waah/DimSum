// 앱 아이콘을 그린다. 찜기에서 만두가 해처럼 떠오르고, 햇살은 왼쪽에서 오른쪽으로 밝아진다.
//
//     swift Tools/make-icon.swift
//
// Resources/AppIcon.icns와 docs/icon.png를 새로 만든다.
import AppKit

typealias RGB = (Double, Double, Double)

func color(_ c: RGB, _ alpha: Double = 1) -> CGColor {
    CGColor(srgbRed: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: alpha)
}

func gradient(_ stops: [(CGColor, Double)]) -> CGGradient {
    CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.0) as CFArray,
        locations: stops.map { CGFloat($0.1) })!
}

/// macOS 아이콘과 같은, 모서리가 부드럽게 이어지는 사각형.
func tile(_ rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    let (a, b, n) = (rect.width / 2, rect.height / 2, 5.0)
    for step in 0..<720 {
        let t = Double(step) / 720 * 2 * .pi
        let point = CGPoint(
            x: rect.midX + a * copysign(pow(abs(cos(t)), 2 / n), cos(t)),
            y: rect.midY + b * copysign(pow(abs(sin(t)), 2 / n), sin(t)))
        step == 0 ? path.move(to: point) : path.addLine(to: point)
    }
    path.closeSubpath()
    return path
}

func clipped(_ context: CGContext, to path: CGPath, _ draw: () -> Void) {
    context.saveGState()
    context.addPath(path)
    context.clip()
    draw()
    context.restoreGState()
}

/// 1024 × 1024 좌표에 그린다. 원점은 왼쪽 아래.
func drawIcon(_ context: CGContext) {
    let bounds = CGRect(x: 100, y: 100, width: 824, height: 824)
    let background = tile(bounds)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color((0, 0, 0), 0.35))
    context.addPath(background)
    context.setFillColor(color((30, 28, 70)))
    context.fillPath()
    context.restoreGState()

    clipped(context, to: background) {
        context.drawLinearGradient(
            gradient([(color((74, 62, 142)), 0), (color((35, 30, 82)), 1)]),
            start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
        context.drawRadialGradient(
            gradient([(color((255, 196, 104), 0.75), 0), (color((255, 160, 90), 0.22), 0.55), (color((255, 150, 90), 0), 1)]),
            startCenter: CGPoint(x: 540, y: 450), startRadius: 0,
            endCenter: CGPoint(x: 540, y: 450), endRadius: 430, options: [])

        drawRays(context)
        drawDumpling(context)
        drawSteamer(context)
    }
}

func drawRays(_ context: CGContext) {
    let center = CGPoint(x: 512, y: 430)
    let angles = stride(from: 168.0, through: 12.0, by: -26)
    for (index, degrees) in angles.enumerated() {
        let angle = degrees * .pi / 180
        let direction = CGPoint(x: cos(angle), y: sin(angle))
        context.move(to: CGPoint(x: center.x + direction.x * 292, y: center.y + direction.y * 292))
        context.addLine(to: CGPoint(x: center.x + direction.x * 362, y: center.y + direction.y * 362))
        context.setLineWidth(40)
        context.setLineCap(.round)
        context.setStrokeColor(color((255, 214, 122), 0.22 + 0.78 * Double(index) / 6))
        context.strokePath()
    }
}

/// 메뉴바 아이콘과 같은 모양의 만두.
func drawDumpling(_ context: CGContext) {
    func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: 512 + (x - 10) * 27.5, y: 382 + (y - 6) * 27.5) }
    let body = CGMutablePath()
    body.move(to: at(1.5, 6))
    body.addCurve(to: at(18.5, 6), control1: at(2.2, 16.6), control2: at(17.8, 16.6))
    body.addCurve(to: at(1.5, 6), control1: at(16, 0), control2: at(4, 0))
    body.closeSubpath()

    clipped(context, to: body) {
        context.drawLinearGradient(
            gradient([(color((255, 252, 243)), 0), (color((250, 232, 205)), 0.6), (color((226, 188, 148)), 1)]),
            start: CGPoint(x: 560, y: 620), end: CGPoint(x: 480, y: 330), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    // 꼭지에서 갈라지는 주름
    let pleats: [((Double, Double), (Double, Double), (Double, Double))] = [
        ((8.6, 13.1), (5.6, 11.6), (4.5, 8.4)), ((9.4, 13.5), (7.9, 11.6), (7.6, 8.6)),
        ((10.6, 13.5), (12.1, 11.6), (12.4, 8.6)), ((11.4, 13.1), (14.4, 11.6), (15.5, 8.4)),
    ]
    for (top, bend, bottom) in pleats {
        context.move(to: at(top.0, top.1))
        context.addQuadCurve(to: at(bottom.0, bottom.1), control: at(bend.0, bend.1))
    }
    context.setStrokeColor(color((203, 158, 116)))
    context.setLineWidth(13)
    context.setLineCap(.round)
    context.strokePath()

    // 모아 쥔 꼭지
    let knot = CGPath(ellipseIn: CGRect(x: 512 - 46, y: at(0, 13.1).y - 14, width: 92, height: 54), transform: nil)
    context.addPath(knot)
    context.setFillColor(color((255, 249, 236)))
    context.fillPath()
    context.addPath(knot)
    context.setStrokeColor(color((214, 172, 130)))
    context.setLineWidth(9)
    context.strokePath()
}

func drawSteamer(_ context: CGContext) {
    let front = CGRect(x: 214, y: 196, width: 596, height: 172)
    let basket = CGPath(roundedRect: front, cornerWidth: 34, cornerHeight: 34, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 26, color: color((12, 8, 40), 0.55))
    context.addPath(basket)
    context.setFillColor(color((214, 158, 92)))
    context.fillPath()
    context.restoreGState()

    clipped(context, to: basket) {
        // 둥근 통이라 가운데가 밝고 양 끝이 어둡다.
        context.drawLinearGradient(
            gradient([(color((164, 104, 52)), 0), (color((233, 182, 112)), 0.42), (color((226, 172, 102)), 0.6), (color((160, 100, 50)), 1)]),
            start: CGPoint(x: front.minX, y: 0), end: CGPoint(x: front.maxX, y: 0), options: [])
        context.setStrokeColor(color((140, 84, 38), 0.55))
        context.setLineWidth(8)
        for step in 1..<9 {
            let angle = Double(step) / 9 * .pi
            let x = front.midX - cos(angle) * front.width / 2
            context.move(to: CGPoint(x: x, y: front.minY))
            context.addLine(to: CGPoint(x: x, y: front.maxY))
        }
        context.strokePath()
    }

    // 위아래 테두리
    for (y, height) in [(front.maxY - 40, 62.0), (front.minY - 14, 50.0)] {
        let band = CGRect(x: front.minX - 20, y: y, width: front.width + 40, height: height)
        let path = CGPath(roundedRect: band, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil)
        clipped(context, to: path) {
            context.drawLinearGradient(
                gradient([(color((182, 118, 60)), 0), (color((250, 208, 142)), 0.45), (color((242, 194, 124)), 0.6), (color((176, 112, 56)), 1)]),
                start: CGPoint(x: band.minX, y: 0), end: CGPoint(x: band.maxX, y: 0), options: [])
        }
        context.addPath(path)
        context.setStrokeColor(color((132, 78, 36), 0.6))
        context.setLineWidth(6)
        context.strokePath()
    }
}

func png(_ size: Int) -> Data {
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    drawIcon(context)
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let files = FileManager.default
let set = files.temporaryDirectory.appendingPathComponent("DimSum-\(ProcessInfo.processInfo.processIdentifier).iconset")
try files.createDirectory(at: set, withIntermediateDirectories: true)
defer { try? files.removeItem(at: set) }
for points in [16, 32, 128, 256, 512] {
    try png(points).write(to: set.appendingPathComponent("icon_\(points)x\(points).png"))
    try png(points * 2).write(to: set.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
for folder in ["Resources", "docs"] {
    try files.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
}
let convert = Process()
convert.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
convert.arguments = ["-c", "icns", set.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try convert.run()
convert.waitUntilExit()
guard convert.terminationStatus == 0 else { fatalError("iconutil이 실패했습니다.") }
try png(512).write(to: root.appendingPathComponent("docs/icon.png"))
print("완료: Resources/AppIcon.icns, docs/icon.png")
