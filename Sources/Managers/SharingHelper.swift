import SwiftUI
import Photos
import UIKit

/// Presents the native iOS share sheet for selected PHAssets.
/// iOS natively populates this with iMessage threads, Shared Albums, and AirDrop.
struct SharingHelper {
    
    /// Loads image data from PHAssets, then presents the native share sheet.
    static func shareAssets(_ assets: [PHAsset]) async {
        var shareItems: [UIImage] = []
        
        for asset in assets {
            if let image = await loadImage(for: asset) {
                shareItems.append(image)
            }
        }
        
        guard !shareItems.isEmpty else { return }
        
        await MainActor.run {
            let activityVC = UIActivityViewController(
                activityItems: shareItems,
                applicationActivities: nil
            )
            
            // Handle iPad popover presentation
            if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
               let rootVC = windowScene.windows.first?.rootViewController {
                
                // iPad requires a source for the popover
                if let popover = activityVC.popoverPresentationController {
                    popover.sourceView = rootVC.view
                    popover.sourceRect = CGRect(
                        x: rootVC.view.bounds.midX,
                        y: rootVC.view.bounds.midY,
                        width: 0,
                        height: 0
                    )
                }
                
                rootVC.present(activityVC, animated: true)
            }
        }
    }
    
    private static func loadImage(for asset: PHAsset) async -> UIImage? {
        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false
            
            let targetSize = CGSize(width: asset.pixelWidth, height: asset.pixelHeight)
            
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFit,
                options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}
