import Foundation

/// The user's own face measured against the tracker. Only shapes listed in `ranges` are remapped;
/// every other shape passes through untouched.
public struct FaceProfile: Equatable, Sendable, Codable {
    /// Raw range of one blendshape: `rest` maps to 0 and `max` to 1, clamped.
    public struct Range: Equatable, Sendable, Codable {
        public var rest: Double
        public var max: Double

        public func apply(_ v: Double) -> Double { min(1, Swift.max(0, (v - rest) / (max - rest))) }
    }

    /// Which tops were measured rather than assumed to be 1.
    public struct Measured: Equatable, Sendable, Codable {
        public var eyesClosed: Bool
        public var eyesWide: Bool
    }

    /// Keyed by `BlendShape.rawValue`.
    public var ranges: [String: Range]
    public var measured: Measured
    public var createdAt: Date

    /// A range narrower than this can't be stretched to 0–1 without amplifying noise.
    static let minSpan = 0.05
    /// Ranges this close to 0–1 are left out, so those shapes stay exact passthroughs.
    private static let identityEpsilon = 0.005

    /// - Parameters:
    ///   - neutral: the relaxed face; every calibrated shape maps to 0 there.
    ///   - tops: the measured top of a range (eyes closed for `eyeBlink*`); 1 when absent.
    public init(neutral: BlendShapes, tops: [BlendShape: Double], measured: Measured, createdAt: Date) {
        var ranges: [String: Range] = [:]
        for shape in BlendShape.allCases where !shape.isGaze {
            let rest = neutral[shape]
            let top = tops[shape] ?? 1
            if top - rest < Self.minSpan { continue }
            if abs(rest) < Self.identityEpsilon && abs(top - 1) < Self.identityEpsilon { continue }
            ranges[shape.rawValue] = Range(rest: rest, max: top)
        }
        self.ranges = ranges
        self.measured = measured
        self.createdAt = createdAt
    }

    public func apply(_ shapes: BlendShapes) -> BlendShapes {
        var out = shapes
        for (name, range) in ranges where range.max > range.rest {
            guard let shape = BlendShape(rawValue: name) else { continue }
            out[shape] = range.apply(shapes[shape])
        }
        return out
    }
}
