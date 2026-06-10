// VNFeaturePrintObservation is immutable post-perform; `sending` enforces unique ownership across the actor boundary.
@preconcurrency import Vision
import Photos

/// Thread-safe actor for generating and comparing visual fingerprints
/// using Apple's Vision Neural Engine. Runs off the main thread.
actor SimilarityEngine {

    /// Generates a lightweight visual fingerprint without loading the 4K original.
    /// Uses a 256x256 thumbnail to save memory and leverage the Neural Engine.
    /// Swift 6: the observation is freshly created and never stored in actor state,
    /// so it is `sending` — ownership transfers to the (main-actor) caller.
    func generateFeaturePrint(for asset: PHAsset) async throws -> sending VNFeaturePrintObservation {
        // Cache read is handled by FeaturePrintMath in DuplicateScanner (Phase 3).
        // We still write through to cache here for future use.

        // Use AssetImageLoader for the image fetch — network allowed so similarity
        // comparisons work even for iCloud-optimised assets.
        guard let image = await AssetImageLoader.thumbnail(
            for: asset,
            targetSize: CGSize(width: 256, height: 256),
            allowNetwork: true
        ) else {
            throw URLError(.cannotDecodeContentData)
        }

        guard let cgImage = image.cgImage else {
            throw URLError(.cannotDecodeContentData)
        }

        let observation = try await Task.detached(priority: .userInitiated) {
            let request = VNGenerateImageFeaturePrintRequest()
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])
            guard let observation = request.results?.first as? VNFeaturePrintObservation else {
                throw URLError(.unknown)
            }
            return observation
        }.value

        // Write feature print data through to the cache for Phase 3 (DuplicateScanner).
        let cache = AnalysisCacheStore.shared
        let analysis = CachedAnalysis(
            modificationDate: asset.modificationDate,
            featurePrint: observation.data,
            featurePrintCount: observation.elementCount
        )
        await cache.upsert(analysis, key: asset.localIdentifier)

        return observation
    }
    
    /// Compares two fingerprints. 0.0 is an exact match. < 10.0 is a near-duplicate.
    func areVisuallySimilar(_ printA: VNFeaturePrintObservation, _ printB: VNFeaturePrintObservation) throws -> Bool {
        var distance: Float = 0
        try printA.computeDistance(&distance, to: printB)
        return distance < 10.0 // QA can tweak this threshold
    }

    /// Groups assets whose fingerprints are within the near-duplicate threshold.
    /// The O(N²) pairwise comparison runs on this actor — off the main thread —
    /// so the UI stays responsive during large-library scans.
    /// Swift 6: the prints are non-Sendable, so the caller transfers the whole
    /// array in via `sending` (it must not use the array afterwards).
    func findSimilarGroups(_ featurePrints: sending [(asset: PHAsset, print: VNFeaturePrintObservation)]) -> [[PHAsset]] {
        var matches: [[PHAsset]] = []
        var processedAssets = Set<String>()

        for i in 0..<featurePrints.count {
            let baseItem = featurePrints[i]
            let baseId = baseItem.asset.localIdentifier

            if processedAssets.contains(baseId) { continue }

            var currentMatchGroup: [PHAsset] = [baseItem.asset]
            processedAssets.insert(baseId)

            for j in (i + 1)..<featurePrints.count {
                let compareItem = featurePrints[j]
                let compareId = compareItem.asset.localIdentifier

                if processedAssets.contains(compareId) { continue }

                do {
                    if try areVisuallySimilar(baseItem.print, compareItem.print) {
                        currentMatchGroup.append(compareItem.asset)
                        processedAssets.insert(compareId)
                    }
                } catch {
                    print("Error computing distance: \(error)")
                }
            }

            if currentMatchGroup.count > 1 {
                matches.append(currentMatchGroup)
            }
        }

        return matches
    }
}
