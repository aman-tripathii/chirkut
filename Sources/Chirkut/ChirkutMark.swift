import AppKit

/// The character as a one-colour mark, for the menu bar and small labels: a scruffy head with two
/// uneven eyes looking up to the side, and its scribble of hair. A template image, so macOS gives
/// it the menu bar's colour.
///
/// Since 2026-12-10 the bundled drawing (design/icons/mark.svg) is used: Chirkut's eyes under its
/// spiral of hair; with "!!" while an agent needs you; eyes closed while listening is asleep. The head below is the fallback for a bare
/// build without resources.
enum ChirkutMark {
    static func image(size: CGFloat = 18, alert: Bool = false, asleep: Bool = false) -> NSImage {
        if let drawn = drawn(alert ? "mark-alert" : asleep ? "mark-asleep" : "mark", size: size) { return drawn }
        return head(size: size)
    }

    private static func drawn(_ name: String, size: CGFloat) -> NSImage? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("Icons/\(name).svg"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: size, height: size)
        image.isTemplate = true
        image.accessibilityDescription = switch name {
        case "mark-alert": "Chirkut: an agent needs you"
        case "mark-asleep": "Chirkut: not listening"
        default: "Chirkut"
        }
        return image
    }

    private static func head(size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            let transform = NSAffineTransform()
            transform.scale(by: rect.width / 18)
            transform.concat()
            NSColor.black.setFill()
            NSColor.black.setStroke()

            // Head, with the eyes left open and the pupils filled again (even-odd).
            let head = NSBezierPath(roundedRect: NSRect(x: 0.8, y: 6.2, width: 16.4, height: 11), xRadius: 7.2, yRadius: 5.4)
            head.windingRule = .evenOdd
            for (x, y, r, pupil) in [(5.7, 11.7, 3.25, 1.45), (12.4, 11.3, 2.85, 1.3)] {
                head.appendOval(in: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
                head.appendOval(in: NSRect(x: x + 1.05 - pupil, y: y - 0.75 - pupil, width: 2 * pupil, height: 2 * pupil))
            }
            head.fill()

            let hair = NSBezierPath()
            hair.lineWidth = 1.05
            hair.lineCapStyle = .round
            hair.lineJoinStyle = .round
            hair.move(to: NSPoint(x: 8.6, y: 6.6))
            hair.line(to: NSPoint(x: 10, y: 5))
            hair.curve(to: NSPoint(x: 8.4, y: 2.6), controlPoint1: NSPoint(x: 7.6, y: 4.8), controlPoint2: NSPoint(x: 7, y: 3.4))
            hair.curve(to: NSPoint(x: 13.4, y: 2.6), controlPoint1: NSPoint(x: 10.4, y: 0.6), controlPoint2: NSPoint(x: 13.2, y: 0.8))
            hair.curve(to: NSPoint(x: 8.2, y: 3.6), controlPoint1: NSPoint(x: 13.4, y: 4.4), controlPoint2: NSPoint(x: 10.2, y: 4.6))
            hair.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Chirkut"
        return image
    }
}
