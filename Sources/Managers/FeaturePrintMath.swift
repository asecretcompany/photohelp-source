import Accelerate

/// Pure utility for computing Euclidean distance between cached feature print vectors.
/// VNFeaturePrintObservation cannot be reconstructed from Data, so we store and compare
/// the raw Float32 vectors directly. The <10.0 threshold is the same as computeDistance.
enum FeaturePrintMath {

    /// Computes Euclidean distance between two Float32 vectors stored as Data.
    /// Returns Float.infinity for dimension mismatches or empty inputs.
    static func distance(_ a: Data, count aCount: Int, _ b: Data, count bCount: Int) -> Float {
        guard aCount == bCount, aCount > 0 else { return .infinity }
        guard a.count == aCount * MemoryLayout<Float>.size,
              b.count == bCount * MemoryLayout<Float>.size else { return .infinity }

        return a.withUnsafeBytes { aRaw in
            b.withUnsafeBytes { bRaw in
                let aFloats = aRaw.bindMemory(to: Float.self)
                let bFloats = bRaw.bindMemory(to: Float.self)

                // diff = a - b
                var diff = [Float](repeating: 0, count: aCount)
                vDSP_vsub(bFloats.baseAddress!, 1, aFloats.baseAddress!, 1, &diff, 1, vDSP_Length(aCount))

                // L2 norm of diff = sqrt(sum(diff^2))
                var sumOfSquares: Float = 0
                vDSP_svesq(diff, 1, &sumOfSquares, vDSP_Length(aCount))
                return sqrt(sumOfSquares)
            }
        }
    }

    /// Convenience overload accepting [Float] arrays.
    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var diff = [Float](repeating: 0, count: a.count)
        vDSP_vsub(b, 1, a, 1, &diff, 1, vDSP_Length(a.count))
        var sumOfSquares: Float = 0
        vDSP_svesq(diff, 1, &sumOfSquares, vDSP_Length(a.count))
        return sqrt(sumOfSquares)
    }
}
