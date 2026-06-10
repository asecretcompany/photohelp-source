import Foundation
import Photos
import GoogleSignIn
import UIKit
import UniformTypeIdentifiers

/// Handles bidirectional photo transfers between Apple Photos and Google Photos.
/// Google Photos API strictly prohibits deletion — transfers are always copies.
///
/// Auth architecture:
/// - Upload (Apple → Google): Requires Google Sign-In with `photoslibrary.appendonly` scope.
///   Sign-in is triggered lazily on first upload attempt, not during onboarding.
/// - Download (Google → Apple via Picker API): Uses deep-link routing to the native Google
///   Photos app (or Safari fallback). Requires `photospicker.mediaitems.readonly` scope.
/// - Download (Google → Apple via PHPicker): Uses the OS-native PHPickerViewController.
///   Requires NO Google Sign-In at all — Google Photos acts as a Cloud Media Provider.
@MainActor
class GoogleBackupEngine: ObservableObject {
    
    enum BackupState: Equatable {
        case idle
        case uploading(current: Int, total: Int)
        case downloading(current: Int, total: Int)
        case completed(successCount: Int, failCount: Int)
        case pickingPhotos          // User is selecting in the Google Photos picker (deep-linked)
        case loadingSelection       // Polling/loading the user's selection
        case signingIn              // Google Sign-In in progress
        case error(String)
        
        static func == (lhs: BackupState, rhs: BackupState) -> Bool {
            switch (lhs, rhs) {
            case (.idle, .idle): return true
            case (.uploading(let a, let b), .uploading(let c, let d)): return a == c && b == d
            case (.downloading(let a, let b), .downloading(let c, let d)): return a == c && b == d
            case (.completed(let a, let b), .completed(let c, let d)): return a == c && b == d
            case (.pickingPhotos, .pickingPhotos): return true
            case (.loadingSelection, .loadingSelection): return true
            case (.signingIn, .signingIn): return true
            case (.error(let a), .error(let b)): return a == b
            default: return false
            }
        }
    }
    
    /// Represents a media item from the Google Photos Picker API.
    /// Swift 6: `@MainActor` makes the class implicitly Sendable (its mutable
    /// state is protected by the main actor), so it can be captured by the
    /// concurrent thumbnail-loading child tasks. All users are SwiftUI views.
    @MainActor
    class GoogleMediaItem: Identifiable, ObservableObject {
        let id: String
        let mimeType: String
        let baseUrl: String
        @Published var thumbnail: UIImage?
        
        var thumbnailUrl: String { baseUrl + "=w256-h256" }
        var downloadUrl: String { baseUrl + "=d" }
        
        init(id: String, mimeType: String, baseUrl: String) {
            self.id = id
            self.mimeType = mimeType
            self.baseUrl = baseUrl
        }
        
        /// Fetches the thumbnail image using the required Bearer token
        @MainActor
        func loadThumbnail(accessToken: String) async {
            guard thumbnail == nil,
                  let url = URL(string: thumbnailUrl) else { return }
            
            var request = URLRequest(url: url)
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = 15
            
            do {
                let (data, _) = try await URLSession.shared.data(for: request)
                self.thumbnail = UIImage(data: data)
            } catch {
                print("📸 Thumbnail load error for \(id): \(error.localizedDescription)")
            }
        }
    }
    
    @Published var state: BackupState = .idle
    @Published var googlePhotos: [GoogleMediaItem] = []
    @Published var isGoogleSignedIn: Bool = false
    
    /// Active picker session ID (for cleanup)
    private var activeSessionId: String?
    
    /// Observation token for app-foreground notification
    private var foregroundObserver: NSObjectProtocol?
    
    // MARK: - Scopes
    
    // Upload scope (Library API) — still works post-deprecation
    static let photosAppendScope = "https://www.googleapis.com/auth/photoslibrary.appendonly"
    // Download/picker scope (Picker API) — replaces the deprecated photoslibrary.readonly
    static let photosPickerScope = "https://www.googleapis.com/auth/photospicker.mediaitems.readonly"
    
    /// Scopes requested during Google Sign-In (all features)
    static let requiredScopes = [photosAppendScope, photosPickerScope]
    
    // MARK: - Initialization
    
    init() {
        isGoogleSignedIn = GIDSignIn.sharedInstance.currentUser != nil
    }
    
    // MARK: - Lazy Auth
    
    /// Ensures the user is signed in to Google. If not, prompts sign-in.
    /// Returns true if sign-in succeeded or user was already signed in.
    /// This is called lazily — only when the user actually needs Google access (upload or cloud picker).
    func ensureGoogleSignIn() async -> Bool {
        if GIDSignIn.sharedInstance.currentUser != nil {
            isGoogleSignedIn = true
            return true
        }
        
        state = .signingIn
        
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let rootViewController = windowScene.windows.first?.rootViewController else {
            state = .error("Could not present Google Sign-In.")
            return false
        }
        
        // Find the topmost view controller
        var topVC = rootViewController
        while let presented = topVC.presentedViewController {
            topVC = presented
        }
        
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(
                withPresenting: topVC,
                hint: nil,
                additionalScopes: Self.requiredScopes
            )
            
            let grantedScopes = result.user.grantedScopes ?? []
            print("📸 Google Sign-In succeeded. Granted scopes: \(grantedScopes)")
            
            isGoogleSignedIn = true
            state = .idle
            return true
        } catch {
            print("📸 Google Sign-In failed: \(error)")
            state = .error("Google Sign-In was cancelled or failed.")
            isGoogleSignedIn = false
            return false
        }
    }
    
    /// Signs out of Google.
    func signOutGoogle() {
        GIDSignIn.sharedInstance.signOut()
        isGoogleSignedIn = false
        googlePhotos = []
        state = .idle
    }
    
    // MARK: - Token
    
    /// Gets a valid access token by refreshing if expired.
    private func getAccessToken() async throws -> String {
        guard let user = GIDSignIn.sharedInstance.currentUser else {
            throw NSError(domain: "GoogleBackupEngine", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Not signed in to Google."])
        }
        
        let refreshed = try await user.refreshTokensIfNeeded()
        return refreshed.accessToken.tokenString
    }
    
    // MARK: - Apple → Google (Upload)
    
    /// Upload selected PHAssets to Google Photos via the Library API (appendonly scope).
    /// Triggers lazy sign-in if the user isn't authenticated yet.
    func uploadToGoogle(assets: [PHAsset]) async {
        // Lazy auth: prompt sign-in only when user actually tries to upload
        guard await ensureGoogleSignIn() else { return }

        let accessToken: String
        do {
            accessToken = try await getAccessToken()
        } catch {
            state = .error("Could not get Google credentials: \(error.localizedDescription)")
            return
        }

        let total = assets.count
        var uploadedItems: [(uploadToken: String, filename: String)] = []
        var failCount = 0

        // Phase 1: Upload raw bytes for each asset
        for (index, asset) in assets.enumerated() {
            state = .uploading(current: index + 1, total: total)

            guard let exported = await exportResourceToTempFile(asset: asset) else {
                failCount += 1
                continue
            }

            defer { try? FileManager.default.removeItem(at: exported.url) }

            guard let uploadToken = await uploadFile(at: exported.url, mimeType: exported.mimeType, accessToken: accessToken) else {
                failCount += 1
                continue
            }

            uploadedItems.append((uploadToken: uploadToken, filename: exported.filename))
        }

        // Phase 2: Create all media items in one batched call
        let successCount = await batchCreateMediaItems(items: uploadedItems, accessToken: accessToken)
        failCount += uploadedItems.count - successCount

        state = .completed(successCount: successCount, failCount: failCount)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    
    // MARK: - Google → Apple (Picker API Flow via Deep Link)
    
    /// Opens the Google Photos Picker via deep-link to the native Google Photos app.
    /// The user selects photos there, then returns to our app. We poll for the selection and load items.
    ///
    /// Note: Google Photos app must be installed. Google's mobile web picker redirects to an
    /// "install the app" page rather than providing a functional browser-based picker.
    func openGooglePhotosPicker() async {
        // Lazy auth: prompt sign-in only when user uses the cloud picker
        guard await ensureGoogleSignIn() else { return }
        
        let accessToken: String
        do {
            accessToken = try await getAccessToken()
        } catch {
            state = .error("Could not get Google credentials: \(error.localizedDescription)")
            return
        }
        
        // 1. Create a picker session
        guard let session = await createPickerSession(accessToken: accessToken) else {
            state = .error("Could not create Google Photos picker session.")
            return
        }
        
        activeSessionId = session.id
        
        // 2. Deep-link to the picker (native Google Photos app or Safari)
        guard let pickerURL = URL(string: session.pickerUri) else {
            state = .error("Invalid picker URL.")
            return
        }
        
        state = .pickingPhotos
        
        // Open the picker via system URL routing (deep link)
        let opened = await openDeepLink(url: pickerURL)
        
        guard opened else {
            state = .error("Could not open Google Photos. Please try again.")
            await deletePickerSession(id: session.id, accessToken: accessToken)
            activeSessionId = nil
            return
        }
        
        // 3. Wait for the user to return to the app
        let userReturned = await waitForAppForeground()
        
        guard userReturned else {
            state = .idle
            await deletePickerSession(id: session.id, accessToken: accessToken)
            activeSessionId = nil
            return
        }
        
        // 4. Poll the session until the selection is confirmed
        state = .loadingSelection
        let completed = await pollPickerSession(id: session.id, accessToken: accessToken)
        
        guard completed else {
            state = .error("Photo selection timed out. Please try again.")
            await deletePickerSession(id: session.id, accessToken: accessToken)
            activeSessionId = nil
            return
        }
        
        // 5. List the selected media items
        let items = await listPickerMediaItems(sessionId: session.id, accessToken: accessToken)
        googlePhotos = items
        
        if items.isEmpty {
            state = .error("No photos were selected.")
        } else {
            // 6. Load thumbnails with auth header (Picker API requires Bearer token)
            await withTaskGroup(of: Void.self) { group in
                for item in items {
                    group.addTask {
                        await item.loadThumbnail(accessToken: accessToken)
                    }
                }
            }
            state = .idle
        }
        
        // 6. Clean up the session
        await deletePickerSession(id: session.id, accessToken: accessToken)
        activeSessionId = nil
    }
    
    /// Opens a URL via the system URL handler (deep-link routing).
    /// If Google Photos app is installed, Universal Links will intercept and open it natively.
    /// Otherwise, it falls back to Safari (which shares cookies with the system).
    private func openDeepLink(url: URL) async -> Bool {
        return await withCheckedContinuation { continuation in
            UIApplication.shared.open(url, options: [:]) { success in
                continuation.resume(returning: success)
            }
        }
    }
    
    /// Waits for the app to return to the foreground after the user finishes in Google Photos.
    /// Uses NotificationCenter directly — no cross-instance dependency needed.
    private func waitForAppForeground() async -> Bool {
        return await withCheckedContinuation { continuation in
            var observerToken: NSObjectProtocol?
            observerToken = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { _ in
                // Clean up observer using local capture (avoids Sendable warning)
                if let token = observerToken {
                    NotificationCenter.default.removeObserver(token)
                    observerToken = nil
                }
                continuation.resume(returning: true)
            }
            foregroundObserver = observerToken
        }
    }
    
    /// Downloads selected Google Photos and saves them to the local Apple photo library.
    func downloadToApple(mediaItems: [GoogleMediaItem]) async {
        guard GIDSignIn.sharedInstance.currentUser != nil else {
            state = .error("Not signed in to Google.")
            return
        }
        
        let accessToken: String
        do {
            accessToken = try await getAccessToken()
        } catch {
            state = .error("Could not get Google credentials: \(error.localizedDescription)")
            return
        }
        
        let total = mediaItems.count
        var successCount = 0
        var failCount = 0
        
        for (index, item) in mediaItems.enumerated() {
            state = .downloading(current: index + 1, total: total)
            
            guard let url = URL(string: item.downloadUrl) else {
                failCount += 1
                continue
            }
            
            do {
                // Picker API baseUrls need Authorization header
                var request = URLRequest(url: url)
                request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
                request.timeoutInterval = 60
                
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                    failCount += 1
                    continue
                }
                
                let saved = await saveToPhotoLibrary(imageData: data)
                if saved {
                    successCount += 1
                } else {
                    failCount += 1
                }
            } catch {
                print("Download error: \(error)")
                failCount += 1
            }
        }
        
        state = .completed(successCount: successCount, failCount: failCount)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    
    // MARK: - Picker API Helpers
    
    private struct PickerSession {
        let id: String
        let pickerUri: String
    }
    
    /// Creates a new Picker API session.
    private func createPickerSession(accessToken: String) async -> PickerSession? {
        guard let url = URL(string: "https://photospicker.googleapis.com/v1/sessions") else { return nil }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = "{}".data(using: .utf8)
        request.timeoutInterval = 30
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
            
            guard statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sessionId = json["id"] as? String,
                  let pickerUri = json["pickerUri"] as? String else {
                if let body = String(data: data, encoding: .utf8) {
                    print("📸 Create session failed (status \(statusCode)): \(body)")
                }
                return nil
            }
            
            print("📸 Created picker session: \(sessionId)")
            return PickerSession(id: sessionId, pickerUri: pickerUri)
        } catch {
            print("📸 Create session error: \(error)")
            return nil
        }
    }
    
    /// Polls a picker session until mediaItemsSet becomes true (max ~5 min).
    private func pollPickerSession(id: String, accessToken: String) async -> Bool {
        guard let url = URL(string: "https://photospicker.googleapis.com/v1/sessions/\(id)") else { return false }
        
        let maxAttempts = 30  // 30 attempts × ~5s = ~2.5 min timeout
        var interval: TimeInterval = 3
        
        for attempt in 1...maxAttempts {
            // Check if user cancelled (tapped Cancel in UI)
            if state == .idle || Task.isCancelled { return false }
            
            do {
                try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                
                // Re-check after sleep in case user cancelled during wait
                if state == .idle || Task.isCancelled { return false }
                
                var request = URLRequest(url: url)
                request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
                request.timeoutInterval = 15
                
                let (data, _) = try await URLSession.shared.data(for: request)
                
                if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let mediaItemsSet = json["mediaItemsSet"] as? Bool, mediaItemsSet {
                        print("📸 User finished picking photos (attempt \(attempt))")
                        return true
                    }
                    
                    // Use recommended polling interval if provided
                    if let pollingConfig = json["pollingConfig"] as? [String: Any],
                       let pollStr = pollingConfig["pollInterval"] as? String {
                        let numStr = pollStr.replacingOccurrences(of: "s", with: "")
                        if let seconds = Double(numStr) {
                            interval = seconds
                        }
                    }
                }
            } catch {
                print("📸 Poll error (attempt \(attempt)): \(error)")
            }
        }
        
        print("📸 Polling timed out after \(maxAttempts) attempts")
        return false
    }
    
    /// Lists the media items the user selected in the picker.
    private func listPickerMediaItems(sessionId: String, accessToken: String) async -> [GoogleMediaItem] {
        var allItems: [GoogleMediaItem] = []
        var pageToken: String? = nil
        
        repeat {
            var urlString = "https://photospicker.googleapis.com/v1/mediaItems?sessionId=\(sessionId)&pageSize=100"
            if let token = pageToken {
                urlString += "&pageToken=\(token)"
            }
            
            guard let url = URL(string: urlString) else { break }
            
            var request = URLRequest(url: url)
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = 30
            
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
                
                guard statusCode == 200,
                      let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    if let body = String(data: data, encoding: .utf8) {
                        print("📸 List items failed (status \((response as? HTTPURLResponse)?.statusCode ?? -1)): \(body)")
                    }
                    break
                }
                
                if let items = json["mediaItems"] as? [[String: Any]] {
                    let mapped = items.compactMap { item -> GoogleMediaItem? in
                        guard let id = item["id"] as? String,
                              let _ = item["type"] as? String else { return nil }
                        
                        // Picker API returns mediaFile with baseUrl
                        if let mediaFile = item["mediaFile"] as? [String: Any],
                           let baseUrl = mediaFile["baseUrl"] as? String,
                           let mimeType = mediaFile["mimeType"] as? String {
                            return GoogleMediaItem(id: id, mimeType: mimeType, baseUrl: baseUrl)
                        }
                        
                        return nil
                    }
                    allItems.append(contentsOf: mapped)
                }
                
                pageToken = json["nextPageToken"] as? String
            } catch {
                print("📸 List items error: \(error)")
                break
            }
        } while pageToken != nil
        
        print("📸 Loaded \(allItems.count) selected photos from Google")
        return allItems
    }
    
    /// Deletes a picker session (cleanup).
    private func deletePickerSession(id: String, accessToken: String) async {
        guard let url = URL(string: "https://photospicker.googleapis.com/v1/sessions/\(id)") else { return }
        
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10
        
        do {
            let _ = try await URLSession.shared.data(for: request)
            print("📸 Deleted picker session \(id)")
        } catch {
            print("📸 Delete session error: \(error)")
        }
    }
    
    // MARK: - Photo Library Helpers
    
    /// Saves downloaded image data to the local Apple Photos library
    private func saveToPhotoLibrary(imageData: Data) async -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: imageData, options: nil)
            }
            return true
        } catch {
            print("Failed to save to photo library: \(error)")
            return false
        }
    }
    
    // MARK: - Upload Helpers

    /// Exports an asset's original resource to a temporary file.
    /// Prefers video resources over photo resources to support HEVC and other formats.
    private func exportResourceToTempFile(asset: PHAsset) async -> (url: URL, filename: String, mimeType: String)? {
        let resources = PHAssetResource.assetResources(for: asset)

        // Pick the right resource: original video, full-size video, or original photo
        let resource = resources.first(where: { $0.type == .video })
            ?? resources.first(where: { $0.type == .fullSizeVideo })
            ?? resources.first(where: { $0.type == .photo })
            ?? resources.first

        guard let resource else { return nil }

        let filename = resource.originalFilename
        let mimeType = UTType(resource.uniformTypeIdentifier)?.preferredMIMEType ?? "application/octet-stream"
        let ext = URL(fileURLWithPath: filename).pathExtension
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("upload_\(UUID().uuidString).\(ext)")

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true

        do {
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: tempURL, options: options)
            return (tempURL, filename, mimeType)
        } catch {
            return nil
        }
    }

    private func uploadFile(at url: URL, mimeType: String, accessToken: String) async -> String? {
        guard let uploadURL = URL(string: "https://photoslibrary.googleapis.com/v1/uploads") else { return nil }

        var request = URLRequest(url: uploadURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(mimeType, forHTTPHeaderField: "Content-Type")
        request.setValue("raw", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        request.timeoutInterval = 120  // longer for videos

        do {
            let (responseData, response) = try await URLSession.shared.upload(for: request, fromFile: url)
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else { return nil }
            return String(data: responseData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private func batchCreateMediaItems(
        items: [(uploadToken: String, filename: String)],
        accessToken: String
    ) async -> Int {
        guard !items.isEmpty,
              let url = URL(string: "https://photoslibrary.googleapis.com/v1/mediaItems:batchCreate") else { return 0 }

        var created = 0
        let chunks = stride(from: 0, to: items.count, by: 50).map { Array(items[$0..<min($0 + 50, items.count)]) }

        for chunk in chunks {
            let body: [String: Any] = [
                "newMediaItems": chunk.map { item in
                    [
                        "description": "Uploaded by PhotoHelp",
                        "simpleMediaItem": [
                            "uploadToken": item.uploadToken,
                            "fileName": item.filename
                        ]
                    ]
                }
            ]

            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 30

            do {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (responseData, response) = try await URLSession.shared.data(for: request)
                guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                    print("batchCreate failed: \((response as? HTTPURLResponse)?.statusCode ?? -1)")
                    continue
                }
                // Count how many were successfully created
                if let json = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any],
                   let newItems = json["newMediaItems"] as? [[String: Any]] {
                    created += newItems.filter {
                        (($0["status"] as? [String: Any])?["code"] as? Int ?? 0) == 0
                    }.count
                } else {
                    created += chunk.count  // assume success if we can't parse
                }
            } catch {
                print("batchCreate error: \(error)")
            }
        }
        return created
    }
}
