import SwiftUI
import Photos
import GoogleSignIn
import UIKit

/// Two-tab transfer hub: Apple → Google and Google → Apple
struct TransferHubView: View {
    @State private var selectedTab = 0
    
    var body: some View {
        VStack(spacing: 0) {
            // Tab picker
            Picker("Transfer Direction", selection: $selectedTab) {
                Text("☁️ To Google").tag(0)
                Text("📱 To iPhone").tag(1)
            }
            .pickerStyle(.segmented)
            .padding()
            
            if selectedTab == 0 {
                AppleToGoogleTab()
            } else {
                GoogleToAppleTab()
            }
        }
        .navigationTitle("Move Photos")
    }
}

// MARK: - Apple → Google Tab

struct AppleToGoogleTab: View {
    @StateObject private var engine = GoogleBackupEngine()
    @State private var sourceTab = 0 // 0 = Library, 1 = Shared Albums
    
    // Library source
    @State private var allPhotos: [PHAsset] = []
    @State private var selectedIds: Set<String> = []
    
    // Shared Albums source
    @State private var sharedAlbums: [PHAssetCollection] = []
    @State private var selectedAlbum: PHAssetCollection? = nil
    @State private var albumPhotos: [PHAsset] = []
    
    /// The photos currently shown (either library or album)
    private var displayedPhotos: [PHAsset] {
        sourceTab == 0 ? allPhotos : albumPhotos
    }
    
    var body: some View {
        VStack(spacing: 0) {
            switch engine.state {
            case .signingIn:
                VStack(spacing: 16) {
                    ProgressView()
                        .scaleEffect(1.5)
                    Text("Signing in to Google...")
                        .font(.title3)
                        .foregroundColor(.secondary)
                }
                .padding()
                Spacer()
                
            case .uploading(let current, let total):
                VStack(spacing: 12) {
                    ProgressView("Uploading \(current) of \(total)...")
                        .progressViewStyle(CircularProgressViewStyle())
                        .scaleEffect(1.3)
                    ProgressView(value: Double(current), total: Double(total))
                        .padding(.horizontal, 40)
                }
                .padding()
                Spacer()
                
            case .completed(let success, let fail):
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 50))
                        .foregroundColor(.green)
                    Text("\(success) photo\(success == 1 ? "" : "s") copied to Google!")
                        .font(.title2)
                        .fontWeight(.semibold)
                    if fail > 0 {
                        Text("\(fail) failed to upload.")
                            .font(.body)
                            .foregroundColor(.red)
                    }
                    Button("Upload More") {
                        selectedIds.removeAll()
                        engine.state = .idle
                    }
                    .padding(.top, 8)
                }
                .padding()
                Spacer()
                
            case .error(let message):
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 50))
                        .foregroundColor(.orange)
                    Text(message)
                        .font(.body)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Try Again") {
                        engine.state = .idle
                    }
                    .padding(.top, 8)
                }
                .padding()
                Spacer()
                
            default:
                // Source picker
                Picker("Source", selection: $sourceTab) {
                    Text("Library").tag(0)
                    Text("Shared Albums").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.top, 8)
                .onChange(of: sourceTab) { _ in
                    selectedIds.removeAll()
                }
                
                // Inline sign-in prompt if not signed in
                if !engine.isGoogleSignedIn {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(.blue)
                        Text("Google sign-in will be prompted when you upload.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(10)
                    .background(Color.blue.opacity(0.06))
                    .cornerRadius(10)
                    .padding(.horizontal)
                    .padding(.top, 6)
                }
                
                if sourceTab == 0 {
                    // MARK: - Library grid
                    libraryGridView
                } else {
                    // MARK: - Shared Albums
                    sharedAlbumsView
                }
            }
            
            // Upload button — works for both source tabs
            if case .idle = engine.state, !selectedIds.isEmpty {
                Button(action: {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    let assets = displayedPhotos.filter { selectedIds.contains($0.localIdentifier) }
                    Task { await engine.uploadToGoogle(assets: assets) }
                }) {
                    HStack {
                        Image(systemName: "icloud.and.arrow.up")
                        Text("Copy \(selectedIds.count) to Google")
                    }
                    .font(.headline)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(Color.green)
                    .cornerRadius(12)
                }
                .padding()
            }
        }
        .onAppear {
            loadLibraryPhotos()
            loadSharedAlbums()
        }
    }
    
    // MARK: - Library Grid View
    
    private var libraryGridView: some View {
        ScrollView {
            // Toolbar
            HStack {
                Text("\(allPhotos.count) items")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                if !allPhotos.isEmpty {
                    if selectedIds.count == allPhotos.count && sourceTab == 0 {
                        Button("Deselect All") { selectedIds.removeAll() }
                            .font(.caption).fontWeight(.medium)
                    } else {
                        Button("Select All") {
                            selectedIds = Set(allPhotos.map { $0.localIdentifier })
                        }
                        .font(.caption).fontWeight(.medium)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.top, 6)
            
            photoGrid(photos: allPhotos)
        }
    }
    
    // MARK: - Shared Albums View
    
    private var sharedAlbumsView: some View {
        Group {
            if let album = selectedAlbum {
                // Browsing photos inside a shared album
                ScrollView {
                    // Back button + album name
                    HStack {
                        Button(action: {
                            selectedAlbum = nil
                            albumPhotos = []
                            selectedIds.removeAll()
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                Text("Albums")
                            }
                            .font(.subheadline)
                        }
                        
                        Spacer()
                        
                        Text(album.localizedTitle ?? "Shared Album")
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .lineLimit(1)
                        
                        Spacer()
                        
                        // Select All / Deselect All
                        if !albumPhotos.isEmpty {
                            if selectedIds.count == albumPhotos.count {
                                Button("Deselect All") { selectedIds.removeAll() }
                                    .font(.caption).fontWeight(.medium)
                            } else {
                                Button("Select All") {
                                    selectedIds = Set(albumPhotos.map { $0.localIdentifier })
                                }
                                .font(.caption).fontWeight(.medium)
                            }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.top, 8)
                    
                    if albumPhotos.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "photo.on.rectangle")
                                .font(.system(size: 40))
                                .foregroundColor(.secondary)
                            Text("No photos in this album")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        .padding(.top, 60)
                    } else {
                        Text("\(albumPhotos.count) photo\(albumPhotos.count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        
                        photoGrid(photos: albumPhotos)
                    }
                }
            } else {
                // Album list
                if sharedAlbums.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "person.2.square.stack")
                            .font(.system(size: 50))
                            .foregroundColor(.secondary)
                        Text("No Shared Albums Found")
                            .font(.title3)
                            .fontWeight(.medium)
                        Text("Shared albums from iCloud will appear here. Ask someone to share an album with you, or create one in the Photos app.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 30)
                    }
                    .padding(.top, 60)
                    Spacer()
                } else {
                    List(sharedAlbums, id: \.localIdentifier) { album in
                        Button(action: {
                            selectedAlbum = album
                            loadAlbumPhotos(album)
                        }) {
                            HStack(spacing: 12) {
                                SharedAlbumThumbnail(album: album)
                                    .frame(width: 56, height: 56)
                                    .cornerRadius(8)
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(album.localizedTitle ?? "Shared Album")
                                        .font(.body)
                                        .fontWeight(.medium)
                                        .foregroundColor(.primary)
                                    
                                    let count = PHAsset.fetchAssets(in: album, options: nil).count
                                    Text("\(count) photo\(count == 1 ? "" : "s")")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                
                                Spacer()
                                
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .listStyle(.plain)
                }
            }
        }
    }
    
    // MARK: - Shared photo grid (reused for both sources)
    
    private func photoGrid(photos: [PHAsset]) -> some View {
        LazyVGrid(columns: [
            GridItem(.adaptive(minimum: 80), spacing: 4)
        ], spacing: 4) {
            ForEach(photos, id: \.localIdentifier) { asset in
                ZStack(alignment: .topTrailing) {
                    AssetThumbnailView(asset: asset)
                        .frame(width: 80, height: 80)
                        .clipped()
                        .cornerRadius(4)

                    // Always-visible selection indicator
                    Image(systemName: selectedIds.contains(asset.localIdentifier)
                          ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundColor(selectedIds.contains(asset.localIdentifier) ? .blue : .white)
                        .shadow(color: .black.opacity(0.5), radius: 1, x: 0, y: 1)
                        .padding(4)
                }
                .overlay(alignment: .bottomLeading) {
                    // Duration badge for videos
                    if asset.mediaType == .video {
                        let minutes = Int(asset.duration / 60)
                        let seconds = Int(asset.duration.truncatingRemainder(dividingBy: 60))
                        Text("\(minutes):\(String(format: "%02d", seconds))")
                            .font(.caption2.bold())
                            .foregroundColor(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.6))
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .padding(4)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(selectedIds.contains(asset.localIdentifier) ? Color.blue : Color.clear, lineWidth: 2)
                )
                .onTapGesture { toggleSelection(asset) }
            }
        }
        .padding(.horizontal)
    }
    
    // MARK: - Data Loading
    
    private func loadLibraryPhotos() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 100
        let result = PHAsset.fetchAssets(with: options)
        var photos: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in photos.append(asset) }
        allPhotos = photos
    }
    
    private func loadSharedAlbums() {
        let result = PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .albumCloudShared,
            options: nil
        )
        var albums: [PHAssetCollection] = []
        result.enumerateObjects { collection, _, _ in
            albums.append(collection)
        }
        sharedAlbums = albums
    }
    
    private func loadAlbumPhotos(_ album: PHAssetCollection) {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(in: album, options: options)
        var photos: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in photos.append(asset) }
        albumPhotos = photos
    }
    
    private func toggleSelection(_ asset: PHAsset) {
        if selectedIds.contains(asset.localIdentifier) {
            selectedIds.remove(asset.localIdentifier)
        } else {
            selectedIds.insert(asset.localIdentifier)
        }
    }
}

/// Thumbnail for a shared album (shows first photo or placeholder)
struct SharedAlbumThumbnail: View {
    let album: PHAssetCollection
    @State private var image: UIImage?
    
    var body: some View {
        Group {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(Color.gray.opacity(0.2))
                    .overlay(
                        Image(systemName: "person.2.fill")
                            .foregroundColor(.secondary)
                    )
            }
        }
        .onAppear { loadThumbnail() }
    }
    
    private func loadThumbnail() {
        let fetchOptions = PHFetchOptions()
        fetchOptions.fetchLimit = 1
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(in: album, options: fetchOptions)
        guard let asset = assets.firstObject else { return }
        
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 120, height: 120),
            contentMode: .aspectFill,
            options: options
        ) { result, _ in
            if let result = result {
                self.image = result
            }
        }
    }
}

// MARK: - Google → Apple Tab

struct GoogleToAppleTab: View {
    @StateObject private var engine = GoogleBackupEngine()
    @State private var selectedIds: Set<String> = []

    
    var body: some View {
        VStack(spacing: 0) {
            switch engine.state {
            case .signingIn:
                VStack(spacing: 16) {
                    ProgressView()
                        .scaleEffect(1.5)
                    Text("Signing in to Google...")
                        .font(.title3)
                        .foregroundColor(.secondary)
                }
                .padding()
                Spacer()
                
            case .pickingPhotos:
                VStack(spacing: 16) {
                    ProgressView()
                        .scaleEffect(1.5)
                    Text("Selecting photos in Google Photos...")
                        .font(.title3)
                        .foregroundColor(.secondary)
                    Text("Pick your photos in Google Photos,\nthen return here.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding()
                Spacer()
                
            case .loadingSelection:
                VStack(spacing: 16) {
                    ProgressView("Loading your selection...")
                        .progressViewStyle(CircularProgressViewStyle())
                        .scaleEffect(1.3)
                    Text("This may take a moment.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Button("Cancel") {
                        engine.state = .idle
                    }
                    .font(.subheadline)
                    .foregroundColor(.red)
                    .padding(.top, 4)
                }
                .padding()
                Spacer()
                
            case .downloading(let current, let total):
                VStack(spacing: 12) {
                    ProgressView("Saving \(current) of \(total) to iPhone...")
                        .progressViewStyle(CircularProgressViewStyle())
                        .scaleEffect(1.3)
                    ProgressView(value: Double(current), total: Double(total))
                        .padding(.horizontal, 40)
                }
                .padding()
                Spacer()
                
            case .completed(let success, let fail):
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 50))
                        .foregroundColor(.green)
                    Text("\(success) photo\(success == 1 ? "" : "s") saved to iPhone!")
                        .font(.title2)
                        .fontWeight(.semibold)
                    if fail > 0 {
                        Text("\(fail) failed to download.")
                            .font(.body)
                            .foregroundColor(.red)
                    }
                    Button("Import More") {
                        engine.googlePhotos = []
                        selectedIds = []
                        engine.state = .idle
                    }
                    .padding(.top, 8)
                }
                .padding()
                Spacer()
                
            case .error(let message):
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 50))
                        .foregroundColor(.orange)
                    Text(message)
                        .font(.body)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Try Again") {
                        engine.state = .idle
                    }
                    .padding(.top, 8)
                }
                .padding()
                Spacer()
                
            default:
                if engine.googlePhotos.isEmpty {
                    // Idle: show Google Photos import
                    VStack(spacing: 20) {
                        Spacer()
                        
                        Image(systemName: "icloud.and.arrow.down")
                            .font(.system(size: 60))
                            .foregroundColor(.blue)
                        
                        Text("Import from Google Photos")
                            .font(.title3)
                            .fontWeight(.semibold)
                        
                        Text("Browse your Google Photos cloud library, select photos, and save them to your iPhone.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 30)
                        
                        Button(action: {
                            Task { await engine.openGooglePhotosPicker() }
                        }) {
                            HStack {
                                Image(systemName: "icloud.and.arrow.down")
                                Text("Browse Google Photos")
                            }
                            .font(.headline)
                            .foregroundColor(.white)
                            .padding()
                            .frame(maxWidth: .infinity, minHeight: 60)
                            .background(Color.blue)
                            .cornerRadius(12)
                        }
                        .padding(.horizontal, 30)
                        
                        VStack(spacing: 6) {
                            Text("Requires the Google Photos app & Google Sign-In")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            
                            Button(action: {
                                if let url = URL(string: "https://apps.apple.com/app/google-photos/id962194608") {
                                    UIApplication.shared.open(url)
                                }
                            }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.down.app")
                                    Text("Get Google Photos")
                                }
                                .font(.caption)
                                .fontWeight(.medium)
                            }
                        }
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                        
                        Spacer()
                    }
                } else {
                    // Show selected photos from Google Picker API
                    ScrollView {
                        // Toolbar: Select All / Deselect All + count
                        HStack {
                            Text("\(engine.googlePhotos.count) photo\(engine.googlePhotos.count == 1 ? "" : "s") from Google")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            
                            Spacer()
                            
                            if selectedIds.count == engine.googlePhotos.count {
                                Button("Deselect All") {
                                    selectedIds.removeAll()
                                }
                                .font(.subheadline)
                                .fontWeight(.medium)
                            } else {
                                Button("Select All") {
                                    selectedIds = Set(engine.googlePhotos.map { $0.id })
                                }
                                .font(.subheadline)
                                .fontWeight(.medium)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.top, 8)
                        
                        if !selectedIds.isEmpty {
                            Text("\(selectedIds.count) selected")
                                .font(.caption)
                                .foregroundColor(.blue)
                                .padding(.horizontal)
                        }
                        
                        LazyVGrid(columns: [
                            GridItem(.adaptive(minimum: 80), spacing: 4)
                        ], spacing: 4) {
                        ForEach(engine.googlePhotos) { item in
                                GooglePhotoThumbnailCell(
                                    item: item,
                                    isSelected: selectedIds.contains(item.id)
                                )
                                .onTapGesture {
                                    if selectedIds.contains(item.id) {
                                        selectedIds.remove(item.id)
                                    } else {
                                        selectedIds.insert(item.id)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
            }
            
            // Save to iPhone button (for Google Picker API selections)
            if case .idle = engine.state, !selectedIds.isEmpty {
                Button(action: {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    let items = engine.googlePhotos.filter { selectedIds.contains($0.id) }
                    Task { await engine.downloadToApple(mediaItems: items) }
                }) {
                    HStack {
                        Image(systemName: "arrow.down.to.line")
                        Text("Save \(selectedIds.count) to iPhone")
                    }
                    .font(.headline)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(Color.blue)
                    .cornerRadius(12)
                }
                .padding()
            }
        }
    }
}

// MARK: - Google Photo Thumbnail Cell

/// Displays a single Google Photos media item thumbnail.
/// Observes the item so the UI updates when the thumbnail finishes loading.
struct GooglePhotoThumbnailCell: View {
    @ObservedObject var item: GoogleBackupEngine.GoogleMediaItem
    let isSelected: Bool
    
    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let thumbnail = item.thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(Color.gray.opacity(0.3))
                    .overlay(
                        Image(systemName: "photo")
                            .foregroundColor(.secondary)
                    )
            }
            
            // Always show selection indicator
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22))
                .foregroundColor(isSelected ? .blue : .white)
                .shadow(color: .black.opacity(0.5), radius: 1, x: 0, y: 1)
                .padding(4)
        }
        .frame(width: 80, height: 80)
        .clipped()
        .cornerRadius(4)
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 2)
        )
    }
}
