import CoreGraphics

/// Pure eye-closed detection math extracted from QualityEngine.
/// No Vision/Photos import — fully testable without simulator.
enum EyeMath {
    static func isEyeClosed(points: [CGPoint], threshold: Float = 0.2) -> Bool {
        guard points.count >= 6 else { return false }
        let v1 = distance(points[1], points[5])
        let v2 = distance(points[2], points[4])
        let h  = distance(points[0], points[3])
        guard h > 0 else { return false }
        let ear = (v1 + v2) / (2.0 * h)
        return Float(ear) < threshold
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        sqrt(pow(a.x - b.x, 2) + pow(a.y - b.y, 2))
    }
}
