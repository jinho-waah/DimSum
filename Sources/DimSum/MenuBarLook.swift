import AppKit

/// 메뉴바에 보이는 모습. 실제 메뉴바에 보이고, 같은 모습을 그림 파일로도 남긴다.
///
/// 아이콘이 감춰져 있으면 macOS가 그리지 않아 바뀐 모습을 볼 길이 없다. 이 파일이 있으면
/// 아이콘을 모아 보여 주는 앱(Bar Folder)이 지금 밝기를 바로 보여 줄 수 있다.
@MainActor
final class MenuBarLook {
    private let button: NSStatusBarButton
    private let looks: AsyncStream<String>.Continuation

    /// `~/Library/Application Support/<번들 ID>/menubar.png`. 앱으로 묶지 않고 실행하면 없다.
    static var file: URL? {
        Bundle.main.bundleIdentifier.map { .applicationSupportDirectory.appending(path: "\($0)/menubar.png") }
    }

    convenience init(button: NSStatusBarButton, file: URL?) {
        self.init(button: button) { png in
            guard let file else { return }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // 쓰다 만 파일이 읽히지 않게 통째로 바꾼다.
            try png.write(to: file, options: .atomic)
        }
    }

    init(button: NSStatusBarButton, save: @escaping @Sendable (Data) throws -> Void) {
        self.button = button
        button.image = DumplingIcon.make()
        button.imagePosition = .imageLeading
        button.font = Self.font

        // 그리고 쓰는 동안 밝기 조절이 기다리지 않도록 따로 한다. 그사이 여러 번 바뀌면 마지막 모습만 남긴다.
        let (stream, looks) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
        self.looks = looks
        Task.detached {
            var saved: String?
            for await text in stream where text != saved {
                do {
                    guard let png = Self.png(text) else { continue }
                    try save(png)
                    saved = text
                } catch { NSLog("메뉴바 그림 저장 실패: %@", error.localizedDescription) }
            }
        }
    }

    deinit { looks.finish() }

    /// 아이콘 옆에 이 글자를 보인다.
    func show(_ text: String) {
        if button.title != text { button.title = text }
        looks.yield(text)
    }

    private nonisolated static var font: NSFont {
        .monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
    }

    /// 배경 없이, 어두운 메뉴바에 보이는 색으로, 점 하나를 0.5pt로 그린 그림. 놓는 자리는 메뉴바 버튼과 같다.
    nonisolated static func png(_ text: String) -> Data? {
        let color = NSColor(white: 1, alpha: 0.9)
        let icon = DumplingIcon.make()
        let title = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let titleWidth = title.size().width.rounded(.up)
        let size = NSSize(width: icon.size.width + (text.isEmpty ? 0 : 2 + titleWidth), height: 22)
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        bitmap.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        let iconFrame = NSRect(origin: NSPoint(x: 0, y: (size.height - icon.size.height) / 2), size: icon.size)
        icon.draw(in: iconFrame)
        color.set()
        iconFrame.fill(using: .sourceIn)
        // 버튼은 글자를 정수 폭의 칸 가운데에 놓는다. 이만큼 어긋나면 글자 가장자리가 메뉴바와 달라진다.
        title.draw(at: NSPoint(x: icon.size.width + 2 + (titleWidth - title.size().width) / 2, y: 3.5))
        return bitmap.representation(using: .png, properties: [:])
    }
}
