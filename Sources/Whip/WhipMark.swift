import SwiftUI

/// The Whip mark, drawn from the brand geometry.
///
/// One continuous lash rising into a ring — a rein passed through a harness
/// ring. The ring is functional, not decorative: **open** means the agent is
/// running free, **filled** means it has been reined in. Same mark, two states,
/// one glance (brand/Whip Brand Book.html).
struct WhipMark: View {
    var state: LoopState
    /// Menu-bar rendering is monochrome except for the ring, which tracks live
    /// state. Elsewhere the whole mark can take the brand blue.
    var lashColour: Color = .primary

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 100
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: x * scale, y: y * scale)
            }

            var lash = Path()
            lash.move(to: point(14, 26))
            for (x, y) in [(30.0, 78.0), (44.0, 40.0), (60.0, 78.0), (74.0, 40.0), (84.0, 28.0)] {
                lash.addLine(to: point(x, y))
            }
            context.stroke(
                lash,
                with: .color(lashColour),
                style: StrokeStyle(lineWidth: 9 * scale, lineCap: .round, lineJoin: .round)
            )

            let ringRect = CGRect(
                x: (90 - 7) * scale, y: (20 - 7) * scale,
                width: 14 * scale, height: 14 * scale
            )
            let ring = Path(ellipseIn: ringRect)
            switch state {
            case .active:
                context.stroke(ring, with: .color(Brand.running), lineWidth: 8 * scale)
            case .resting:
                context.fill(ring, with: .color(Brand.paused))
            case .unmanaged:
                context.stroke(ring, with: .color(Brand.grey), lineWidth: 8 * scale)
            }
        }
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        switch state {
        case .active: "Whip, loop working"
        case .resting: "Whip, loop resting"
        case .unmanaged: "Whip, loop file not managed"
        }
    }
}

/// The brand palette. Ink and canvas carry the brand; blue is reserved for the
/// mark and primary actions; green, red and amber are status-only and are never
/// used decoratively.
enum Brand {
    static let primary = Color(red: 0x1a / 255, green: 0x73 / 255, blue: 0xe8 / 255)
    static let ink = Color(red: 0x20 / 255, green: 0x21 / 255, blue: 0x24 / 255)
    static let grey = Color(red: 0x9a / 255, green: 0xa0 / 255, blue: 0xa6 / 255)
    static let running = Color(red: 0x1e / 255, green: 0x8e / 255, blue: 0x3e / 255)
    static let paused = Color(red: 0xd9 / 255, green: 0x30 / 255, blue: 0x25 / 255)
}
