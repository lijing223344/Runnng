import SwiftUI

/// The session's published audio-clock reading is the only animation clock.
/// A held or interrupted test freezes both stride and position.
struct FieldCourseDiagram: View {
    let test: FieldTestProtocol
    var progress: FieldTestProgress?
    var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var recovery: Double { FieldTestCourse.recoveryDistance(for: test.kind) }

    private var length: Double {
        switch test.kind.family {
        case .yoyo: return 20
        case .intermittentFitness: return test.kind.iftCourtLength
        case .shuttleBeep: return test.kind.beepTest.length
        }
    }

    private var legend: String {
        if recovery > 0 {
            return "field_test_recover".localized + " " + FieldTestLook.speed(recovery) + " m   ·   2 × 20 m"
        }
        if test.kind.family == .intermittentFitness {
            return "2 × " + FieldTestLook.speed(length / 2) + " m   ·   " + "field_test_ift_zone".localized
        }
        return FieldTestLook.speed(length) + " m"
    }

    var body: some View {
        let reading = progress ?? test.progress(at: -test.leadIn)
        let marker = FieldTestCourse.location(in: test, at: reading)
        let live = progress != nil
        let ink = reading.phase == .resting ? DS.Colors.rest : FieldTestLook.ink
        let ift = test.kind.family == .intermittentFitness
        let left = ift ? "A" : (recovery > 0 ? "field_test_origin" : "field_test_start_line").localized
        let right = ift ? "C" : "field_test_turn".localized
        let recoveryLabel = "field_test_recovery_mark".localized
        VStack(spacing: 2) {
            Canvas { context, size in
                let y = size.height - 25
                let pad: CGFloat = expanded ? 34 : (ift ? 22 : 30)
                let start: CGFloat = recovery > 0 ? max(93, size.width * 0.26) : pad
                let finish = size.width - pad
                let width = finish - start
                let lane = CGRect(x: 0, y: y - 23, width: size.width, height: 30)
                context.fill(Path(roundedRect: lane, cornerRadius: 7), with: .color(ink.opacity(0.075)))
                func x(_ location: Double) -> CGFloat {
                    location < 0 ? start + CGFloat(location * 20 / recovery) * (start - 24) : start + width * location
                }
                func stroke(_ a: CGPoint, _ b: CGPoint, _ color: Color, _ thickness: CGFloat, dashed: Bool = false) {
                    var path = Path()
                    path.move(to: a)
                    path.addLine(to: b)
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: thickness, lineCap: .round,
                                                                               dash: dashed ? [3, 4] : []))
                }
                func post(_ location: Double, _ title: String, _ color: Color) {
                    let point = x(location)
                    let selected = live && marker.target == location && reading.phase != .finished
                    let tint = selected ? ink : color
                    stroke(CGPoint(x: point, y: y - 23), CGPoint(x: point, y: y + 5), tint, selected ? 2.5 : 1.5)
                    let label = Text(title).font(.system(size: 11, weight: .semibold)).foregroundColor(tint)
                    context.draw(label, at: CGPoint(x: point, y: y + 16))
                }
                if ift {
                    for point in [start, start + width / 2, finish] {
                        let distance = width * 3 / length
                        let zone = CGRect(x: max(start, point - distance), y: y - 23,
                                          width: point == start || point == finish ? distance : 2 * distance, height: 30)
                        context.fill(Path(zone), with: .color(ink.opacity(0.16)))
                    }
                    post(0.5, "B", .secondary)
                } else if recovery > 0 {
                    stroke(CGPoint(x: 24, y: y), CGPoint(x: start, y: y), DS.Colors.rest, 1.5, dashed: true)
                    post(-recovery / 20, recoveryLabel, DS.Colors.rest)
                }
                stroke(CGPoint(x: start, y: y), CGPoint(x: finish, y: y), ink.opacity(0.44), 1.5)
                post(0, left, DS.Colors.textSecondary)
                post(1, right, DS.Colors.textSecondary)

                if live {
                    let point = reduceMotion ? x(marker.target) : x(marker.position)
                    let destination = x(marker.target)
                    if !reduceMotion {
                        stroke(CGPoint(x: point, y: y), CGPoint(x: destination, y: y), ink, 2, dashed: true)
                    }
                    if reduceMotion {
                        context.fill(Path(ellipseIn: CGRect(x: destination - 5, y: y - 14, width: 10, height: 10)),
                                     with: .color(ink))
                    } else {
                        let walking = reading.phase == .resting
                        let speed = test.segments[reading.segmentIndex].stage.speedKmh
                        let frequency = walking ? 0.95 : min(2, 1.05 + speed * 0.041)
                        let phase = reading.elapsedInPhase * frequency * 2 * .pi
                        Self.drawRunner(&context, foot: CGPoint(x: point, y: y), heading: marker.heading,
                                        phase: phase, moving: marker.moving, walking: walking, ink: ink,
                                        scale: expanded ? 1.55 : 1)
                    }
                } else {
                    let origin = x(marker.position)
                    let target = finish
                    for i in 0..<2 {
                        let a = i == 0 ? origin : finish
                        let b = i == 0 ? target : start
                        let h = y - CGFloat(i == 0 ? 16 : 7)
                        let direction: CGFloat = a < b ? 1 : -1
                        let tip = CGPoint(x: b - 6 * direction, y: h)
                        stroke(CGPoint(x: a + 5 * direction, y: h), tip, ink, 1.6)
                        for dy: CGFloat in [-3, 3] {
                            stroke(tip, CGPoint(x: tip.x - 4 * direction, y: tip.y + dy), ink, 1.6)
                        }
                    }
                }
            }
            .frame(height: live ? (expanded ? 108 : 75) : 51)
            if !live {
                Text(legend).font(.caption.monospacedDigit()).foregroundStyle(DS.Colors.textSecondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("field_test_court".localized)
        .accessibilityValue([left, right, legend].joined(separator: ", "))
    }

    /// Side view with the opposite arm and knee moving together. Joint angles
    /// come from elapsed time, so missed frames cannot move the finish time.
    private static func drawRunner(_ context: inout GraphicsContext, foot: CGPoint, heading: CGFloat,
                                   phase: Double, moving: Bool, walking: Bool, ink: Color, scale: CGFloat) {
        let swing: CGFloat = moving ? (walking ? 0.41 : 0.78) : 0
        let bounce: CGFloat = moving ? (walking ? 0.7 : 1.45) * cos(2 * phase) : 0
        context.translateBy(x: foot.x, y: foot.y)
        context.scaleBy(x: heading * scale, y: scale)
        context.fill(Path(ellipseIn: CGRect(x: -12, y: -1.5, width: 24, height: 3)), with: .color(.black.opacity(0.35)))
        let hip = CGPoint(x: 0, y: -20 - bounce)
        let shoulder = CGPoint(x: moving && !walking ? 4 : 1, y: hip.y - 13)
        func joint(_ pivot: CGPoint, _ angle: CGFloat, _ length: CGFloat) -> CGPoint {
            CGPoint(x: pivot.x + sin(angle) * length, y: pivot.y + cos(angle) * length)
        }
        func limb(_ points: [CGPoint], _ color: Color, _ thickness: CGFloat) {
            var path = Path()
            path.addLines(points)
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: thickness, lineCap: .round, lineJoin: .round))
        }
        for side: CGFloat in [-1, 1] {
            let stride = swing * side * sin(phase)
            let bend = moving ? swing * max(0, -side * cos(phase)) : 0
            let knee = joint(hip, 0.20 + stride + 0.65 * bend, 10)
            let ankle = joint(knee, -0.23 + stride - 1.22 * bend, 10)
            let elbow = joint(shoulder, -0.63 - stride, 8)
            let hand = joint(elbow, (walking ? 0.54 : 1.20) - stride, 8)
            let color = side < 0 ? ink.opacity(0.59) : ink
            limb([hip, knee, ankle], color, 4)
            limb([ankle, CGPoint(x: ankle.x + 4, y: ankle.y)], .white, 2.6)
            if side < 0 {
                limb([shoulder, elbow, hand], color, 3.3)
                limb([hip, shoulder], ink, 7.8)
                context.fill(Path(ellipseIn: CGRect(x: shoulder.x - 2.7, y: shoulder.y - 12, width: 8.5, height: 8.5)),
                             with: .color(.white))
            } else {
                limb([shoulder, elbow, hand], .white, 3)
            }
        }
    }
}
