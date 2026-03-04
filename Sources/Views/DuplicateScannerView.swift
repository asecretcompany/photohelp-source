import SwiftUI
import Photos
import UIKit

struct DuplicateScannerView: View {
    @StateObject private var engine = DuplicateEngine()
    @State private var showDeleteConfirmation = false
    @State private var assetsToDelete: [PHAsset] = []
    
    var body: some View {
        VStack {
            if engine.isScanning {
                ProgressView("Scanning Your Library...")
                    .progressViewStyle(CircularProgressViewStyle())
                    .scaleEffect(1.5)
                    .padding()
            } else if engine.exactDuplicates.isEmpty && engine.nearMatches.isEmpty {
                VStack(spacing: 20) {
                    Image(systemName: "photo.badge.checkmark")
                        .font(.system(size: 60))
                        .foregroundColor(.green)
                    Text("Your library looks clean!")
                        .font(.title2)
                }
            } else {
                List {
                    if !engine.exactDuplicates.isEmpty {
                        Section(header: Text("Exact Duplicates (\(engine.exactDuplicates.count) groups)")) {
                            ForEach(0..<engine.exactDuplicates.count, id: \.self) { index in
                                DuplicateGroupRow(group: engine.exactDuplicates[index]) { asset in
                                    confirmDeletion(of: [asset])
                                }
                            }
                        }
                    }
                    
                    if !engine.nearMatches.isEmpty {
                        Section(header: Text("Near Matches - Burst Photos (\(engine.nearMatches.count) groups)")) {
                            ForEach(0..<engine.nearMatches.count, id: \.self) { index in
                                DuplicateGroupRow(group: engine.nearMatches[index]) { asset in
                                    confirmDeletion(of: [asset])
                                }
                            }
                        }
                    }
                }
            }
            
            Spacer()
            
            HStack(spacing: 16) {
                Button(action: {
                    Task {
                        await engine.scanForExactDuplicates()
                    }
                }) {
                    Text("Find Exact Matches")
                        .font(.headline)
                        .foregroundColor(.white)
                        .padding()
                        .frame(maxWidth: .infinity, minHeight: 60) // 60pt minimum hit target
                        .background(engine.isScanning ? Color.gray : Color.blue)
                        .cornerRadius(12)
                }
                .disabled(engine.isScanning)
                
                Button(action: {
                    Task {
                        await engine.scanForNearMatches()
                    }
                }) {
                    Text("Find Near Matches")
                        .font(.headline)
                        .foregroundColor(.white)
                        .padding()
                        .frame(maxWidth: .infinity, minHeight: 60) // 60pt minimum hit target
                        .background(engine.isScanning ? Color.gray : Color.purple)
                        .cornerRadius(12)
                }
                .disabled(engine.isScanning)
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .navigationTitle("Scanner")
    }
    
    private func confirmDeletion(of assets: [PHAsset]) {
        self.assetsToDelete = assets
        
        Task {
            // Haptic feedback on destructive action
            let generator = UIImpactFeedbackGenerator(style: .medium)
            generator.impactOccurred()
            
            let success = await DeletionEngine.deleteAssetsSafely(assetsToDelete: assets)
            if success {
                // In a production app, we would dynamically remove these rows from the UI.
                // For MVP, we can just rescan.
                await engine.scanForExactDuplicates()
            }
        }
    }
}

struct DuplicateGroupRow: View {
    let group: [PHAsset]
    let onDelete: (PHAsset) -> Void
    
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(group, id: \.localIdentifier) { asset in
                    VStack {
                        AssetThumbnailView(asset: asset)
                            .frame(width: 100, height: 100)
                            .clipped()
                            .cornerRadius(8)
                        
                        // No Mystery Meat: icon + explicit "Delete" label
                        // with 60x60pt minimum hit target
                        Button(role: .destructive, action: {
                            onDelete(asset)
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: "trash")
                                Text("Delete")
                            }
                            .font(.body)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(minWidth: 60, minHeight: 44)
                            .background(Color.red.opacity(0.1))
                            .cornerRadius(8)
                        }
                    }
                }
            }
        }
    }
}

struct AssetThumbnailView: View {
    let asset: PHAsset
    @State private var image: UIImage? = nil
    
    var body: some View {
        GeometryReader { geo in
            Group {
                if let image = image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle()
                        .fill(Color.gray.opacity(0.3))
                        .overlay(ProgressView())
                }
            }
            .onAppear {
                loadImage(size: geo.size)
            }
        }
    }
    
    private func loadImage(size: CGSize) {
        let manager = PHImageManager.default()
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .opportunistic
        
        // Convert points to pixels
        let scale = UIScreen.main.scale
        let targetSize = CGSize(width: size.width * scale, height: size.height * scale)
        
        manager.requestImage(for: asset, targetSize: targetSize, contentMode: .aspectFill, options: options) { result, _ in
            if let result = result {
                self.image = result
            }
        }
    }
}
