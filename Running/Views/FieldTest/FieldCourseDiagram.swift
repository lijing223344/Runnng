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
                let pad: CGFloat = expanded ? 41 : 30
                let start: CGFloat = recovery > 0 ? max(93, size.width * 0.26) : pad
                let walkEnd: CGFloat = expanded ? 33 : 24
                let finish = size.width - pad
                let width = finish - start
                let lane = CGRect(x: 0, y: y - 23, width: size.width, height: 30)
                context.fill(Path(roundedRect: lane, cornerRadius: 7), with: .color(ink.opacity(0.075)))
                func x(_ location: Double) -> CGFloat {
                    location < 0 ? start + CGFloat(location * 20 / recovery) * (start - walkEnd) : start + width * location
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
                    stroke(CGPoint(x: walkEnd, y: y), CGPoint(x: start, y: y), DS.Colors.rest, 1.5, dashed: true)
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
                        let scale: CGFloat = expanded ? 1.68 : 1.16
                        let distance = abs(x(marker.target) - x(marker.legStart)) / scale
                        let stride = RunnerStride(fraction: marker.legFraction, seconds: marker.legDuration,
                                                  distance: distance, speed: speed, walking: walking, moving: marker.moving,
                                                  turnsAtStart: !ift || marker.legStart != 0.5,
                                                  turnsAtEnd: !ift || marker.target != 0.5)
                        stride.draw(&context, foot: CGPoint(x: point, y: y), heading: marker.heading, ink: ink, scale: scale)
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
            .frame(height: live ? (expanded ? 122 : 94) : 51)
            if !live {
                Text(legend).font(.caption.monospacedDigit()).foregroundStyle(DS.Colors.textSecondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("field_test_court".localized)
        .accessibilityValue([left, right, legend].joined(separator: ", "))
    }
}
