import AppKit

/// Monochrome template version of the app icon (a camera lens) for the menu bar.
/// Template images are tinted by the system, so it works on light and dark menu bars.
enum MenuBarIcon {
    static func image(mode: CameraMode, micMuted: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let c = NSPoint(x: rect.midX, y: rect.midY)
            NSColor.black.setFill()
            NSColor.black.setStroke()

            // Bezel ring.
            let bezel = NSBezierPath(ovalIn: NSRect(x: c.x - 7.6, y: c.y - 7.6, width: 15.2, height: 15.2))
            bezel.lineWidth = 1.5
            bezel.stroke()

            // Lens with the pupil and a glint cut out (even-odd).
            let lens = NSBezierPath(ovalIn: NSRect(x: c.x - 4.6, y: c.y - 4.6, width: 9.2, height: 9.2))
            lens.append(NSBezierPath(ovalIn: NSRect(x: c.x - 1.6, y: c.y - 1.6, width: 3.2, height: 3.2)))
            lens.append(NSBezierPath(ovalIn: NSRect(x: c.x - 3.4, y: c.y + 1.3, width: 1.8, height: 1.8)))
            lens.windingRule = .evenOdd
            lens.fill()

            switch mode {
            case .hide:
                // Diagonal slash with a cleared gap around it.
                let slash = NSBezierPath()
                slash.move(to: NSPoint(x: rect.minX + 2, y: rect.maxY - 2))
                slash.line(to: NSPoint(x: rect.maxX - 2, y: rect.minY + 2))
                slash.lineCapStyle = .round
                NSGraphicsContext.current?.compositingOperation = .clear
                slash.lineWidth = 4
                slash.stroke()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                slash.lineWidth = 1.5
                slash.stroke()
            case .freeze, .loop, .image:
                // Small status dot at the top-right.
                let dot = NSRect(x: rect.maxX - 5, y: rect.maxY - 5, width: 5, height: 5)
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: dot.insetBy(dx: -1.2, dy: -1.2)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSBezierPath(ovalIn: dot).fill()
            case .live:
                break
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "CaMirror – \(mode.title)\(micMuted ? ", microphone muted" : "")"
        return image
    }
}
