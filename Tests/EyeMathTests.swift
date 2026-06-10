import Testing
import CoreGraphics
@testable import PhotoHelp

struct EyeMathTests {
    // Points forming a clearly open eye (tall, wide)
    private let openEye: [CGPoint] = [
        CGPoint(x: 0, y: 0),      // p0 outer corner
        CGPoint(x: 0.2, y: 0.4),  // p1
        CGPoint(x: 0.6, y: 0.4),  // p2
        CGPoint(x: 1, y: 0),      // p3 inner corner
        CGPoint(x: 0.6, y: -0.4), // p4
        CGPoint(x: 0.2, y: -0.4)  // p5
    ]
    // Points forming a closed eye (flat, thin)
    private let closedEye: [CGPoint] = [
        CGPoint(x: 0, y: 0),
        CGPoint(x: 0.2, y: 0.02),
        CGPoint(x: 0.6, y: 0.02),
        CGPoint(x: 1, y: 0),
        CGPoint(x: 0.6, y: -0.02),
        CGPoint(x: 0.2, y: -0.02)
    ]

    @Test func openEyeIsNotClosed() {
        #expect(!EyeMath.isEyeClosed(points: openEye))
    }

    @Test func closedEyeIsDetected() {
        #expect(EyeMath.isEyeClosed(points: closedEye))
    }

    @Test func tooFewPointsReturnsFalse() {
        #expect(!EyeMath.isEyeClosed(points: [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0)]))
    }

    @Test func emptyPointsReturnsFalse() {
        #expect(!EyeMath.isEyeClosed(points: []))
    }

    @Test func distanceBetweenSamePointIsZero() {
        #expect(EyeMath.distance(CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 1)) == 0)
    }

    @Test func distancePythagorean() {
        let d = EyeMath.distance(CGPoint(x: 0, y: 0), CGPoint(x: 3, y: 4))
        #expect(abs(d - 5.0) < 0.0001)
    }
}
