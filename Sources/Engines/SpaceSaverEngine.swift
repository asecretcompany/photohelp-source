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
    
    /// Finds the largest videos concurrently without downloading them.
    /// Checks the top 50 longest videos (duration as a fast proxy) and returns
    /// the actual top N by byte size.
    func findTopSpaceHogs(limit: Int = 10) async -> [SizedAsset] {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        // Sort by duration as a fast proxy so we only analyze the longest videos
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "duration", ascending: false)]
        
        let videos = PHAsset.fetchAssets(with: fetchOptions)
        
        // Only check the top 50 longest videos to save CPU cycles
        let maxToCheck = min(videos.count, 50)
        var topVideos: [PHAsset] = []
        for i in 0..<maxToCheck { topVideos.append(videos.object(at: i)) }
        
        return await withTaskGroup(of: SizedAsset?.self) { group in
            let maxConcurrent = 4
            for i in 0..<min(maxConcurrent, topVideos.count) {
                let asset = topVideos[i]
                group.addTask {
                    let resources = PHAssetResource.assetResources(for: asset)
                    // KVC "fileSize" safely gets the byte size without triggering an iCloud download
                    let totalBytes = resources.reduce(into: Int64(0)) { total, resource in
                        if let size = resource.value(forKey: "fileSize") as? Int64 {
                            total += size
                        }
                    }
                    return totalBytes > 0 ? SizedAsset(id: asset.localIdentifier, asset: asset, sizeInBytes: totalBytes) : nil
                }
            }
            
            var results: [SizedAsset] = []
            var index = maxConcurrent
            for await sizedAsset in group {
                if let sizedAsset = sizedAsset { results.append(sizedAsset) }
                
                // Keep the UI tick fluid
                await Task.yield()
                
                if index < topVideos.count {
                    let nextAsset = topVideos[index]
                    group.addTask {
                        let resources = PHAssetResource.assetResources(for: nextAsset)
                        let totalBytes = resources.reduce(into: Int64(0)) { total, resource in
                            if let size = resource.value(forKey: "fileSize") as? Int64 {
                                total += size
                            }
                        }
                        return totalBytes > 0 ? SizedAsset(id: nextAsset.localIdentifier, asset: nextAsset, sizeInBytes: totalBytes) : nil
                    }
                    index += 1
                }
            }
            
            results.sort { $0.sizeInBytes > $1.sizeInBytes }
            
            // Filter out ignored groups (each space hog is a single-asset "group")
            let filtered = Array(results.prefix(limit)).filter { item in
                !ignoredStore.isGroupIgnored([item.asset.localIdentifier], context: .spaceHogs)
            }
            return filtered
        }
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
