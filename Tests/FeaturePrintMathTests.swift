import Testing
import Foundation
@testable import PhotoHelp

struct FeaturePrintMathTests {
    @Test func identicalVectorsHaveZeroDistance() {
        let v: [Float] = [1, 2, 3, 4]
        #expect(FeaturePrintMath.distance(v, v) < 0.0001)
    }

    @Test func knownDistanceIsCorrect() {
        // distance([0,0,0], [3,4,0]) = 5
        let a: [Float] = [0, 0, 0]
        let b: [Float] = [3, 4, 0]
        #expect(abs(FeaturePrintMath.distance(a, b) - 5.0) < 0.001)
    }

    @Test func dimensionMismatchReturnsInfinity() {
        let a: [Float] = [1, 2, 3]
        let b: [Float] = [1, 2]
        #expect(FeaturePrintMath.distance(a, b) == .infinity)
    }

    @Test func emptyVectorsReturnInfinity() {
        #expect(FeaturePrintMath.distance([], []) == .infinity)
    }

    @Test func dataOverloadMatchesArrayOverload() {
        let v: [Float] = [1.0, 2.0, 3.0, 4.0]
        let data = v.withUnsafeBufferPointer { Data(buffer: $0) }
        let fromData = FeaturePrintMath.distance(data, count: v.count, data, count: v.count)
        let fromArray = FeaturePrintMath.distance(v, v)
        #expect(abs(fromData - fromArray) < 0.0001)
    }
}
