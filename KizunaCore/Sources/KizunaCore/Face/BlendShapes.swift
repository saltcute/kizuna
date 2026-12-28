/// ARKit's 52 face blendshapes, the "Perfect Sync" set. Raw values are the ARKit property names
/// (`eyeBlinkLeft`), which are not ARKit's own string constants (`eyeBlink_L`).
public enum BlendShape: String, CaseIterable, Codable, Sendable {
    case eyeBlinkLeft, eyeLookDownLeft, eyeLookInLeft, eyeLookOutLeft, eyeLookUpLeft, eyeSquintLeft, eyeWideLeft
    case eyeBlinkRight, eyeLookDownRight, eyeLookInRight, eyeLookOutRight, eyeLookUpRight, eyeSquintRight, eyeWideRight
    case jawForward, jawRight, jawLeft, jawOpen
    case mouthClose, mouthFunnel, mouthPucker, mouthLeft, mouthRight
    case mouthSmileLeft, mouthSmileRight, mouthFrownLeft, mouthFrownRight
    case mouthDimpleLeft, mouthDimpleRight, mouthStretchLeft, mouthStretchRight
    case mouthRollLower, mouthRollUpper, mouthShrugLower, mouthShrugUpper
    case mouthPressLeft, mouthPressRight, mouthLowerDownLeft, mouthLowerDownRight
    case mouthUpperUpLeft, mouthUpperUpRight
    case browDownLeft, browDownRight, browInnerUp, browOuterUpLeft, browOuterUpRight
    case cheekPuff, cheekSquintLeft, cheekSquintRight
    case noseSneerLeft, noseSneerRight
    case tongueOut

    /// Position in `allCases`, precomputed because it is used 52 times per frame.
    public var index: Int { Self.indices[self]! }
    private static let indices = Dictionary(uniqueKeysWithValues: allCases.enumerated().map { ($1, $0) })

    /// `EyeBlinkLeft`: the VTube Studio wire name and the usual VRM Perfect Sync clip name.
    public var pascalName: String { Self.pascalNames[index] }
    private static let pascalNames = allCases.map { $0.rawValue.prefix(1).uppercased() + $0.rawValue.dropFirst() }

    /// Gaze comes in opposing pairs (in/out, up/down) and moves with the eye rotations. Subtracting
    /// a rest value from one side would only add a dead zone, so calibration leaves gaze alone.
    public var isGaze: Bool { rawValue.hasPrefix("eyeLook") }

    /// The same movement on the other side of the face; itself for shapes without a side.
    public var mirrored: BlendShape { Self.mirroredShapes[index] }
    private static let mirroredShapes = allCases.map { shape in
        let name = shape.rawValue
        if name.hasSuffix("Left") { return BlendShape(rawValue: name.dropLast(4) + "Right")! }
        if name.hasSuffix("Right") { return BlendShape(rawValue: name.dropLast(5) + "Left")! }
        return shape
    }
}

/// A value for each of the 52 blendshapes, normally 0–1.
public struct BlendShapes: Equatable, Sendable {
    /// In `BlendShape.allCases` order.
    public private(set) var values = [Double](repeating: 0, count: BlendShape.allCases.count)

    public init() {}

    public init(_ values: [BlendShape: Double]) {
        for (shape, value) in values { self[shape] = value }
    }

    public subscript(shape: BlendShape) -> Double {
        get { values[shape.index] }
        set { values[shape.index] = newValue }
    }

    subscript(index index: Int) -> Double {
        get { values[index] }
        set { values[index] = newValue }
    }
}
