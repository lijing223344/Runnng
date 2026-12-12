import SwiftUI

/// One cycle is two steps. The audio clock drives both the travelled distance and
/// the pose, so seeking to a time or resuming a held frame always gives the same feet.
nonisolated struct RunnerStride {
    struct Side {
        let knee, ankle, elbow, hand: CGPoint
        let pitch: Double
        let planted: Bool
    }

    let hip, shoulder: CGPoint
    let near, far: Side
    let pivot: Double

    init(fraction: Double, seconds: Double, distance: Double, speed: Double, walking: Bool, moving: Bool,
         entry: FieldTestCourse.Boundary = .through, exit: FieldTestCourse.Boundary = .through) {
        let active = moving && seconds > 0 && distance > 0
        let run = active && !walking
        let effort = min(1, max(0, (speed - 8) / 11))
        let frequency = walking ? min(1, max(0.55, distance / max(1, seconds) / 16)) : 1.33 + 0.32 * effort
        let cycles = max(1, (seconds * frequency).rounded(), ceil(distance / (walking ? 22 : 84)))
        let phase = (fraction * cycles).truncatingRemainder(dividingBy: 1)
        let travel = distance / cycles
        let stance = min(walking ? 0.58 : 0.38 - 0.08 * effort, 13 / max(1, travel))
        let edge = min(entry == .turn ? fraction : 1, exit == .turn ? 1 - fraction : 1)
        let turn = active ? 1 - Self.ease(seconds * edge / 0.20) : 0
        pivot = turn
        let readyEdge = min(entry == .ready ? fraction : 1, exit == .ready ? 1 - fraction : 1)
        let ready = active ? 1 - Self.ease(seconds * readyEdge / 0.16) : 1
        let stride = (1 - ready) * (1 - turn)
        let bounce = cos(phase * 4 * .pi)
        let height = run ? 21.62 - 1.15 * bounce : 22.57 + 0.48 * bounce
        let pelvis = CGPoint(x: 0, y: height * -stride - 21.35 * ready - 19.8 * turn)
        let lean = (run ? 3.1 + 1.5 * effort + 0.28 * bounce : 1.0) * stride + 4.5 * ready
        let chest = CGPoint(x: lean, y: pelvis.y - sqrt(13.4 * 13.4 - lean * lean))
        hip = pelvis
        shoulder = chest

        func side(_ opposite: Bool) -> Side {
            let sign = opposite ? -1.0 : 1.0
            let p = (phase + (opposite ? 0.5 : 0) + stance / 2).truncatingRemainder(dividingBy: 1)
            let planted = !active || p <= stance
            var x = (stance / 2 - p) * travel
            var lift = 0.0
            var pitch = 0.0
            if !planted {
                let u = (p - stance) / (1 - stance)
                let half = travel * stance / 2
                let rate = -travel * (1 - stance)
                if run {
                    // Toe-off, heel recovery, knee drive, extension and backward sweep.
                    // Tangents at both ends match the speed of the supporting foot.
                    let rear = -13.3 - 1.8 * effort
                    let reach = max(half + 1.6, 9.25 + 1.6 * effort)
                    if u < 0.24 {
                        x = Self.curve(-half, rear, u / 0.24, rate * 0.24, 0)
                    } else if u < 0.84 {
                        x = Self.curve(rear, reach, (u - 0.24) / 0.60, 0, 0)
                    } else {
                        x = Self.curve(reach, half, (u - 0.84) / 0.16, 0, rate * 0.16)
                    }
                    let wave = sin(.pi * u)
                    // Delay heel lift until the knee has extended. The heel folds
                    // fastest after toe-off, then drops as the shin comes through.
                    let fold = Self.ease((u - 0.18) / 0.30)
                    lift = (5.8 + (3.25 + 3.6 * effort) * fold) * wave
                    pitch = 1.31 * wave * (1 - Self.ease((u - 0.57) / 0.29))
                        - 0.17 * sin(.pi * Self.ease((u - 0.75) / 0.25))
                } else {
                    x = Self.curve(-half, half, u, rate, rate)
                    lift = 2.25 * sin(.pi * u)
                    pitch = 0.27 * sin(2 * .pi * u)
                }
            }
            // During support, local foot travel exactly cancels forward screen travel.
            // Raise a swinging foot just enough to keep the two 11-unit bones in reach.
            x = x * stride + sign * (5 * ready + 3.1 * turn)
            let y = min(-1.6 - lift * stride, pelvis.y + sqrt(21.95 * 21.95 - x * x))
            let ankle = CGPoint(x: x, y: y)
            let dy = y - pelvis.y
            let length = hypot(x, dy)
            let normal = sqrt(max(0, 121 - length * length / 4)) / length
            let knee = CGPoint(x: x / 2 + dy * normal, y: pelvis.y + dy / 2 - x * normal)

            // The opposite shoulder drives forward just before the thigh peaks.
            let swing = sign * sin(2 * .pi * (phase - 0.045))
            let upper = run ? -0.45 + (0.91 + 0.26 * effort) * swing : -0.14 + 0.39 * swing
            let lower = run ? 1.35 + (0.91 + 0.24 * effort) * swing : 0.45 + 0.48 * swing
            let elbow = CGPoint(x: chest.x + 8 * sin(upper) * stride + sign * 6.5 * turn - sign * 5.7 * ready,
                                y: chest.y + 8 * cos(upper) * stride + 5.8 * (turn + ready))
            let hand = CGPoint(x: elbow.x + 7.7 * sin(lower) * stride - sign * 1.8 * turn + (5 - sign) * ready,
                               y: elbow.y + 7.7 * cos(lower) * stride + 4 * turn + (1.2 + sign * 4.6) * ready)
            return Side(knee: knee, ankle: ankle, elbow: elbow, hand: hand, pitch: pitch * stride, planted: planted)
        }
        near = side(false)
        far = side(true)
    }

    private static func ease(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    private static func curve(_ a: Double, _ b: Double, _ t: Double, _ v0: Double, _ v1: Double) -> Double {
        let s = 1 - t
        return a + (b - a) * t * t * (3 - 2 * t) + s * t * (s * v0 - t * v1)
    }
}

/// Original side-profile artwork in joint-local coordinates. Depth comes from
/// two opaque palettes so the legs and arms stay distinct when they overlap.
@MainActor
extension RunnerStride {
    func draw(_ canvas: inout GraphicsContext, foot: CGPoint, heading: Double, ink: Color, scale: Double) {
        var c = canvas
        c.translateBy(x: foot.x, y: foot.y)
        c.scaleBy(x: heading * scale, y: scale)
        let skin = Color(red: 1, green: 0.76, blue: 0.55)
        let shade = Color(red: 0.78, green: 0.40, blue: 0.27)
        let hair = Color(red: 0.13, green: 0.17, blue: 0.25)
        let kit = Color(red: 0.20, green: 0.34, blue: 0.57)
        let lime = Color(red: 0.86, green: 1, blue: 0.33)
        let light = Color(red: 0.80, green: 1, blue: 0.98)
        let shadow = CGRect(x: -10, y: -0.65, width: 20, height: 2)
        c.fill(Path(ellipseIn: shadow), with: .color(.black.opacity(0.65)))

        // In the frontal part of a pivot, project the bent knees outwards.
        func leg(_ side: Side, front: Bool) {
            let tone = front ? skin : shade
            let shorts = front ? kit : Color(red: 0.13, green: 0.22, blue: 0.39)
            let spread = (front ? 1.0 : -1.0) * heading
            let ankle = CGPoint(x: side.ankle.x + (heading - 1) * (front ? 3.1 : -3.1) * pivot, y: side.ankle.y)
            let knee = CGPoint(x: side.knee.x * (1 - pivot) + spread * 4.4 * pivot, y: side.knee.y)
            let calf = c.aligned(from: knee, to: ankle, length: 11)
            calf.fill(Self.calf, with: .color(tone))
            calf.fill(Self.sock, with: .color(front ? .white : .gray))
            let thigh = c.aligned(from: hip, to: knee, length: 11)
            thigh.fill(Self.thigh, with: .color(tone))
            thigh.fill(Self.shorts, with: .color(shorts))
            if front { thigh.fill(Self.trim, with: .color(ink)) }

            var shoe = c
            shoe.translateBy(x: ankle.x, y: ankle.y)
            shoe.rotate(by: .radians(side.pitch))
            shoe.translateBy(x: (spread * 0.7 - 0.9) * pivot, y: 0)
            shoe.scaleBy(x: 1 - 0.44 * pivot, y: 1)
            shoe.fill(Self.shoe, with: .color(front ? lime : ink))
            shoe.fill(Self.sole, with: .color(front ? .white : light))
        }

        func arm(_ side: Side, front: Bool) {
            let tone = front ? skin : shade
            let lateral = (front ? 1.0 : -1.0) * pivot
            let root = CGPoint(x: shoulder.x + 3.4 * heading * lateral, y: shoulder.y)
            let elbow = CGPoint(x: side.elbow.x + 6.5 * (heading - 1) * lateral, y: side.elbow.y)
            let hand = CGPoint(x: side.hand.x + 4.7 * (heading - 1) * lateral, y: side.hand.y)
            let upper = c.aligned(from: root, to: elbow, length: 8)
            let lower = c.aligned(from: elbow, to: hand, length: 7.7)
            upper.fill(Self.upperArm, with: .color(tone))
            lower.fill(Self.forearm, with: .color(tone))
            if front { lower.fill(Self.watch, with: .color(hair)) }
        }

        arm(far, front: false)
        leg(far, front: false)
        leg(near, front: true)

        var body = c.aligned(from: shoulder, to: hip)
        body.scaleBy(x: 1 + 0.28 * pivot, y: 1)
        body.fill(Self.neck, with: .color(shade))
        body.fill(Self.jersey, with: .linearGradient(Gradient(colors: [light, ink, ink, kit]),
                                                   startPoint: CGPoint(x: 3, y: -2), endPoint: CGPoint(x: -4, y: 12)))
        body.fill(Self.panel, with: .color(light))
        var head = c
        head.translateBy(x: shoulder.x + (2.6 - 2.6 * pivot), y: shoulder.y - 5.4)
        if pivot > 0.65 {
            head.fill(Self.frontFace, with: .color(skin))
            head.fill(Self.fringe, with: .color(hair))
        } else {
            head.fill(Self.face, with: .color(skin))
            head.fill(Self.hair, with: .color(hair))
        }
        head.fill(Self.highlight, with: .color(kit))
        arm(near, front: true)
    }

    private static let calf = Path { p in
        p.begin(-1.4, 0)
        p.bend(-2.5, 4, -0.76, 9.5)
        p.line(-0.7, 11.3)
        p.line(0.82, 11.3)
        p.bend(0.82, 6.4, 1.53, 1)
        p.bend(1.65, -2.5, -1.4, 0)
    }
    private static let sock = Path { p in
        p.begin(-1.12, 8.3)
        p.line(1.08, 8.3)
        p.line(0.91, 11)
        p.line(-0.85, 11)
    }
    private static let thigh = Path { p in
        p.begin(-2.9, 0)
        p.bend(-3, 4.5, -1.4, 11.5)
        p.bend(0, 13.4, 1.48, 11.2)
        p.bend(3.5, 4.1, 2.8, 0)
    }
    private static let shorts = Path { p in
        p.begin(-3.3, 0)
        p.bend(-3.4, -3.6, 0.6, -3.25)
        p.bend(3.1, -3, 3.25, 0)
        p.line(3.1, 5.5)
        p.line(-2.9, 6.15)
    }
    private static let trim = Path { p in
        p.begin(-2, -1.2)
        p.line(-0.65, -1.2)
        p.line(-1.35, 5.92)
        p.line(-2, 6)
    }
    private static let shoe = Path { p in
        p.begin(-1.7, 1)
        p.line(-1.6, -0.83)
        p.bend(-0.1, 0.3, 1.1, -0.86)
        p.bend(2, -0.08, 4.55, 0.18)
        p.bend(5.35, 0.38, 5, 1.1)
        p.line(3.3, 1.4)
    }
    private static let sole = Path { p in
        p.begin(-1.7, 0.77)
        p.bend(3.4, 1.28, 5.11, 0.67)
        p.bend(5.5, 1.6, 3, 1.6)
        p.line(-1.5, 1.6)
    }
    private static let upperArm = Path { p in
        p.begin(-1.82, 0.3)
        p.bend(-1.9, -2.6, 0.4, -2.05)
        p.bend(2.85, -1.5, 1.16, 7.95)
        p.bend(0, 10.3, -1.22, 8.1)
        p.bend(-1.56, 6, -1.82, 0.3)
    }
    private static let forearm = Path { p in
        p.begin(-1.2, -0.1)
        p.bend(-0.1, -2.25, 1.13, -0.4)
        p.bend(1.7, 1.9, 0.84, 5.89)
        p.line(1.32, 7.25)
        p.bend(1.42, 8.83, -0.6, 8.46)
        p.line(-0.93, 7.4)
        p.line(-0.73, 6)
        p.bend(-1.56, 0.8, -1.2, -0.1)
    }
    private static let watch = Path(CGRect(x: -1.11, y: 5, width: 2.22, height: 0.92))
    private static let neck = Path { p in
        p.begin(-1.55, -1.7)
        p.line(-0.75, -5.2)
        p.line(1.94, -4.35)
        p.line(2.05, -1.47)
        p.line(0, 0.75)
    }
    private static let jersey = Path { p in
        p.begin(-3.33, 12)
        p.bend(-2.74, 8, -3.47, 4.59)
        p.bend(-4.95, -2.96, 0.38, -2.7)
        p.bend(2.78, -2.32, 3.96, 1.77)
        p.bend(4.36, 3.26, 3.66, 5.7)
        p.line(3.11, 11.77)
        p.bend(-0.25, 11.37, -3.33, 12)
    }
    private static let panel = Path { p in
        p.begin(-3.16, 6.47)
        p.line(3.9, 3.76)
        p.line(3.81, 5.5)
        p.line(-3.08, 7.3)
    }
    private static let frontFace = Path(ellipseIn: CGRect(x: -2.87, y: -3.82, width: 5.74, height: 6.64))
    private static let fringe = Path { p in
        p.begin(-2.82, 0)
        p.bend(-4, -4.69, 0, -4.16)
        p.bend(3.86, -4.47, 2.84, 0)
        p.bend(2.38, -2.72, 0, -1.94)
        p.bend(-2.14, -2.22, -2.82, 0)
    }
    private static let face = Path { p in
        p.begin(-2.78, -0.4)
        p.bend(-2.9, -3.77, 0.49, -3.41)
        p.bend(3.13, -3.06, 2.69, -0.9)
        p.line(3.39, 0.3)
        p.line(2.68, 0.59)
        p.line(2.39, 2.04)
        p.bend(2.21, 2.87, 1.26, 2.69)
        p.line(-1.26, 2.08)
        p.bend(-2.58, 1.36, -2.78, -0.4)
    }
    private static let hair = Path { p in
        p.begin(-1.94, 1.97)
        p.bend(-4.16, -0.48, -2.67, -3.1)
        p.bend(-1.55, -4.89, 1, -4.23)
        p.bend(2.92, -3.75, 3.61, -4.02)
        p.bend(3.52, -2.19, 1.1, -2.03)
        p.line(0, -0.3)
        p.bend(-1.25, -1.18, -1.03, 0.48)
        p.line(-1.11, 1.52)
    }
    private static let highlight = Path { p in
        p.begin(-2.97, -1.69)
        p.bend(-2.65, -5.31, 1.3, -4.08)
        p.bend(-1.04, -4.04, -2.97, -1.69)
    }
}

private extension GraphicsContext {
    func aligned(from a: CGPoint, to b: CGPoint, length: Double? = nil) -> Self {
        var copy = self
        copy.translateBy(x: a.x, y: a.y)
        copy.rotate(by: .radians(atan2(a.x - b.x, b.y - a.y)))
        if let length { copy.scaleBy(x: 1, y: hypot(b.x - a.x, b.y - a.y) / length) }
        return copy
    }
}

private extension Path {
    mutating func begin(_ x: CGFloat, _ y: CGFloat) { move(to: CGPoint(x: x, y: y)) }
    mutating func line(_ x: CGFloat, _ y: CGFloat) { addLine(to: CGPoint(x: x, y: y)) }
    mutating func bend(_ cx: CGFloat, _ cy: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
    }
}
