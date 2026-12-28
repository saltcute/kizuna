import Foundation
import simd

/// Samples from the last `length` seconds.
struct SlidingWindow<Value: Sendable>: Sendable {
    var length: TimeInterval
    private(set) var samples: [(t: TimeInterval, value: Value)] = []

    init(length: TimeInterval) { self.length = length }

    mutating func push(_ t: TimeInterval, _ value: Value) {
        samples.append((t, value))
        let firstKept = samples.firstIndex { $0.t >= t - length } ?? samples.count - 1
        samples.removeFirst(firstKept)
    }

    mutating func reset() { samples.removeAll(keepingCapacity: true) }

    /// Holds at least ~90% of its span and three samples.
    var isFull: Bool {
        guard samples.count >= 3 else { return false }
        return samples.last!.t - samples.first!.t >= length * 0.9
    }
}

/// Head poses over a short window: how still they were, and their mean.
struct StillnessWindow: Sendable {
    private var window: SlidingWindow<(position: Vec3, rotation: Quat)>

    init(length: TimeInterval) { window = .init(length: length) }

    mutating func push(_ t: TimeInterval, position: Vec3, rotation: Quat) {
        window.push(t, (position, rotation))
    }

    mutating func reset() { window.reset() }
    var isFull: Bool { window.isFull }

    var meanPosition: Vec3 {
        window.samples.reduce(Vec3.zero) { $0 + $1.value.position } / Double(max(1, window.samples.count))
    }

    /// Good for orientations close together, which a still head's are.
    var meanRotation: Quat {
        guard let first = window.samples.first?.value.rotation.vector else { return .identity }
        let sum = window.samples.reduce(SIMD4<Double>.zero) {
            let v = $1.value.rotation.vector
            return $0 + (simd_dot(v, first) < 0 ? -v : v)
        }
        return Quat(vector: simd_normalize(sum))
    }

    /// RMS distance from the mean, metres. Infinite until there are samples.
    var spread: Double {
        guard !window.samples.isEmpty else { return .infinity }
        let m = meanPosition
        let sum = window.samples.reduce(0) { $0 + simd_length_squared($1.value.position - m) }
        return (sum / Double(window.samples.count)).squareRoot()
    }
}

/// Blendshapes over a hold: their mean, and the largest deviation of any one shape.
struct BlendShapeWindow: Sendable {
    private var window: SlidingWindow<BlendShapes>

    init(length: TimeInterval) { window = .init(length: length) }

    mutating func push(_ t: TimeInterval, _ shapes: BlendShapes) { window.push(t, shapes) }
    mutating func reset() { window.reset() }
    var isFull: Bool { window.isFull }

    var mean: BlendShapes {
        var out = BlendShapes()
        let n = Double(max(1, window.samples.count))
        for i in out.values.indices { out[index: i] = window.samples.reduce(0) { $0 + $1.value[index: i] } / n }
        return out
    }

    /// Largest standard deviation over `shapes`. Infinite until there are samples.
    func spread(of shapes: [BlendShape]) -> Double {
        guard !window.samples.isEmpty else { return .infinity }
        let n = Double(window.samples.count)
        return shapes.map { shape in
            let i = shape.index
            let m = window.samples.reduce(0) { $0 + $1.value[index: i] } / n
            return (window.samples.reduce(0) { $0 + pow($1.value[index: i] - m, 2) } / n).squareRoot()
        }.max() ?? 0
    }
}
