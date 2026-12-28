import CoreVideo
import simd

/// The TrueDepth camera's distances, which cover the same view as the picture.
public struct DepthPicture {
    /// 32-bit float, metres.
    public var map: CVPixelBuffer
    /// The picture's focal length as a share of its width (as delivered, on its side).
    public var focal: Double

    public init(map: CVPixelBuffer, focal: Double) {
        self.map = map
        self.focal = focal
    }

    /// The middle one of the distances around a point (0–1 from the top left, as delivered).
    func distance(at p: SIMD2<Double>) -> Double? {
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32,
            let base = CVPixelBufferGetBaseAddress(map), p.x.isFinite, p.y.isFinite
        else { return nil }
        let width = CVPixelBufferGetWidth(map), height = CVPixelBufferGetHeight(map), stride = CVPixelBufferGetBytesPerRow(map)
        let x = Int(p.x * Double(width)), y = Int(p.y * Double(height)), reach = max(2, width / 100)
        var found: [Float] = []
        for row in y - reach...y + reach where row >= 0 && row < height {
            let line = (base + row * stride).assumingMemoryBound(to: Float32.self)
            for column in x - reach...x + reach where column >= 0 && column < width {
                let d = line[column]
                if d.isFinite && d > 0.15 && d < 3 { found.append(d) }
            }
        }
        guard found.count > 2 * reach * reach else { return nil }
        found.sort()
        return Double(found[found.count / 2])
    }
}
