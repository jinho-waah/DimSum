import AppKit

/// 메뉴바에 놓는 딤섬. 템플릿 이미지라서 밝은 메뉴바와 어두운 메뉴바에 맞춰 색이 바뀐다.
enum DumplingIcon {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            NSColor.black.setStroke()
            let body = NSBezierPath()
            body.move(to: NSPoint(x: 1.5, y: 6))
            body.curve(to: NSPoint(x: 18.5, y: 6), controlPoint1: NSPoint(x: 3, y: 16), controlPoint2: NSPoint(x: 17, y: 16))
            body.curve(to: NSPoint(x: 1.5, y: 6), controlPoint1: NSPoint(x: 16, y: 1), controlPoint2: NSPoint(x: 4, y: 1))
            body.close()
            // 윗면의 주름
            for (top, bottom) in [((5.6, 12.3), (7.0, 8.8)), ((10.0, 13.5), (10.0, 9.4)), ((14.4, 12.3), (13.0, 8.8))] {
                body.move(to: NSPoint(x: top.0, y: top.1))
                body.line(to: NSPoint(x: bottom.0, y: bottom.1))
            }
            body.lineWidth = 1.5
            body.lineCapStyle = .round
            body.lineJoinStyle = .round
            body.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "DimSum 모니터 밝기"
        return image
    }
}
