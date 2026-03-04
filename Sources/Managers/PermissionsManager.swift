import Foundation
import Photos

@MainActor
class PermissionsManager: ObservableObject {
    @Published var photoLibraryAuthorizationStatus: PHAuthorizationStatus = .notDetermined
    
    init() {
        self.photoLibraryAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }
    
    /// Full access granted — the app can see the entire photo library
    var isPhotoLibraryAuthorized: Bool {
        return photoLibraryAuthorizationStatus == .authorized
    }
    
    /// The user gave us access to only a subset of photos.
    /// We should gently guide them to Settings to grant full access.
    var isLimitedAccess: Bool {
        return photoLibraryAuthorizationStatus == .limited
    }
    
    /// Whether we have at least some level of access (full or limited)
    var hasAnyPhotoAccess: Bool {
        return isPhotoLibraryAuthorized || isLimitedAccess
    }
    
    func requestPhotoLibraryAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        self.photoLibraryAuthorizationStatus = status
    }
    
    /// Re-reads the current authorization status (e.g. after returning from iOS Settings)
    func refreshStatus() {
        photoLibraryAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }
    
    /// Human-readable label for the current status
    var statusLabel: String {
        switch photoLibraryAuthorizationStatus {
        case .authorized:   return "Full Access"
        case .limited:      return "Limited Access"
        case .denied:       return "Access Denied"
        case .restricted:   return "Restricted"
        case .notDetermined: return "Not Set Up"
        @unknown default:   return "Unknown"
        }
    }
    
    /// Short explanation of what the current status means
    var statusDetail: String {
        switch photoLibraryAuthorizationStatus {
        case .authorized:
            return "PhotoHelp can see your entire photo library."
        case .limited:
            return "You've shared only some photos. Grant full access for best results."
        case .denied:
            return "Photo access was denied. Tap below to open Settings."
        case .restricted:
            return "Photo access is restricted by a device policy."
        case .notDetermined:
            return "You haven't granted photo access yet."
        @unknown default:
            return "Tap below to manage photo access."
        }
    }
}
