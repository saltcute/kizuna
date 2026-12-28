import Foundation
import simd

/// The finger bones, in the order used everywhere: thumb to little finger, from the palm out.
public enum FingerBone: Int, CaseIterable, Sendable {
    case thumbProximal, thumbIntermediate, thumbDistal
    case indexProximal, indexIntermediate, indexDistal
    case middleProximal, middleIntermediate, middleDistal
    case ringProximal, ringIntermediate, ringDistal
    case littleProximal, littleIntermediate, littleDistal

    /// `ThumbProximal`: Unity's bone name without the side.
    var boneName: String { Self.names[rawValue] }
    private static let names = allCases.map { "\($0)".prefix(1).uppercased() + "\($0)".dropFirst() }
}

/// How a hand is held, relative to a T-pose: the arm sideways, palm down, thumb to the front.
public struct HandPose: Equatable, Sendable {
    /// From the T-pose in the user frame to wherever the hand was seen (a proper rotation).
    public var rotation: Mat3
    /// Each finger bone relative to the one before it, in `FingerBone` order.
    public var fingers: [Quat]
}

/// Bends of a hand, radians. Written for a left hand; a right hand is its mirror image.
struct HandBend: Equatable, Sendable {
    /// For the thumb: folding across the palm, bending, and moving below the palm.
    /// For a finger: bending at the knuckle, bending in the middle, and spreading toward the thumb.
    var thumb = Vec3(0.1, 0.25, 0.1)
    var fingers = [Vec3](repeating: Vec3(0.3, 0.45, 0), count: 4)

    static let rest = HandBend()

    /// The bones' rotations for a left hand.
    var leftFingers: [Quat] {
        let y = Vec3(0, 1, 0), z = Vec3(0, 0, 1)
        var out = [
            Quat(angle: thumb.x, axis: y) * Quat(angle: thumb.z, axis: HandModel.thumbSideways),
            Quat(angle: 0.6 * thumb.y, axis: HandModel.thumbHinge),
            Quat(angle: thumb.y, axis: HandModel.thumbHinge),
        ]
        for f in fingers {
            out.append(Quat(angle: -f.z, axis: y) * Quat(angle: -f.x, axis: z))
            out.append(Quat(angle: -f.y, axis: z))
            // The last joint can't be bent on its own.
            out.append(Quat(angle: -0.66 * f.y, axis: z))
        }
        return out
    }
}

/// An average left hand in a T-pose: x = along the arm, y = up (the back of the hand), z = toward the
/// thumb. Lengths are in palms, from the wrist to the middle knuckle, so the hand's size drops out.
enum HandModel {
    static let thumbAlong = simd_normalize(Vec3(0.72, -0.2, 0.66))
    /// Bends the thumb across the palm.
    static let thumbHinge = simd_normalize(simd_cross(thumbAlong, simd_normalize(Vec3(0.5, -0.35, -0.79))))
    /// Moves it down, out of the palm's plane.
    static let thumbSideways = simd_normalize(simd_cross(thumbAlong, Vec3(0, -1, 0)))

    /// Where each finger starts, its direction and the lengths of its bones.
    private static let digits: [(start: Vec3, along: Vec3, lengths: [Double])] = [
        (Vec3(0.25, -0.08, 0.24), thumbAlong, [0.46, 0.36, 0.28]),
        (Vec3(0.97, 0, 0.27), Vec3(1, 0, 0), [0.44, 0.27, 0.21]),
        (Vec3(1, 0, 0.02), Vec3(1, 0, 0), [0.49, 0.31, 0.22]),
        (Vec3(0.93, 0, -0.2), Vec3(1, 0, 0), [0.45, 0.29, 0.22]),
        (Vec3(0.84, 0, -0.4), Vec3(1, 0, 0), [0.35, 0.21, 0.2]),
    ]

    /// The 21 points Vision reports: the wrist, then each finger's joints from the palm out.
    static func points(_ bend: HandBend) -> [Vec3] {
        let rotations = bend.leftFingers
        var out = [Vec3.zero]
        out.reserveCapacity(21)
        for (d, digit) in digits.enumerated() {
            var p = digit.start, q = Quat.identity
            out.append(p)
            for (i, length) in digit.lengths.enumerated() {
                q *= rotations[d * 3 + i]
                p += q.act(digit.along) * length
                out.append(p)
            }
        }
        return out
    }
}

/// Works out how a hand is held from where its joints are in a flat picture, by bending the model
/// until it fits. The bends' limits and the direction of the forearm settle most of what a flat
/// picture leaves open: whether a finger points toward the camera or away from it.
struct HandFitter: Sendable {
    struct Point: Sendable {
        /// Picture axes with square units: x = right, y = up.
        var position: SIMD2<Double>
        /// 0 = not seen.
        var confidence: Double
    }

    struct Fit: Sendable {
        var pose: HandPose
        /// Mean distance between the picture and the model, in palms.
        var error: Double
    }

    private struct State {
        var rotation: Quat
        var shift: SIMD2<Double>
        var scale: Double
        var bend = HandBend.rest

        /// Rotation (3), shift (2), size (1), then three bends for each digit.
        static let count = 21

        func moved(_ d: [Double]) -> State {
            var s = self
            let w = Vec3(d[0], d[1], d[2]), angle = simd_length(w)
            if angle > 1e-12 { s.rotation = (Quat(angle: angle, axis: w / angle) * rotation).normalized }
            s.shift += SIMD2(d[3], d[4])
            s.scale *= exp(max(-1, min(1, d[5])))
            s.bend.thumb += Vec3(d[6], d[7], d[8])
            for f in 0..<4 { s.bend.fingers[f] += Vec3(d[9 + 3 * f], d[10 + 3 * f], d[11 + 3 * f]) }
            return s
        }
    }

    /// The last fit, to go on from.
    private var last: State?

    /// - Parameters:
    ///   - points: the 21 joints in `HandModel.points` order.
    ///   - isLeft: whether it looks like a left hand in this picture.
    ///   - forearm: the direction from elbow to wrist (x = right, y = up, z = toward the camera), if known.
    /// - Returns: The pose in the picture's axes, or nil if it doesn't look like a hand.
    mutating func fit(_ points: [Point], isLeft: Bool, forearm: Vec3?) -> Fit? {
        guard points.count == 21, points.filter({ $0.confidence > 0 }).count >= 12, points[0].confidence > 0 else {
            last = nil
            return nil
        }
        // Everything is worked out for a left hand; a right one is mirrored first and back afterwards.
        let side = isLeft ? 1.0 : -1.0
        let flat = points.map { Point(position: SIMD2($0.position.x * side, $0.position.y), confidence: $0.confidence) }
        let arm = forearm.map { simd_normalize(Vec3($0.x * side, $0.y, $0.z)) }

        // Any bone looks at most as long as it is, so the longest-looking one tells the size.
        let model = HandModel.points(.rest)
        var size = 0.0
        for (a, b) in Self.rigid where flat[a].confidence > 0 && flat[b].confidence > 0 {
            size = max(size, simd_length(flat[a].position - flat[b].position) / simd_length(model[a] - model[b]))
        }
        guard size > 1e-6 else { return nil }

        var best: (state: State, cost: Double)?
        func attempt(_ start: State, _ steps: Int) {
            let r = Self.solve(start, flat, unit: size, arm, steps: steps)
            if r.cost < best?.cost ?? .infinity { best = r }
        }
        if let last {
            attempt(last, 6)
            // The same picture also fits a hand tilted the other way. Don't get stuck there.
            var other = last
            other.rotation = Self.tiltedOtherWay(last.rotation)
            attempt(other, 6)
        }
        if best.map({ $0.cost > 0.25 }) ?? true {
            for start in Self.starts(flat, model, size) { attempt(start, 12) }
        }
        guard let best else { return nil }
        let placed = HandModel.points(best.state.bend).map { best.state.rotation.act($0) * best.state.scale }
        var error = 0.0, weight = 0.0
        for (p, q) in zip(flat, placed) where p.confidence > 0 {
            error += simd_length(SIMD2(q.x, q.y) + best.state.shift - p.position) / size
            weight += 1
        }
        error /= weight
        guard error < 0.25 else {
            last = nil
            return nil
        }
        last = best.state
        let left = HandPose(rotation: Mat3(best.state.rotation), fingers: best.state.bend.leftFingers)
        return Fit(pose: isLeft ? left : left.mirrored(Mat3(diagonal: Vec3(-1, 1, 1))), error: error)
    }

    /// Pairs of joints whose distance doesn't depend on any bend.
    private static let rigid = [(0, 5), (0, 9), (0, 13), (0, 17), (5, 17), (5, 6), (9, 10), (13, 14), (17, 18), (6, 7), (10, 11)]

    /// Reflects where the hand points in depth, keeping its picture about the same.
    private static func tiltedOtherWay(_ q: Quat) -> Quat {
        let m = Mat3(q), s = Mat3(diagonal: Vec3(1, 1, -1))
        // Reflecting the room and the hand's back keeps it a left hand, seen from the same side.
        return Quat(s * m * Mat3(diagonal: Vec3(1, -1, 1))).normalized
    }

    private static func starts(_ flat: [Point], _ model: [Vec3], _ size: Double) -> [State] {
        let knuckle = [9, 5, 13, 17].first { flat[$0].confidence > 0 } ?? 9
        let d = flat[knuckle].position - flat[0].position
        let inPlane = atan2(d.y, d.x)
        var out: [State] = []
        for roll in [90.0, -90, 0, 180] {
            for tilt in [35.0, -35] {
                let q = Quat(angle: inPlane, axis: Vec3(0, 0, 1)) * Quat(angle: tilt * degreesToRadians, axis: Vec3(0, 1, 0))
                    * Quat(angle: roll * degreesToRadians, axis: Vec3(1, 0, 0))
                out.append(State(rotation: q, shift: flat[0].position, scale: size))
            }
        }
        return out
    }

    /// What should be zero: the distances in the picture, and how unlikely the pose is.
    private static func residuals(_ s: State, _ flat: [Point], _ unit: Double, _ arm: Vec3?) -> [Double] {
        var out: [Double] = []
        out.reserveCapacity(80)
        for (p, m) in zip(flat, HandModel.points(s.bend)) {
            guard p.confidence > 0 else {
                out.append(0); out.append(0)
                continue
            }
            let q = s.rotation.act(m) * s.scale
            let w = min(1, 0.3 + p.confidence) / unit
            out.append((q.x + s.shift.x - p.position.x) * w)
            out.append((q.y + s.shift.y - p.position.y) * w)
        }
        func limit(_ v: Double, _ low: Double, _ high: Double) { out.append(v < low ? v - low : v > high ? v - high : 0) }
        let rest = HandBend.rest
        for (b, r, low, high) in [(s.bend.thumb, rest.thumb, Vec3(-0.5, -0.2, -0.5), Vec3(0.9, 1.3, 0.8))]
            + s.bend.fingers.map({ ($0, rest.fingers[0], Vec3(-0.35, 0, -0.35), Vec3(1.6, 1.9, 0.35)) })
        {
            out.append((b.x - r.x) * 0.03)
            out.append((b.y - r.y) * 0.03)
            out.append((b.z - r.z) * 0.15)
            limit(b.x, low.x, high.x)
            limit(b.y, low.y, high.y)
            limit(b.z, low.z, high.z)
        }
        // Neighbouring fingers mostly bend together.
        for f in 0..<3 { out.append((s.bend.fingers[f].x - s.bend.fingers[f + 1].x) * 0.03) }
        out.append(log(s.scale / unit) * 0.3)
        if let arm {
            let off = s.rotation.act(Vec3(1, 0, 0)) - arm
            for i in 0..<3 { out.append(off[i] * 0.08) }
        }
        return out
    }

    /// Levenberg–Marquardt with a numeric derivative.
    private static func solve(
        _ start: State, _ flat: [Point], unit: Double, _ arm: Vec3?, steps: Int
    ) -> (state: State, cost: Double) {
        let n = State.count
        var state = start
        var r = residuals(state, flat, unit, arm)
        var cost = r.reduce(0) { $0 + $1 * $1 }
        var damping = 1e-2
        for _ in 0..<steps {
            var columns: [[Double]] = []
            for i in 0..<n {
                var d = [Double](repeating: 0, count: n)
                let h = i == 3 || i == 4 ? 1e-4 * unit : 1e-4
                d[i] = h
                let moved = residuals(state.moved(d), flat, unit, arm)
                columns.append(zip(moved, r).map { ($0 - $1) / h })
            }
            // The shift is in picture units; everything else is about 1.
            for i in 3...4 { columns[i] = columns[i].map { $0 * unit } }
            var a = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
            var b = [Double](repeating: 0, count: n)
            for i in 0..<n {
                for j in 0...i {
                    var sum = 0.0
                    for k in r.indices { sum += columns[i][k] * columns[j][k] }
                    a[i][j] = sum
                }
                for k in r.indices { b[i] -= columns[i][k] * r[k] }
            }
            var improved = false
            for _ in 0..<4 {
                guard var d = cholesky(a, b, damping) else {
                    damping *= 10
                    continue
                }
                d[3] *= unit
                d[4] *= unit
                let next = state.moved(d)
                let nextR = residuals(next, flat, unit, arm)
                let nextCost = nextR.reduce(0) { $0 + $1 * $1 }
                if nextCost < cost {
                    improved = cost - nextCost > 1e-6
                    (state, r, cost) = (next, nextR, nextCost)
                    damping = max(damping / 5, 1e-6)
                    break
                }
                damping *= 6
            }
            if !improved { break }
        }
        return (state, cost)
    }

    /// Solves (a + damping) x = b for the lower half of a symmetric `a`.
    private static func cholesky(_ a: [[Double]], _ b: [Double], _ damping: Double) -> [Double]? {
        let n = b.count
        var l = a, x = b
        for i in 0..<n {
            for j in 0...i {
                var sum = a[i][j] + (i == j ? damping * (a[i][i] + 1e-3) : 0)
                for k in 0..<j { sum -= l[i][k] * l[j][k] }
                if i == j {
                    guard sum > 1e-14 else { return nil }
                    l[i][i] = sqrt(sum)
                } else {
                    l[i][j] = sum / l[j][j]
                }
            }
            for k in 0..<i { x[i] -= l[i][k] * x[k] }
            x[i] /= l[i][i]
        }
        for i in stride(from: n - 1, through: 0, by: -1) {
            for k in i + 1..<n { x[i] -= l[k][i] * x[k] }
            x[i] /= l[i][i]
        }
        return x
    }
}

extension HandPose {
    /// The other hand in a mirrored picture. `sideways` reflects the frame that `rotation` leads to.
    func mirrored(_ sideways: Mat3) -> HandPose {
        HandPose(rotation: sideways * rotation * Mat3(diagonal: Vec3(-1, 1, 1)), fingers: fingers.map(\.mirrored))
    }
}
