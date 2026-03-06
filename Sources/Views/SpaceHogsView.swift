import SwiftUI
import Photos
import UIKit

struct SpaceHogsView: View {
    @State private var spaceHogs: [SpaceSaverEngine.SizedAsset] = []
    @State private var isScanning = false
    @State private var hasScanned = false
    @State private var ignoredCount = 0
    
    private let engine = SpaceSaverEngine()
    
    var body: some View {
        VStack {
            if isScanning {
                Spacer()
                ProgressView("Finding your biggest videos...")
                    .progressViewStyle(CircularProgressViewStyle())
                    .scaleEffect(1.3)
                Spacer()
            } else if !hasScanned {
                Spacer()
                VStack(spacing: 20) {
                    Image(systemName: "chart.bar.doc.horizontal")
                        .font(.system(size: 60))
                        .foregroundColor(.orange)
                    
                    Text("Find videos that are eating up your storage.")
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                    
                    Button(action: { runScan() }) {
                        HStack {
                            Image(systemName: "magnifyingglass")
                            Text("Find Space Hogs")
                        }
                        .font(.title3)
                        .fontWeight(.semibold)
                        .foregroundColor(.white)
                        .padding()
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .background(Color.orange)
                        .cornerRadius(12)
                    }
                    .padding(.horizontal, 40)
                }
                Spacer()
            } else if spaceHogs.isEmpty {
                Spacer()
                VStack(spacing: 16) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 60))
                        .foregroundColor(.green)
                    Text("No large videos found!")
                        .font(.title2)
                    Text("Your storage looks great.")
                        .font(.body)
                        .foregroundColor(.secondary)
                }
                Spacer()
            } else {
                // Ignored count indicator
                if ignoredCount > 0 {
                    HStack {
                        Image(systemName: "eye.slash")
                            .foregroundColor(.orange)
                        Text("\(ignoredCount) video\(ignoredCount == 1 ? "" : "s") ignored")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Spacer()
                        Button("Clear All") {
                            Task {
                                await engine.clearIgnoredSpaceHogs()
                                ignoredCount = 0
                            }
                        }
                        .font(.subheadline)
                        .foregroundColor(.orange)
                    }
                    .padding(.horizontal)
                }
                
                // Space savings summary
                let totalBytes = spaceHogs.reduce(Int64(0)) { $0 + $1.sizeInBytes }
                let estimatedPhotos = totalBytes / 3_000_000
                
                VStack(spacing: 8) {
                    Text("Total: \(formattedSize(totalBytes))")
                        .font(.title2)
                        .fontWeight(.bold)
                    
                    Text("Deleting these videos will save enough space for roughly \(estimatedPhotos) new photos!")
                        .font(.body)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                .padding()
                .background(Color.orange.opacity(0.08))
                .cornerRadius(12)
                .padding(.horizontal)
                
                List {
                    ForEach(Array(spaceHogs.enumerated()), id: \.element.id) { index, hog in
                        SpaceHogRow(sizedAsset: hog, onDelete: {
                            deleteAsset(hog)
                        }, onIgnore: {
                            Task {
                                await engine.ignoreSpaceHog(hog.asset)
                                withAnimation {
                                    spaceHogs.remove(at: index)
                                    ignoredCount += 1
                                }
                            }
                        })
                        .swipeActions(edge: .leading) {
                            Button {
                                Task {
                                    await engine.ignoreSpaceHog(hog.asset)
                                    withAnimation {
                                        spaceHogs.remove(at: index)
                                    }
                                }
                            } label: {
                                Label("Ignore", systemImage: "eye.slash")
                            }
                            .tint(.orange)
                        }
                    }
                }
            }
        }
        .task(id: hasScanned) {
            ignoredCount = await engine.ignoredSpaceHogCount
        }
        .navigationTitle("Space Hogs")
    }
    
    private func runScan() {
        isScanning = true
        Task {
            let results = await engine.findTopSpaceHogs(limit: 10)
            await MainActor.run {
                spaceHogs = results
                isScanning = false
                hasScanned = true
                
                // Haptic on scan completion
                let generator = UIImpactFeedbackGenerator(style: .medium)
                generator.impactOccurred()
            }
        }
    }
    
    private func deleteAsset(_ sizedAsset: SpaceSaverEngine.SizedAsset) {
        // Haptic on destructive action
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        
        Task {
            let success = await DeletionEngine.deleteAssetsSafely(assetsToDelete: [sizedAsset.asset])
            if success {
                await MainActor.run {
                    spaceHogs.removeAll { $0.id == sizedAsset.id }
                }
            }
        }
    }
    
    private func formattedSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

struct SpaceHogRow: View {
    let sizedAsset: SpaceSaverEngine.SizedAsset
    let onDelete: () -> Void
    var onIgnore: (() -> Void)? = nil
    
    var body: some View {
        HStack(spacing: 12) {
            // Video thumbnail
            AssetThumbnailView(asset: sizedAsset.asset)
                .frame(width: 60, height: 60)
                .clipped()
                .cornerRadius(8)
            
            VStack(alignment: .leading, spacing: 4) {
                // Duration
                let minutes = Int(sizedAsset.asset.duration / 60)
                let seconds = Int(sizedAsset.asset.duration.truncatingRemainder(dividingBy: 60))
                Text("\(minutes)m \(seconds)s video")
                    .font(.headline)
                
                // Human-readable size
                Text(formattedSize(sizedAsset.sizeInBytes))
                    .font(.body)
                    .foregroundColor(.orange)
                    .fontWeight(.medium)
            }
            
            Spacer()
            
            // Ignore button
            if let onIgnore = onIgnore {
                Button(action: onIgnore) {
                    Image(systemName: "eye.slash")
                        .font(.body)
                        .foregroundColor(.orange)
                        .padding(8)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(Color.orange.opacity(0.1))
                        .cornerRadius(8)
                }
            }
            
            // Delete button — icon + label, 60pt target
            Button(role: .destructive, action: onDelete) {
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
        .padding(.vertical, 4)
    }
    
    private func formattedSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
