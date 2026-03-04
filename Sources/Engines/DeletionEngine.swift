import Foundation
import Photos

@MainActor
class DeletionEngine {
    
    /// Requests deletion of assets. Returns true if the user authorized it, false if they cancelled.
    static func deleteAssetsSafely(assetsToDelete: [PHAsset]) async -> Bool {
        guard !assetsToDelete.isEmpty else { return false }
        
        do {
            try await PHPhotoLibrary.shared().performChanges {
                // This triggers the native iOS warning: "Allow 'PhotoHelp' to delete X photos?"
                // Deletions automatically route to the iOS "Recently Deleted" album natively.
                PHAssetChangeRequest.deleteAssets(assetsToDelete as NSArray)
            }
            return true
        } catch {
            // User hit "Cancel" on the iOS prompt, or another error occurred.
            print("Deletion cancelled or failed: \(error.localizedDescription)")
            return false
        }
    }
}
