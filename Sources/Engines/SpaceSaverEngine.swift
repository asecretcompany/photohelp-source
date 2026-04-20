import Photos

/// Thread-safe actor for finding the largest videos without downloading from iCloud.
/// Uses PHAssetResource KVC metadata to avoid triggering iCloud downloads.
actor SpaceSaverEngine {
    struct SizedAsset: Identifiable {
        let id: String
        let asset: PHAsset
        let sizeInBytes: Int64
    }
    
    private let ignoredStore = IgnoredAssetsStore.shared
    
    /// Finds the largest videos by actual byte size (via KVC metadata — no iCloud downloads).
    func findTopSpaceHogs(limit: Int = 10) async -> [SizedAsset] {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        
        let videos = PHAsset.fetchAssets(with: fetchOptions)
        
        // Gather all video assets and their sizes.
        // PHAssetResource KVC "fileSize" is fast (local metadata, no iCloud download)
        // so serial access on the actor is safe and avoids thread-safety issues
        // that cause nil returns on subsequent concurrent calls.
        var sized: [SizedAsset] = []
        for i in 0..<videos.count {
            let asset = videos.object(at: i)
            let resources = PHAssetResource.assetResources(for: asset)
            let totalBytes = resources.reduce(into: Int64(0)) { total, resource in
                if let size = resource.value(forKey: "fileSize") as? Int64 {
                    total += size
                }
            }
            if totalBytes > 0 {
                sized.append(SizedAsset(id: asset.localIdentifier, asset: asset, sizeInBytes: totalBytes))
            }
            
            // Yield periodically to keep UI responsive
            if i % 20 == 0 {
                await Task.yield()
            }
        }
        
        sized.sort { $0.sizeInBytes > $1.sizeInBytes }
        
        // Filter out ignored items BEFORE taking the limit so ignored videos
        // don't eat into the visible result count
        let filtered = sized.filter { item in
            !ignoredStore.isGroupIgnored([item.asset.localIdentifier], context: .spaceHogs)
        }
        return Array(filtered.prefix(limit))
    }
    
    func ignoreSpaceHog(_ asset: PHAsset) {
        ignoredStore.ignoreGroup([asset.localIdentifier], context: .spaceHogs)
    }
    
    var ignoredSpaceHogCount: Int {
        ignoredStore.ignoredCount(for: .spaceHogs)
    }
    
    func clearIgnoredSpaceHogs() {
        ignoredStore.clearAll(for: .spaceHogs)
    }
}
