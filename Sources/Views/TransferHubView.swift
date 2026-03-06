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
    @State private var allPhotos: [PHAsset] = []
    @State private var selectedIds: Set<String> = []
    
    var body: some View {
        VStack(spacing: 0) {
            switch engine.state {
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
                }
                .padding()
                Spacer()
                
            default:
                // Photo grid for selection
                ScrollView {
                    Text("Select photos to copy to Google Photos")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .padding(.top, 8)
                    
                    LazyVGrid(columns: [
                        GridItem(.adaptive(minimum: 80), spacing: 4)
                    ], spacing: 4) {
                        ForEach(allPhotos, id: \.localIdentifier) { asset in
                            ZStack(alignment: .topTrailing) {
                                AssetThumbnailView(asset: asset)
                                    .frame(width: 80, height: 80)
                                    .clipped()
                                    .cornerRadius(4)
                                
                                if selectedIds.contains(asset.localIdentifier) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.blue)
                                        .background(Circle().fill(.white))
                                        .padding(4)
                                }
                            }
                            .onTapGesture { toggleSelection(asset) }
                        }
                    }
                    .padding(.horizontal)
                }
            }
            
            // Upload button
            if case .idle = engine.state, !selectedIds.isEmpty {
                Button(action: {
                    let haptic = UIImpactFeedbackGenerator(style: .medium)
                    haptic.impactOccurred()
                    let assets = allPhotos.filter { selectedIds.contains($0.localIdentifier) }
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
        .onAppear { loadPhotos() }
    }
    
    private func loadPhotos() {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 100
        let result = PHAsset.fetchAssets(with: options)
        var photos: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in photos.append(asset) }
        allPhotos = photos
    }
    
    private func toggleSelection(_ asset: PHAsset) {
        if selectedIds.contains(asset.localIdentifier) {
            selectedIds.remove(asset.localIdentifier)
        } else {
            selectedIds.insert(asset.localIdentifier)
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
            case .pickingPhotos:
                VStack(spacing: 16) {
                    ProgressView()
                        .scaleEffect(1.5)
                    Text("Selecting photos in Google Photos...")
                        .font(.title3)
                        .foregroundColor(.secondary)
                    Text("Switch to Safari to pick your photos,\nthen return here.")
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
                    Button("Pick More Photos") {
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
                // Idle state: either show Pick button or selected items
                if engine.googlePhotos.isEmpty {
                    VStack(spacing: 20) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 60))
                            .foregroundColor(.secondary)
                        Text("Pick photos from Google Photos")
                            .font(.title3)
                            .foregroundColor(.secondary)
                        
                        Button(action: {
                            Task { await engine.openGooglePhotosPicker() }
                        }) {
                            HStack {
                                Image(systemName: "photo.badge.arrow.down")
                                Text("Pick from Google Photos")
                            }
                            .font(.headline)
                            .foregroundColor(.white)
                            .padding()
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(Color.blue)
                            .cornerRadius(12)
                        }
                        .padding(.horizontal)
                    }
                    .padding(.top, 40)
                    Spacer()
                } else {
                    // Show selected photos
                    ScrollView {
                        Text("Tap to select photos to save to iPhone")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .padding(.top, 8)
                        
                        LazyVGrid(columns: [
                            GridItem(.adaptive(minimum: 80), spacing: 4)
                        ], spacing: 4) {
                            ForEach(engine.googlePhotos) { item in
                                ZStack(alignment: .topTrailing) {
                                    AsyncImage(url: URL(string: item.thumbnailUrl)) { phase in
                                        switch phase {
                                        case .success(let image):
                                            image
                                                .resizable()
                                                .scaledToFill()
                                        case .failure:
                                            Rectangle()
                                                .fill(Color.gray.opacity(0.3))
                                                .overlay(Image(systemName: "exclamationmark.triangle").foregroundColor(.secondary))
                                        default:
                                            Rectangle()
                                                .fill(Color.gray.opacity(0.3))
                                                .overlay(ProgressView())
                                        }
                                    }
                                    .frame(width: 80, height: 80)
                                    .clipped()
                                    .cornerRadius(4)
                                    
                                    if selectedIds.contains(item.id) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundColor(.blue)
                                            .background(Circle().fill(.white))
                                            .padding(4)
                                    }
                                }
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
            
            // Save to iPhone button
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

