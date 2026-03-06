import Vision
import Photos

/// Thread-safe actor for generating and comparing visual fingerprints
/// using Apple's Vision Neural Engine. Runs off the main thread.
actor SimilarityEngine {
    
    /// Generates a lightweight visual fingerprint without loading the 4K original.
    /// Uses a 256x256 thumbnail to save memory and leverage the Neural Engine.
    func generateFeaturePrint(for asset: PHAsset) async throws -> VNFeaturePrintObservation {
        let manager = PHImageManager.default()
        let options = PHImageRequestOptions()
        // Crucial: Grabs a small thumbnail, preventing multiple callbacks and memory spikes
        options.deliveryMode = .fastFormat
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        
        return try await withCheckedThrowingContinuation { continuation in
            // Guard: PHImageManager can fire the result handler more than once
            // when isSynchronous is false (degraded pass + final pass).
            // A checked continuation MUST only be resumed exactly once.
            var resumed = false
            
            manager.requestImage(for: asset, targetSize: CGSize(width: 256, height: 256), contentMode: .aspectFit, options: options) { image, info in
                
                guard !resumed else { return }
                
                // Skip degraded/placeholder deliveries — wait for the final one
                if let isDegraded = info?[PHImageResultIsDegradedKey] as? Bool, isDegraded {
                    return
                }
                
                resumed = true
                
                if let error = info?[PHImageErrorKey] as? Error {
                    continuation.resume(throwing: error)
                    return
                }
                
                guard let cgImage = image?.cgImage else {
                    continuation.resume(throwing: URLError(.cannotDecodeContentData))
                    return
                }
                
                let request = VNGenerateImageFeaturePrintRequest()
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                
                do {
                    try handler.perform([request])
                    if let observation = request.results?.first as? VNFeaturePrintObservation {
                        continuation.resume(returning: observation)
                    } else {
                        continuation.resume(throwing: URLError(.unknown))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
    
    /// Compares two fingerprints. 0.0 is an exact match. < 10.0 is a near-duplicate.
    func areVisuallySimilar(_ printA: VNFeaturePrintObservation, _ printB: VNFeaturePrintObservation) throws -> Bool {
        var distance: Float = 0
        try printA.computeDistance(&distance, to: printB)
        return distance < 10.0 // QA can tweak this threshold
    }
}
