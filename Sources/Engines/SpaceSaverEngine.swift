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
    
    /// Finds all space hog videos progressively. Calls onUpdate at key checkpoints
    /// (after 200, then every 500, then at completion).
    func findSpaceHogsProgressively(
        onUpdate: @escaping @Sendable ([SizedAsset], Int, Int) -> Void
    ) async -> [SizedAsset] {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        
        let videos = PHAsset.fetchAssets(with: fetchOptions)
        let totalCount = videos.count
        
        guard totalCount > 0 else {
            onUpdate([], 0, 0)
            return []
        }
        
        var sized: [SizedAsset] = []
        
        for i in 0..<totalCount {
            guard !Task.isCancelled else { break }
            
            let asset = videos.object(at: i)
            
            // Skip ignored
            if ignoredStore.isGroupIgnored([asset.localIdentifier], context: .spaceHogs) {
                continue
            }
            
            let resources = PHAssetResource.assetResources(for: asset)
            let totalBytes = resources.reduce(into: Int64(0)) { total, resource in
                if let size = resource.value(forKey: "fileSize") as? Int64 {
                    total += size
                }
            }
            if totalBytes > 0 {
                sized.append(SizedAsset(id: asset.localIdentifier, asset: asset, sizeInBytes: totalBytes))
            }
            
            // Send update at key checkpoints
            let scanned = i + 1
            if scanned == min(200, totalCount) || scanned % 500 == 0 || scanned == totalCount {
                // Sort by size descending before sending
                let sorted = sized.sorted { $0.sizeInBytes > $1.sizeInBytes }
                onUpdate(sorted, scanned, totalCount)
            }
            
            // Yield periodically to keep UI responsive
            if i % 20 == 0 {
                await Task.yield()
            }
        }
        
        let final = sized.sorted { $0.sizeInBytes > $1.sizeInBytes }
        return final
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
