import SwiftUI

/// Side view in local points, facing right. Mirror the whole skeleton on the return leg.
/// One cycle is two steps. Coordinates come from the audio clock, never a frame counter.
nonisolated struct RunnerStride {
    struct Side {
        let knee, ankle, elbow, hand: CGPoint
        let planted: Bool
    }

    let hip, shoulder: CGPoint
    let near, far: Side

    init(fraction: Double, seconds: Double, distance: Double, speed: Double, walking: Bool, moving: Bool,
         turnsAtStart: Bool = false, turnsAtEnd: Bool = false) {
        let active = moving && seconds > 0 && distance > 0
        let running = active && !walking
        let frequency = walking ? min(1, max(0.55, distance / max(1, seconds) / 16))
                                : min(1.85, 1.10 + speed * 0.034)
        // Round to a whole number of cycles so a turn always falls on a support foot.
        let cycles = max(1, (seconds * frequency).rounded(), ceil(distance / (walking ? 22 : 96)))
        let phase = (fraction * cycles).truncatingRemainder(dividingBy: 1)
        let travel = distance / cycles
        // Shorten contact on a fast, wide court to keep the ankle in reach.
        let stance = min(walking ? 0.58 : 0.33, 13 / max(1, travel))
        let compression = cos(phase * 4 * .pi)
        // Unwind the lean into a planted turn, then drive away on the new heading.
        // A straight-through IFT centre line must not trigger this transition.
        let edge = min(turnsAtStart ? fraction : 1, turnsAtEnd ? 1 - fraction : 1)
        let t = min(1, max(0, seconds * edge / 0.23))
        let turn = active ? 1 - t * t * (3 - 2 * t) : 0
        let height = running ? 22.0 - 1.24 * compression - 1.1 * turn : (active ? 21.6 + 0.45 * compression : 22.4)
        let pelvis = CGPoint(x: 0, y: -height)
        let chest = CGPoint(x: (running ? 5.35 : 1.15) * (1 - turn), y: pelvis.y - 12.4)
        hip = pelvis
        shoulder = chest

        func side(_ opposite: Bool) -> Side {
            let p = (phase + (opposite ? 0.5 : 0) + stance / 2).truncatingRemainder(dividingBy: 1)
            let half = travel * stance / 2
            let planted = !active || p <= stance
            let ankle: CGPoint
            if !active {
                ankle = CGPoint(x: opposite ? -3.9 : 3.9, y: -1.6)
            } else if planted {
                // World X stays fixed: forward pelvis travel cancels the foot's backward travel.
                ankle = CGPoint(x: (stance / 2 - p) * travel, y: -1.6)
            } else {
                let u = (p - stance) / (1 - stance)
                let rear = running ? 15.6 : max(half + 0.5, 3)
                let reach = running ? 9.2 : max(half + 0.5, 3)
                // Push off, fold heel behind the hip, drive the knee, then sweep back into contact.
                let x: Double
                if u < 0.28 {
                    x = Self.curve(-half, -rear, u / 0.28, -travel * (1 - stance) * 0.28, 0)
                } else if u < 0.82 {
                    x = Self.curve(-rear, reach, (u - 0.28) / 0.54, 0, 0)
                } else {
                    x = Self.curve(reach, half, (u - 0.82) / 0.18, 0, -travel * (1 - stance) * 0.18)
                }
                let wave = sin(.pi * u)
                let lift = (running ? 11.4 : 3.3) * wave * (1 + 0.08 * sin(2 * .pi * u))
                ankle = CGPoint(x: x, y: -1.6 - lift)
            }
            // Intersect equal-radius circles at the hip and ankle. Use the forward knee.
            let delta = CGPoint(x: ankle.x - pelvis.x, y: ankle.y - pelvis.y)
            let length = max(0.01, hypot(delta.x, delta.y))
            let normal = sqrt(max(0, 11 * 11 - length * length / 4)) / length
            let knee = CGPoint(x: delta.x / 2 + delta.y * normal,
                               y: pelvis.y + delta.y / 2 - delta.x * normal)
            // Arm on the recovering-leg side swings back as that knee comes forward.
            let swing = active ? sin((p - stance * 0.5) * 2 * .pi) : (opposite ? -0.25 : 0.25)
            let drive = swing * (running ? 1.11 : 0.61)
            let upper = running ? -0.28 + drive - 0.20 * swing * swing : -0.22 + drive
            let fore = running ? 1.52 + drive * 1.12 - 0.54 * swing * swing : 0.38 + drive
            let open = (opposite ? -1.0 : 1.0) * turn
            let elbow = CGPoint(x: chest.x + 11.7 * sin(upper) * (1 - turn) + 8.5 * open,
                                y: chest.y + 11.7 * cos(upper) * (1 - turn) + 7.5 * turn)
            let hand = CGPoint(x: elbow.x + 9.9 * sin(fore) * (1 - turn) + 0.8 * open,
                               y: elbow.y + 9.9 * cos(fore) * (1 - turn) + 6 * turn)
            return Side(knee: knee, ankle: ankle, elbow: elbow, hand: hand, planted: planted)
        }
        near = side(false)
        far = side(true)
    }

    private static func curve(_ a: Double, _ b: Double, _ t: Double, _ v0: Double, _ v1: Double) -> Double {
        let s = 1 - t
        return a + (b - a) * t * t * (3 - 2 * t) + s * t * (s * v0 - t * v1)
    }

    @MainActor
    func draw(_ canvas: inout GraphicsContext, foot: CGPoint, heading: Double, ink: Color, scale: Double) {
        var context = canvas
        context.translateBy(x: foot.x, y: foot.y)
        context.scaleBy(x: heading * scale, y: scale)
        // Connected, rounded contours keep the silhouette legible at watch-icon sizes.
        func contour(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ width: Double, _ color: Color) {
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            path.addLine(to: c)
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        func leg(_ side: Side, _ tint: Color) {
            // End with a rounded foot. The contact point sits on the lane.
            let contact = CGPoint(x: side.ankle.x, y: side.ankle.y - 0.975)
            contour(hip, side.knee, contact, 5.15, tint)
        }
        func arm(_ side: Side, _ tint: Color) {
            contour(shoulder, side.elbow, side.hand, 4.4, tint)
        }
        let back = ink.opacity(0.72)
        arm(far, back)
        leg(far, back)
        leg(near, ink)
        var trunk = Path()
        trunk.move(to: CGPoint(x: -4.25, y: hip.y))
        trunk.addCurve(to: CGPoint(x: shoulder.x, y: shoulder.y - 4.5),
                       control1: CGPoint(x: -4.25, y: hip.y - 5),
                       control2: CGPoint(x: shoulder.x - 5.3, y: shoulder.y - 4.5))
        trunk.addCurve(to: CGPoint(x: shoulder.x + 4.35, y: shoulder.y + 1.1),
                       control1: CGPoint(x: shoulder.x + 3, y: shoulder.y - 4.5),
                       control2: CGPoint(x: shoulder.x + 5.4, y: shoulder.y - 2))
        trunk.addLine(to: CGPoint(x: 3.9, y: hip.y + 1.3))
        trunk.addQuadCurve(to: CGPoint(x: -4.25, y: hip.y), control: CGPoint(x: -3.3, y: hip.y + 5.4))
        context.fill(trunk, with: .color(ink))
        // A narrow cut at the crossing lets the front elbow read against the trunk.
        let upper = CGPoint(x: shoulder.x + 0.52 * (near.elbow.x - shoulder.x),
                            y: shoulder.y + 0.52 * (near.elbow.y - shoulder.y))
        let saved = context
        context.clip(to: trunk)
        contour(upper, near.elbow, near.hand, 6.4, .black.opacity(0.68))
        context = saved
        arm(near, ink)
        let head = CGPoint(x: shoulder.x * 1.49, y: shoulder.y - 11.2)
        context.fill(Path(ellipseIn: CGRect(x: head.x - 5.18, y: head.y - 5.18, width: 10.36, height: 10.36)), with: .color(ink))
    }
}
