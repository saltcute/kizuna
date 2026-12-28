import Testing

@testable import KizunaCore

struct BlendShapeTests {
    @Test func mirroringSwapsTheSides() {
        #expect(BlendShape.eyeBlinkLeft.mirrored == .eyeBlinkRight)
        #expect(BlendShape.eyeLookOutRight.mirrored == .eyeLookOutLeft)
        #expect(BlendShape.jawLeft.mirrored == .jawRight)
        #expect(BlendShape.jawOpen.mirrored == .jawOpen)
        #expect(BlendShape.allCases.allSatisfy { $0.mirrored.mirrored == $0 })
        #expect(BlendShape.allCases.filter { $0.mirrored != $0 }.count == 40)
    }
}
