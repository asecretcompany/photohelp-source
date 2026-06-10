import SwiftUI
import Photos

// MARK: - Photo Space Hogs Content

struct PhotoSpaceHogsContent: View {
    @State private var report = PhotoSpaceSaverEngine.PhotoSpaceReport()
    @State private var isScanning = false
    @State private var hasScanned = false
    @State private var scannedCount = 0
    @State private var totalCount = 0
    @State private var scanTask: Task<Void, Never>?
    
    // Optimization state
    @State private var isOptimizing = false
    @State private var optimizeProgress: Float = 0
    @State private var optimizeCategory: String = ""
    @State private var resultBanner: BannerInfo?
    
    // Burst detail
    @State private var selectedBurstGroup: PhotoSpaceSaverEngine.BurstGroup?
    @State private var showBurstSheet = false
    
    private let engine = PhotoSpaceSaverEngine()
    
    struct BannerInfo {
        let message: String
        let isError: Bool
    }
    
    var body: some View {
        VStack {
            if !hasScanned && !isScanning {
                Spacer()
                VStack(spacing: 20) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 60))
                        .foregroundColor(.indigo)
                    
                    Text("Find photos that can be optimized to save space.")
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                    
                    Button(action: { startScan() }) {
                        HStack {
                            Image(systemName: "magnifyingglass")
                            Text("Find Photo Hogs")
                        }
                        .font(.title3)
                        .fontWeight(.semibold)
                        .foregroundColor(.white)
                        .padding()
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .background(Color.indigo)
                        .cornerRadius(12)
                    }
                    .padding(.horizontal, 40)
                }
                Spacer()
            } else if isScanning && !hasScanned && report.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    ProgressView("Scanning photos...")
                        .progressViewStyle(CircularProgressViewStyle())
                        .scaleEffect(1.3)
                    if totalCount > 0 {
                        Text("\(scannedCount) / \(totalCount)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
            } else if report.isEmpty && hasScanned {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 60))
                        .foregroundColor(.green)
                    Text("No optimizable photos found!")
                        .font(.title2)
                    Text("Your photo library is already efficient.")
                        .font(.body)
                        .foregroundColor(.secondary)
                }
                Spacer()
            } else {
                // Scan progress bar (while scanning continues in background)
                if isScanning {
                    scanProgressBar
                }
                
                ScrollView {
                    VStack(spacing: 16) {
                        // Summary header
                        summaryHeader
                        
                        // Category sections
                        if !report.rawPhotos.isEmpty {
                            rawPhotoSection
                        }
                        if !report.livePhotos.isEmpty {
                            livePhotoSection
                        }
                        if !report.burstGroups.isEmpty {
                            burstSection
                        }
                        if !report.jpegPhotos.isEmpty {
                            jpegSection
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 20)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if isOptimizing {
                optimizingOverlay
            }
        }
        .overlay(alignment: .bottom) {
            if let banner = resultBanner {
                bannerView(banner)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showBurstSheet) {
            if let group = selectedBurstGroup {
                BurstDetailSheet(group: group, engine: engine) { deletedIDs in
                    withAnimation {
                        report.burstGroups.removeAll { $0.id == group.id }
                    }
                }
            }
        }
    }
    
    // MARK: - Scan
    
    private func startScan() {
        isScanning = true
        scanTask = Task {
            let finalReport = await engine.scanProgressively { snapshot, scanned, total in
                Task { @MainActor in
                    report = snapshot
                    scannedCount = scanned
                    totalCount = total
                    
                    // Mark first batch done so results show immediately
                    if scanned >= min(200, total) && !hasScanned {
                        hasScanned = true
                    }
                }
            }
            await MainActor.run {
                report = finalReport
                isScanning = false
                hasScanned = true
            }
        }
    }
    
    // MARK: - Scan Progress Bar
    
    private var scanProgressBar: some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(scannedCount), total: Double(max(totalCount, 1)))
                .progressViewStyle(LinearProgressViewStyle(tint: .indigo))
            
            Text("\(scannedCount)/\(totalCount)")
                .font(.caption)
                .foregroundColor(.secondary)
                .monospacedDigit()
            
            Button("Skip") {
                scanTask?.cancel()
                isScanning = false
            }
            .font(.caption)
            .fontWeight(.medium)
            .foregroundColor(.indigo)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(Color.indigo.opacity(0.05))
    }
    
    // MARK: - Summary Header
    
    private var summaryHeader: some View {
        VStack(spacing: 8) {
            Text("Potential savings: \(formattedSize(report.totalSavingsEstimate))")
                .font(.title2)
                .fontWeight(.bold)
            
            Text("\(report.totalCount) items found across \(categoryCountLabel)")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(Color.indigo.opacity(0.08))
        .cornerRadius(12)
    }
    
    private var categoryCountLabel: String {
        var cats: [String] = []
        if !report.rawPhotos.isEmpty { cats.append("ProRAW") }
        if !report.livePhotos.isEmpty { cats.append("Live Photos") }
        if !report.burstGroups.isEmpty { cats.append("Bursts") }
        if !report.jpegPhotos.isEmpty { cats.append("JPEG") }
        return "\(cats.count) categor\(cats.count == 1 ? "y" : "ies")"
    }
    
    // MARK: - ProRAW Section
    
    private var rawPhotoSection: some View {
        CategorySection(
            icon: "camera.filters",
            iconColor: .purple,
            title: "ProRAW Photos",
            count: report.rawPhotos.count,
            totalSize: report.rawPhotos.reduce(Int64(0)) { $0 + $1.sizeInBytes },
            savings: report.rawSavings,
            warningText: "⚠️ Converting discards raw sensor data. This cannot be undone after 30 days.",
            actionLabel: "Convert All to HEIF",
            onOptimizeAll: { optimizeAllRaw() }
        ) {
            ForEach(report.rawPhotos) { asset in
                PhotoOptimizeRow(
                    asset: asset,
                    actionLabel: "Convert",
                    actionColor: .purple,
                    estimatedSavings: Int64(Double(asset.sizeInBytes) * 0.85),
                    onAction: { optimizeSingleRaw(asset) },
                    onIgnore: {
                        Task {
                            await engine.ignoreAsset(asset.id, context: .photoRaw)
                            withAnimation { report.rawPhotos.removeAll { $0.id == asset.id } }
                        }
                    }
                )
            }
        }
    }
    
    // MARK: - Live Photo Section
    
    private var livePhotoSection: some View {
        CategorySection(
            icon: "livephoto",
            iconColor: .orange,
            title: "Live Photos",
            count: report.livePhotos.count,
            totalSize: report.livePhotos.reduce(Int64(0)) { $0 + $1.videoComponentBytes },
            savings: report.liveSavings,
            warningText: nil,
            actionLabel: "Strip All Videos",
            onOptimizeAll: { optimizeAllLive() }
        ) {
            ForEach(report.livePhotos) { asset in
                PhotoOptimizeRow(
                    asset: asset,
                    actionLabel: "Strip",
                    actionColor: .orange,
                    estimatedSavings: asset.videoComponentBytes,
                    sizeLabel: "\(formattedSize(asset.videoComponentBytes)) video",
                    onAction: { optimizeSingleLive(asset) },
                    onIgnore: {
                        Task {
                            await engine.ignoreAsset(asset.id, context: .photoLive)
                            withAnimation { report.livePhotos.removeAll { $0.id == asset.id } }
                        }
                    }
                )
            }
        }
    }
    
    // MARK: - Burst Section
    
    private var burstSection: some View {
        CategorySection(
            icon: "square.stack.3d.up",
            iconColor: .teal,
            title: "Burst Groups",
            count: report.burstGroups.count,
            totalSize: report.burstGroups.reduce(Int64(0)) { $0 + $1.totalSizeBytes },
            savings: report.burstSavings,
            warningText: nil,
            actionLabel: nil,  // No batch action for bursts — user picks which to keep
            onOptimizeAll: nil
        ) {
            ForEach(report.burstGroups) { group in
                BurstGroupRow(group: group) {
                    selectedBurstGroup = group
                    showBurstSheet = true
                } onIgnore: {
                    Task {
                        await engine.ignoreAsset(group.id, context: .photoBurst)
                        withAnimation { report.burstGroups.removeAll { $0.id == group.id } }
                    }
                }
            }
        }
    }
    
    // MARK: - JPEG Section
    
    private var jpegSection: some View {
        CategorySection(
            icon: "photo",
            iconColor: .gray,
            title: "JPEG Photos",
            count: report.jpegPhotos.count,
            totalSize: report.jpegPhotos.reduce(Int64(0)) { $0 + $1.sizeInBytes },
            savings: report.jpegSavings,
            warningText: "May slightly reduce quality. JPEG is re-encoded to HEIF.",
            actionLabel: "Convert All to HEIF",
            onOptimizeAll: { optimizeAllJPEG() }
        ) {
            ForEach(report.jpegPhotos) { asset in
                PhotoOptimizeRow(
                    asset: asset,
                    actionLabel: "Convert",
                    actionColor: .gray,
                    estimatedSavings: Int64(Double(asset.sizeInBytes) * 0.45),
                    onAction: { optimizeSingleJPEG(asset) },
                    onIgnore: {
                        Task {
                            await engine.ignoreAsset(asset.id, context: .photoJPEG)
                            withAnimation { report.jpegPhotos.removeAll { $0.id == asset.id } }
                        }
                    }
                )
            }
        }
    }
    
    // MARK: - Batch Optimization
    
    private func optimizeAllRaw() {
        batchOptimize(
            label: "Converting ProRAW",
            assets: report.rawPhotos,
            optimize: { asset in await engine.convertRawToHEIF(asset: asset.asset) },
            onComplete: { withAnimation { report.rawPhotos = [] } }
        )
    }
    
    private func optimizeAllLive() {
        batchOptimize(
            label: "Stripping Live Photos",
            assets: report.livePhotos,
            optimize: { asset in await engine.stripLivePhotoVideo(asset: asset.asset) },
            onComplete: { withAnimation { report.livePhotos = [] } }
        )
    }
    
    private func optimizeAllJPEG() {
        batchOptimize(
            label: "Converting JPEG",
            assets: report.jpegPhotos,
            optimize: { asset in await engine.convertJPEGToHEIF(asset: asset.asset) },
            onComplete: { withAnimation { report.jpegPhotos = [] } }
        )
    }
    
    private func batchOptimize(
        label: String,
        assets: [PhotoSpaceSaverEngine.SizedAsset],
        optimize: @escaping (PhotoSpaceSaverEngine.SizedAsset) async -> Result<Int64, Error>,
        onComplete: @escaping () -> Void
    ) {
        guard !isOptimizing else { return }
        isOptimizing = true
        optimizeCategory = label
        optimizeProgress = 0
        
        Task {
            var totalSaved: Int64 = 0
            var processedOriginals: [PHAsset] = []
            var failCount = 0
            
            for (index, asset) in assets.enumerated() {
                let result = await optimize(asset)
                
                switch result {
                case .success(let saved):
                    totalSaved += saved
                    processedOriginals.append(asset.asset)
                case .failure:
                    failCount += 1
                }
                
                await MainActor.run {
                    optimizeProgress = Float(index + 1) / Float(assets.count)
                }
            }
            
            // Batch delete all originals with a single system dialog
            var deleteSuccess = false
            if !processedOriginals.isEmpty {
                deleteSuccess = await engine.batchDelete(assets: processedOriginals)
            }
            
            await MainActor.run {
                isOptimizing = false
                
                if deleteSuccess {
                    onComplete()
                    resultBanner = BannerInfo(
                        message: "Saved \(formattedSize(totalSaved))\(failCount > 0 ? " (\(failCount) skipped)" : "")",
                        isError: false
                    )
                } else if processedOriginals.isEmpty {
                    resultBanner = BannerInfo(message: "No photos could be optimized.", isError: true)
                } else {
                    resultBanner = BannerInfo(message: "Deletion cancelled. New versions saved but originals kept.", isError: true)
                }
                
                autoDismissBanner()
            }
        }
    }
    
    // MARK: - Single Optimization
    
    private func optimizeSingleRaw(_ asset: PhotoSpaceSaverEngine.SizedAsset) {
        singleOptimize(asset: asset, optimize: { await engine.convertRawToHEIF(asset: $0.asset) }) {
            withAnimation { report.rawPhotos.removeAll { $0.id == asset.id } }
        }
    }
    
    private func optimizeSingleLive(_ asset: PhotoSpaceSaverEngine.SizedAsset) {
        singleOptimize(asset: asset, optimize: { await engine.stripLivePhotoVideo(asset: $0.asset) }) {
            withAnimation { report.livePhotos.removeAll { $0.id == asset.id } }
        }
    }
    
    private func optimizeSingleJPEG(_ asset: PhotoSpaceSaverEngine.SizedAsset) {
        singleOptimize(asset: asset, optimize: { await engine.convertJPEGToHEIF(asset: $0.asset) }) {
            withAnimation { report.jpegPhotos.removeAll { $0.id == asset.id } }
        }
    }
    
    private func singleOptimize(
        asset: PhotoSpaceSaverEngine.SizedAsset,
        optimize: @escaping (PhotoSpaceSaverEngine.SizedAsset) async -> Result<Int64, Error>,
        onComplete: @escaping () -> Void
    ) {
        guard !isOptimizing else { return }
        isOptimizing = true
        optimizeCategory = "Optimizing..."
        optimizeProgress = 0
        
        Task {
            let result = await optimize(asset)
            
            await MainActor.run { optimizeProgress = 0.8 }
            
            switch result {
            case .success(let saved):
                let deleteSuccess = await engine.batchDelete(assets: [asset.asset])
                await MainActor.run {
                    isOptimizing = false
                    if deleteSuccess {
                        onComplete()
                        resultBanner = BannerInfo(message: "Saved \(formattedSize(saved))", isError: false)
                    } else {
                        resultBanner = BannerInfo(message: "Deletion cancelled. New version saved but original kept.", isError: true)
                    }
                    autoDismissBanner()
                }
            case .failure(let error):
                await MainActor.run {
                    isOptimizing = false
                    resultBanner = BannerInfo(message: error.localizedDescription, isError: true)
                    autoDismissBanner()
                }
            }
        }
    }
    
    // MARK: - Overlays
    
    private var optimizingOverlay: some View {
        VStack(spacing: 12) {
            ProgressView(value: Double(optimizeProgress))
                .progressViewStyle(LinearProgressViewStyle(tint: .indigo))
            Text(optimizeCategory)
                .font(.subheadline)
                .fontWeight(.medium)
            Text("\(Int(optimizeProgress * 100))%")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding()
        .background(.ultraThinMaterial)
        .cornerRadius(16)
        .padding(.horizontal, 32)
        .padding(.bottom, 40)
    }
    
    private func bannerView(_ info: BannerInfo) -> some View {
        HStack {
            Image(systemName: info.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundColor(info.isError ? .orange : .green)
            Text(info.message)
                .font(.subheadline)
                .fontWeight(.medium)
        }
        .padding()
        .background(.ultraThinMaterial)
        .cornerRadius(12)
        .padding(.bottom, 80)
    }
    
    private func autoDismissBanner() {
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            await MainActor.run {
                withAnimation { resultBanner = nil }
            }
        }
    }
    
    private func formattedSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

// MARK: - Category Section

struct CategorySection<Content: View>: View {
    let icon: String
    let iconColor: Color
    let title: String
    let count: Int
    let totalSize: Int64
    let savings: Int64
    let warningText: String?
    let actionLabel: String?
    let onOptimizeAll: (() -> Void)?
    @ViewBuilder let content: () -> Content
    
    @State private var isExpanded = true
    
    var body: some View {
        VStack(spacing: 0) {
            // Header
            Button(action: { withAnimation { isExpanded.toggle() } }) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.title3)
                        .foregroundColor(iconColor)
                        .frame(width: 32)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.headline)
                            .foregroundColor(.primary)
                        Text("\(count) item\(count == 1 ? "" : "s") · \(formattedSize(totalSize))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    
                    Spacer()
                    
                    if savings > 0 {
                        Text("Save ~\(formattedSize(savings))")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundColor(.green)
                    }
                    
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding()
            }
            .buttonStyle(.plain)
            
            if isExpanded {
                // Warning
                if let warning = warningText {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundColor(.orange)
                        Text(warning)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
                
                // Optimize All button
                if let label = actionLabel, let action = onOptimizeAll {
                    Button(action: action) {
                        HStack {
                            Image(systemName: "bolt.fill")
                            Text(label)
                        }
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundColor(.white)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(iconColor)
                        .cornerRadius(10)
                    }
                    .buttonStyle(.borderless)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
                
                // Items
                VStack(spacing: 4) {
                    content()
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
        .background(Color(.systemBackground))
        .cornerRadius(16)
        .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 2)
    }
    
    private func formattedSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

// MARK: - Photo Optimize Row

struct PhotoOptimizeRow: View {
    let asset: PhotoSpaceSaverEngine.SizedAsset
    let actionLabel: String
    let actionColor: Color
    let estimatedSavings: Int64
    var sizeLabel: String? = nil
    let onAction: () -> Void
    let onIgnore: () -> Void
    
    var body: some View {
        HStack(spacing: 10) {
            // Thumbnail
            AssetThumbnailView(asset: asset.asset)
                .frame(width: 50, height: 50)
                .clipped()
                .cornerRadius(6)
                .assetPreview(for: asset.asset)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(sizeLabel ?? formattedSize(asset.sizeInBytes))
                    .font(.subheadline)
                    .fontWeight(.medium)
                if estimatedSavings > 0 {
                    Text("Save ~\(formattedSize(estimatedSavings))")
                        .font(.caption)
                        .foregroundColor(.green)
                }
            }
            
            Spacer()
            
            Button(action: onAction) {
                Text(actionLabel)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(actionColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(actionColor.opacity(0.1))
                    .cornerRadius(6)
            }
            .buttonStyle(.borderless)
            
            Button(action: onIgnore) {
                Image(systemName: "eye.slash")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(6)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
    }
    
    private func formattedSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

// MARK: - Burst Group Row

struct BurstGroupRow: View {
    let group: PhotoSpaceSaverEngine.BurstGroup
    let onTap: () -> Void
    let onIgnore: () -> Void
    
    var body: some View {
        HStack(spacing: 10) {
            // Thumbnail of representative
            AssetThumbnailView(asset: group.representativeAsset)
                .frame(width: 50, height: 50)
                .clipped()
                .cornerRadius(6)
                .assetPreview(for: group.representativeAsset)
            
            VStack(alignment: .leading, spacing: 2) {
                Text("\(group.assets.count) photos")
                    .font(.subheadline)
                    .fontWeight(.medium)
                Text("Keep best, delete \(group.extrasCount) · Save ~\(formattedSize(group.savingsBytes))")
                    .font(.caption)
                    .foregroundColor(.green)
            }
            
            Spacer()
            
            Button(action: onTap) {
                Text("Review")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundColor(.teal)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.teal.opacity(0.1))
                    .cornerRadius(6)
            }
            .buttonStyle(.borderless)
            
            Button(action: onIgnore) {
                Image(systemName: "eye.slash")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(6)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
    }
    
    private func formattedSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

// MARK: - Burst Detail Sheet

struct BurstDetailSheet: View {
    let group: PhotoSpaceSaverEngine.BurstGroup
    let engine: PhotoSpaceSaverEngine
    let onDeleted: ([String]) -> Void
    
    @State private var selectedKeepIDs: Set<String> = []
    @State private var isDeleting = false
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("\(group.assets.count) photos in burst")
                    .font(.headline)
                
                Text("Select which to keep. The rest will be deleted.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                
                ScrollView {
                    LazyVGrid(columns: [
                        GridItem(.flexible(), spacing: 4),
                        GridItem(.flexible(), spacing: 4),
                        GridItem(.flexible(), spacing: 4)
                    ], spacing: 4) {
                        ForEach(group.assets) { asset in
                            BurstThumbnail(
                                asset: asset,
                                isSelected: selectedKeepIDs.contains(asset.id),
                                isRecommended: asset.asset.localIdentifier == group.recommendedKeepAsset.localIdentifier,
                                onTap: { toggleSelection(asset.id) }
                            )
                        }
                    }
                    .padding(.horizontal)
                }
                
                // Delete button
                let deleteCount = group.assets.count - selectedKeepIDs.count
                Button(action: { deleteOthers() }) {
                    HStack {
                        Image(systemName: "trash")
                        Text("Delete \(deleteCount) photo\(deleteCount == 1 ? "" : "s")")
                    }
                    .font(.title3)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(deleteCount > 0 ? Color.red : Color.gray)
                    .cornerRadius(12)
                }
                .disabled(deleteCount == 0 || isDeleting)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .navigationTitle("Burst Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onAppear {
            // Pre-select the recommended photo
            selectedKeepIDs = [group.recommendedKeepAsset.localIdentifier]
        }
    }
    
    private func toggleSelection(_ id: String) {
        if selectedKeepIDs.contains(id) {
            // Don't allow deselecting the last one
            guard selectedKeepIDs.count > 1 else { return }
            selectedKeepIDs.remove(id)
        } else {
            selectedKeepIDs.insert(id)
        }
    }
    
    private func deleteOthers() {
        isDeleting = true
        let toDelete = group.assets.filter { !selectedKeepIDs.contains($0.id) }.map { $0.asset }
        
        Task {
            let success = await engine.batchDelete(assets: toDelete)
            await MainActor.run {
                isDeleting = false
                if success {
                    onDeleted(toDelete.map { $0.localIdentifier })
                    dismiss()
                }
            }
        }
    }
}

// MARK: - Burst Thumbnail

struct BurstThumbnail: View {
    let asset: PhotoSpaceSaverEngine.SizedAsset
    let isSelected: Bool
    let isRecommended: Bool
    let onTap: () -> Void
    
    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .topTrailing) {
                AssetThumbnailView(asset: asset.asset)
                    .aspectRatio(1, contentMode: .fill)
                    .clipped()
                    .cornerRadius(8)
                    .assetPreview(for: asset.asset)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(isSelected ? Color.green : Color.clear, lineWidth: 3)
                    )
                    .overlay(
                        // Dimming for unselected
                        RoundedRectangle(cornerRadius: 8)
                            .fill(isSelected ? Color.clear : Color.black.opacity(0.3))
                    )
                
                // Selection indicator
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .background(Circle().fill(.white).padding(2))
                        .padding(4)
                }
                
                // Recommended badge
                if isRecommended {
                    VStack {
                        Spacer()
                        HStack {
                            Image(systemName: "star.fill")
                                .font(.system(size: 8))
                            Text("Best")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.85))
                        .cornerRadius(4)
                        .padding(4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .buttonStyle(.plain)
    }
}
